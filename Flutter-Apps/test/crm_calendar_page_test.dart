import 'package:business_suite_mobile/core/api_client.dart';
import 'package:business_suite_mobile/features/crm_calendar_page.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'api_client_test.dart' show FakeAdapter, MemoryStore, response;

void main() {
  testWidgets(
    'Calendar creates and edits calls and tasks through the CRM API',
    (tester) async {
      final day = DateTime(2026, 11, 25);
      const calendar = '/crm/calendar';
      const calls = '/crm/calls';
      const tasks = '/crm/tasks';
      final requests = <RequestOptions>[];
      var taskAttempts = 0;
      var taskStatus = 'Open';
      final api = ApiClient(
        baseUrl: 'https://example.test/api/v1',
        store: MemoryStore(),
        transport: Dio()
          ..httpClientAdapter = FakeAdapter((request) async {
            requests.add(request);
            return switch ((request.method, request.path)) {
              ('GET', calendar) => response({
                'items': [
                  {
                    'id': 'calls:8',
                    'recordId': 8,
                    'source': 'calls',
                    'title': 'Existing callback',
                    'start': DateTime(
                      2026,
                      11,
                      25,
                      9,
                    ).toUtc().toIso8601String(),
                  },
                  {
                    'id': 'tasks:11',
                    'recordId': 11,
                    'source': 'tasks',
                    'title': 'Review renewal',
                    'status': taskStatus,
                    'start': DateTime(
                      2026,
                      11,
                      25,
                      15,
                    ).toUtc().toIso8601String(),
                  },
                ],
              }),
              ('GET', '/crm/engagements/permissions') => response({
                'calls': {'manage': true},
                'meetings': {'manage': false},
                'tasks': {'manage': true},
              }),
              ('GET', '/crm/calls/8') => response({
                'id': 8,
                'phone_number': '9876543210',
                'direction': 'Outbound',
              }),
              ('POST', calls) => response({'id': 10}, 201),
              ('PATCH', '/crm/calls/8') => response({'id': 8}),
              ('POST', tasks) =>
                ++taskAttempts == 1
                    ? response({'detail': 'Retry the task save'}, 503)
                    : response({'id': 12}, 201),
              ('GET', '/crm/tasks/11') => response({
                'id': 11,
                'title': 'Review renewal',
                'due_date': DateTime(
                  2026,
                  11,
                  25,
                  15,
                ).toUtc().toIso8601String(),
              }),
              ('PATCH', '/crm/tasks/11') => response({
                'id': 11,
                'status': taskStatus =
                    request.data['status'] as String? ?? taskStatus,
              }),
              _ => throw StateError('Unexpected request ${request.path}'),
            };
          }),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: CrmCalendarPage(
            api: api,
            headers: const {'X-Suite-Branch': '6'},
            initialDate: day,
            allowCreate: true,
            allowEdit: true,
          ),
        ),
      );
      await tester.pumpAndSettle();

      Future<void> saveCall(String phone) async {
        await tester.enterText(
          find.widgetWithText(TextFormField, 'Phone number'),
          phone,
        );
        final save = find.text('Save to CRM');
        await tester.scrollUntilVisible(
          save,
          160,
          scrollable: find
              .descendant(
                of: find.byType(ListView),
                matching: find.byType(Scrollable),
              )
              .first,
        );
        await tester.tap(save);
        await tester.pumpAndSettle();
      }

      await tester.tap(find.text('Create calendar item'));
      await tester.pumpAndSettle();
      expect(find.text('Schedule meeting'), findsNothing);
      await tester.tap(find.text('Log call'));
      await tester.pumpAndSettle();
      await saveCall('9123456789');
      final created = requests.singleWhere(
        (request) => request.method == 'POST',
      );
      expect(created.path, calls);
      expect(
        DateTime.parse(created.data['call_time'] as String).toLocal(),
        DateTime(2026, 11, 25, 10),
      );

      await tester.tap(find.text('Existing callback'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Edit call'));
      await tester.pumpAndSettle();
      expect(find.text('9876543210'), findsOneWidget);
      await saveCall('9876543299');
      final updated = requests.singleWhere(
        (request) => request.method == 'PATCH',
      );
      expect(updated.path, '/crm/calls/8');
      expect(updated.data['phone_number'], '9876543299');
      final calendarMenu = find.text('Create calendar item');
      await tester.tap(calendarMenu);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Create task'));
      await tester.pumpAndSettle();
      final title = find.widgetWithText(TextFormField, 'Title');
      final saveTask = find.text('Save task');
      await tester.enterText(title, 'Call after quote approval');
      await tester.ensureVisible(saveTask);
      await tester.tap(saveTask);
      await tester.pumpAndSettle();
      expect(find.text('Retry the task save'), findsOneWidget);
      await tester.ensureVisible(saveTask);
      await tester.tap(saveTask);
      await tester.pumpAndSettle();
      final posted = requests
          .where((r) => r.path == tasks && r.method == 'POST')
          .toList();
      expect(posted, hasLength(2));
      expect(posted.first.data['import_key'], isNotEmpty);
      expect(posted.last.data, posted.first.data);
      expect(
        DateTime.parse(posted.last.data['due_date'] as String).toLocal(),
        DateTime(2026, 11, 25, 10),
      );
      await tester.tap(find.text('Review renewal'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Edit task'));
      await tester.pumpAndSettle();
      await tester.enterText(title, 'Review signed renewal');
      await tester.ensureVisible(saveTask);
      await tester.tap(saveTask);
      await tester.pumpAndSettle();
      final taskUpdate = requests.singleWhere(
        (r) => r.path == '/crm/tasks/11' && r.method == 'PATCH',
      );
      expect(taskUpdate.data['title'], 'Review signed renewal');
      expect(
        DateTime.parse(taskUpdate.data['due_date'] as String).toLocal(),
        DateTime(2026, 11, 25, 15),
      );
      expect(
        requests.where((request) => request.path == calendar),
        hasLength(5),
      );
      await tester.tap(find.text('Review renewal'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Mark complete'));
      await tester.tap(find.text('Mark complete'));
      await tester.pumpAndSettle();
      final completion = requests.lastWhere((r) => r.method == 'PATCH');
      expect(completion.path, '/crm/tasks/11');
      expect(completion.data['status'], 'Completed');
      expect(
        DateTime.parse(completion.data['completed_at'] as String).isUtc,
        isTrue,
      );
      await tester.tap(find.text('Review renewal'));
      await tester.pumpAndSettle();
      expect(find.text('Mark complete'), findsNothing);
      expect(
        requests.map((request) => request.headers['X-Suite-Branch']),
        everyElement('6'),
      );
    },
  );
}
