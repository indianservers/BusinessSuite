import 'dart:convert';

import 'package:flutter/material.dart';

import '../core/api_client.dart';
import '../core/crm_detail_snapshot.dart';
import '../core/models.dart';
import 'sales_customer_360_page.dart';

class SalesPlanExpiryPage extends StatefulWidget {
  const SalesPlanExpiryPage({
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
  State<SalesPlanExpiryPage> createState() => _SalesPlanExpiryPageState();
}

class _SalesPlanExpiryPageState extends State<SalesPlanExpiryPage> {
  static const _path = '/customer-plans/expiry-report';
  String _kind = 'membership';
  String _period = 'two_weeks';
  DateTimeRange? _range;
  int _page = 1;
  late bool _offline = widget.offline;
  late var _report = _load();

  String _day(DateTime date) => date.toIso8601String().split('T').first;

  Future<({Json? record, bool live})> _load() {
    final range = _period == 'custom' ? _range : null;
    final query = <String, dynamic>{
      'source': 'srm',
      'kind': _kind,
      'period': _period,
      'page': _page,
      if (range != null) ...{
        'start': _day(range.start),
        'end': _day(range.end),
      },
    };
    final prefix =
        '${widget.scope}:$_path:${widget.headers['X-Suite-Branch'] ?? ''}:';
    final report = loadCrmDetail(
      api: widget.api,
      path: _path,
      scope: widget.scope,
      cacheKey: widget.scope == null ? null : '$prefix${jsonEncode(query)}',
      headers: widget.headers,
      query: query,
      offline: _offline,
      project: (data) => data,
      clearDeniedSnapshots: widget.scope == null
          ? null
          : () => clearCrmDetailSnapshots(prefix),
    );
    report.ignore(); // FutureBuilder renders failures on repaint.
    return report;
  }

  void _changePage(int page) => setState(() {
    _page = page;
    _report = _load();
  });

  Future<void> _selectPeriod(String period) async {
    if (period == 'custom') {
      final range = await showDateRangePicker(
        context: context,
        firstDate: DateTime(1900),
        lastDate: DateTime(2200),
        initialDateRange: _range,
        helpText: 'Expiry dates',
      );
      if (!mounted || range == null) return;
      _range = range;
    }
    setState(() {
      _period = period;
      _page = 1;
      _report = _load();
    });
  }

  void _openCustomer(int id, bool offline) => Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => SalesCustomer360Page(
        api: widget.api,
        customerId: id,
        scopeHeaders: widget.headers,
        cacheScope: widget.scope,
        offline: offline,
      ),
    ),
  );

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(
        _kind == 'membership'
            ? 'Membership Expiry Report'
            : 'Subscription Expiry Report',
      ),
      actions: [
        IconButton(
          tooltip: 'Refresh expiry report',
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
        final data = loading ? null : snapshot.data?.record;
        final live = snapshot.data?.live == true;
        final items = (data?['items'] as List? ?? const []).whereType<Json>();
        return ListView(
          padding: const EdgeInsets.all(16),
          children: [
            DropdownButtonFormField<String>(
              initialValue: _kind,
              decoration: const InputDecoration(labelText: 'Plan type'),
              items: const [
                DropdownMenuItem(
                  value: 'membership',
                  child: Text('Memberships'),
                ),
                DropdownMenuItem(
                  value: 'subscription',
                  child: Text('Subscriptions'),
                ),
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
                for (final (period, label) in const [
                  ('two_weeks', 'Next 2 weeks'),
                  ('two_months', 'Next 2 months'),
                  ('custom', 'Custom range'),
                ])
                  ChoiceChip(
                    label: Text(label),
                    selected: _period == period,
                    onSelected: (_) => _selectPeriod(period),
                  ),
              ],
            ),
            if (loading)
              const LinearProgressIndicator()
            else if (snapshot.hasError)
              ListTile(title: Text('${snapshot.error}'))
            else if (data == null)
              const ListTile(
                title: Text('No saved expiry report for this view.'),
              )
            else ...[
              if (!live) const ListTile(title: Text('Saved expiry report')),
              Text('${data['start']} to ${data['end']}, inclusive'),
              if (items.isEmpty)
                const ListTile(
                  title: Text('No plans expire in this date range.'),
                ),
              for (final row in items)
                Card(
                  child: ListTile(
                    title: Text('${row['customer']}'),
                    subtitle: Text(
                      '${row[_kind]} · ${row['number']}\nExpires ${row['expiry']} · ${row['status']}',
                    ),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: row['customer_id'] is int
                        ? () => _openCustomer(row['customer_id'] as int, !live)
                        : null,
                  ),
                ),
              if (_page > 1 || data['has_more'] == true)
                Wrap(
                  spacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    OutlinedButton(
                      onPressed: _page > 1
                          ? () => _changePage(_page - 1)
                          : null,
                      child: const Text('Previous'),
                    ),
                    Text('Page $_page'),
                    OutlinedButton(
                      onPressed: data['has_more'] == true && _page < 10000
                          ? () => _changePage(_page + 1)
                          : null,
                      child: const Text('Next'),
                    ),
                  ],
                ),
            ],
          ],
        );
      },
    ),
  );
}
