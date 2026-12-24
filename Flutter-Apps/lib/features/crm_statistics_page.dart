import 'dart:convert';

import 'package:flutter/material.dart';
import '../workspace_ui.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../core/api_client.dart';
import '../core/crm_detail_snapshot.dart';
import '../core/models.dart';
import 'crm_deal_page.dart';
import 'crm_dashboard_work_panels.dart';
import 'crm_forecast_page.dart';
import 'crm_sales_funnel_page.dart';
import 'crm_lost_analysis_page.dart';
import 'crm_sales_performance_page.dart';
import 'crm_sales_targets_page.dart';
import 'crm_lead_page.dart';
import 'sales_plan_expiry_page.dart';

typedef _Result = ({Json? record, bool live});

class CrmStatisticsPage extends StatefulWidget {
  const CrmStatisticsPage({
    super.key,
    required this.api,
    required this.headers,
    required this.scope,
    required this.offline,
    this.canSnapshotForecast = false,
    this.canCreateSalesTarget = false,
    this.userId,
  });

  final ApiClient api;
  final Map<String, String> headers;
  final String? scope;
  final bool offline;
  final bool canSnapshotForecast;
  final bool canCreateSalesTarget;
  final int? userId;

  @override
  State<CrmStatisticsPage> createState() => _CrmStatisticsPageState();
}

class _CrmStatisticsPageState extends State<CrmStatisticsPage> {
  static const _periods = {
    'month': 'This month',
    'quarter': 'This quarter',
    'all': 'All data',
  };
  String _period = 'month';
  late bool _offline = widget.offline;
  Json? _saved;
  int _generation = 0;
  late var _dashboard = _load();

  Future<_Result> _load() {
    final generation = ++_generation;
    return _loadStatistics(
      widget.api,
      widget.headers,
      widget.scope,
      '/crm/dashboard',
      {'period': _period, 'statistics_only': true},
      _offline,
      onCached: (record) {
        if (mounted && generation == _generation)
          setState(() => _saved = record);
      },
    );
  }

  void _refresh() => setState(() {
    _offline = false;
    _saved = null;
    _dashboard = _load();
  });

