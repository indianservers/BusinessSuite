import 'dart:async';

import 'package:flutter/material.dart';
import '../workspace_ui.dart';

import '../core/api_client.dart';
import '../core/crm_detail_snapshot.dart';
import '../core/crm_offline_edits.dart';
import '../core/models.dart';
import 'crm_calendar_integrations_page.dart';
import 'crm_calendar_task_form.dart';
import 'crm_contact_page.dart';
import 'crm_deal_page.dart';
import 'crm_engagements_page.dart';
import 'crm_quotation_page.dart';

enum _CalendarView { agenda, day, week, month }

enum _CalendarAction { edit, complete, relatedRecord, syncMeeting }

const _relatedRecordPaths = {
  'lead': '/crm/leads',
  'contact': '/crm/contacts',
  'account': '/crm/companies',
  'company': '/crm/companies',
  'deal': '/crm/deals',
  'quotation': '/crm/quotations',
};

enum _CalendarItemKind {
  tasks('Create task', 'Edit task', null),
  meetings('Schedule meeting', 'Edit meeting', CrmEngagementKind.meetings),
  calls('Log call', 'Edit call', CrmEngagementKind.calls);

  const _CalendarItemKind(this.createLabel, this.editLabel, this.engagement);

  final String createLabel;
  final String editLabel;
  final CrmEngagementKind? engagement;
}

class CrmCalendarPage extends StatefulWidget {
  const CrmCalendarPage({
    super.key,
    required this.api,
    required this.headers,
    this.cacheScope,
    this.offline = false,
    this.userId,
    this.initialDate,
    this.allowCreate = false,
    this.allowEdit = false,
  });

  final ApiClient api;
  final Map<String, String> headers;
  final String? cacheScope;
  final bool offline;
  final int? userId;
  final DateTime? initialDate;
  final bool allowCreate;
  final bool allowEdit;

  @override
  State<CrmCalendarPage> createState() => _CrmCalendarPageState();
}

class _CrmCalendarPageState extends State<CrmCalendarPage> {
  static const _path = '/crm/calendar';
  static const _types = {
    'task': 'Tasks',
    'meeting': 'Meetings',
    'call': 'Calls',
    'activity': 'Activities',
    'quotation': 'Quotation expiries',
    'deal': 'Expected deal closes',
  };

  late final _session = widget.api.sessionRevision;
  late bool _offline = widget.offline;
  late DateTime _day = DateUtils.dateOnly(widget.initialDate ?? DateTime.now());
  _CalendarView _view = _CalendarView.agenda;
  late var _events = _load();
  Json? _cached;
  int _generation = 0;
  String _type = '';
  String _status = '';
  int _ownerId = 0;
  bool _openingEditor = false;
  Set<_CalendarItemKind>? _manageable;
  Future<void>? _checkingPermissions;
  late final _drafts = widget.cacheScope == null
      ? null
      : CrmOfflineEdits(widget.cacheScope!);
  String get _branch => widget.headers['X-Suite-Branch'] ?? '';
  late var _pendingTasks = _drafts?.calendarTaskDrafts(_branch);
  bool _syncingTasks = false;

  DateTime _shift(DateTime day, int days) =>
      DateTime(day.year, day.month, day.day + days);

  ({DateTime start, DateTime end}) get _range {
    switch (_view) {
      case _CalendarView.agenda:
      case _CalendarView.day:
        return (start: _day, end: _shift(_day, 1));
      case _CalendarView.week:
        final monday = _shift(_day, 1 - _day.weekday);
        return (start: monday, end: _shift(monday, 7));
      case _CalendarView.month:
        final first = DateTime(_day.year, _day.month);
        final last = DateTime(_day.year, _day.month + 1, 0);
        return (
          start: _shift(first, 1 - first.weekday),
          end: _shift(last, 8 - last.weekday),
        );
    }
  }

