import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import '../workspace_ui.dart';
import 'package:flutter/services.dart';

import '../core/api_client.dart';
import '../core/crm_detail_snapshot.dart';
import '../core/models.dart';
import '../core/suite_pdf.dart';
import '../core/suite_read_cache.dart';

const _analysisFilterLabels = {
  'start_date': 'From',
  'end_date': 'To',
  'product_id': 'Product ID',
  'warehouse_id': 'Warehouse ID',
  'category': 'Category ID',
  'transaction_type': 'Transaction type',
};

const _movementFields = {
  'movement_date': 'Movement date',
  'movement_type': 'Movement type',
  'reference_number': 'Reference',
  'sku': 'SKU',
  'warehouse_name': 'Warehouse',
  'opening_quantity': 'Opening',
  'quantity_in': 'Quantity in',
  'quantity_out': 'Quantity out',
  'closing_quantity': 'Closing',
  'rate': 'Rate',
  'value': 'Value',
  'created_by': 'Created by',
  'posted_by': 'Posted by',
  'notes': 'Notes',
  'status': 'Status',
};

enum InventoryFinanceReport {
  overview('Inventory Overview', 'overview', {
    'sku': 'SKU',
    'warehouse_name': 'Warehouse',
    'quantity': 'Quantity',
    'stock_value': 'Stock value',
    'currency': 'Currency',
  }, analysisReport: true),
  stockLedger('Stock Ledger', 'ledger', _movementFields, analysisReport: true),
  salesMovements(
    'Sales Movement',
    'sales',
    _movementFields,
    analysisReport: true,
  ),
  purchaseMovements(
    'Purchase Movements',
    'purchases',
    _movementFields,
    analysisReport: true,
  ),
  stockAdjustments(
    'Stock Adjustments',
    'adjustments',
    _movementFields,
    analysisReport: true,
  ),
  stockTransfers(
    'Stock Transfers',
    'transfers',
    _movementFields,
    analysisReport: true,
  ),
  inventoryReconciliation('Inventory Reconciliation', 'reconciliation', {
    'issue_type': 'Issue',
    'sku': 'SKU',
    'expected_quantity': 'Expected quantity',
    'actual_quantity': 'Actual quantity',
    'quantity_difference': 'Quantity difference',
    'expected_value': 'Expected value',
    'actual_value': 'Actual value',
    'value_difference': 'Value difference',
    'investigation': 'Investigation',
  }, analysisReport: true),
  stockSummary('Detailed Stock Summary', 'summary', {
    'sku': 'SKU',
    'warehouse_name': 'Warehouse',
    'unit': 'Unit',
    'opening_quantity': 'Opening quantity',
    'purchases': 'Purchases',
    'purchase_returns': 'Purchase returns',
    'sales': 'Sales',
    'sales_returns': 'Sales returns',
    'transfers_in': 'Transfers in',
    'transfers_out': 'Transfers out',
    'adjustments_and_other': 'Adjustments and other',
    'reserved_quantity': 'Reserved quantity',
    'available_quantity': 'Available quantity',
    'quantity': 'Closing quantity',
    'stock_value': 'Stock value',
    'currency': 'Currency',
  }, analysisReport: true),
  stockAgeing('Stock Ageing by Receipt', 'aging', {
    'sku': 'SKU',
    'warehouse_name': 'Warehouse',
    'receipt_date': 'Receipt date',
    'remaining_quantity': 'Remaining quantity',
    'age_days': 'Age in days',
    'age_bucket': 'Age bucket',
  }, analysisReport: true),
  lowStock('Low Stock by Warehouse', 'reorder', {
    'sku': 'SKU',
    'warehouse_name': 'Warehouse',
    'quantity': 'Physical quantity',
    'available_quantity': 'Available quantity',
    'reserved_quantity': 'Reserved quantity',
    'reorder_level': 'Reorder level',
    'min_stock': 'Minimum stock',
  }, analysisReport: true),
  deadStock('Dead Stock by Warehouse', 'dead-stock', {
    'sku': 'SKU',
    'warehouse_name': 'Warehouse',
    'quantity': 'Quantity',
    'stock_value': 'Stock value',
    'currency': 'Currency',
    'last_sale_date': 'Last sale',
  }, analysisReport: true),
  stockExpiry('Expiry & Batches', 'expiry', {
    'sku': 'SKU',
    'batch_number': 'Batch number',
    'warehouse_id': 'Warehouse ID',
    'manufacture_date': 'Manufacture date',
    'expiry_date': 'Expiry date',
    'quantity': 'Quantity',
    'stock_value': 'Stock value',
    'currency': 'Currency',
    'days_until_expiry': 'Days until expiry',
    'status': 'Status',
  }, analysisReport: true),
  historicalValuation('Stock Valuation by Date', 'valuation', {
    'sku': 'SKU',
    'warehouse_name': 'Warehouse',
    'quantity': 'Quantity',
    'average_cost': 'Average cost',
    'stock_value': 'Stock value',
    'currency': 'Currency',
    'valuation_method': 'Valuation method',
  }, analysisReport: true),
  grossMargin('Gross Margin', 'gross-margin', {
    'sku': 'SKU',
    'revenue_status': 'Revenue attribution',
    'revenue': 'Revenue',
    'cogs': 'COGS',
    'gross_margin': 'Gross margin',
    'gross_margin_percent': 'Gross margin %',
  }),
  cogs('COGS Report', 'cogs', {
    'movement_date': 'Movement date',
    'movement_type': 'Movement type',
    'cogs_value': 'COGS',
    'voucher_posted': 'Voucher posted',
    'status': 'Status',
  }),
  hsn('HSN Summary', 'hsn-summary', {
    'items': 'Items',
    'quantity': 'Quantity',
    'stock_value': 'Stock value',
  }),
  glReconciliation(
    'GL Reconciliation',
    'gl',
    {},
    reconciliation: true,
    metrics: {
      'status': 'Status',
      'inventory_ledger_id': 'Inventory ledger',
      'stock_valuation': 'Stock valuation',
      'ledger_balance': 'Ledger balance',
      'difference': 'Difference',
    },
  ),
  grniReconciliation(
    'GRNI Reconciliation',
    'grni',
    {
      'reference_number': 'Reference',
      'grni_value': 'Receipt value',
      'purchase_bill_status': 'Purchase bill',
      'status': 'Status',
    },
    reconciliation: true,
    metrics: {
      'status': 'Status',
      'grni_outstanding': 'Goods received, not invoiced',
      'total': 'Unbilled receipts',
    },
  ),
  cogsReconciliation(
    'COGS Reconciliation',
    'cogs',
    {
      'stock_issue_value': 'Stock issue value',
      'cogs_posted': 'Cost posted',
      'difference': 'Difference',
      'status': 'Status',
    },
    reconciliation: true,
    metrics: {
      'status': 'Status',
      'stock_issue_value': 'Stock issue value',
      'cogs_posted': 'Cost posted',
      'difference': 'Difference',
    },
  ),
  gstReconciliation(
    'GST Reconciliation',
    'gst',
    {
      'hsn_code': 'HSN code',
      'gst_rate_id': 'GST rate',
      'gst_rate_configured': 'GST rate configured',
      'gst_register_lines': 'GST register lines',
      'status': 'Status',
    },
    reconciliation: true,
    metrics: {'total': 'Stock items', 'exceptions': 'Missing mappings'},
  ),
  salesReconciliation(
    'Sales Reconciliation',
    'srm',
    {},
    reconciliation: true,
    metrics: {
      'srm_sales_orders': 'Sales orders',
      'srm_invoices': 'Invoices',
      'inventory_reservations': 'Reservations',
      'posted_inventory_movements': 'Posted movements',
    },
  ),
  stockGroups(
    'Stock Groups',
    'stock-groups',
    {
      'group_code': 'Group code',
      'parent_group_id': 'Parent group ID',
      'active': 'Active',
    },
    metrics: {'total': 'Stock groups'},
  ),
  units(
    'Units',
    'units',
    {
      'unit_code': 'Unit code',
      'symbol': 'Symbol',
      'decimal_allowed': 'Decimals allowed',
      'active': 'Active',
    },
    metrics: {'total': 'Units'},
  ),
  stockAudit(
    'Stock Movement Audit',
    'audit',
    {
      'record_type': 'Record type',
      'record_id': 'Record ID',
      'performed_at': 'Recorded at',
    },
    metrics: {'total': 'Audit entries'},
  );