  void _open(String kind, bool offline, String title) =>
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => _CrmStatisticsRecords(
            api: widget.api,
            headers: widget.headers,
            scope: widget.scope,
            offline: offline,
            period: _period,
            kind: kind,
            title: title,
          ),
        ),
      );

  String _currencies(Object? values) => _rows(values)
      .map(
        (item) => '${item['currency'] ?? 'Unknown'} ${item['amount'] ?? '—'}',
      )
      .join(' · ');

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: workspaceBar(SuiteArea.crm,
      title: const Text('CRM Dashboard'),
      actions: [
        IconButton(
          tooltip: 'Sales Performance',
          icon: const Icon(LucideIcons.chartNoAxesColumnIncreasing),
          onPressed: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => CrmSalesPerformancePage(
                api: widget.api,
                headers: widget.headers,
                scope: widget.scope,
                offline: _offline,
              ),
            ),
          ),
        ),
        IconButton(
          tooltip: 'Sales Targets',
          icon: const Icon(LucideIcons.flag),
          onPressed: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => CrmSalesTargetsPage(
                api: widget.api,
                headers: widget.headers,
                scope: widget.scope,
                offline: _offline,
                canCreate: widget.canCreateSalesTarget,
                userId: widget.userId,
              ),
            ),
          ),
        ),
        IconButton(
          tooltip: 'Forecasting',
          icon: const Icon(LucideIcons.target),
          onPressed: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => CrmForecastPage(
                api: widget.api,
                headers: widget.headers,
                scope: widget.scope,
                offline: _offline,
                canSnapshot: widget.canSnapshotForecast,
              ),
            ),
          ),
        ),
        IconButton(
          tooltip: 'Refresh CRM dashboard',
          onPressed: _refresh,
          icon: const Icon(Icons.refresh),
        ),
      ],
    ),
    body: FutureBuilder<_Result>(
      future: _dashboard,
      builder: (context, snapshot) {
        final loading = snapshot.connectionState != ConnectionState.done;
        final data = loading ? _saved : snapshot.data?.record;
        final stats = data?['period_statistics'] as Json?;
        final offline = loading || snapshot.data?.live == false;
        return ListView(
          padding: const EdgeInsets.all(16),
          children: [
            ListTile(
              leading: const Icon(LucideIcons.filter),
              title: const Text('Sales Funnel'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => CrmSalesFunnelPage(
                    api: widget.api,
                    headers: widget.headers,
                    scope: widget.scope,
                    offline: _offline,
                  ),
                ),
              ),
            ),
            ListTile(
              leading: const Icon(LucideIcons.circleAlert),
              title: const Text('Lost Analysis'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => CrmLostAnalysisPage(
                    api: widget.api,
                    headers: widget.headers,
                    scope: widget.scope,
                    offline: _offline,
                  ),
                ),
              ),
            ),
            ListTile(
              leading: const Icon(LucideIcons.calendarDays),
              title: const Text('Membership Expiry Report'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => SalesPlanExpiryPage(
                    api: widget.api,
                    headers: widget.headers,
                    scope: widget.scope,
                    offline: _offline,
                    source: 'crm',
                  ),
                ),
              ),
            ),
            DropdownButtonFormField<String>(
              borderRadius: menuCorners,
              menuMaxHeight: 360,
              icon: const MenuChevron(),
              isExpanded: true,
              initialValue: _period,
              decoration: const InputDecoration(labelText: 'Dashboard range'),
              items: [
                for (final entry in _periods.entries)
                  DropdownMenuItem(value: entry.key, child: Text(entry.value)),
              ],
              onChanged: (value) {
                if (value == null || value == _period) return;
                setState(() {
                  _period = value;
                  if (snapshot.data?.live == false) _offline = true;
                  _saved = null;
                  _dashboard = _load();
                });
              },
            ),
            if (loading) const LinearProgressIndicator(),
            if (stats != null) ...[
              if (offline)
                const ListTile(
                  title: Text('Saved CRM statistics'),
                  leading: Icon(Icons.history),
                ),
              for (final (title, key, kind, icon) in [
                ('New leads', 'leads_created', 'leads', LucideIcons.users),
                (
                  'Open deals',
                  'open_deals',
                  'open-deals',
                  LucideIcons.handshake,
                ),
                (
                  'Pipeline value',
                  'pipeline_by_currency',
                  'open-deals',
                  LucideIcons.chartNoAxesColumn,
                ),
                (
                  'Overdue follow-ups',
                  'overdue_followups',
                  'overdue',
                  LucideIcons.calendarDays,
                ),
              ])
                ListTile(
                  leading: Icon(icon),
                  title: Text(title),
                  subtitle: Text(
                    key == 'pipeline_by_currency'
                        ? (_currencies(stats[key]).isEmpty
                              ? 'No open pipeline'
                              : _currencies(stats[key]))
                        : '${stats[key] ?? '—'}',
                  ),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: loading
                      ? null
                      : () => _open(
                          kind,
                          offline,
                          kind == 'open-deals' ? 'Open deals' : title,
                        ),
                ),
              ListTile(
                leading: const Icon(LucideIcons.trophy),
                title: const Text('Win rate'),
                subtitle: Text(
                  '${stats['win_rate'] == null ? '—' : "${stats['win_rate']}%"}'
                  ' · ${stats['won_deals'] ?? '—'} won / ${stats['lost_deals'] ?? '—'} lost',
                ),
              ),
              if (_currencies(stats['weighted_by_currency']).isNotEmpty)
                ListTile(
                  title: const Text('Weighted pipeline'),
                  subtitle: Text(_currencies(stats['weighted_by_currency'])),
                ),
              CrmDashboardWorkPanels(
                api: widget.api,
                headers: widget.headers,
                scope: widget.scope,
                offline: offline,
                period: stats['context'] as Json? ?? {},
                openTask: (row, taskOffline) => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => _LegacyTaskDetails(
                      api: widget.api,
                      headers: widget.headers,
                      scope: widget.scope,
                      row: row,
                      offline: taskOffline,
                    ),
                  ),
                ),
              ),
              if (_rows(stats['lead_sources']).isNotEmpty) ...[
                const Divider(),
                const ListTile(title: Text('Lead sources')),
                for (final source in _rows(stats['lead_sources']))
                  ListTile(
                    title: Text('${source['name']}'),
                    trailing: Text('${source['count'] ?? source['value']}'),
                  ),
              ],
              if ((stats['context'] as Json?)?['definition']
                  case final String definition)
                Padding(
                  padding: const EdgeInsets.all(12),
                  child: Text(definition),
                ),
            ] else if (!loading)
              SuiteNotice(snapshot.error?.toString() ?? 'No saved statistics for this period.', icon: Icons.analytics_outlined),
          ],
        );
      },
    ),
  );
}

