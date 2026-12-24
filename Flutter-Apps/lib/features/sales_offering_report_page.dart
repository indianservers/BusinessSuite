import 'dart:convert';

import 'package:flutter/material.dart';
import '../workspace_ui.dart';

import '../core/api_client.dart';
import '../core/crm_detail_snapshot.dart';
import '../core/models.dart';

class SalesOfferingReportPage extends StatefulWidget {
  const SalesOfferingReportPage({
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
  State<SalesOfferingReportPage> createState() =>
      _SalesOfferingReportPageState();
}

class _SalesOfferingReportPageState extends State<SalesOfferingReportPage> {
  static const _path = '/srm/reporting/offering-sales';
  static const _kinds = {
    '': 'All sales',
    'product': 'Products',
    'service': 'Services',
    'membership': 'Memberships',
    'subscription': 'Subscriptions',
  };
  static const _labels = {
    'product': 'Product',
    'service': 'Service',
    'membership': 'Membership',
    'subscription': 'Subscription',
    'bundle': 'Bundle',
    'other': 'Other',
  };
  String _kind = '';
  DateTimeRange? _dates;
  int _page = 1;
  late bool _offline = widget.offline;
  late var _report = _load();
  Json? _saved;
  int _generation = 0;
  String _day(DateTime date) => date.toIso8601String().split('T').first;

  Future<({Json? record, bool live, ApiFailure? error})> _load() async {
    final generation = ++_generation;
    _saved = null;
    final query = <String, dynamic>{
      if (_kind.isNotEmpty) 'kind': _kind,
      if (_dates case final dates?) ...{
        'start': _day(dates.start),
        'end': _day(dates.end),
      },
      'page': _page,
    };
    final scope = widget.scope;
    final prefix = '$scope:$_path:${widget.headers['X-Suite-Branch'] ?? ''}:';
    final report = loadCrmDetail(
      api: widget.api,
      path: _path,
      scope: scope,
      cacheKey: scope == null ? null : '$prefix${jsonEncode(query)}',
      headers: widget.headers,
      query: query,
      offline: _offline,
      project: (record) => record,
      onCached: (record) {
        if (mounted && generation == _generation) {
          setState(() => _saved = record);
        }
      },
      onUnavailable: () {
        if (mounted && generation == _generation) _offline = true;
      },
      clearDeniedSnapshots: scope == null
          ? null
          : () => clearCrmDetailSnapshots(prefix),
    );
    try {
      final result = await report;
      return (record: result.record, live: result.live, error: null);
    } on ApiFailure catch (error) {
      return (record: null, live: false, error: error);
    }
  }

  void _changePage(int page) => setState(() {
    _page = page;
    _report = _load();
  });

  Future<void> _pickDates(Json? report) async {
    final start = DateTime.tryParse('${report?['start']}');
    final end = DateTime.tryParse('${report?['end']}');
    final initial =
        _dates ??
        (start != null && end != null && !end.isBefore(start)
            ? DateTimeRange(start: start, end: end)
            : null);
    final dates = await showDateRangePicker(
      context: context,
      firstDate: DateTime(1900),
      lastDate: DateTime(2200),
      initialDateRange: initial,
      helpText: 'Report dates',
    );
    if (!mounted || dates == null) return;
    setState(() {
      _dates = dates;
      _page = 1;
      _report = _load();
    });
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: workspaceBar(SuiteArea.sales,
      title: const Text('Sales Report'),
      actions: [
        IconButton(
          tooltip: 'Refresh sales report',
          onPressed: () => setState(() {
            _offline = false;
            _report = _load();
          }),
          icon: const Icon(Icons.refresh),
        ),
      ],
    ),
    body: FutureBuilder(
      future: _report,
      builder: (context, snapshot) {
        final loading = snapshot.connectionState != ConnectionState.done;
        final data = loading ? _saved : snapshot.data?.record;
        final error = snapshot.error ?? snapshot.data?.error;
        final items = (data?['items'] as List? ?? const []).whereType<Json>();
        final totals = (data?['totals'] as List? ?? const []).whereType<Json>();
        final hasMore = data?['has_more'] == true;
        return ListView(
          padding: const EdgeInsets.all(16),
          children: [
            const Text(
              'Issued invoice lines by offering. Sales amounts include tax.',
            ),
            const SizedBox(height:14),
            DropdownButtonFormField<String>(
              borderRadius: menuCorners,
              menuMaxHeight: 360,
              icon: const MenuChevron(),
              isExpanded: true,
              initialValue: _kind,
              decoration: const InputDecoration(labelText: 'Offering type'),
              items: [
                for (final entry in _kinds.entries)
                  DropdownMenuItem(value: entry.key, child: Text(entry.value)),
              ],
              onChanged: (kind) {
                if (kind == null || kind == _kind) return;
                setState(() {
                  _kind = kind;
                  _page = 1;
                  _report = _load();
                });
              },
            ),
            Wrap(
              spacing: 8,
              children: [
                OutlinedButton(
                  onPressed: () => _pickDates(data),
                  child: const Text('Report dates'),
                ),
                if (_dates != null)
                  TextButton(
                    onPressed: () => setState(() {
                      _dates = null;
                      _page = 1;
                      _report = _load();
                    }),
                    child: const Text('Last 30 days'),
                  ),
              ],
            ),
            if (loading) const LinearProgressIndicator(),
            if (!loading && error != null)
              ListTile(title: Text('$error'))
            else if (data != null) ...[
              if (loading || snapshot.data?.live == false)
                const ListTile(title: Text('Saved sales report')),
              if (data['start'] != null && data['end'] != null)
                Text('${data['start']} – ${data['end']}'),
              for (final total in totals)
                ListTile(
                  title: Text('Total sales · ${total['currency']}'),
                  trailing: Text('${total['gross']}'),
                ),
              if (items.isEmpty)
                const SuiteNotice('No sales found for this period.', icon: Icons.search_off_rounded, hint: 'Try a different search or filter.'),
              for (final item in items)
                Card(
                  child: ListTile(
                    title: Text('${item['name']}'),
                    subtitle: Text(
                      '${_labels[item['kind']] ?? 'Other'} · Quantity ${item['quantity']} · Tax ${item['currency']} ${item['tax']}',
                    ),
                    trailing: Text('${item['currency']} ${item['gross']}'),
                  ),
                ),
            ] else if (!loading)
              const SuiteNotice('No saved sales for this view.', icon: Icons.cloud_off_outlined, hint: 'Connect and refresh to load the latest data.'),
            if (!loading && (_page > 1 || hasMore))
              Wrap(
                spacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  OutlinedButton(
                    onPressed: _page > 1 ? () => _changePage(_page - 1) : null,
                    child: const Text('Previous'),
                  ),
                  Text('Page $_page'),
                  OutlinedButton(
                    onPressed: hasMore && _page < 10000
                        ? () => _changePage(_page + 1)
                        : null,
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