  const InventoryFinanceReport(
    this.title,
    this.slug,
    this.fields, {
    this.reconciliation = false,
    this.analysisReport = false,
    this.metrics = const {},
  });
  final String title, slug;
  final Map<String, String> fields;
  final Map<String, String> metrics;
  final bool reconciliation;
  final bool analysisReport;
  bool get supportsTransactionType => switch (this) {
    stockLedger ||
    salesMovements ||
    purchaseMovements ||
    stockAdjustments ||
    stockTransfers => true,
    _ => false,
  };

  String get endpoint => switch (this) {
    _ when analysisReport => '/srm/inventory/reports',
    stockAudit => '/fam/inventory/audit',
    stockGroups || units => '/fam/inventory/$slug',
    _ =>
      '/fam/inventory/${reconciliation ? 'reconciliation' : 'reports'}/$slug',
  };
  String get labelField => switch (this) {
    overview ||
    inventoryReconciliation ||
    stockSummary ||
    historicalValuation ||
    stockAgeing ||
    lowStock ||
    deadStock ||
    stockExpiry => 'item_name',
    grossMargin => 'item_name',
    stockLedger ||
    salesMovements ||
    purchaseMovements ||
    stockAdjustments ||
    stockTransfers => 'movement_number',
    cogs || grniReconciliation || cogsReconciliation => 'movement_number',
    hsn => 'hsn_code',
    glReconciliation => 'inventory_ledger_id',
    gstReconciliation => 'sku',
    salesReconciliation => 'id',
    stockGroups => 'group_name',
    units => 'unit_name',
    stockAudit => 'action',
  };
  bool get hasRows => this != glReconciliation && this != salesReconciliation;
}