Iterable<Json> _rows(Object? value) =>
    (value as List? ?? const []).whereType<Json>();

Future<_Result> _loadStatistics(
  ApiClient api,
  Map<String, String> headers,
  String? scope,
  String path,
  Json query,
  bool offline, {
  void Function(Json)? onCached,
}) {
  final prefix = scope == null
      ? null
      : '$scope:$path:${headers['X-Suite-Branch'] ?? ''}:statistics:';
  return loadCrmDetail(
    api: api,
    path: path,
    scope: scope,
    cacheKey: prefix == null ? null : '$prefix${jsonEncode(query)}',
    headers: headers,
    query: query,
    offline: offline,
    onCached: onCached,
    clearDeniedSnapshots: prefix == null
        ? null
        : () => clearCrmDetailSnapshots(prefix),
    project: (record) => record,
  );
}

class _CrmStatisticsRecords extends StatefulWidget {
  const _CrmStatisticsRecords({
    required this.api,
    required this.headers,
    required this.scope,
    required this.offline,
    required this.period,
    required this.kind,
    required this.title,
  });
  final ApiClient api;
  final Map<String, String> headers;
  final String? scope;
  final bool offline;
  final String period, kind, title;

  @override
  State<_CrmStatisticsRecords> createState() => _CrmStatisticsRecordsState();
}

class _CrmStatisticsRecordsState extends State<_CrmStatisticsRecords> {
  int _page = 1;
  int _knownPages = 1;
  late bool _offline = widget.offline;
  late var _records = _load();

  Future<_Result> _load() async {
    final page = _page;
    final result = await _loadStatistics(
      widget.api,
      widget.headers,
      widget.scope,
      '/crm/statistics/records',
      {
        'kind': widget.kind,
        'period': widget.period,
        'page': page,
        'page_size': 25,
      },
      _offline,
    );
    final pages = result.record?['pages'];
    if (mounted && _page == page && pages is int) {
      _knownPages = pages < 1 ? 1 : pages;
    }
    return result;
  }

  void _move(int page, {bool reconnect = false, bool offline = false}) =>
      setState(() {
        _page = page;
        _offline = !reconnect && (_offline || offline);
        _records = _load();
      });