  Future<({Json? record, bool live})> _load() async {
    final generation = ++_generation;
    final range = _range;
    final start = range.start.toUtc().toIso8601String();
    final end = range.end
        .toUtc()
        .subtract(const Duration(milliseconds: 1))
        .toIso8601String();
    final scope = widget.cacheScope;
    final branch = widget.headers['X-Suite-Branch'] ?? '';
    final prefix = scope == null ? null : '$scope:$_path:$branch:';
    final result = await loadCrmDetail(
      api: widget.api,
      path: _path,
      scope: scope,
      cacheKey: prefix == null
          ? null
          : _isSingleDay
          ? '$prefix$start'
          : '$prefix$start/$end',
      clearDeniedSnapshots: prefix == null
          ? null
          : () => clearCrmDetailSnapshots(prefix),
      headers: widget.headers,
      offline: _offline,
      query: {'startDate': start, 'endDate': end},
      project: (record) => record,
      shouldCache: () => generation == _generation,
      onCached: (record) {
        if (mounted &&
            generation == _generation &&
            _session == widget.api.sessionRevision) {
          setState(() => _cached = record);
        }
      },
    );
    if (result.live &&
        (widget.allowCreate || widget.allowEdit) &&
        _manageable == null &&
        _checkingPermissions == null) {
      unawaited(_checkingPermissions = _checkPermissions());
    }
    return result;
  }

  Future<void> _checkPermissions() async {
    try {
      final data =
          await widget.api.request(
                'GET',
                '/crm/engagements/permissions',
                scopeHeaders: widget.headers,
              )
              as Json;
      if (mounted && _session == widget.api.sessionRevision) {
        setState(() {
          _manageable = {
            for (final kind in _CalendarItemKind.values)
              if ((data[kind.name] as Json?)?['manage'] == true) kind,
          };
        });
      }
    } catch (_) {
      // A permission lookup failure leaves the calendar available for reading.
    } finally {
      _checkingPermissions = null;
    }
  }

  void _openDay(DateTime day, {bool reconnect = false}) => setState(() {
    _day = DateUtils.dateOnly(day);
    if (reconnect) {
      _offline = false;
      _manageable = null;
    }
    _status = '';
    _cached = null;
    _events = _load();
    _pendingTasks = _drafts?.calendarTaskDrafts(_branch);
  });