class InventoryFinanceReportPage extends StatefulWidget {
  const InventoryFinanceReportPage({
    super.key,
    required this.api,
    required this.report,
    required this.scopeHeaders,
    required this.cacheScope,
    required this.offline,
    this.initialFilters = const {},
    this.initialSearch = '',
    this.movementId,
    this.financeAnalysis = false,
    this.canCreateMaster = false,
    this.canEditMaster = false,
    this.canRetireMaster = false,
  });

  final ApiClient api;
  final InventoryFinanceReport report;
  final Map<String, String> scopeHeaders;
  final String? cacheScope;
  final bool offline;
  final Map<String, String> initialFilters;
  final String initialSearch;
  final int? movementId;
  final bool financeAnalysis;
  final bool canCreateMaster, canEditMaster;
  final bool canRetireMaster;

  @override
  State<InventoryFinanceReportPage> createState() =>
      _InventoryFinanceReportPageState();
}

class _InventoryFinanceReportPageState
    extends State<InventoryFinanceReportPage> {
  bool get _stockGroups => widget.report == InventoryFinanceReport.stockGroups;
  bool get _inventoryMaster =>
      _stockGroups || widget.report == InventoryFinanceReport.units;
  bool _retiring = false;
  Json? _cached;
  int _request = 0;
  int _pageSize = 25;
  int _page = 1;
  late String _search = widget.initialSearch;
  late Map<String, String> _filters = _orderedFilters(widget.initialFilters);
  late bool _offline = widget.offline;
  bool _exporting = false;
  bool get _analysis => widget.report.analysisReport;
  Map<String, String> _orderedFilters(Map<String, String> filters) => {
    for (final key in _analysisFilterLabels.keys)
      if (key != 'transaction_type' || widget.report.supportsTransactionType)
        if (filters[key] case final String value when value.isNotEmpty)
          key: value,
  };
  String get _endpoint => _analysis && widget.financeAnalysis
      ? '/fam/inventory/reports'
      : widget.report.endpoint;
  late var _report = _load(offline: widget.offline);

  Iterable<Json> _rows(Json? data) =>
      (data?['items'] as List? ?? const []).whereType<Json>();

  Json get _analysisQuery => {
    'report': widget.report.slug,
    if (widget.financeAnalysis) 'analysis': true,
    'page': _page,
    'per_page': _pageSize,
    if (_search.isNotEmpty) 'search': _search,
    ..._filters,
    if (widget.movementId case final int id) 'movement_id': id,
  };

  Future<({Json? record, bool live})> _load({
    bool offline = false,
    bool refresh = false,
  }) {
    final request = ++_request;
    _cached = null;
    final scope = widget.cacheScope;
    final movement = widget.movementId == null
        ? ''
        : ':movement:${widget.movementId}';
    final ledgerScope =
        '$scope:${widget.report.slug}$movement:$_page:${Uri.encodeComponent(_search)}';
    final result = loadCrmDetail(
      api: widget.api,
      path: _endpoint,
      scope: scope == null || !_analysis
          ? scope
          : _filters.isEmpty && _pageSize == 25
          ? ledgerScope
          : '$ledgerScope:$_pageSize:${Uri.encodeComponent(jsonEncode(_filters))}',
      headers: widget.scopeHeaders,
      offline: offline,
      reuseFresh:
          !refresh &&
          (_analysis ||
              widget.report == InventoryFinanceReport.stockGroups ||
              widget.report == InventoryFinanceReport.units),
      clearDeniedSnapshots: !_analysis || scope == null
          ? null
          : () => SuiteReadCache.clearInventoryReportSnapshots(
              '$scope:${widget.report.slug}',
              _endpoint,
              widget.scopeHeaders['X-Suite-Branch'] ?? '',
            ),
      onUnavailable: () {
        if (mounted && request == _request) setState(() => _offline = true);
      },
      query: _analysis ? _analysisQuery : const {},
      onCached: (saved) {
        if (mounted && request == _request) {
          setState(() => _cached = saved);
        }
      },
      project: (data) => {
        '_saved_at': DateTime.now().toUtc().toIso8601String(),
        if (_analysis) 'total': data['total'],
        if (_analysis) 'as_of': data['as_of'],
        if (_analysis) 'warnings': data['warnings'],
        if (_analysis) 'limitations': data['limitations'],
        if (_analysis) 'supported': data['supported'],
        if (widget.report == InventoryFinanceReport.overview) ...{
          'total_products': data['total_products'],
          'totals_by_currency': data['totals_by_currency'],
          'trends': data['trends'],
        },
        'currency': _currency(data),
        'total_cogs': data['total_cogs'],
        'duplicate_deduction_guard': data['duplicate_deduction_guard'],
        for (final key in widget.report.metrics.keys) key: data[key],
        'items': [
          for (final row in _rows(data))
            {
              for (final key in [
                widget.report.labelField,
                ...widget.report.fields.keys,
                if (_inventoryMaster) 'id',
                if (_analysis) ...['movement_id', 'product_id', 'warehouse_id'],
              ])
                key: row[key],
            },
        ],
      },
    );
    result.ignore(); // The FutureBuilder observes the same future on repaint.
    return result;
  }

  Future<void> _exportLedger(String format) async {
    if (_exporting || _offline) return;
    final api = widget.api;
    final revision = api.sessionRevision;
    final path = _endpoint;
    final headers = widget.scopeHeaders;
    final query = {..._analysisQuery, 'export_format': format};
    setState(() => _exporting = true);
    try {
      final bytes = format == 'pdf'
          ? await fetchSuitePdf(api, path, query: query, scopeHeaders: headers)
          : await _fetchLedgerSpreadsheet(api, path, query, headers);
      if (!mounted || revision != api.sessionRevision) return;
      final saved = await FilePicker.saveFile(
        fileName:
            'inventory-${widget.financeAnalysis ? 'fam' : 'srm'}-${widget.report.slug}.$format',
        bytes: bytes,
        mimeType: format == 'pdf'
            ? 'application/pdf'
            : 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
      );
      if (mounted && saved != null && revision == api.sessionRevision) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Inventory report export saved.')),
        );
      }
    } catch (error) {
      if (mounted && revision == api.sessionRevision) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('$error')));
      }
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  Future<Uint8List> _fetchLedgerSpreadsheet(
    ApiClient api,
    String path,
    Json query,
    Map<String, String> headers,
  ) async {
    final response =
        await api.request(
              'GET',
              path,
              query: query,
              scopeHeaders: headers,
              responseType: ResponseType.bytes,
              returnResponse: true,
            )
            as Response;
    final data = response.data;
    if (response.statusCode != 200 ||
        data is! List<int> ||
        data.length < 4 ||
        data[0] != 0x50 ||
        data[1] != 0x4b ||
        data[2] != 3 ||
        data[3] != 4) {
      throw ApiFailure('The server did not return a spreadsheet.');
    }
    return Uint8List.fromList(data);
  }

  void _openAnalysis({
    int? movementId,
    int? productId,
    Object? warehouseId,
    String? date,
    InventoryFinanceReport report = InventoryFinanceReport.stockLedger,
  }) {
    final filters = {..._filters};
    if (productId != null) {
      filters.remove('transaction_type');
      filters['product_id'] = '$productId';
      if (warehouseId is int) filters['warehouse_id'] = '$warehouseId';
    }
    if (date != null) {
      filters['start_date'] = date;
      filters['end_date'] = date;
    }
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => InventoryFinanceReportPage(
          api: widget.api,
          report: report,
          scopeHeaders: widget.scopeHeaders,
          cacheScope: widget.cacheScope,
          offline: _offline,
          initialFilters: filters,
          initialSearch: _search,
          movementId: movementId,
          financeAnalysis: widget.financeAnalysis,
        ),
      ),
    );
  }

  void _changePage(
    int page, {
    String? search,
    int? pageSize,
    Map<String, String>? filters,
  }) {
    setState(() {
      _page = page;
      if (search != null) _search = search.trim();
      if (pageSize != null) _pageSize = pageSize;
      if (filters != null) _filters = _orderedFilters(filters);
      _report = _load(offline: _offline);
    });
  }

  Future<void> _editFilters() async {
    final filters = await showModalBottomSheet<Map<String, String>>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => _LedgerFilters(
        values: _filters,
        supportsTransactionType: widget.report.supportsTransactionType,
      ),
    );
    if (mounted && filters != null) _changePage(1, filters: filters);
  }

  String _value(Object value) => switch (value) {
    true => 'Yes',
    false => 'No',
    _ => '$value',
  };

  Object? _currency(Json? data) {
    final attribution = data?['attribution'];
    return data?['currency'] ??
        (attribution is Json ? attribution['currency'] : null);
  }

  String _metric(String key, Object? value, Json? data) {
    if (value == null) return 'Not available';
    if (const {
      'stock_valuation',
      'ledger_balance',
      'difference',
      'grni_outstanding',
      'grni_value',
      'stock_issue_value',
      'cogs_posted',
    }.contains(key)) {
      final currency = _currency(data);
      return currency is String && currency.isNotEmpty
          ? '$currency ${_value(value)}'
          : 'Currency unavailable';
    }
    return _value(value);
  }

  Future<void> _editInventoryMaster(List<Json> rows, [Json? existing]) async {
    final id = existing?['id'];
    final group = _stockGroups;
    final codeField = group ? 'group_code' : 'unit_code';
    final nameField = group ? 'group_name' : 'unit_name';
    var code = existing?[codeField]?.toString() ?? '';
    var name = existing?[nameField]?.toString() ?? '';
    var symbol = existing?['symbol']?.toString() ?? '';
    var decimals = existing?['decimal_allowed'] != false;
    int? parent = existing?['parent_group_id'] as int?;
    final parents = rows
        .where((row) => row['id'] is int && row['id'] != id)
        .toList();
    final revision = widget.api.sessionRevision;
    var saving = false;
    String? error;
    final form = GlobalKey<FormState>();
    final changed = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (context) => StatefulBuilder(
        builder: (context, update) => PopScope(
          canPop: !saving,
          child: AlertDialog(
            title: Text(
              "${existing == null ? 'New' : 'Edit'} ${group ? 'stock group' : 'unit'}",
            ),
            content: Form(
              key: form,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextFormField(
                      initialValue: code,
                      maxLength: group ? 80 : 40,
                      enabled: !saving,
                      decoration: const InputDecoration(labelText: 'Code'),
                      onChanged: (value) => code = value.trim(),
                      validator: (value) =>
                          code.isEmpty ? 'Enter a code' : null,
                    ),
                    TextFormField(
                      initialValue: name,
                      maxLength: group ? 180 : 120,
                      enabled: !saving,
                      decoration: const InputDecoration(labelText: 'Name'),
                      onChanged: (value) => name = value.trim(),
                      validator: (value) =>
                          name.isEmpty ? 'Enter a name' : null,
                    ),
                    if (group)
                      DropdownButtonFormField<int>(
                        borderRadius: menuCorners,
                        menuMaxHeight: 360,
                        icon: const MenuChevron(),
                        initialValue: parent,
                        isExpanded: true,
                        decoration: const InputDecoration(
                          labelText: 'Parent group',
                        ),
                        items: [
                          const DropdownMenuItem(
                            value: null,
                            child: Text('No parent'),
                          ),
                          if (parent != null &&
                              !parents.any((row) => row['id'] == parent))
                            DropdownMenuItem(
                              value: parent,
                              child: Text('Group #$parent'),
                            ),
                          for (final row in parents)
                            DropdownMenuItem(
                              value: row['id'] as int,
                              child: Text('${row['group_name']}'),
                            ),
                        ],
                        onChanged: saving
                            ? null
                            : (value) => update(() => parent = value),
                      )
                    else ...[
                      TextFormField(
                        initialValue: symbol,
                        enabled: !saving,
                        decoration: const InputDecoration(labelText: 'Symbol'),
                        onChanged: (value) => symbol = value.trim(),
                        validator: (_) => symbol.runes.length > 20
                            ? 'Use 20 characters or fewer'
                            : null,
                      ),
                      SwitchListTile(
                        title: const Text('Allow decimals'),
                        value: decimals,
                        onChanged: saving
                            ? null
                            : (value) => update(() => decimals = value),
                      ),
                    ],
                    if (error != null) Text(error!),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: saving ? null : () => Navigator.pop(context, false),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: saving
                    ? null
                    : () async {
                        if (!form.currentState!.validate() ||
                            widget.api.sessionRevision != revision) {
                          return;
                        }
                        update(() {
                          saving = true;
                          error = null;
                        });
                        try {
                          await widget.api.request(
                            id == null ? 'POST' : 'PUT',
                            '$_endpoint${id == null ? '' : '/$id'}',
                            scopeHeaders: widget.scopeHeaders,
                            data: {
                              codeField: code,
                              nameField: name,
                              if (group) 'parent_group_id': parent,
                              if (!group) ...{
                                'symbol': symbol.isEmpty ? null : symbol,
                                'decimal_allowed': decimals,
                              },
                            },
                          );
                          if (context.mounted) Navigator.pop(context, true);
                        } on ApiFailure catch (failure) {
                          if (context.mounted) {
                            update(() {
                              saving = false;
                              error = failure.message;
                            });
                          }
                        }
                      },
                child: const Text('Save'),
              ),
            ],
          ),
        ),
      ),
    );
    if (mounted && changed == true && widget.api.sessionRevision == revision) {
      setState(() {
        _report = _load(refresh: true);
      });
    }
  }

  Future<void> _retireInventoryMaster(Json row) async {
    final revision = widget.api.sessionRevision;
    final name = row[widget.report.labelField];
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Retire $name?'),
        content: const Text(
          'This removes the record from active lists and keeps its history.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Retire'),
          ),
        ],
      ),
    );
    if (!mounted ||
        confirmed != true ||
        widget.api.sessionRevision != revision) {
      return;
    }
    setState(() => _retiring = true);
    try {
      await widget.api.request(
        'DELETE',
        "$_endpoint/${row['id']}",
        scopeHeaders: widget.scopeHeaders,
      );
      if (mounted && widget.api.sessionRevision == revision) {
        setState(() {
          _report = _load(refresh: true);
        });
      }
    } on ApiFailure catch (failure) {
      if (mounted && widget.api.sessionRevision == revision) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(failure.message)));
      }
    } finally {
      if (mounted) setState(() => _retiring = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: workspaceBar(SuiteArea.stock,
      title: Text(
        widget.movementId == null ? widget.report.title : 'Stock Movement',
      ),
      actions: [
        if (_inventoryMaster && widget.canCreateMaster && !_offline)
          FutureBuilder<({Json? record, bool live})>(
            future: _report,
            builder: (context, snapshot) => IconButton(
              tooltip: _stockGroups ? 'New stock group' : 'New unit',
              icon: const Icon(Icons.add),
              onPressed: snapshot.data?.record == null
                  ? null
                  : () => _editInventoryMaster(
                      _rows(snapshot.data?.record).toList(),
                    ),
            ),
          ),
        IconButton(
          tooltip: 'Refresh report',
          onPressed: () => setState(() {
            _offline = false;
            _report = _load(refresh: true);
          }),
          icon: const Icon(Icons.refresh),
        ),
        if (_analysis)
          PopupMenuButton<String>(
            tooltip: 'Export stock ledger',
            enabled: !_offline && !_exporting,
            icon: const Icon(Icons.download),
            onSelected: _exportLedger,
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'xlsx', child: Text('Export Excel')),
              PopupMenuItem(value: 'pdf', child: Text('Export PDF')),
            ],
          ),
        if (_analysis)
          IconButton(
            tooltip: 'Stock ledger filters',
            onPressed: _editFilters,
            icon: Badge(
              isLabelVisible: _filters.isNotEmpty,
              label: Text('${_filters.length}'),
              child: const Icon(Icons.filter_list),
            ),
          ),
      ],
    ),
    body: FutureBuilder<({Json? record, bool live})>(
      future: _report,
      builder: (context, snapshot) {
        final done = snapshot.connectionState == ConnectionState.done;
        final data = done ? snapshot.data?.record : _cached;
        final rows = _rows(data).toList();
        final groupNames = <Object, String>{
          if (_stockGroups)
            for (final row in rows)
              if (row['id'] case final Object id)
                if (row['group_name'] case final String name) id: name,
        };
        return ListView.builder(
          padding: const EdgeInsets.all(12),
          itemCount: rows.length + 1,
          itemBuilder: (context, index) {
            if (index == 0) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (_analysis)
                    TextFormField(
                      initialValue: _search,
                      maxLength: 160,
                      decoration: const InputDecoration(
                        labelText: 'Search stock ledger',
                        counterText: '',
                      ),
                      textInputAction: TextInputAction.search,
                      onFieldSubmitted: (value) =>
                          _changePage(1, search: value),
                    ),
                  if (_analysis && _filters.isNotEmpty)
                    Wrap(
                      spacing: 8,
                      children: [
                        for (final filter in _filters.entries)
                          if (_analysisFilterLabels[filter.key]
                              case final String label)
                            InputChip(
                              label: Text('$label: ${filter.value}'),
                              deleteButtonTooltipMessage:
                                  'Remove $label filter',
                              onDeleted: () => _changePage(
                                1,
                                filters: {..._filters}..remove(filter.key),
                              ),
                            ),
                      ],
                    ),
                  if (snapshot.hasError) Text('${snapshot.error}'),
                  if (!done) const LinearProgressIndicator(),
                  if (done && !snapshot.hasError && snapshot.data?.live != true)
                    data == null ? const SuiteNotice('No saved report.', icon: Icons.analytics_outlined) : const Text('Saved report'),
                  if (done && _offline)
                    const Text('Offline · Refresh to reconnect'),
                  if (!done && data != null)
                    const Text('Refreshing saved report…'),
                  if (!done || snapshot.data?.live != true)
                    if (DateTime.tryParse('${data?['_saved_at']}')
                        case final DateTime saved)
                      Text(
                        'Saved ${MaterialLocalizations.of(context).formatShortDate(saved.toLocal())} '
                        '${MaterialLocalizations.of(context).formatTimeOfDay(TimeOfDay.fromDateTime(saved.toLocal()))}',
                      ),
                  if (_analysis)
                    Wrap(
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        TextButton(
                          onPressed: done && _page > 1
                              ? () => _changePage(_page - 1)
                              : null,
                          child: const Text('Previous page'),
                        ),
                        Text('Page $_page'),
                        TextButton(
                          onPressed:
                              done &&
                                  data?['total'] is num &&
                                  _page * _pageSize < (data!['total'] as num)
                              ? () => _changePage(_page + 1)
                              : null,
                          child: const Text('Next page'),
                        ),
                        DropdownButton<int>(
                          borderRadius: menuCorners,
                          menuMaxHeight: 360,
                          icon: const MenuChevron(),
                          value: _pageSize,
                          onChanged: !done
                              ? null
                              : (value) {
                                  if (value != null) {
                                    _changePage(1, pageSize: value);
                                  }
                                },
                          items: [
                            for (final size in [25, 50, 100])
                              DropdownMenuItem(
                                value: size,
                                child: Text('$size per page'),
                              ),
                          ],
                        ),
                      ],
                    ),
                  if (data?['supported'] == false)
                    const Text('This source does not support this report.')
                  else if (data != null &&
                      rows.isEmpty &&
                      widget.report.hasRows)
                    const Text('No records.'),
                  if (data?['limitations'] case final String limitations)
                    Text(limitations),
                  if (data?['total_products'] case final num products)
                    Text('Products with recorded movements: $products'),
                  if (data?['totals_by_currency'] case final List totals)
                    for (final total in totals.whereType<Json>())
                      ListTile(
                        title: Text(
                          '${total['currency'] ?? 'Unknown currency'} · ${total['stock_value'] ?? 'Value unavailable'}',
                        ),
                        subtitle: Text(
                          '${total['quantity']} base units · ${total['positions']} warehouse positions · ${total['negative_positions']} negative',
                        ),
                        trailing: TextButton(
                          onPressed: () => _openAnalysis(
                            report: InventoryFinanceReport.historicalValuation,
                          ),
                          child: const Text('Inspect valuation'),
                        ),
                      ),
                  if (data?['trends'] case final List trends)
                    if (trends.isNotEmpty)
                      ExpansionTile(
                        title: const Text('Stock movement trend'),
                        subtitle: const Text(
                          'Quantities use each item’s base unit.',
                        ),
                        children: [
                          for (final point in trends.whereType<Json>())
                            if (point['movement_date'] case final String date)
                              ListTile(
                                title: Text(date),
                                subtitle: Text(
                                  'In: ${point['quantity_in']} · Out: ${point['quantity_out']}',
                                ),
                                trailing: const Icon(Icons.chevron_right),
                                onTap: () => _openAnalysis(date: date),
                              ),
                        ],
                      ),
                  if (_analysis &&
                      widget.report != InventoryFinanceReport.stockExpiry &&
                      data?['as_of'] is String)
                    Text('Posted movements · As of ${data!['as_of']}'),
                  if (data?['warnings'] case final List warnings)
                    if (_analysis && warnings.whereType<String>().isNotEmpty)
                      ExpansionTile(
                        title: const Text('Calculation basis and limitations'),
                        children: [
                          for (final warning in warnings.whereType<String>())
                            ListTile(title: Text(warning)),
                        ],
                      ),
                  if (_currency(data) case final String currency)
                    Text('Currency: $currency'),
                  if (data?['total_cogs'] case final num total)
                    Text('Total COGS: $total'),
                  if (data != null)
                    for (final metric in widget.report.metrics.entries)
                      Text(
                        '${metric.value}: ${_metric(metric.key, data[metric.key], data)}',
                      ),
                  if (data?['duplicate_deduction_guard']
                      case final String guard)
                    Text(guard),
                ],
              );
            }
            final row = rows[index - 1];
            final movement = row['movement_id'];
            final product = row['product_id'];
            return Card(
              child: ListTile(
                trailing:
                    _inventoryMaster &&
                        (widget.canEditMaster || widget.canRetireMaster) &&
                        !_offline &&
                        row['id'] is int
                    ? Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (widget.canEditMaster)
                            IconButton(
                              tooltip: 'Edit ${row[widget.report.labelField]}',
                              icon: const Icon(Icons.edit_outlined),
                              onPressed: _retiring
                                  ? null
                                  : () => _editInventoryMaster(rows, row),
                            ),
                          if (widget.canRetireMaster)
                            IconButton(
                              tooltip:
                                  'Retire ${row[widget.report.labelField]}',
                              icon: const Icon(Icons.archive_outlined),
                              onPressed: _retiring
                                  ? null
                                  : () => _retireInventoryMaster(row),
                            ),
                        ],
                      )
                    : _analysis && widget.movementId == null && movement is int
                    ? IconButton(
                        tooltip: 'View source movement',
                        icon: const Icon(Icons.chevron_right),
                        onPressed: () => _openAnalysis(movementId: movement),
                      )
                    : _analysis &&
                          widget.report != InventoryFinanceReport.stockLedger &&
                          product is int
                    ? IconButton(
                        tooltip: 'View item ledger',
                        icon: const Icon(Icons.chevron_right),
                        onPressed: () => _openAnalysis(
                          productId: product,
                          warehouseId: row['warehouse_id'],
                        ),
                      )
                    : null,
                title: Text("${row[widget.report.labelField] ?? 'Record'}"),
                subtitle: Text(
                  [
                    for (final field in widget.report.fields.entries)
                      if (field.key == 'parent_group_id' &&
                          groupNames[row[field.key]] != null)
                        'Parent group: ${groupNames[row[field.key]]}'
                      else if (row[field.key] case final Object value)
                        '${field.value}: ${_metric(field.key, value, data)}'
                      else if (field.key == 'gross_margin' ||
                          field.key == 'gross_margin_percent' ||
                          field.key == 'reserved_quantity' ||
                          field.key == 'available_quantity')
                        '${field.value}: Not available',
                  ].join('\n'),
                ),
              ),
            );
          },
        );
      },
    ),
  );
}

