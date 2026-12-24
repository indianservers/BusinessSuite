import 'package:flutter/material.dart';
import '../workspace_ui.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../core/api_client.dart';
import '../core/crm_detail_snapshot.dart';
import '../core/models.dart';
import 'crm_calendar_page.dart';
import 'crm_deal_page.dart';

typedef _Rows = ({Json? record, bool live});

class CrmDashboardWorkPanels extends StatefulWidget {
  const CrmDashboardWorkPanels({
    super.key,
    required this.api,
    required this.headers,
    required this.scope,
    required this.offline,
    required this.period,
    required this.openTask,
  });

  final ApiClient api;
  final Map<String, String> headers;
  final String? scope;
  final bool offline;
  final Json period;
  final void Function(Json row, bool offline) openTask;

  @override
  State<CrmDashboardWorkPanels> createState() => _CrmDashboardWorkPanelsState();
}

class _CrmDashboardWorkPanelsState extends State<CrmDashboardWorkPanels> {
  static const _path = '/crm/dashboard/records';
  static const _fields = {
    'deals': [
      'id',
      'name',
      'status',
      'stage_id',
      'stageId',
      'stage',
      'amount',
      'currency',
      'expected_close_date',
      'closeDate',
      'company_name',
      'probability',
    ],
    'pipeline-stages': ['id', 'name', 'is_won', 'is_lost'],
    'tasks': ['id', 'title', 'subject', 'status', 'due_date', 'due'],
    'activities': [
      'id',
      'title',
      'subject',
      'status',
      'due_date',
      'due',
      'type',
    ],
  };
  static const _done = {
    'done',
    'complete',
    'completed',
    'cancelled',
    'canceled',
    'closed',
    'closed won',
    'closed lost',
    'won',
    'lost',
    'rejected',
  };
  Future<_Rows>? _results;

  Iterable<Json> _items(Json? group) =>
      (group?['items'] as List? ?? const []).whereType<Json>();

  Json? _group(Json data, String key) =>
      (data['resources'] as Json?)?[key] as Json?;

  Future<_Rows> _load(bool offline) => loadCrmDetail(
    api: widget.api,
    path: _path,
    scope: widget.scope,
    headers: widget.headers,
    offline: offline,
    project: (record) => {
      'resources': {
        for (final resource in _fields.entries)
          if (_group(record, resource.key) case final Json group)
            resource.key: {
              'items': [
                for (final item in _items(group))
                  {for (final field in resource.value) field: item[field]},
              ],
              'total': group['total'],
              'error': group['error'],
            },
      },
    },
  );

  String? _date(Object? raw) {
    if (raw is! String || DateTime.tryParse(raw) == null || raw.length < 10)
      return null;
    return raw.substring(0, 10);
  }

  String get _today =>
      _date(widget.period['business_date']) ??
      DateTime.now().toIso8601String().substring(0, 10);

  bool _withinPeriod(Json deal) {
    final from = _date(widget.period['from_date']);
    final to = _date(widget.period['to_date']);
    if (from == null || to == null) return true;
    final close = _date(deal['expected_close_date'] ?? deal['closeDate']);
    return close != null &&
        close.compareTo(from) >= 0 &&
        close.compareTo(to) <= 0;
  }

