import 'package:flutter/material.dart';
import '../workspace_ui.dart';

import '../core/api_client.dart';
import '../core/crm_detail_snapshot.dart';
import '../core/models.dart';

class CrmSalesPerformancePage extends StatefulWidget {
  const CrmSalesPerformancePage({
    super.key,
    required this.api,
    required this.headers,
    required this.scope,
    required this.offline,
  });

  final ApiClient api;
  final Map<String, String> headers;
  final String? scope;
  final bool offline;

  @override
  State<CrmSalesPerformancePage> createState() =>
      _CrmSalesPerformancePageState();
}

class _CrmSalesPerformancePageState extends State<CrmSalesPerformancePage> {
  static const _metrics = {
    'pipelineAmount': 'Pipeline',
    'weightedAmount': 'Weighted',
    'closedWonAmount': 'Closed won',
    'collectedAmount': 'Collected',
  };
  static const _ownerMetrics = {
    'dealCount': 'Deals',
    'wonDeals': 'Won deals',
    'lostDeals': 'Lost deals',
    'activityCount': 'Activities',
    'conversionRate': 'Conversion rate',
    'weightedAmount': 'Weighted',
    'invoicedAmount': 'Invoiced',
    'collectedAmount': 'Collected',
  };

  late var _report = _load(widget.offline);
  Json? _saved;
  int _generation = 0;

  Future<({Json? record, bool live, ApiFailure? error})> _load(
    bool offline,
  ) async {
    final generation = ++_generation;
    final report = loadCrmDetail(
      api: widget.api,
      path: '/crm/sales-performance',
      scope: widget.scope,
      headers: widget.headers,
      offline: offline,
      project: (report) => report,
      onCached: (record) {
        if (mounted && generation == _generation) {
          setState(() => _saved = record);
        }
      },
    );
    try {
      final result = await report;
      return (record: result.record, live: result.live, error: null);
    } on ApiFailure catch (error) {
      return (record: null, live: false, error: error);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: workspaceBar(SuiteArea.crm,
      title: const Text('Sales Performance'),
      actions: [
        IconButton(
          tooltip: 'Refresh sales performance',
          onPressed: () => setState(() {
            _saved = null;
            _report = _load(false);
          }),
          icon: const Icon(Icons.refresh),
        ),
      ],
    ),
    body: FutureBuilder(
      future: _report,
      builder: (context, snapshot) {
        final loading = snapshot.connectionState != ConnectionState.done;
        final result = snapshot.data;
        final error = snapshot.error ?? result?.error;
        final record = loading ? _saved ?? result?.record : result?.record;
        final summary = record?['summary'] as Json?;
        final owners = (record?['items'] as List? ?? const [])
            .whereType<Json>();
        return ListView(
          padding: const EdgeInsets.all(16),
          children: [
            if (loading) const LinearProgressIndicator(),
            if (!loading && error != null)
              ListTile(title: Text('$error'))
            else if (record != null) ...[
              if (loading || result?.live == false)
                const ListTile(title: Text('Saved sales performance')),
              for (final entry in _metrics.entries)
                ListTile(
                  title: Text(entry.value),
                  trailing: Text('${summary?[entry.key] ?? '—'}'),
                ),
              Text(
                'Sales Performance by Owner',
                style: Theme.of(context).textTheme.titleLarge,
              ),
              if (owners.isEmpty)
                const ListTile(
                  title: Text('No owner performance in this report.'),
                ),
              for (final owner in owners)
                Card(
                  child: ExpansionTile(
                    title: Text('${owner['owner'] ?? 'Unassigned owner'}'),
                    children: [
                      for (final entry in _ownerMetrics.entries)
                        ListTile(
                          title: Text(entry.value),
                          trailing: Text(switch (owner[entry.key]) {
                            null => '—',
                            final value when entry.key == 'conversionRate' =>
                              '$value%',
                            final value => '$value',
                          }),
                        ),
                    ],
                  ),
                ),
            ] else if (!loading)
              const SuiteNotice('No saved sales performance.', icon: Icons.cloud_off_outlined, hint: 'Connect and refresh to load the latest data.'),
          ],
        );
      },
    ),
  );
}
