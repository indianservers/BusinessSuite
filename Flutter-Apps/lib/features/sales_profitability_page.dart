import 'dart:convert';

import 'package:flutter/material.dart';
import '../workspace_ui.dart';
import 'package:flutter/services.dart';

import '../core/api_client.dart';
import '../core/crm_detail_snapshot.dart';
import '../core/models.dart';

class SalesProfitabilityPage extends StatefulWidget {
  const SalesProfitabilityPage({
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
  State<SalesProfitabilityPage> createState() => _SalesProfitabilityPageState();
}

typedef _ProfitabilityResult = ({Json? record, bool live, ApiFailure? error});

class _SalesProfitabilityPageState extends State<SalesProfitabilityPage> {
  static const _endpoint = '/srm/profitability';
  static const _filterLabels = {
    'engagement_id': 'Engagement ID',
    'project_id': 'Project ID',
    'customer_id': 'Customer ID',
    'crm_deal_id': 'CRM deal ID',
    'sales_order_id': 'Sales order ID',
  };
  static const _fields = {
    'quoted_value': 'Quoted value',
    'sales_order_value': 'Sales order value',
    'contract_value': 'Contract value',
    'billing_plan_value': 'Billing plan value',
    'delivery_budget': 'Delivery budget',
    'approved_timesheet_cost': 'Approved timesheet cost',
    'employee_cost': 'Employee cost',
    'gross_margin': 'Gross margin',
    'cash_margin': 'Cash margin',
    'collection_status': 'Collection status',
  };
  Map<String, int> _filters = {};
  late bool _offline = widget.offline;
  Json? _saved;
  int _generation = 0;
  late var _report = _load();

  Future<_ProfitabilityResult> _load() async {
    final generation = ++_generation;
    final cachePrefix = widget.cacheScope == null
        ? null
        : '${widget.cacheScope}:$_endpoint:';
    try {
      final result = await loadCrmDetail(
        api: widget.api,
        path: _endpoint,
        scope: widget.cacheScope,
        cacheKey: cachePrefix == null
            ? null
            : '$cachePrefix${jsonEncode([widget.headers['X-Suite-Branch'], _filters])}',
        headers: widget.headers,
        query: _filters,
        offline: _offline,
        decode: (result) => {
          'items': switch (result) {
            final Json row => [row],
            final List items => items.cast<Json>(),
            _ => throw const FormatException('Invalid profitability report'),
          },
        },
        project: (result) => {
          'items': [
            for (final row in (result['items'] as List).cast<Json>())
              {
                'id': row['id'],
                'engagement_id': row['engagement_id'],
                'snapshot_at': row['snapshot_at'],
                'currency': row['currency'],
                for (final field in _fields.keys) field: row[field],
              },
          ],
        },
        onCached: (record) {
          if (mounted && generation == _generation)
            setState(() => _saved = record);
        },
        onUnavailable: () {
          if (generation == _generation) _offline = true;
        },
        clearDeniedSnapshots: cachePrefix == null
            ? null
            : () => clearCrmDetailSnapshots(cachePrefix),
      );
      return (record: result.record, live: result.live, error: null);
    } on ApiFailure catch (error) {
      if (error.status == 404) {
        return (record: {'items': []}, live: true, error: null);
      }
      return (record: null, live: false, error: error);
    }
  }

  void _refresh() => setState(() {
    _offline = false;
    _saved = null;
    _report = _load();
  });

  Future<void> _editFilters() async {
    final form = GlobalKey<FormState>();
    final next = Map<String, int>.of(_filters);
    final result = await showDialog<Map<String, int>>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('Profitability filters'),
        content: SingleChildScrollView(
          child: Form(
            key: form,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final entry in _filterLabels.entries)
                  TextFormField(
                    initialValue: next[entry.key]?.toString(),
                    decoration: InputDecoration(labelText: entry.value),
                    keyboardType: TextInputType.number,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                    validator: (value) =>
                        value?.isNotEmpty == true &&
                            (int.tryParse(value!) ?? 0) <= 0
                        ? 'Enter a positive ID'
                        : null,
                    onSaved: (value) {
                      if (int.tryParse(value ?? '') case final int id) {
                        next[entry.key] = id;
                      } else {
                        next.remove(entry.key);
                      }
                    },
                  ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog, <String, int>{}),
            child: const Text('Clear filters'),
          ),
          FilledButton(
            onPressed: () {
              if (!form.currentState!.validate()) return;
              form.currentState!.save();
              Navigator.pop(dialog, next);
            },
            child: const Text('Apply filters'),
          ),
        ],
      ),
    );
    if (!mounted || result == null) return;
    setState(() {
      _filters = {
        for (final key in _filterLabels.keys)
          if (result[key] case final int id) key: id,
      };
      _saved = null;
      _report = _load();
    });
  }

  String _value(Json row, String field) {
    final value = row[field];
    if (value == null) return '—';
    if (field == 'collection_status') return '$value'.replaceAll('_', ' ');
    return '${row['currency'] ?? ''} $value'.trim();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: workspaceBar(
      SuiteArea.sales,
      title: const Text('Profitability'),
      actions: [
        IconButton(
          onPressed: _editFilters,
          tooltip: 'Profitability filters',
          icon: const Icon(Icons.filter_list),
        ),
        IconButton(
          onPressed: _refresh,
          tooltip: 'Refresh profitability',
          icon: const Icon(Icons.refresh),
        ),
      ],
    ),
    body: FutureBuilder<_ProfitabilityResult>(
      future: _report,
      builder: (context, snapshot) {
        final loading = snapshot.connectionState != ConnectionState.done;
        final error = snapshot.error ?? snapshot.data?.error;
        final record = loading ? _saved : snapshot.data?.record;
        final rows =
            (record?['items'] as List?)?.cast<Json>() ?? const <Json>[];
        return ListView(
          padding: const EdgeInsets.all(16),
          children: [
            if (_filters.isNotEmpty)
              Wrap(
                spacing: 8,
                children: [
                  for (final filter in _filters.entries)
                    Chip(
                      label: Text(
                        '${_filterLabels[filter.key]} ${filter.value}',
                      ),
                    ),
                ],
              ),
            if (loading) const LinearProgressIndicator(),
            if (error != null && !loading) ListTile(title: Text('$error')),
            if (record != null && (loading || snapshot.data?.live == false))
              const ListTile(
                leading: Icon(Icons.history),
                title: Text('Saved profitability'),
              ),
            if (!loading && error == null && rows.isEmpty)
              SuiteNotice(
                record == null
                    ? 'No saved profitability for these filters.'
                    : 'No matching profitability records.',
                icon: Icons.analytics_outlined,
              ),
            for (final row in rows)
              Card(
                child: ExpansionTile(
                  title: Text(
                    row['engagement_id'] is int
                        ? 'Engagement #${row['engagement_id']}'
                        : 'Profitability snapshot #${row['id']}',
                  ),
                  subtitle: Text('Gross margin ${_value(row, 'gross_margin')}'),
                  children: [
                    if (DateTime.tryParse('${row['snapshot_at']}')
                        case final DateTime date)
                      ListTile(
                        title: const Text('Snapshot date'),
                        trailing: Text(
                          MaterialLocalizations.of(
                            context,
                          ).formatMediumDate(date.toLocal()),
                        ),
                      ),
                    for (final field in _fields.entries)
                      ListTile(
                        title: Text(field.value),
                        trailing: Text(_value(row, field.key)),
                      ),
                  ],
                ),
              ),
          ],
        );
      },
    ),
  );
}
