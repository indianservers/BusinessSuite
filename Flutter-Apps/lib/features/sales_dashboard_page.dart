import 'dart:convert';

import 'package:flutter/material.dart';
import '../workspace_ui.dart';

import '../core/api_client.dart';
import '../core/crm_detail_snapshot.dart';
import '../core/models.dart';
import '../core/sales_collection_drafts.dart';
import 'gst_invoice_page.dart';
import 'sales_collection_plan_dialog.dart';
import 'sales_dashboard_event_chart.dart';
import 'sales_order_page.dart';

typedef _DashboardResult = ({Json? record, bool live});

class SalesDashboardPage extends StatefulWidget {
  const SalesDashboardPage({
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
  State<SalesDashboardPage> createState() => _SalesDashboardPageState();
}

class _SalesDashboardPageState extends State<SalesDashboardPage> {
  static const _base = '/srm/dashboard-workspace';
  static const _titles = {
    'summary': 'Invoicing & receivables',
    'cash': 'Cash received & adjustments',
    'collections': 'Collection priorities, aging & forecast',
    'events': 'Commercial event trends',
    'orders': 'Order pipeline & fulfillment',
    'quotations': 'Quotation conversion & expiry',
    'targets': 'Sales target attainment',
  };
  static const _periods = {
    'today': 'Today',
    'week': 'This week',
    'month': 'This month',
    '3': 'Last 3 calendar months',
    '12': 'Last 12 calendar months',
    'all': 'All time',
    'custom': 'Custom date range',
  };
  static const _scopeFields = {
    'owner_id': ('Owner', 'owners'),
    'team_id': ('Team', 'teams'),
    'customer_id': ('Customer', 'customers'),
    'branch_id': ('Branch', 'branches'),
  };
  static const _balanceLabels = {
    'invoiced': 'Gross invoiced',
    'collected': 'Collected against invoice cohort',
    'outstanding': 'Outstanding',
    'overdue': 'Overdue',
  };

  Json _filters = {'period': 'month'};
  String? _selected;
  ({String metric, String currency})? _invoiceDrill;
  Json? _savedSection;
  int _generation = 0;
  late var _context = _load('context', const {}, offline: widget.offline);
  late var _section = _loadSelected();

  String? get _cachePrefix =>
      widget.cacheScope == null ? null : '${widget.cacheScope}:$_base:';

  Future<_DashboardResult> _load(
    String section,
    Json query, {
    required bool offline,
    void Function(Json)? onCached,
  }) {
    final prefix = _cachePrefix;
    return loadCrmDetail(
      api: widget.api,
      path: '$_base/$section',
      scope: widget.cacheScope,
      cacheKey: prefix == null
          ? null
          : '$prefix${jsonEncode([widget.headers['X-Suite-Branch'], section, query])}',
      headers: widget.headers,
      query: query,
      offline: offline,
      onCached: onCached,
      project: (record) => {
        for (final key
            in section == 'context'
                ? [
                    'business_date',
                    'timezone',
                    'sections',
                    'can_plan',
                    ..._scopeFields.values.map((field) => field.$2),
                  ]
                : [
                    'context',
                    'metrics',
                    'series',
                    'rows',
                    'total_rows',
                    'notes',
                  ])
          key: record[key],
      },
      clearDeniedSnapshots: prefix == null || section != 'context'
          ? null
          : () => clearCrmDetailSnapshots(prefix),
    );
  }

  List<String> _allowed(Json? record) =>
      (record?['sections'] as List? ?? const [])
          .whereType<String>()
          .where(_titles.containsKey)
          .toList();

  Future<_DashboardResult> _loadSelected() async {
    final generation = ++_generation;
    final selected = _selected;
    final filters = _filters;
    final drill = _invoiceDrill;
    final authorized = await _context;
    if (!mounted || generation != _generation) {
      return (record: null, live: false);
    }
    final allowed = _allowed(authorized.record);
    final section = allowed.contains(selected) ? selected : allowed.firstOrNull;
    if (section == null) return (record: null, live: false);
    return _load(
      section,
      {
        ...filters,
        if (section == 'summary' && drill != null) ...{
          'metric': drill.metric,
          'currency': drill.currency,
        },
      },
      offline: !authorized.live,
      onCached: (record) {
        if (mounted && generation == _generation) {
          setState(() => _savedSection = record);
        }
      },
    );
  }

  void _reloadSection() {
    _savedSection = null;
    _section = _loadSelected();
  }

  void _refresh() => setState(() {
    _context = _refreshContext();
    _reloadSection();
  });

  SalesCollectionDrafts? get _drafts => widget.cacheScope == null
      ? null
      : SalesCollectionDrafts(widget.cacheScope!);

  Future<_DashboardResult> _refreshContext() async {
    final revision = widget.api.sessionRevision;
    final result = await _load('context', const {}, offline: false);
    if (mounted &&
        revision == widget.api.sessionRevision &&
        result.live &&
        result.record?['can_plan'] == true) {
      try {
        await _drafts?.sync(widget.api);
      } catch (_) {
        // An unavailable queue leaves the live reports accessible.
      }
    }
    return result;
  }

  Future<void> _showDrafts() async {
    final drafts = _drafts;
    if (drafts == null) return;
    var entries = drafts.entries();
    String? error;
    await showDialog<void>(
      context: context,
      builder: (dialog) => StatefulBuilder(
        builder: (_, update) => AlertDialog(
          title: const Text('Saved payment promises'),
          content: FutureBuilder<List<Json>>(
            future: entries,
            builder: (_, snapshot) {
              if (snapshot.hasError)
                return const Text('Could not read saved promises.');
              final rows = snapshot.data;
              if (rows == null) return const LinearProgressIndicator();
              if (rows.isEmpty) return const Text('No saved payment promises.');
              return SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (error != null) Text(error!),
                    for (final row in rows)
                      ListTile(
                        title: Text('${row['label']}'),
                        subtitle: Text(
                          '${row['payload']['promised_date']} · ${row['payload']['amount']}\n'
                          '${row['error'] ?? 'Awaiting sync'}',
                        ),
                        trailing: row['error'] == null
                            ? null
                            : TextButton(
                                onPressed: () async {
                                  try {
                                    await drafts.discardRejected(
                                      row['operation'] as String,
                                    );
                                    if (dialog.mounted)
                                      update(() {
                                        error = null;
                                        entries = drafts.entries();
                                      });
                                  } catch (_) {
                                    if (dialog.mounted)
                                      update(
                                        () => error =
                                            'Could not discard the promise.',
                                      );
                                  }
                                },
                                child: const Text('Discard'),
                              ),
                      ),
                  ],
                ),
              );
            },
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog),
              child: const Text('Close'),
            ),
          ],
        ),
      ),
    );
  }

  Iterable<Json> _rows(Object? value) =>
      (value as List? ?? const []).whereType<Json>();

  Future<void> _editFilters(Json access) async {
    final draft = {..._filters};
    final form = GlobalKey<FormState>();
    final result = await showDialog<Json>(
      context: context,
      builder: (dialog) => StatefulBuilder(
        builder: (_, update) => AlertDialog(
          title: const Text('Reporting filters'),
          content: SingleChildScrollView(
            child: Form(
              key: form,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  DropdownButtonFormField<String>(
                    borderRadius: menuCorners,
                    menuMaxHeight: 360,
                    icon: const MenuChevron(),
                    isExpanded: true,
                    initialValue: draft['period'] as String,
                    decoration: const InputDecoration(
                      labelText: 'Reporting period',
                    ),
                    items: [
                      for (final period in _periods.entries)
                        DropdownMenuItem(
                          value: period.key,
                          child: Text(period.value),
                        ),
                    ],
                    onChanged: (value) => update(() => draft['period'] = value),
                  ),
                  if (draft['period'] == 'custom')
                    for (final (key, label) in [
                      ('start_date', 'Start date'),
                      ('end_date', 'End date'),
                    ])
                      TextFormField(
                        initialValue: draft[key] as String?,
                        decoration: InputDecoration(
                          labelText: label,
                          hintText: 'YYYY-MM-DD',
                        ),
                        onChanged: (value) => draft[key] = value.trim(),
                        validator: (value) {
                          final raw = value?.trim() ?? '';
                          final date = DateTime.tryParse(raw);
                          if (date == null ||
                              date.toIso8601String().split('T').first != raw) {
                            return 'Enter a date as YYYY-MM-DD';
                          }
                          if (key == 'end_date' &&
                              raw.compareTo('${draft['start_date'] ?? ''}') <
                                  0) {
                            return 'End date must follow start date';
                          }
                          return null;
                        },
                      ),
                  for (final entry in _scopeFields.entries)
                    DropdownButtonFormField<int>(
                      borderRadius: menuCorners,
                      menuMaxHeight: 360,
                      icon: const MenuChevron(),
                      isExpanded: true,
                      initialValue:
                          _rows(
                            access[entry.value.$2],
                          ).any((row) => row['id'] == draft[entry.key])
                          ? draft[entry.key] as int?
                          : null,
                      decoration: InputDecoration(labelText: entry.value.$1),
                      items: [
                        const DropdownMenuItem<int>(child: Text('All')),
                        for (final row in _rows(access[entry.value.$2]))
                          if (row['id'] case final int id)
                            DropdownMenuItem(
                              value: id,
                              child: Text(
                                '${row['name']}',
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                      ],
                      onChanged: (id) => draft[entry.key] = id,
                      onSaved: (id) => draft[entry.key] = id,
                    ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () =>
                  Navigator.pop(dialog, <String, dynamic>{'period': 'month'}),
              child: const Text('Clear filters'),
            ),
            FilledButton(
              onPressed: () {
                if (!form.currentState!.validate()) return;
                form.currentState!.save();
                Navigator.pop(dialog, {
                  'period': draft['period'],
                  if (draft['period'] == 'custom') ...{
                    'start_date': draft['start_date'],
                    'end_date': draft['end_date'],
                  },
                  for (final key in _scopeFields.keys)
                    if (draft[key] != null) key: draft[key],
                });
              },
              child: const Text('Apply filters'),
            ),
          ],
        ),
      ),
    );
    if (!mounted || result == null) return;
    setState(() {
      _filters = result;
      _invoiceDrill = null;
      _reloadSection();
    });
  }

  String _label(String key) =>
      _balanceLabels[key] ??
      '${key[0].toUpperCase()}${key.substring(1)}'.replaceAll('_', ' ');

  String _display(Object? value) => switch (value) {
    null => '—',
    final bool flag => flag ? 'Yes' : 'No',
    final List items => items.join(' · '),
    _ => '$value',
  };

  Widget? _recordPage(Json row, bool offline) {
    final href = row['href'];
    if (href is! String) return null;
    final match = RegExp(
      r'^/srm/(sales-orders|invoices)/(\d+)$',
    ).firstMatch(href);
    if (match == null) return null;
    final id = int.parse(match[2]!);
    return match[1] == 'invoices'
        ? GstInvoicePage(
            api: widget.api,
            id: id,
            scopeHeaders: widget.headers,
            summary: {
              'id': id,
              'invoice_number': row['label'],
              'currency': row['currency'],
              'total_amount': row['total'],
              'paid_amount': row['paid'],
              'balance_amount': row['balance'],
              'status': row['status'],
            },
            cacheScope: widget.cacheScope,
            offline: offline,
          )
        : SalesOrderPage(
            api: widget.api,
            summary: {...row, 'id': id, 'order_number': row['label']},
            scopeHeaders: widget.headers,
            cacheScope: widget.cacheScope,
            offline: offline,
          );
  }

  Future<void> _planCollection(
    Json row,
    Json access, {
    required bool offline,
  }) async {
    final id = int.tryParse('${row['id']}');
    if (id == null || id <= 0 || row['href'] != '/srm/invoices/$id') return;
    final revision = widget.api.sessionRevision;
    final saved = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => SalesCollectionPlanDialog(
        api: widget.api,
        headers: widget.headers,
        invoiceId: id,
        invoice: row,
        owners: _rows(access['owners']).toList(),
        offlineDrafts: offline ? _drafts : null,
      ),
    );
    if (!mounted || saved != true || widget.api.sessionRevision != revision)
      return;
    if (offline) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Payment promise saved for sync.')),
      );
      return;
    }
    if (widget.cacheScope case final String scope) {
      try {
        await SalesCollectionDrafts.clearSavedCollections(
          scope,
          widget.headers['X-Suite-Branch'],
        );
      } catch (_) {
        // The payment promise is already saved on the server.
      }
    }
    if (!mounted || widget.api.sessionRevision != revision) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(const SnackBar(content: Text('Payment promise saved.')));
    _refresh();
  }

  Widget _dataCard(
    Json row, {
    required bool offline,
    bool linked = false,
    Json? collectionAccess,
    VoidCallback? reviewInvoices,
  }) {
    final page = linked ? _recordPage(row, offline) : null;
    final title =
        row['label'] ??
        _balanceLabels[row['metric']] ??
        row['event_type'] ??
        row['bucket'] ??
        row['status'] ??
        row['currency'] ??
        'Details';
    final amount = row['amount'] ?? row['cash_received'] ?? row['balance'];
    return Card(
      child: ExpansionTile(
        title: Text(_display(title)),
        subtitle: amount == null
            ? null
            : Text('${row['currency'] ?? ''} $amount'.trim()),
        children: [
          for (final field in row.entries)
            if (!const {
                  'id',
                  'label',
                  'href',
                  'metric',
                  'amount',
                }.contains(field.key) &&
                field.value != null)
              ListTile(
                title: Text(_label(field.key)),
                subtitle: Text(_display(field.value)),
              ),
          if (page != null)
            ListTile(
              title: const Text('Open record'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.of(
                context,
              ).push(MaterialPageRoute<void>(builder: (_) => page)),
            ),
          if (reviewInvoices != null)
            ListTile(
              title: const Text('View matching invoices'),
              trailing: const Icon(Icons.chevron_right),
              onTap: reviewInvoices,
            ),
          if (collectionAccess != null &&
              (!offline || row.containsKey('commitment_id')) &&
              (SalesCollectionPlanDialog.minorUnits('${row['balance']}') ?? 0) >
                  0)
            ListTile(
              title: const Text('Plan collection'),
              leading: const Icon(Icons.event_available_outlined),
              onTap: () =>
                  _planCollection(row, collectionAccess, offline: offline),
            ),
        ],
      ),
    );
  }

  List<Widget> _sectionBody(
    Json record,
    bool offline, {
    required String? section,
    Json? collectionAccess,
  }) {
    final records = _rows(record['rows']);
    final metrics = record['metrics'] as Json? ?? {};
    final series = _rows(record['series']);
    final context = record['context'] as Json? ?? {};
    final drilling = section == 'summary' && _invoiceDrill != null;
    final recordCards = [
      if (records.isNotEmpty)
        Text(
          '${records.length} shown of ${record['total_rows'] ?? records.length} matching records',
        ),
      for (final row in records)
        _dataCard(
          row,
          linked: true,
          offline: offline,
          collectionAccess: collectionAccess,
        ),
      if (records.isEmpty &&
          (drilling || (series.isEmpty && section != 'events')))
        const SuiteNotice(
          'No matching records.',
          icon: Icons.search_off_rounded,
          hint: 'Try a different search or filter.',
        ),
    ];
    return [
      if (offline)
        const ListTile(
          leading: Icon(Icons.history),
          title: Text('Saved dashboard results'),
        ),
      if (context['end_date'] != null)
        Text(
          '${context['start_date'] ?? 'All time'} through ${context['end_date']}',
        ),
      if (drilling) ...recordCards,
      if (section == 'events')
        SalesDashboardEventChart(events: series.toList())
      else
        for (final item in series)
          _dataCard(
            item,
            offline: offline,
            reviewInvoices:
                section == 'summary' &&
                    item['metric'] is String &&
                    item['currency'] is String
                ? () => setState(() {
                    _invoiceDrill = (
                      metric: item['metric'] as String,
                      currency: item['currency'] as String,
                    );
                    _reloadSection();
                  })
                : null,
          ),
      for (final metric in metrics.entries)
        if (metric.value is List) ...[
          Text(
            _label(metric.key),
            style: Theme.of(this.context).textTheme.titleMedium,
          ),
          for (final item in _rows(metric.value))
            if (item['values'] is List) ...[
              Text(_display(item['type'])),
              for (final value in _rows(item['values']))
                _dataCard(value, offline: offline),
            ] else
              _dataCard(item, offline: offline),
        ] else if (metric.value != null && metric.value is! Map)
          RecordField(_label(metric.key), _display(metric.value)),
      if (!drilling) ...recordCards,
      for (final note
          in (record['notes'] as List? ?? const []).whereType<String>())
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Text(note),
        ),
    ];
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<_DashboardResult>(
    future: _context,
    builder: (context, authorization) {
      final access = authorization.data?.record;
      final allowed = _allowed(access);
      final section = allowed.contains(_selected)
          ? _selected
          : allowed.firstOrNull;
      return Scaffold(
        appBar: workspaceBar(
          SuiteArea.sales,
          title: const Text('Sales dashboard'),
          actions: [
            IconButton(
              onPressed: access == null ? null : () => _editFilters(access),
              tooltip: 'Reporting filters',
              icon: const Icon(Icons.tune),
            ),
            IconButton(
              onPressed: _refresh,
              tooltip: 'Refresh dashboard',
              icon: const Icon(Icons.refresh),
            ),
            if (access?['can_plan'] == true && _drafts != null)
              IconButton(
                onPressed: _showDrafts,
                tooltip: 'Saved payment promises',
                icon: const Icon(Icons.save_outlined),
              ),
          ],
        ),
        body: FutureBuilder<_DashboardResult>(
          future: _section,
          builder: (context, snapshot) {
            final loading = snapshot.connectionState != ConnectionState.done;
            final data = snapshot.data;
            final report = loading ? _savedSection : data?.record;
            return ListView(
              padding: const EdgeInsets.all(16),
              children: [
                if (section != null)
                  DropdownButtonFormField<String>(
                    borderRadius: menuCorners,
                    menuMaxHeight: 360,
                    icon: const MenuChevron(),
                    key: ValueKey(section),
                    initialValue: section,
                    isExpanded: true,
                    decoration: const InputDecoration(
                      labelText: 'Report section',
                    ),
                    items: [
                      for (final entry in allowed)
                        DropdownMenuItem(
                          value: entry,
                          child: Text(
                            _titles[entry]!,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                    ],
                    onChanged: (value) => setState(() {
                      _selected = value;
                      _invoiceDrill = null;
                      _reloadSection();
                    }),
                  ),
                Card(
                  child: ListTile(
                    leading: const Icon(Icons.date_range_rounded),
                    trailing: access == null
                        ? null
                        : const Icon(Icons.keyboard_arrow_down_rounded),
                    onTap: access == null ? null : () => _editFilters(access),
                    title: Text(_periods[_filters['period']]!),
                    subtitle: _filters['period'] == 'custom'
                        ? Text(
                            '${_filters['start_date']} to ${_filters['end_date']}',
                          )
                        : null,
                  ),
                ),
                if (section == 'summary' && _invoiceDrill != null)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: InputChip(
                      label: Text(
                        '${_label(_invoiceDrill!.metric)} · ${_invoiceDrill!.currency}',
                      ),
                      deleteButtonTooltipMessage: 'Clear invoice drill-down',
                      onDeleted: () => setState(() {
                        _invoiceDrill = null;
                        _reloadSection();
                      }),
                    ),
                  ),
                if (_scopeFields.keys.any(_filters.containsKey))
                  Wrap(
                    spacing: 8,
                    children: [
                      for (final field in _scopeFields.entries)
                        if (_filters[field.key] case final int id)
                          Chip(
                            label: Text(
                              '${field.value.$1}: ${_rows(access?[field.value.$2]).where((row) => row['id'] == id).firstOrNull?['name'] ?? id}',
                            ),
                          ),
                    ],
                  ),
                if (loading) const LinearProgressIndicator(),
                if (!loading && snapshot.hasError)
                  SuiteNotice('${snapshot.error}',icon:Icons.info_outline)
                else if (report != null)
                  ..._sectionBody(
                    report,
                    loading || data?.live == false,
                    section: section,
                    collectionAccess:
                        !loading &&
                            authorization.connectionState ==
                                ConnectionState.done &&
                            (data?.live == true || _drafts != null) &&
                            access?['can_plan'] == true &&
                            section == 'collections'
                        ? access
                        : null,
                  )
                else if (!loading)
                  SuiteNotice(
                    section == null && authorization.data?.live == true
                        ? 'No dashboard sections are available.'
                        : 'No saved dashboard results for this report.',
                    icon: Icons.analytics_outlined,
                    hint: section == null && authorization.data?.live == true
                        ? null
                        : 'Connect to refresh this reporting period.',
                    action: TextButton.icon(
                      onPressed: _refresh,
                      icon: const Icon(Icons.refresh),
                      label: const Text('Refresh report'),
                    ),
                  ),
              ],
            );
          },
        ),
      );
    },
  );
}
