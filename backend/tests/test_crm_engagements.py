from datetime import datetime, timedelta, timezone
from uuid import uuid4

import pytest

from app.apps.crm.models import CRMMeeting

ROOT = '/api/v1/crm'


@pytest.fixture
def headers(db, superuser_headers):
    from app.models.user import User
    from test_identity_utils import attach_test_identity
    attach_test_identity(db, db.query(User).filter_by(email='testadmin@test.com').one())
    db.commit()
    return superuser_headers


def meeting(client, headers, **changes):
    data = {'title':'Review customer outcomes','start_time':'2026-11-07T09:00:00Z','end_time':'2026-11-07T10:00:00Z', **changes}
    return client.post(ROOT+'/meetings',headers=headers,json=data)


def test_offline_engagement_receipts_replay_before_checking_overlap(client, headers):
    operation_header = {**headers, 'X-Offline-Operation': str(uuid4())}
    first = meeting(client, operation_header)
    replay = meeting(client, operation_header)
    assert first.status_code == replay.status_code == 201, (first.text, replay.text)
    assert first.json()['id'] == replay.json()['id']
    conflict_headers = {**headers, 'X-Offline-Operation': str(uuid4())}
    conflict = meeting(client, conflict_headers)
    assert conflict.status_code == 409, conflict.text
    assert conflict.json()['detail']['code'] == 'meeting_overlap'
    corrected = meeting(client, conflict_headers,
                        start_time='2026-11-07T11:00:00Z', end_time='2026-11-07T12:00:00Z')
    assert corrected.status_code == 201, corrected.text
    assert corrected.json()['id'] != first.json()['id']
    changed = meeting(client, operation_header, title='A different meeting')
    assert changed.status_code == 409, changed.text

    call_payload = {
        'direction': 'Outbound',
        'phone_number': '9876543210',
        'phone_number_country_code': '+91',
        'call_time': '2026-11-07T10:00:00Z',
    }
    call_headers = {**headers, 'X-Offline-Operation': str(uuid4())}
    first_call = client.post(ROOT + '/calls', headers=call_headers, json=call_payload)
    second_call = client.post(ROOT + '/calls', headers=call_headers, json=call_payload)
    assert first_call.status_code == second_call.status_code == 201, (first_call.text, second_call.text)
    assert first_call.json()['id'] == second_call.json()['id']


def test_queued_ticket_status_checks_revision_and_accepts_replay(client, headers):
    created = client.post(ROOT + '/tickets', headers=headers, json={
        'ticket_number': 'TCK-OFFLINE', 'subject': 'QA ticket', 'status': 'Open',
    })
    assert created.status_code == 201, created.text
    ticket = created.json()
    path = f"{ROOT}/tickets/{ticket['id']}"
    revision = ticket['updated_at'] or ticket['created_at']
    change = {
        'status': 'In Progress',
        'description': 'Saved offline',
        'due_date': '2026-11-30T00:00:00Z',
        'expected_ticket_revision': revision,
    }
    updated = client.patch(path, headers=headers, json=change)
    assert updated.status_code == 200, updated.text
    assert updated.json()['description'] == 'Saved offline'
    replay = client.patch(path, headers=headers, json=change)
    assert replay.status_code == 200, replay.text
    assert replay.json()['updated_at'] == updated.json()['updated_at']

    web_edit = client.patch(path, headers=headers, json={'status': 'Resolved'})
    assert web_edit.status_code == 200, web_edit.text
    conflict = client.patch(path, headers=headers, json=change)
    assert conflict.status_code == 409, conflict.text
    current = client.get(path, headers=headers)
    assert current.json()['status'] == 'Resolved'