  List<Widget> _pipeline(Json data, bool offline) {
    final stages = {
      for (final row in _items(_group(data, 'pipeline-stages'))) row['id']: row,
    };
    final groups = <String, List<Json>>{};
    final deals = _group(data, 'deals');
    if (deals?['error'] case final String error)
      return [ListTile(title: Text(error))];
    for (final deal in _items(deals)) {
      final stage = stages[deal['stage_id'] ?? deal['stageId']];
      final label =
          '${stage?['name'] ?? deal['stage'] ?? deal['status'] ?? 'Open'}';
      if (stage?['is_won'] == true ||
          stage?['is_lost'] == true ||
          _done.contains(label.trim().toLowerCase()) ||
          _done.contains('${deal['status']}'.trim().toLowerCase()) ||
          !_withinPeriod(deal)) {
        continue;
      }
      (groups[label] ??= []).add(deal);
    }
    final names = {
      for (final stage in stages.values)
        if (groups.containsKey(stage['name'])) stage['name'] as String,
      ...groups.keys,
    };
    final total = deals?['total'];
    return [
      if (total is int && total > _items(deals).length)
        const ListTile(title: Text('Based on the first 100 visible deals.')),
      if (groups.isEmpty)
        const SuiteNotice(
          'No open deals in this period.',
          icon: Icons.inbox_outlined,
        ),
      for (final name in names)
        ExpansionTile(
          title: Text(name),
          subtitle: Text('${groups[name]!.length} open deals'),
          children: [
            for (final deal in groups[name]!)
              ListTile(
                title: Text('${deal['name'] ?? 'Deal'}'),
                subtitle: Text(
                  [
                    if (deal['amount'] != null)
                      '${deal['currency'] ?? 'Unknown'} ${deal['amount']}',
                    if (_date(deal['expected_close_date'] ?? deal['closeDate'])
                        case final String due)
                      'Expected close $due',
                  ].join(' · '),
                ),
                onTap: deal['id'] is! int
                    ? null
                    : () => Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => CrmDealPage(
                            api: widget.api,
                            summary: {...deal, 'stage_name': name},
                            offline: offline,
                            scopeHeaders: widget.headers,
                            cacheScope: widget.scope,
                          ),
                        ),
                      ),
              ),
          ],
        ),
    ];
  }

  List<Widget> _todayRows(Json data, bool offline) {
    final rows = <({Json record, String source, String date})>[];
    final errors = <String>[];
    for (final source in ['tasks', 'activities']) {
      final group = _group(data, source);
      if (group?['error'] case final String error) errors.add(error);
      for (final row in _items(group)) {
        final date = _date(row['due_date'] ?? row['due']);
        if (date == null ||
            date.compareTo(_today) > 0 ||
            _done.contains('${row['status']}'.trim().toLowerCase()))
          continue;
        rows.add((record: row, source: source, date: date));
      }
    }
    rows.sort((a, b) => a.date.compareTo(b.date));
    void openCalendar() => Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => CrmCalendarPage(
          api: widget.api,
          headers: widget.headers,
          cacheScope: widget.scope,
          initialDate: DateTime.tryParse(_today),
          offline: offline,
        ),
      ),
    );
    return [
      for (final error in errors) ListTile(title: Text(error)),
      if (rows.isEmpty && errors.isEmpty)
        const SuiteNotice(
          'No open tasks or activities due today.',
          icon: Icons.task_alt_rounded,
        ),
      for (final item in rows.take(7))
        ListTile(
          title: Text(
            '${item.record['title'] ?? item.record['subject'] ?? 'Commitment'}',
          ),
          subtitle: Text(
            '${item.source == 'tasks' ? 'Task' : 'Activity'} · '
            '${item.date == _today ? 'Due today' : 'Overdue · ${item.date}'}',
          ),
          onTap: item.source == 'tasks' && item.record['id'] is int
              ? () => widget.openTask({
                  ...item.record,
                  'name': item.record['title'] ?? item.record['subject'],
                  'due': item.date,
                }, offline)
              : null,
        ),
      ListTile(
        title: const Text('Open CRM calendar'),
        trailing: const Icon(Icons.chevron_right),
        onTap: openCalendar,
      ),
    ];
  }

  Widget _panel(
    String title,
    IconData icon,
    List<Widget> Function(Json, bool) buildRows,
  ) => Card(
    margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
    child: ExpansionTile(
      title: Text(title),
      leading: Builder(
        builder: (context) => CircleAvatar(
          radius: 17,
          backgroundColor: Theme.of(context).colorScheme.secondaryContainer,
          child: Icon(
            icon,
            size: 18,
            color: Theme.of(context).colorScheme.primary,
          ),
        ),
      ),
      onExpansionChanged: (expanded) {
        if (expanded && _results == null)
          setState(() {
            _results = _load(widget.offline);
          });
      },
      children: [
        if (_results != null)
          FutureBuilder<_Rows>(
            future: _results,
            builder: (context, snapshot) {
              if (snapshot.connectionState != ConnectionState.done)
                return const LinearProgressIndicator();
              final result = snapshot.data;
              final record = result?.record;
              if (record == null) {
                return ListTile(
                  title: Text(
                    snapshot.error?.toString() ?? 'No saved dashboard records.',
                  ),
                );
              }
              return Column(
                children: [
                  if (result?.live == false)
                    const ListTile(title: Text('Saved dashboard records')),
                  ...buildRows(record, result?.live == false),
                ],
              );
            },
          ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) => Column(
    children: [
      _panel('Pipeline stages', LucideIcons.columns3, _pipeline),
      _panel('Today’s commitments', LucideIcons.calendarDays, _todayRows),
    ],
  );
}
