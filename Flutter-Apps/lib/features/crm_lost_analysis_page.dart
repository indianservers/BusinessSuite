import 'package:flutter/material.dart';
import '../workspace_ui.dart';

import '../core/api_client.dart';
import '../core/crm_detail_snapshot.dart';
import '../core/models.dart';
import 'crm_deal_page.dart';

class CrmLostAnalysisPage extends StatefulWidget {
  const CrmLostAnalysisPage({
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
  State<CrmLostAnalysisPage> createState() => _CrmLostAnalysisPageState();
}

class _CrmLostAnalysisPageState extends State<CrmLostAnalysisPage> {
  static const _breakdowns = [
    (
      'lostReasonBreakdown',
      'Lost Reasons',
      'reason',
      {'count': 'Deals', 'amount': 'Amount'},
    ),
    ('topCompetitors', 'Top Competitors', 'competitor', {'count': 'Deals'}),
    (
      'ownerTrends',
      'Owner Trends',
      'key',
      {
        'lost': 'Lost deals',
        'lostAmount': 'Lost amount',
        'winRate': 'Win rate',
      },
    ),
  ];
  late var _report = _load(widget.offline);
  Json? _saved;
  int _generation = 0;

  Future<({Json? record, bool live, ApiFailure? error})> _load(
    bool offline,
  ) async {
    final generation = ++_generation;
    final report = loadCrmDetail(
      api: widget.api,
      path: '/crm/lost-analysis',
      scope: widget.scope,
      headers: widget.headers,
      offline: offline,
      onCached: (record) {
        if (mounted && generation == _generation) {
          setState(() => _saved = record);
        }
      },
      project: (record) => {
        'summary': {
          'lostDeals': (record['summary'] as Json?)?['lostDeals'],
          'lostAmount': (record['summary'] as Json?)?['lostAmount'],
        },
        for (final (key, _, _, _) in _breakdowns) key: record[key],
        'deals': [for (final row in _rows(record, 'deals')) forDisplay(row)],
      },
    );
    try {
      final result = await report;
      return (record: result.record, live: result.live, error: null);
    } on ApiFailure catch (error) {
      return (record: null, live: false, error: error);
    }
  }

  Json forDisplay(Json row) => {
    for (final field in [
      'id',
      'name',
      'status',
      'lost_reason',
      'lostReason',
      'amount',
      'currency',
      'ownerId',
      'owner_user_id',
    ])
      if (row.containsKey(field)) field: row[field],
  };

  Iterable<Json> _rows(Json record, String key) =>
      (record[key] as List? ?? const []).whereType<Json>();

  void _openDeal(Json deal, bool offline) => Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => CrmDealPage(
        api: widget.api,
        summary: deal,
        offline: offline,
        scopeHeaders: widget.headers,
        cacheScope: widget.scope,
      ),
    ),
  );

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: workspaceBar(SuiteArea.crm,
      title: const Text('Lost Analysis'),
      actions: [
        IconButton(
          tooltip: 'Refresh lost analysis',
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
        if (loading && record == null) {
          return const Center(child: CircularProgressIndicator());
        }
        if (!loading && error != null) return ListTile(title: Text('$error'));
        if (record == null)
          return const SuiteNotice('No saved lost analysis.', icon: Icons.cloud_off_outlined, hint: 'Connect and refresh to load the latest data.');
        final summary = record['summary'] as Json?;
        final deals = _rows(record, 'deals');
        return ListView(
          padding: const EdgeInsets.all(16),
          children: [
            if (loading) const LinearProgressIndicator(),
            if (loading || result?.live == false)
              const ListTile(title: Text('Saved lost analysis')),
            ListTile(
              title: const Text('Lost deals'),
              trailing: Text('${summary?['lostDeals'] ?? 0}'),
            ),
            ListTile(
              title: const Text('Lost amount'),
              trailing: Text('${summary?['lostAmount'] ?? '—'}'),
            ),
            ListTile(
              title: const Text('Recorded loss reasons'),
              trailing: Text('${_rows(record, 'lostReasonBreakdown').length}'),
            ),
            ExpansionTile(
              title: const Text('Reasons, competitors and owners'),
              children: [
                for (final (key, title, label, fields) in _breakdowns) ...[
                  ListTile(
                    title: Text(
                      title,
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                  ),
                  if (_rows(record, key).isEmpty)
                    const SuiteNotice('No entries', icon: Icons.inbox_outlined),
                  for (final row in _rows(record, key))
                    ListTile(
                      title: Text('${row[label] ?? 'Unknown'}'),
                      subtitle: Text(
                        [
                          for (final field in fields.entries)
                            if (row[field.key] != null)
                              '${field.value} ${row[field.key]}${field.key == 'winRate' ? '%' : ''}',
                        ].join(' · '),
                      ),
                    ),
                ],
              ],
            ),
            Text('Lost Deals', style: Theme.of(context).textTheme.titleLarge),
            if (deals.isEmpty)
              const SuiteNotice('No lost deals in this report.', icon: Icons.inbox_outlined),
            for (final deal in deals)
              ListTile(
                title: Text('${deal['name'] ?? 'Deal'}'),
                subtitle: Text(
                  [
                    '${deal['lostReason'] ?? deal['lost_reason'] ?? 'No recorded reason'}',
                    if ((deal['ownerId'] ?? deal['owner_user_id'])
                        case final Object owner)
                      'Owner #$owner',
                  ].join(' · '),
                ),
                trailing: deal['amount'] == null
                    ? null
                    : Text(
                        '${deal['currency'] ?? ''} ${deal['amount']}'.trim(),
                      ),
                onTap: deal['id'] is int
                    ? () => _openDeal(deal, loading || result?.live != true)
                    : null,
              ),
          ],
        );
      },
    ),
  );
}