def test_calendar_can_retry_a_crm_task_create_and_read_it_in_the_feed(client, headers):
    permissions = client.get(ROOT + '/engagements/permissions', headers=headers)
    assert permissions.status_code == 200, permissions.text
    assert permissions.json()['tasks']['manage'] is True
    data = {
        'title': 'Review the renewal',
        'due_date': '2026-11-07T10:00:00Z',
        'import_key': 'calendar-task-create-once',
    }
    first = client.post(ROOT + '/tasks', headers=headers, json=data)
    retry = client.post(ROOT + '/tasks', headers=headers, json=data)
    assert first.status_code == retry.status_code == 201, (first.text, retry.text)
    record_id = first.json()['id']
    assert retry.json()['id'] == record_id
    edit = client.patch(f'{ROOT}/tasks/{record_id}', headers=headers, json={
        'title': 'Review the signed renewal',
    })
    assert edit.status_code == 200, edit.text
    calendar = client.get(ROOT + '/calendar', headers=headers, params={
        'startDate': '2026-11-07T00:00:00Z',
        'endDate': '2026-11-07T23:59:59Z',
        'type': 'task',
    })
    assert calendar.status_code == 200, calendar.text
    records = [row for row in calendar.json()['items'] if row['recordId'] == record_id]
    assert len(records) == 1
    assert records[0]['title'] == 'Review the signed renewal'
    scheduled = {
        'due_date': '2026-11-08T10:00:00Z',
        'expected_task_revision': records[0]['taskRevision'],
    }
    result = client.patch(f'{ROOT}/tasks/{record_id}', headers=headers, json=scheduled)
    repeat = client.patch(f'{ROOT}/tasks/{record_id}', headers=headers, json=scheduled)
    assert result.status_code == repeat.status_code == 200, (result.text, repeat.text)
    assert result.json()['updated_at'] == repeat.json()['updated_at']
    stale = client.patch(f'{ROOT}/tasks/{record_id}', headers=headers, json={
        **scheduled, 'due_date': '2026-11-09T10:00:00Z',
    })
    assert stale.status_code == 409, stale.text
    current = client.get(f'{ROOT}/tasks/{record_id}', headers=headers)
    assert current.json()['due_date'] == result.json()['due_date']
    completion = {
        'status': 'Completed',
        'completed_at': '2026-11-08T11:00:00Z',
        'expected_completion_revision': records[0]['taskRevision'],
    }
    stale_completion = client.patch(f'{ROOT}/tasks/{record_id}', headers=headers, json=completion)
    assert stale_completion.status_code == 409, stale_completion.text
    completion['expected_completion_revision'] = current.json()['updated_at']
    invalid_completion = client.patch(f'{ROOT}/tasks/{record_id}', headers=headers, json={
        **completion, 'completed_at': '',
    })
    assert invalid_completion.status_code == 422, invalid_completion.text
    completed = client.patch(f'{ROOT}/tasks/{record_id}', headers=headers, json=completion)
    replay = client.patch(f'{ROOT}/tasks/{record_id}', headers=headers, json=completion)
    assert completed.status_code == replay.status_code == 200, (completed.text, replay.text)
    assert completed.json()['status'] == 'Completed'
    assert completed.json()['completed_at'] is not None
    assert completed.json()['updated_at'] == replay.json()['updated_at']


@pytest.mark.parametrize("kind", ["calls", "meetings"])
def test_offline_engagement_reschedules_detect_newer_changes(client, headers, kind):
    is_meeting = kind == "meetings"
    fields = ("start_time", "end_time") if is_meeting else ("call_time",)
    original = {field: f"2026-11-07T{9 + index:02}:00:00Z" for index, field in enumerate(fields)}
    payload = {"title": "Calendar review"} if is_meeting else {
        "direction": "Outbound",
        "phone_number": "9876543210",
        "phone_number_country_code": "+91",
    }
    created = client.post(f"{ROOT}/{kind}", headers=headers, json={**payload, **original})
    assert created.status_code == 201, created.text
    row = created.json()
    path = f"{ROOT}/{kind}/{row['id']}"
    schedule = {
        **{field: f"2026-11-08T{9 + index:02}:00:00Z" for index, field in enumerate(fields)},
        "expected_activity_revision": row["updated_at"] or row["created_at"],
    }
    if is_meeting:
        blocker = meeting(client, headers, start_time="2026-11-08T09:30:00Z",
                          end_time="2026-11-08T10:30:00Z")
        assert blocker.status_code == 201, blocker.text
        overlap = client.patch(path, headers=headers, json=schedule)
        assert overlap.status_code == 409, overlap.text
        schedule.update(start_time="2026-11-08T11:00:00Z", end_time="2026-11-08T12:00:00Z")
    saved = client.patch(path, headers=headers, json=schedule)
    replay = client.patch(path, headers=headers, json=schedule)
    assert saved.status_code == replay.status_code == 200, (saved.text, replay.text)
    assert saved.json()["updated_at"] == replay.json()["updated_at"]
    stale = client.patch(path, headers=headers, json={**original,
                         "expected_activity_revision": schedule["expected_activity_revision"]})
    assert stale.status_code == 409, stale.text
    calendar = client.get(ROOT + '/calendar', headers=headers, params={
        'startDate': '2026-11-08T00:00:00Z', 'endDate': '2026-11-08T23:59:59Z',
    })
    assert calendar.status_code == 200, calendar.text
    event = next(event for event in calendar.json()["items"] if event["id"] == f"{kind}:{row['id']}")
    assert event["activityRevision"] == saved.json()["updated_at"]