  void _open(Json row, bool offline) {
    final id = row['id'];
    if (id is! int) return;
    final page = switch (row['entity']) {
      'leads' => CrmLeadPage(
        api: widget.api,
        summary: {...row, 'full_name': row['name']},
        cacheScope: widget.scope,
        offline: offline,
      ),
      'deals' => CrmDealPage(
        api: widget.api,
        summary: {...row, 'expected_close_date': row['due']},
        scopeHeaders: widget.headers,
        cacheScope: widget.scope,
        offline: offline,
      ),
      'tasks' => _LegacyTaskDetails(
        api: widget.api,
        headers: widget.headers,
        scope: widget.scope,
        row: row,
        offline: offline,
      ),
      _ => null,
    };
    if (page != null)
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: workspaceBar(SuiteArea.crm,
      title: Text(widget.title),
      actions: [
        IconButton(
          tooltip: 'Refresh CRM records',
          onPressed: () => _move(_page, reconnect: true),
          icon: const Icon(Icons.refresh),
        ),
      ],
    ),
    body: FutureBuilder<_Result>(
      future: _records,
      builder: (context, snapshot) {
        final loading = snapshot.connectionState != ConnectionState.done;
        final result = loading ? null : snapshot.data;
        final data = result?.record;
        final rows = _rows(data?['items']);
        return ListView(
          padding: const EdgeInsets.all(16),
          children: [
            if (loading) const LinearProgressIndicator(),
            if (result?.live == false && data != null)
              const ListTile(
                title: Text('Saved CRM records'),
                leading: Icon(Icons.history),
              ),
            if (data != null)
              Text('${data['total']} ${data['unit'] ?? 'matching records'}'),
            if (!loading && rows.isEmpty)
              ListTile(
                title: Text(
                  snapshot.error?.toString() ??
                      (data == null
                          ? 'No saved records for this page.'
                          : 'No matching records.'),
                ),
              ),
            for (final row in rows)
              ListTile(
                title: Text('${row['name'] ?? 'Record'}'),
                subtitle: Text(
                  [
                    if (row['status'] != null) '${row['status']}',
                    if (row['due'] != null) 'Due ${row['due']}',
                    if (row['amount'] != null)
                      '${row['currency'] ?? 'Unknown'} ${row['amount']}',
                  ].join(' · '),
                ),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => _open(row, result?.live == false),
              ),
            Wrap(
              spacing: 10,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                OutlinedButton(
                  onPressed: loading || _page <= 1
                      ? null
                      : () => _move(_page - 1, offline: result?.live == false),
                  child: const Text('Previous'),
                ),
                Text('Page $_page of $_knownPages'),
                OutlinedButton(
                  onPressed: loading || _page >= _knownPages
                      ? null
                      : () => _move(_page + 1, offline: result?.live == false),
                  child: const Text('Next'),
                ),
              ],
            ),
          ],
        );
      },
    ),
  );
}

class _LegacyTaskDetails extends StatefulWidget {
  const _LegacyTaskDetails({
    required this.api,
    required this.headers,
    required this.scope,
    required this.row,
    required this.offline,
  });
  final ApiClient api;
  final Map<String, String> headers;
  final String? scope;
  final Json row;
  final bool offline;

  @override
  State<_LegacyTaskDetails> createState() => _LegacyTaskDetailsState();
}

class _LegacyTaskDetailsState extends State<_LegacyTaskDetails> {
  late final _details = _loadStatistics(
    widget.api,
    widget.headers,
    widget.scope,
    '/crm/tasks/${widget.row['id']}',
    const {},
    widget.offline,
  );

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: workspaceBar(SuiteArea.crm, title: const Text('CRM task')),
    body: FutureBuilder<_Result>(
      future: _details,
      builder: (context, snapshot) {
        if (snapshot.hasError) return Center(child: SuiteNotice('${snapshot.error}',icon:Icons.info_outline));
        final details = snapshot.data?.record;
        return ListView(
          children: [
            ListTile(
              title: Text(
                '${details?['title'] ?? widget.row['name'] ?? 'Task'}',
              ),
            ),
            if (details?['description'] case final String description
                when description.isNotEmpty)
              ListTile(
                title: const Text('Description'),
                subtitle: Text(description),
              ),
            ListTile(
              title: const Text('Status'),
              subtitle: Text(
                '${details?['status'] ?? widget.row['status'] ?? '—'}',
              ),
            ),
            ListTile(
              title: const Text('Due date'),
              subtitle: Text(
                '${details?['due_date'] ?? widget.row['due'] ?? '—'}',
              ),
            ),
            if (snapshot.connectionState != ConnectionState.done)
              const LinearProgressIndicator(),
            if (snapshot.data?.live == false)
              const ListTile(title: Text('Saved CRM task')),
          ],
        );
      },
    ),
  );
}
