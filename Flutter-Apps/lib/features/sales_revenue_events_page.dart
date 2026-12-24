import 'package:flutter/material.dart';
import '../workspace_ui.dart';

import '../core/api_client.dart';
import '../core/crm_detail_snapshot.dart';
import '../core/models.dart';

class SalesRevenueEventsPage extends StatefulWidget {
  const SalesRevenueEventsPage({
    super.key,
    required this.api,
    required this.headers,
    required this.cacheScope,
    required this.offline,
  });

  final ApiClient api;
  final Map<String, String> headers;
  final String? cacheScope;
  final bool offline;

  @override
  State<SalesRevenueEventsPage> createState() => _SalesRevenueEventsPageState();
}

typedef _ReportResult = ({Json? record, bool live});
typedef _ReportOutcome = ({_ReportResult? result, ApiFailure? error});

class _SalesRevenueEventsPageState extends State<SalesRevenueEventsPage> {
  static const _metrics = {
    'crm_won_to_sales_order': 'Sales orders',
    'sales_order_to_engagement': 'Engagements',
    'engagement_to_invoice': 'Invoices',
    'invoice_to_collection': 'Receipts',
  };
  static const _eventFields = ['date', 'event_type', 'amount', 'currency'];
  Json? _savedEvents;
  Json? _savedSummary;
  int _generation = 0;
  bool _milestonesOnly = false;
  late var _events = _reportOutcome(_loadEvents(widget.offline));
  late var _summary = _reportOutcome(_loadSummary(widget.offline));

  // A section can finish before its builder subscribes, including offscreen.
  Future<_ReportOutcome> _reportOutcome(Future<_ReportResult> request) async {
    try {
      return (result: await request, error: null);
    } on ApiFailure catch (error) {
      return (result: null, error: error);
    }
  }

  Future<_ReportResult> _loadEvents(bool offline) {
    final generation = _generation;
    return loadCrmDetail(
      api: widget.api,
      path: '/srm/dashboard',
      query: const {'period': 'all'},
      scope: widget.cacheScope,
      cacheKey: _cacheKey('events'),
      headers: widget.headers,
      offline: offline,
      project: (record) => {
        'revenue_trend': [
          for (final event in _rows(record))
            {for (final key in _eventFields) key: event[key]},
        ],
      },
      onCached: (record) {
        if (mounted && generation == _generation) {
          setState(() => _savedEvents = record);
        }
      },
    );
  }

  Future<_ReportResult> _loadSummary(bool offline) {
    final generation = _generation;
    return loadCrmDetail(
      api: widget.api,
      path: '/srm/reports/lead-to-cash',
      scope: widget.cacheScope,
      cacheKey: _cacheKey('summary'),
      headers: widget.headers,
      offline: offline,
      project: (record) => {
        'definition': record['definition'],
        for (final key in _metrics.keys) key: record[key],
      },
      onCached: (record) {
        if (mounted && generation == _generation) {
          setState(() => _savedSummary = record);
        }
      },
    );
  }

  String? _cacheKey(String section) => widget.cacheScope == null
      ? null
      : '${widget.cacheScope}:/srm/revenue-events:$section:${widget.headers['X-Suite-Branch'] ?? ''}';

  Iterable<Json> _rows(Json record) =>
      (record['revenue_trend'] as List? ?? const []).whereType<Json>();

  void _refresh() => setState(() {
    _generation++;
    _savedEvents = null;
    _savedSummary = null;
    _events = _reportOutcome(_loadEvents(false));
    _summary = _reportOutcome(_loadSummary(false));
  });

  Widget _section({
    required String title,
    required Future<_ReportOutcome> future,
    required Json? saved,
    required List<Widget> Function(Json) content,
  }) => FutureBuilder<_ReportOutcome>(
    future: future,
    builder: (context, snapshot) {
      final loading = snapshot.connectionState != ConnectionState.done;
      final result = snapshot.data?.result;
      final record = loading ? saved : result?.record;
      final error = snapshot.error ?? snapshot.data?.error;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(title, style: Theme.of(context).textTheme.titleLarge),
          if (loading) const LinearProgressIndicator(),
          if (!loading && error != null)
            ListTile(title: Text('$error'))
          else if (record != null) ...[
            if (loading || result?.live == false)
              ListTile(
                leading: const Icon(Icons.history),
                title: Text('Saved ${title.toLowerCase()}'),
              ),
            ...content(record),
          ] else if (!loading)
            SuiteNotice('No saved ${title.toLowerCase()}.',icon:Icons.analytics_outlined),
        ],
      );
    },
  );

  List<Widget> _eventRows(Json record) {
    final rows = _rows(record)
        .where(
          (event) =>
              !_milestonesOnly ||
              '${event['event_type']}'.toLowerCase().contains('milestone'),
        )
        .toList()
        .reversed;
    return [
      Align(
        alignment: Alignment.centerLeft,
        child: FilterChip(
          label: const Text('Milestones only'),
          selected: _milestonesOnly,
          onSelected: (selected) => setState(() => _milestonesOnly = selected),
        ),
      ),
      if (rows.isEmpty)
        ListTile(
          title: Text(
            _milestonesOnly ? 'No milestone events.' : 'No revenue events.',
          ),
        ),
      for (final row in rows)
        ListTile(
          title: Text(
            '${row['event_type'] ?? 'Revenue event'}'.replaceAll('_', ' '),
          ),
          subtitle: row['date'] == null ? null : Text('${row['date']}'),
          trailing: row['amount'] == null
              ? null
              : Text('${row['currency'] ?? ''} ${row['amount']}'.trim()),
        ),
    ];
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: workspaceBar(SuiteArea.sales,
      title: const Text('Revenue Events'),
      actions: [
        IconButton(
          tooltip: 'Refresh revenue events',
          onPressed: _refresh,
          icon: const Icon(Icons.refresh),
        ),
      ],
    ),
    body: ListView(
      padding: const EdgeInsets.all(16),
      children: [
        _section(
          title: 'Lead to cash',
          future: _summary,
          saved: _savedSummary,
          content: (record) => [
            if (record['definition'] case final String definition)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Text(definition),
              ),
            for (final metric in _metrics.entries)
              ListTile(
                title: Text(metric.value),
                trailing: Text('${record[metric.key] ?? '—'}'),
              ),
          ],
        ),
        const SizedBox(height: 24),
        _section(
          title: 'Revenue events',
          future: _events,
          saved: _savedEvents,
          content: _eventRows,
        ),
      ],
    ),
  );
}