def test_meeting_intervals_validated_on_create_and_partial_update(client, headers):
    assert meeting(client,headers,end_time='2026-11-07T08:00:00Z').status_code == 422
    assert meeting(client,headers,end_time='2026-11-07T09:00:00Z').status_code == 422
    saved = meeting(client,headers)
    assert saved.status_code == 201, saved.text
    identity = saved.json()['id']
    assert client.patch(f'{ROOT}/meetings/{identity}',headers=headers,json={'end_time':'2026-11-07T08:00:00Z'}).status_code == 422
    assert client.patch(f'{ROOT}/meetings/{identity}',headers=headers,json={'start_time':'2026-11-07T11:00:00Z'}).status_code == 422
    edited = client.patch(f'{ROOT}/meetings/{identity}',headers=headers,json={'outcome':'Scope confirmed','status':'Completed'})
    assert edited.status_code == 200, edited.text
    assert edited.json()['outcome'] == 'Scope confirmed'


def test_meeting_conflicts_observe_scope_and_half_open_intervals(client, db, headers):
    created = meeting(client,headers)
    assert created.status_code == 201, created.text
    ident = created.json()['id']
    endpoint = ROOT+'/engagements/availability'
    params = {'start':'2026-11-07T09:30:00Z','end':'2026-11-07T10:30:00Z'}
    overlaps = client.get(endpoint,headers=headers,params=params)
    assert overlaps.status_code == 200, overlaps.text
    assert overlaps.json()['total'] == 1
    assert client.get(endpoint,headers=headers,params={**params,'exclude_id':ident}).json()['total'] == 0
    assert client.get(endpoint,headers=headers,params={'start':'2026-11-07T10:00:00Z','end':'2026-11-07T11:00:00Z'}).json()['total'] == 0
    assert client.get(endpoint,headers=headers,params={**params,'end':'2026-11-07T09:00:00Z'}).status_code == 422
    row = db.get(CRMMeeting,ident)
    row.organization_id=987654
    db.commit()
    assert client.get(endpoint,headers=headers,params=params).json()['total'] == 0


def test_cancelled_and_other_owner_meetings_do_not_block_my_schedule(client,db,headers):
    from app.models.user import User
    from app.core.security import get_password_hash
    other=User(email='calendar-peer@example.test',hashed_password=get_password_hash('Test@123456'),is_active=True)
    db.add(other);db.flush()
    user=db.query(User).filter_by(email='testadmin@test.com').one()
    for owner,status in [(other.id,'Scheduled'),(user.id,'Cancelled')]:
        db.add(CRMMeeting(organization_id=1,owner_user_id=owner,title='Not my conflict',status=status,start_time=datetime(2026,11,7,9,tzinfo=timezone.utc),end_time=datetime(2026,11,7,10,tzinfo=timezone.utc)))
    db.commit()
    result=client.get(ROOT+'/engagements/availability',headers=headers,params={'start':'2026-11-07T09:15:00Z','end':'2026-11-07T09:45:00Z'})
    assert result.status_code==200,result.text
    assert result.json()['total']==0


def test_engagement_views_filter_before_pagination_in_local_timezone(client,headers):
    for title,start,end in [('Before local day','2026-11-06T18:00:00Z','2026-11-06T18:29:00Z'),('Local day start','2026-11-06T18:30:00Z','2026-11-06T19:00:00Z'),('Local day end','2026-11-07T18:00:00Z','2026-11-07T18:29:00Z')]:
        response=meeting(client,headers,title=title,start_time=start,end_time=end)
        assert response.status_code==201,response.text
    # Freeze the helper clock without modifying the actual calendar or database.
    from app.apps.crm.engagements import apply_engagement_view
    from unittest.mock import patch
    at=datetime(2026,11,7,12,tzinfo=timezone.utc)
    with patch('app.apps.crm.engagements.apply_engagement_view',side_effect=lambda q,m,v,z,**kwargs:apply_engagement_view(q,m,v,z,now=at,**kwargs)):
        result=client.get(ROOT+'/meetings',headers=headers,params={'activity_view':'today','timezone':'Asia/Kolkata','per_page':1})
    assert result.status_code==200,result.text
    assert result.json()['total']==2 and result.json()['pages']==2
    bounds = {
        'activity_view': 'today',
        'local_day_start': '2026-11-06T18:30:00Z',
        'local_day_end': '2026-11-07T18:30:00Z',
    }
    mobile = client.get(ROOT+'/meetings', headers=headers, params=bounds)
    assert mobile.status_code == 200, mobile.text
    assert {row['title'] for row in mobile.json()['items']} == {'Local day start', 'Local day end'}
    assert client.get(ROOT+'/meetings', headers=headers, params={**bounds, 'local_day_end': ''}).status_code == 422
    assert client.get(ROOT+'/meetings',headers=headers,params={'activity_view':'bad'}).status_code==422
    assert client.get(ROOT+'/calls',headers=headers,params={'timezone':'Invalid/Zone'}).status_code==422