class _LedgerFilters extends StatefulWidget {
  const _LedgerFilters({
    required this.values,
    required this.supportsTransactionType,
  });

  final Map<String, String> values;
  final bool supportsTransactionType;

  @override
  State<_LedgerFilters> createState() => _LedgerFiltersState();
}

class _LedgerFiltersState extends State<_LedgerFilters> {
  final _form = GlobalKey<FormState>();
  late final _values = Map<String, String>.of(widget.values);

  Iterable<MapEntry<String, String>> get _visibleFields =>
      _analysisFilterLabels.entries.where(
        (field) =>
            field.key != 'transaction_type' || widget.supportsTransactionType,
      );

  String? _validate(String key, String input) {
    final value = input.trim();
    if (value.isEmpty) return null;
    if (key.endsWith('_date')) {
      final date = DateTime.tryParse(value);
      if (date == null ||
          date.year < 1 ||
          date.toIso8601String().split('T').first != value) {
        return 'Enter a date as YYYY-MM-DD.';
      }
      final from = _values['start_date'] ?? '';
      if (key == 'end_date' && from.isNotEmpty && value.compareTo(from) < 0) {
        return 'Choose a date on or after From.';
      }
    }
    if (key.endsWith('_id') && (int.tryParse(value) ?? 0) < 1) {
      return 'Enter a positive ID.';
    }
    return null;
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.fromLTRB(
      16,
      16,
      16,
      MediaQuery.viewInsetsOf(context).bottom + 16,
    ),
    child: Form(
      key: _form,
      child: ListView(
        shrinkWrap: true,
        children: [
          Text(
            'Stock ledger filters',
            style: Theme.of(context).textTheme.titleLarge,
          ),
          for (final field in _visibleFields)
            TextFormField(
              initialValue: _values[field.key],
              decoration: InputDecoration(
                labelText: field.value,
                hintText: field.key.endsWith('_date') ? 'YYYY-MM-DD' : null,
              ),
              keyboardType: field.key.endsWith('_id')
                  ? TextInputType.number
                  : null,
              inputFormatters: [
                if (field.key.endsWith('_id'))
                  FilteringTextInputFormatter.digitsOnly,
                LengthLimitingTextInputFormatter(switch (field.key) {
                  'category' => 180,
                  'transaction_type' => 80,
                  _ => 10,
                }),
              ],
              onChanged: (value) => _values[field.key] = value.trim(),
              validator: (value) => _validate(field.key, value ?? ''),
            ),
          Wrap(
            spacing: 8,
            children: [
              OutlinedButton(
                onPressed: () =>
                    Navigator.pop(context, const <String, String>{}),
                child: const Text('Clear filters'),
              ),
              FilledButton(
                onPressed: () {
                  if (!_form.currentState!.validate()) return;
                  Navigator.pop(context, {
                    for (final field in _visibleFields)
                      if ((_values[field.key] ?? '').isNotEmpty)
                        field.key: _values[field.key]!,
                  });
                },
                child: const Text('Apply filters'),
              ),
            ],
          ),
        ],
      ),
    ),
  );
}