  Future<void> _refresh() async {
    if (_syncingTasks) return;
    setState(() => _syncingTasks = true);
    try {
      if (widget.allowCreate || widget.allowEdit) {
        await _drafts?.sync(
          widget.api,
          onlyCalendarTasks: true,
          calendarBranch: _branch,
          allowCalendarCreates: widget.allowCreate,
          allowCalendarReschedules: widget.allowEdit,
        );
      }
    } catch (error) {
      if (mounted && _session == widget.api.sessionRevision) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('$error')));
      }
    } finally {
      if (mounted && _session == widget.api.sessionRevision) {
        _syncingTasks = false;
        _openDay(_day, reconnect: true);
      }
    }
  }

  void _move(int direction) {
    final range = _range;
    final target = switch (_view) {
      _CalendarView.agenda || _CalendarView.day => _shift(_day, direction),
      _CalendarView.week => _shift(range.start, direction * 7),
      _CalendarView.month => DateTime(_day.year, _day.month + direction),
    };
    _openDay(target);
  }

  String _rangeLabel(MaterialLocalizations locale) {
    final range = _range;
    return switch (_view) {
      _CalendarView.agenda || _CalendarView.day => locale.formatFullDate(_day),
      _CalendarView.week =>
        '${locale.formatShortMonthDay(range.start)} – ${locale.formatShortMonthDay(_shift(range.end, -1))}',
      _CalendarView.month => locale.formatMonthYear(_day),
    };
  }

  bool get _isSingleDay =>
      _view == _CalendarView.agenda || _view == _CalendarView.day;

  Widget _grid(Map<DateTime, List<Json>> events) {
    final range = _range;
    final locale = MaterialLocalizations.of(context);
    final theme = Theme.of(context);
    final weeks = <DateTime>[
      for (
        var week = range.start;
        week.isBefore(range.end);
        week = _shift(week, 7)
      )
        week,
    ];
    return Column(
      children: [
        Row(
          children: [
            for (var index = 0; index < 7; index++)
              Expanded(
                child: Center(
                  child: Text(locale.narrowWeekdays[(index + 1) % 7]),
                ),
              ),
          ],
        ),
        for (final week in weeks)
          Row(
            children: [
              for (var offset = 0; offset < 7; offset++)
                Expanded(
                  child: Builder(
                    builder: (context) {
                      final date = _shift(week, offset);
                      final count = events[date]?.length ?? 0;
                      final selected = date == _day;
                      final outsideMonth =
                          _view == _CalendarView.month &&
                          date.month != _day.month;
                      return Semantics(
                        selected: selected,
                        child: Tooltip(
                          message:
                              '${locale.formatFullDate(date)}, $count ${count == 1 ? 'event' : 'events'}',
                          child: InkWell(
                            onTap: () {
                              if (outsideMonth) {
                                _openDay(date);
                              } else {
                                setState(() => _day = date);
                              }
                            },
                            child: Container(
                              height: 48,
                              color: selected
                                  ? theme.colorScheme.primaryContainer
                                  : null,
                              alignment: Alignment.center,
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    locale.formatDecimal(date.day),
                                    style: TextStyle(
                                      color: outsideMonth
                                          ? theme.colorScheme.outline
                                          : null,
                                    ),
                                  ),
                                  if (count > 0)
                                    Text(
                                      locale.formatDecimal(count),
                                      style: theme.textTheme.labelSmall,
                                    ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
            ],
          ),
      ],
    );
  }

  Future<void> _chooseDay() async {
    final selected = await showDatePicker(
      context: context,
      initialDate: _day,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100, 12, 31),
    );
    if (mounted && selected != null) _openDay(selected);
  }

  String? _time(Object? value) {
    final date = DateTime.tryParse('${value ?? ''}')?.toLocal();
    return date == null ? null : TimeOfDay.fromDateTime(date).format(context);
  }

  IconData _icon(Object? type) => switch (type) {
    'meeting' => Icons.groups_outlined,
    'call' => Icons.call_outlined,
    'task' => Icons.task_alt,
    'deal' => Icons.handshake_outlined,
    'quotation' => Icons.request_quote_outlined,
    _ => Icons.event_note,
  };

  Future<void> _openEditor(
    _CalendarItemKind kind, {
    int? id,
    bool offline = false,
    Json? draft,
  }) async {
    if (_openingEditor || _session != widget.api.sessionRevision) return;
    final day = _day;
    setState(() => _openingEditor = true);
    try {
      final record = id == null
          ? (draft?['body'] as Json?)
          : await widget.api.request(
                  'GET',
                  '/crm/${kind.name}/$id',
                  scopeHeaders: widget.headers,
                )
                as Json;
      if (!mounted || _session != widget.api.sessionRevision) return;
      final initial = DateTime(day.year, day.month, day.day, 10);
      final engagement = kind.engagement;
      final saved = await Navigator.of(context).push<bool>(
        MaterialPageRoute(
          builder: (_) => engagement == null
              ? CrmCalendarTaskForm(
                  api: widget.api,
                  headers: widget.headers,
                  initialDue: initial,
                  record: record,
                  drafts: _drafts,
                  offline: offline,
                )
              : CrmEngagementForm(
                  api: widget.api,
                  cacheScope: widget.cacheScope,
                  kind: engagement,
                  headers: widget.headers,
                  record: record,
                  initialStart: initial,
                  drafts: _drafts,
                  offline: offline,
                  draftKey: draft?['key'] as String?,
                ),
        ),
      );
      if (saved == true && mounted && _session == widget.api.sessionRevision) {
        _openDay(_day);
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('$error')));
      }
    } finally {
      if (mounted) setState(() => _openingEditor = false);
    }
  }

  Future<void> _showEvent(
    Json event, {
    required bool live,
    required String? pendingCompletion,
  }) async {
    final kind = switch (event['source']) {
      'calls' => _CalendarItemKind.calls,
      'meetings' => _CalendarItemKind.meetings,
      'tasks' => _CalendarItemKind.tasks,
      _ => null,
    };
    final id = event['recordId'];
    final relatedType = event['entityType'];
    final relatedId = event['entityId'];
    final canOpenRelated =
        relatedType is String &&
        _relatedRecordPaths.containsKey(relatedType) &&
        relatedId is int &&
        relatedId > 0;
    final revision = event['taskRevision'] ?? event['activityRevision'];
    final due = DateTime.tryParse('${event['start'] ?? ''}')?.toLocal();
    final end = DateTime.tryParse('${event['end'] ?? ''}')?.toLocal();
    final queueable =
        !live &&
        widget.allowEdit &&
        _drafts != null &&
        kind != null &&
        id is int &&
        revision is String &&
        due != null &&
        (kind != _CalendarItemKind.meetings ||
            (end != null && end.isAfter(due)));
    final editable =
        live &&
        widget.allowEdit &&
        !_openingEditor &&
        kind != null &&
        id is int &&
        (_manageable?.contains(kind) ?? false);
    final action = await showModalBottomSheet<_CalendarAction>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (context) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.all(20),
          children: [
            Text(
              '${event['title']}',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            if (_time(event['start']) case final String start)
              ListTile(
                leading: const Icon(Icons.schedule),
                title: Text(start),
                subtitle: event['end'] == event['start']
                    ? null
                    : Text('Ends ${_time(event['end']) ?? ''}'),
              ),
            for (final (key, label) in const [
              ('category', 'Type'),
              ('status', 'Status'),
              ('ownerId', 'Owner'),
              ('externalProvider', 'Calendar provider'),
              ('syncStatus', 'Sync status'),
              ('externalEventId', 'External event'),
            ])
              if (event[key] != null && '${event[key]}'.isNotEmpty)
                ListTile(title: Text(label), subtitle: Text('${event[key]}')),
            if (pendingCompletion != null)
              ListTile(
                leading: const Icon(Icons.sync),
                title: Text(pendingCompletion),
              ),
            if (canOpenRelated)
              OutlinedButton.icon(
                onPressed: () =>
                    Navigator.pop(context, _CalendarAction.relatedRecord),
                icon: const Icon(Icons.link),
                label: const Text('Open related record'),
              ),
            if (editable)
              FilledButton(
                onPressed: () => Navigator.pop(context, _CalendarAction.edit),
                child: Text(kind.editLabel),
              ),
            if (editable && kind == _CalendarItemKind.meetings)
              OutlinedButton.icon(
                onPressed: () =>
                    Navigator.pop(context, _CalendarAction.syncMeeting),
                icon: const Icon(Icons.event_repeat),
                label: const Text('Sync to calendar'),
              ),
            if ((editable || queueable) &&
                kind == _CalendarItemKind.tasks &&
                pendingCompletion == null &&
                '${event['status']}'.toLowerCase() != 'completed')
              OutlinedButton.icon(
                onPressed: () =>
                    Navigator.pop(context, _CalendarAction.complete),
                icon: const Icon(Icons.check_circle_outline),
                label: Text(live ? 'Mark complete' : 'Mark complete offline'),
              ),
            if (queueable)
              FilledButton(
                onPressed: () => Navigator.pop(context, _CalendarAction.edit),
                child: Text(switch (kind) {
                  _CalendarItemKind.tasks => 'Reschedule task offline',
                  _CalendarItemKind.calls => 'Reschedule call offline',
                  _CalendarItemKind.meetings => 'Reschedule meeting offline',
                }),
              ),
          ],
        ),
      ),
    );
    if (action == null || !mounted || _session != widget.api.sessionRevision) {
      return;
    }
    if (action == _CalendarAction.relatedRecord && canOpenRelated) {
      final page = _relatedRecord(relatedType, relatedId, offline: !live);
      await Navigator.of(
        context,
      ).push<void>(MaterialPageRoute(builder: (_) => page));
      return;
    }
    if (action == _CalendarAction.complete && id is int) {
      await _completeTask(id, event, live: live);
      return;
    }
    if (action == _CalendarAction.syncMeeting && id is int) {
      await _syncMeeting(id);
      return;
    }
    if (editable) {
      await _openEditor(kind, id: id);
    } else if (queueable) {
      final date = await pickCrmActivityTime(context, due);
      if (!mounted ||
          date == null ||
          date == due ||
          _session != widget.api.sessionRevision) {
        return;
      }
      try {
        await _drafts.enqueueCalendarReschedule(
          id: id,
          title: '${event['title']}',
          revision: revision,
          date: date,
          branch: _branch,
          entity: kind.name,
          end: end == null ? null : date.add(end.difference(due)),
        );
        if (mounted && _session == widget.api.sessionRevision) {
          setState(() {
            _pendingTasks = _drafts.calendarTaskDrafts(_branch);
          });
        }
      } catch (error) {
        if (mounted) {
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(SnackBar(content: Text('$error')));
        }
      }
    }
  }

  Widget _relatedRecord(String type, int id, {required bool offline}) {
    final summary = <String, dynamic>{'id': id};
    return switch (type) {
      'contact' => CrmContactPage(
        api: widget.api,
        summary: summary,
        offline: offline,
        scopeHeaders: widget.headers,
        cacheScope: widget.cacheScope,
      ),
      'deal' => CrmDealPage(
        api: widget.api,
        summary: summary,
        offline: offline,
        scopeHeaders: widget.headers,
        cacheScope: widget.cacheScope,
      ),
      'quotation' => CrmQuotationPage(
        api: widget.api,
        summary: summary,
        offline: offline,
        scopeHeaders: widget.headers,
        cacheScope: widget.cacheScope,
      ),
      _ => CrmRelatedActivityRecord(
        title: '${type == 'lead' ? 'Lead' : 'Account'} #$id',
        detail: loadCrmDetail(
          api: widget.api,
          path: '${_relatedRecordPaths[type]}/$id',
          scope: widget.cacheScope,
          headers: widget.headers,
          offline: offline,
          project: (record) => record,
        ),
      ),
    };
  }

  Future<void> _completeTask(int id, Json event, {required bool live}) async {
    if (_openingEditor) return;
    setState(() => _openingEditor = true);
    try {
      final completedAt = DateTime.now().toUtc();
      final revision = event['taskRevision'];
      if (!live) {
        if (_drafts == null || revision is! String) return;
        await _drafts.enqueueCalendarCompletion(
          id: id,
          title: '${event['title']}',
          revision: revision,
          completedAt: completedAt,
          branch: _branch,
        );
        if (mounted && _session == widget.api.sessionRevision) {
          setState(() {
            _pendingTasks = _drafts.calendarTaskDrafts(_branch);
          });
        }
        return;
      }
      await widget.api.request(
        'PATCH',
        '/crm/tasks/$id',
        scopeHeaders: widget.headers,
        data: {
          'status': 'Completed',
          'completed_at': completedAt.toIso8601String(),
          if (revision is String) 'expected_completion_revision': revision,
        },
      );
      if (mounted && _session == widget.api.sessionRevision) {
        setState(() {
          _events = _load();
        });
      }
    } catch (error) {
      if (mounted && _session == widget.api.sessionRevision) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('$error')));
      }
    } finally {
      if (mounted) setState(() => _openingEditor = false);
    }
  }

  Future<void> _syncMeeting(int id) async {
    if (_openingEditor) return;
    setState(() => _openingEditor = true);
    String message;
    try {
      final result =
          await widget.api.request(
                'POST',
                '/crm/meetings/$id/sync',
                scopeHeaders: widget.headers,
                data: const <String, dynamic>{},
              )
              as Json;
      message = switch (result['sync_status']) {
        'synced' => 'Meeting synced to calendar.',
        'queued' => 'Meeting queued for calendar sync.',
        'not_configured' => 'Connect a calendar provider to sync this meeting.',
        _ => 'Meeting could not be synced.',
      };
      if (mounted && _session == widget.api.sessionRevision) {
        setState(() {
          _events = _load();
        });
      }
    } on ApiFailure catch (error) {
      message = error.message;
    } finally {
      if (mounted) setState(() => _openingEditor = false);
    }
    if (mounted && _session == widget.api.sessionRevision) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(message)));
    }
  }

  Future<void> _discardConflict(String key) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Discard the pending change?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Discard'),
          ),
        ],
      ),
    );
    if (!mounted ||
        confirmed != true ||
        _session != widget.api.sessionRevision) {
      return;
    }
    try {
      await _drafts?.discardCalendarConflict(key, _branch);
      if (mounted && _session == widget.api.sessionRevision) {
        setState(() {
          _pendingTasks = _drafts?.calendarTaskDrafts(_branch);
        });
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('$error')));
      }
    }
  }

  Widget _list(
    Json? record, {
    required bool live,
    required bool refreshing,
    required List<Json> drafts,
  }) {
    final events = (record?['items'] as List? ?? []).cast<Json>();
    final pendingCompletions = {
      for (final draft in drafts)
        if (draft['record_id'] case final int id
            when draft['body']['status'] == 'Completed')
          id: draft['error'] == null
              ? 'Completion pending'
              : 'Completion needs review',
    };
    final ownerIds = {
      if (_ownerId > 0) _ownerId,
      if (widget.userId case final int id when id > 0) id,
      for (final event in events)
        if (event['ownerId'] case final int id when id > 0) id,
    }.toList()..sort();
    final statuses = {
      for (final event in events)
        if (event['status'] case final String value when value.isNotEmpty)
          value,
    };
    final filtered = events
        .where(
          (event) =>
              (_type.isEmpty || event['type'] == _type) &&
              (!statuses.contains(_status) || event['status'] == _status) &&
              (_ownerId == 0 || event['ownerId'] == _ownerId),
        )
        .toList();
    final byDay = <DateTime, List<Json>>{};
    for (final event in filtered) {
      if (DateTime.tryParse('${event['start'] ?? ''}')
          case final DateTime start) {
        (byDay[DateUtils.dateOnly(start.toLocal())] ??= []).add(event);
      }
    }
    final hasGrid = !_isSingleDay;
    final rows = hasGrid ? byDay[_day] ?? const <Json>[] : filtered;
    final manageable = _manageable ?? const <_CalendarItemKind>{};
    return Column(
      children: [
        if (!live && record != null)
          Text(
            refreshing ? 'Saved agenda · refreshing' : 'Saved agenda · offline',
          ),
        if (live && widget.allowCreate && manageable.isNotEmpty)
          PopupMenuButton<_CalendarItemKind>(
            tooltip: 'Create calendar item',
            enabled: !_openingEditor,
            onSelected: _openEditor,
            itemBuilder: (context) => [
              for (final kind in manageable)
                PopupMenuItem(value: kind, child: Text(kind.createLabel)),
            ],
            child: const Padding(
              padding: EdgeInsets.all(8),
              child: Text('Create calendar item'),
            ),
          ),
        if (!live && !refreshing && widget.allowCreate && _drafts != null)
          Wrap(
            alignment: WrapAlignment.center,
            children: [
              for (final kind in _CalendarItemKind.values)
                TextButton(
                  onPressed: _openingEditor
                      ? null
                      : () => _openEditor(kind, offline: true),
                  child: Text('${kind.createLabel} offline'),
                ),
            ],
          ),
        ExpansionTile(
          title: const Text('Calendar filters'),
          childrenPadding: const EdgeInsets.symmetric(horizontal: 16),
          children: [
            DropdownButtonFormField<String>(
              borderRadius: menuCorners,
              menuMaxHeight: 360,
              icon: const MenuChevron(),
              key: ValueKey(('type', _type)),
              isExpanded: true,
              initialValue: _type,
              decoration: const InputDecoration(labelText: 'Event type'),
              items: [
                const DropdownMenuItem(
                  value: '',
                  child: Text('All event types'),
                ),
                for (final type in _types.entries)
                  DropdownMenuItem(value: type.key, child: Text(type.value)),
              ],
              onChanged: (value) => setState(() => _type = value!),
            ),
            DropdownButtonFormField<String>(
              borderRadius: menuCorners,
              menuMaxHeight: 360,
              icon: const MenuChevron(),
              key: ValueKey((_day, _status)),
              isExpanded: true,
              initialValue: statuses.contains(_status) ? _status : '',
              decoration: const InputDecoration(labelText: 'Status'),
              items: [
                const DropdownMenuItem(value: '', child: Text('All statuses')),
                for (final value in statuses)
                  DropdownMenuItem(value: value, child: Text(value)),
              ],
              onChanged: (value) => setState(() => _status = value!),
            ),
            DropdownButtonFormField<int>(
              borderRadius: menuCorners,
              menuMaxHeight: 360,
              icon: const MenuChevron(),
              key: ValueKey(('owner', _ownerId)),
              isExpanded: true,
              initialValue: _ownerId,
              decoration: const InputDecoration(labelText: 'Owner'),
              items: [
                const DropdownMenuItem(value: 0, child: Text('All owners')),
                for (final id in ownerIds)
                  DropdownMenuItem(
                    value: id,
                    child: Text(
                      id == widget.userId ? 'Assigned to me' : 'Owner $id',
                    ),
                  ),
              ],
              onChanged: (value) => setState(() => _ownerId = value!),
            ),
            if (_type.isNotEmpty || _status.isNotEmpty || _ownerId != 0)
              TextButton(
                onPressed: () => setState(() {
                  _type = '';
                  _status = '';
                  _ownerId = 0;
                }),
                child: const Text('Reset filters'),
              ),
          ],
        ),
        Expanded(
          child: ListView.builder(
            itemCount: (rows.isEmpty ? 1 : rows.length) + (hasGrid ? 1 : 0),
            itemBuilder: (context, index) {
              if (hasGrid && index == 0) return _grid(byDay);
              if (rows.isEmpty) {
                return Padding(
                  padding: const EdgeInsets.all(16),
                  child: Center(
                    child: Text(
                      record == null
                          ? (hasGrid
                                ? 'Connect to load this period.'
                                : 'Connect to load this day.')
                          : 'No calendar events match this day.',
                    ),
                  ),
                );
              }
              final rowIndex = index - (hasGrid ? 1 : 0);
              final row = rows[rowIndex];
              final pendingCompletion = row['source'] == 'tasks'
                  ? pendingCompletions[row['recordId']]
                  : null;
              final tile = ListTile(
                leading: Icon(_icon(row['type'])),
                title: Text('${row['title']}'),
                subtitle: Text(
                  [
                    _time(row['start']),
                    row['category'],
                    row['status'],
                    pendingCompletion,
                  ].nonNulls.join(' · '),
                ),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => _showEvent(
                  row,
                  live: live,
                  pendingCompletion: pendingCompletion,
                ),
              );
              if (_view != _CalendarView.day) return tile;
              final time = DateTime.tryParse(
                '${row['start'] ?? ''}',
              )?.toLocal();
              final previous = rowIndex == 0
                  ? null
                  : DateTime.tryParse(
                      '${rows[rowIndex - 1]['start'] ?? ''}',
                    )?.toLocal();
              if (time == null || previous?.hour == time.hour) return tile;
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                    child: Text(
                      MaterialLocalizations.of(context).formatTimeOfDay(
                        TimeOfDay(hour: time.hour, minute: 0),
                        alwaysUse24HourFormat:
                            MediaQuery.alwaysUse24HourFormatOf(context),
                      ),
                      style: Theme.of(context).textTheme.labelLarge,
                    ),
                  ),
                  tile,
                ],
              );
            },
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: workspaceBar(SuiteArea.crm,
      title: const Text('CRM Calendar'),
      actions: [
        IconButton(
          tooltip: 'Calendar integrations',
          icon: const Icon(Icons.sync),
          onPressed: () => Navigator.of(context).push<void>(
            MaterialPageRoute(
              builder: (_) => CrmCalendarIntegrationsPage(
                api: widget.api,
                headers: widget.headers,
              ),
            ),
          ),
        ),
        TextButton(
          onPressed: () => _openDay(DateTime.now()),
          child: const Text('Today'),
        ),
        IconButton(
          tooltip: 'Refresh calendar',
          onPressed: _syncingTasks ? null : _refresh,
          icon: const Icon(Icons.refresh),
        ),
      ],
    ),
    body: Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
          child: SegmentedButton<_CalendarView>(
            showSelectedIcon: false,
            style: SegmentedButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 3)),
            segments: const [
              ButtonSegment(value: _CalendarView.agenda, label: Text('Agenda')),
              ButtonSegment(value: _CalendarView.day, label: Text('Day')),
              ButtonSegment(value: _CalendarView.week, label: Text('Week')),
              ButtonSegment(value: _CalendarView.month, label: Text('Month')),
            ],
            selected: {_view},
            onSelectionChanged: (selected) {
              _view = selected.single;
              _openDay(_day);
            },
          ),
        ),
        Row(
          children: [
            IconButton(
              tooltip: 'Previous ${_isSingleDay ? 'day' : _view.name}',
              onPressed: () => _move(-1),
              icon: const Icon(Icons.chevron_left),
            ),
            Expanded(
              child: TextButton.icon(
                onPressed: _chooseDay,
                icon: const Icon(Icons.today_outlined),
                label: Text(_rangeLabel(MaterialLocalizations.of(context))),
              ),
            ),
            IconButton(
              tooltip: 'Next ${_isSingleDay ? 'day' : _view.name}',
              onPressed: () => _move(1),
              icon: const Icon(Icons.chevron_right),
            ),
          ],
        ),
        FutureBuilder(
          future: _pendingTasks,
          builder: (context, snapshot) {
            final drafts = snapshot.data ?? const <Json>[];
            if (drafts.isEmpty || _session != widget.api.sessionRevision) {
              return const SizedBox.shrink();
            }
            final includesActivities = drafts.any(
              (draft) => draft['entity'] != null,
            );
            final kind = includesActivities ? 'calendar item' : 'calendar task';
            return ExpansionTile(
              title: Text(
                '${drafts.length} pending $kind${drafts.length == 1 ? '' : 's'}',
              ),
              children: [
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 160),
                  child: ListView.builder(
                    shrinkWrap: true,
                    itemCount: drafts.length,
                    itemBuilder: (context, index) {
                      final draft = drafts[index];
                      final canCorrect =
                          widget.allowCreate &&
                          !_openingEditor &&
                          CrmOfflineEdits.canCorrectCalendarActivity(draft);
                      return ListTile(
                        title: Text(
                          '${draft['title'] ?? draft['body']['title'] ?? draft['body']['phone_number']}',
                        ),
                        subtitle: Text(
                          '${draft['error'] ?? (draft['body']['status'] == 'Completed' ? 'Completion waiting to sync' : 'Waiting to sync')}',
                        ),
                        onTap: canCorrect
                            ? () => _openEditor(
                                _CalendarItemKind.values.byName(
                                  draft['entity'] as String,
                                ),
                                draft: draft,
                                offline: true,
                              )
                            : null,
                        trailing: draft['status'] == 409
                            ? Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  if (canCorrect)
                                    const Icon(Icons.edit_outlined),
                                  IconButton(
                                    tooltip: 'Discard conflicting change',
                                    onPressed: () => _discardConflict(
                                      draft['key'] as String,
                                    ),
                                    icon: const Icon(Icons.delete_outline),
                                  ),
                                ],
                              )
                            : (canCorrect
                                  ? const Icon(Icons.edit_outlined)
                                  : null),
                      );
                    },
                  ),
                ),
                TextButton(
                  onPressed:
                      _syncingTasks || !(widget.allowCreate || widget.allowEdit)
                      ? null
                      : _refresh,
                  child: Text(
                    includesActivities
                        ? 'Sync calendar items'
                        : 'Sync calendar tasks',
                  ),
                ),
              ],
            );
          },
        ),
        Expanded(
          child: FutureBuilder(
            future: _pendingTasks,
            builder: (context, pending) => FutureBuilder(
              future: _events,
              builder: (context, snapshot) {
                if (_session != widget.api.sessionRevision) {
                  return const SizedBox.shrink();
                }
                final drafts = pending.data ?? const <Json>[];
                if (snapshot.connectionState != ConnectionState.done) {
                  return _cached == null
                      ? const Center(child: CircularProgressIndicator())
                      : _list(
                          _cached,
                          live: false,
                          refreshing: true,
                          drafts: drafts,
                        );
                }
                if (snapshot.hasError) {
                  return Center(child: SuiteNotice('${snapshot.error}',icon:Icons.info_outline));
                }
                final result = snapshot.requireData;
                return _list(
                  result.record,
                  live: result.live,
                  refreshing: false,
                  drafts: drafts,
                );
              },
            ),
          ),
        ),
      ],
    ),
  );
}