def test_call_duration_validation_and_permissions(client,headers):
    data={'direction':'Outbound','phone_number':'9876543210','phone_number_country_code':'+91','call_time':'2026-11-07T10:00:00Z','duration_seconds':-1}
    assert client.post(ROOT+'/calls',headers=headers,json=data).status_code==422
    saved=client.post(ROOT+'/calls',headers=headers,json={**data,'duration_seconds':180,'outcome':'Qualified'})
    assert saved.status_code==201,saved.text
    assert saved.json()['duration_seconds']==180
    assert client.patch(f'{ROOT}/calls/{saved.json()["id"]}',headers=headers,json={'duration_seconds':-2}).status_code==422
    result=client.get(ROOT+'/engagements/permissions',headers=headers)
    assert result.status_code==200,result.text
    assert result.json()['meetings']['manage'] and result.json()['calls']['view']
    assert client.get(ROOT+'/engagements/availability',params={'start':data['call_time'],'end':'2026-11-07T11:00:00Z'}).status_code in {401,403}


def test_activity_viewer_can_read_but_cannot_modify_meetings(client, db, headers):
    from tests.test_crm_sales_performance_rbac import _headers_for_permissions
    readonly = _headers_for_permissions(client, db, 'meeting-reader@example.com', ['crm_activities_view'])
    result = client.get(ROOT+'/engagements/permissions',headers=readonly)
    assert result.status_code == 200, result.text
    assert result.json()['meetings'] == {'view':True,'manage':False}
    assert result.json()['calls'] == {'view':True,'manage':False}
    assert client.get(ROOT+'/meetings',headers=readonly).status_code == 200
    assert meeting(client,readonly).status_code == 403
    none = _headers_for_permissions(client, db, 'no-activity-access@example.com', [])
    assert client.get(ROOT+'/engagements/permissions',headers=none).status_code == 403


def test_conversation_follow_up_is_retry_safe_and_reuses_task_permissions(client, db, headers):
    from app.apps.crm.models import CRMTask
    contact = client.post(ROOT+'/contacts',headers=headers,json={'first_name':'Follow-up','last_name':'Customer','full_name':'Follow-up customer','email':'followup-customer@example.com'})
    assert contact.status_code == 201,contact.text
    contact_id = contact.json()['id']
    created = meeting(client,headers,contact_id=contact_id)
    assert created.status_code == 201,created.text
    ident = created.json()['id']
    endpoint = f'{ROOT}/engagements/meetings/{ident}/follow-up'
    payload = {'title':'Send agreed proposal','due':'2026-11-10T09:00:00Z'}
    first = client.post(endpoint,headers=headers,json=payload)
    assert first.status_code == 201,first.text
    second = client.post(endpoint,headers=headers,json=payload)
    assert second.status_code == 201,second.text
    assert first.json()['id'] == second.json()['id']
    assert db.query(CRMTask).filter_by(title='Send agreed proposal').count() == 1
    assert first.json()['task_details']['sourceId'] == ident
    assert first.json()['contactId'] == contact_id
    equivalent = client.post(endpoint,headers=headers,json={**payload,'due':'2026-11-10T14:30:00+05:30'})
    assert equivalent.status_code == 201,equivalent.text
    assert equivalent.json()['id'] == first.json()['id']
    row = db.get(CRMMeeting,ident)
    row.organization_id = 987654
    db.commit()
    assert client.post(endpoint,headers=headers,json={**payload,'title':'Should not be created'}).status_code == 404
