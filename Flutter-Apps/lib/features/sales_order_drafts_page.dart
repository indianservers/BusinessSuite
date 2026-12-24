import 'dart:async';

import 'package:flutter/material.dart';
import '../workspace_ui.dart';
import 'package:uuid/uuid.dart';

import '../core/api_client.dart';
import '../core/models.dart';
import '../core/sales_order_drafts.dart';
import '../core/suite_read_cache.dart';

class NewSalesOrderPage extends StatefulWidget {
  const NewSalesOrderPage({
    super.key,
    required this.api,
    this.drafts,
    this.offline = false,
    this.rejectedDraft,
  });
  final ApiClient api;
  final SalesOrderDrafts? drafts;
  final bool offline;
  final Json? rejectedDraft;

  @override
  State<NewSalesOrderPage> createState() => _NewSalesOrderPageState();
}

class _NewSalesOrderPageState extends State<NewSalesOrderPage> {
  final _form = GlobalKey<FormState>();
  final _operation = const Uuid().v4();
  late final _previous = widget.rejectedDraft?['payload'] as Json? ?? const {};
  late final _details = <String, String>{
    'currency': 'INR',
    for (final key in [
      'title',
      'currency',
      'terms',
      'expected_start_date',
      'expected_end_date',
    ])
      if (_previous[key] case final String value) key: value,
  };
  late final _lines = <Map<String, String>>[
    for (final line in (_previous['lines'] as List? ?? []).whereType<Json>())
      {
        for (final entry in line.entries)
          if (entry.value != null) entry.key: '${entry.value}',
      },
  ]..removeWhere((line) => line.isEmpty);
  bool _saving = false;
  String? _error;
  late String? _branch = widget.rejectedDraft?['branch'] as String?;
  String? _branchName;
  late Json? _customer = _previous['customer_id'] is int
      ? {
          'id': _previous['customer_id'],
          'name':
              widget.rejectedDraft?['customer_name'] ??
              'Customer #${_previous['customer_id']}',
        }
      : null;

  @override
  void initState() {
    super.initState();
    if (_lines.isEmpty) _lines.add({'quantity': '1'});
  }

  Future<void> _chooseCustomer() async {
    final customer = await showDialog<Json>(
      context: context,
      builder: (_) => SalesRecordPicker(
        api: widget.api,
        drafts: widget.drafts,
        offline: widget.offline,
        orderBranch: _branch,
      ),
    );
    if (mounted && customer != null) setState(() => _customer = customer);
  }

  Future<void> _chooseBranch(SalesOrderDrafts drafts) async {
    final session = widget.api.sessionRevision;
    final linked =
        _customer != null || _lines.any((line) => line['product_id'] != null);
    final branches = drafts.writableBranches(
      widget.api,
      offline: widget.offline,
    );
    final selected = await showDialog<Json>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Choose order branch'),
        content: SizedBox(
          width: 360,
          child: FutureBuilder(
            future: branches,
            builder: (context, snapshot) {
              if (session != widget.api.sessionRevision) {
                return const Text('Sign in again to choose a branch.');
              }
              if (snapshot.hasError) return Text('${snapshot.error}');
              if (!snapshot.hasData) return const LinearProgressIndicator();
              final rows = snapshot.requireData;
              return SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (rows.isEmpty)
                      const Text('No writable branches available.'),
                    if (linked)
                      const Text(
                        'Changing branch clears the selected customer and products.',
                      ),
                    for (final row in rows)
                      ListTile(
                        title: Text('${row['name']}'),
                        selected: '${row['id']}' == _branch,
                        onTap: () => Navigator.pop(context, row),
                      ),
                  ],
                ),
              );
            },
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
        ],
      ),
    );
    if (!mounted || selected == null || session != widget.api.sessionRevision) {
      return;
    }
    final branch = '${selected['id']}';
    setState(() {
      _branchName = '${selected['name']}';
      if (branch == _branch) return;
      _branch = branch;
      _error = null;
      _customer = null;
      for (var index = 0; index < _lines.length; index++) {
        final line = _lines[index];
        if (line['product_id'] != null) {
          _lines[index] = {'quantity': line['quantity'] ?? '1'};
        }
      }
    });
  }

  Future<void> _chooseProduct(int index) async {
    final product = await showDialog<Json>(
      context: context,
      builder: (_) => SalesRecordPicker(
        api: widget.api,
        drafts: widget.drafts,
        offline: widget.offline,
        product: true,
        orderPicker: true,
        orderBranch: _branch,
      ),
    );
    if (!mounted || product == null) return;
    if (product['order_branch_id'] case final int branch) {
      _branch ??= '$branch';
    }
    final rate = num.tryParse('${product['sales_rate']}');
    setState(
      () => _lines[index] = {
        ..._lines[index],
        'product_id': '${product['id']}',
        'description': product['item_name'] as String,
        'item_code': product['sku'] as String? ?? '',
        'service_type': 'product',
        if (rate != null) 'unit_price': rate.toStringAsFixed(2),
      },
    );
  }

  Future<void> _save() async {
    if (_saving) return;
    final invalid = _form.currentState!.validateGranularly();
    if (invalid.isNotEmpty) {
      if (_error != null) setState(() => _error = null);
      final first = invalid.first;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !first.mounted) return;
        Scrollable.ensureVisible(
          first.context,
          alignment: .25,
          duration: MediaQuery.disableAnimationsOf(context)
              ? Duration.zero
              : const Duration(milliseconds: 220),
        );
      });
      return;
    }
    final start = _details['expected_start_date'];
    final end = _details['expected_end_date'];
    if (start != null && end != null && start.compareTo(end) > 0) {
      setState(
        () => _error = 'Expected end date must be on or after the start date.',
      );
      return;
    }
    final revision = widget.api.sessionRevision;
    final payload = <String, dynamic>{
      ..._details,
      if (_customer != null) 'customer_id': _customer!['id'],
      'currency': _details['currency']!.toUpperCase(),
      'lines': [
        for (final line in _lines)
          <String, dynamic>{
            for (final entry in line.entries)
              if (entry.value.isNotEmpty) entry.key: entry.value,
            if (line['product_id'] case final String id)
              'product_id': int.parse(id),
          },
      ],
    };
    setState(() {
      _saving = true;
      _error = null;
    });
    final drafts = widget.drafts;
    try {
      if (widget.offline && drafts != null) {
        await drafts.save(
          _operation,
          payload,
          customerName: _customer?['name'] as String?,
          branch: _branch,
          replaceRejected: widget.rejectedDraft?['operation'] as String?,
        );
      } else {
        try {
          if (drafts == null) {
            await widget.api.request(
              'POST',
              SalesOrderDrafts.endpoint,
              data: payload,
              scopeHeaders: {
                'X-Offline-Operation': _operation,
                'X-Suite-Branch': ?_branch,
              },
            );
          } else {
            await drafts.submit(
              widget.api,
              _operation,
              payload,
              branch: _branch,
            );
          }
        } on ApiFailure catch (error) {
          if (!error.connectionFailure ||
              drafts == null ||
              revision != widget.api.sessionRevision) {
            rethrow;
          }
          await drafts.save(
            _operation,
            payload,
            customerName: _customer?['name'] as String?,
            branch: _branch,
          );
        }
      }
      if (mounted && revision == widget.api.sessionRevision) {
        Navigator.pop(context, true);
      }
    } catch (error) {
      if (mounted && revision == widget.api.sessionRevision) {
        setState(() => _error = '$error');
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _chooseDate(String key, String label) async {
    final selected = await showDatePicker(
      context: context,
      helpText: label,
      initialDate: DateTime.tryParse(_details[key] ?? '') ?? DateTime.now(),
      firstDate: DateTime(2000),
      lastDate: DateTime(2100, 12, 31),
    );
    if (selected == null || !mounted) return;
    setState(() {
      _details[key] = selected.toIso8601String().split('T').first;
      _error = null;
    });
  }

  Widget _field(
    Map<String, String> values,
    String key,
    String label, {
    int? maxLength,
    bool required = true,
    int? decimals,
    bool positive = false,
  }) => TextFormField(
    enabled: !_saving,
    initialValue: values[key],
    maxLength: maxLength,
    decoration: InputDecoration(labelText: label),
    keyboardType: decimals == null
        ? TextInputType.text
        : const TextInputType.numberWithOptions(decimal: true),
    onChanged: (value) => values[key] = value.trim(),
    validator: (value) {
      final text = value?.trim() ?? '';
      if (text.isEmpty) return required ? 'Enter $label.' : null;
      if (key == 'currency' && !RegExp(r'^[A-Za-z]{3}$').hasMatch(text)) {
        return 'Enter a three-letter currency code.';
      }
      if (decimals != null) {
        final number = num.tryParse(text);
        if (!RegExp('^\\d+(\\.\\d{1,$decimals})?\$').hasMatch(text) ||
            number == null ||
            number > (key == 'quantity' ? 1000000000 : 99999999999) ||
            (positive && number <= 0)) {
          return 'Enter a valid $label.';
        }
      }
      return null;
    },
  );

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: workspaceBar(
      SuiteArea.sales,
      title: Text(
        widget.rejectedDraft == null
            ? 'New sales order'
            : 'Correct order draft',
      ),
    ),
    body: Form(
      key: _form,
      child: Column(
        children: [
          Expanded(
            child: SingleChildScrollView(
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _field(_details, 'title', 'Order title', maxLength: 220),
                  if (widget.drafts case final drafts?)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Destination branch'),
                      subtitle: Text(
                        _branchName ??
                            (_branch == null
                                ? 'Default branch'
                                : 'Branch #$_branch'),
                      ),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: _saving ? null : () => _chooseBranch(drafts),
                    ),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(
                      _customer?['name'] as String? ?? 'Choose customer',
                    ),
                    subtitle: _customer == null ? null : const Text('Customer'),
                    onTap: _saving ? null : _chooseCustomer,
                    trailing: _customer == null
                        ? const Icon(Icons.chevron_right)
                        : IconButton(
                            tooltip: 'Remove customer',
                            onPressed: _saving
                                ? null
                                : () => setState(() => _customer = null),
                            icon: const Icon(Icons.close),
                          ),
                  ),
                  _field(_details, 'currency', 'Currency', maxLength: 3),
                  _field(
                    _details,
                    'terms',
                    'Terms',
                    required: false,
                    maxLength: 4000,
                  ),
                  ExpansionTile(
                    tilePadding: EdgeInsets.zero,
                    title: const Text('Order schedule'),
                    children: [
                      for (final (key, label) in const [
                        ('expected_start_date', 'Expected start date'),
                        ('expected_end_date', 'Expected end date'),
                      ])
                        ListTile(
                          title: Text(label),
                          subtitle: Text(_details[key] ?? 'Choose date'),
                          onTap: _saving ? null : () => _chooseDate(key, label),
                          trailing: !_details.containsKey(key)
                              ? null
                              : IconButton(
                                  tooltip: 'Clear $label',
                                  onPressed: _saving
                                      ? null
                                      : () => setState(() {
                                          _details.remove(key);
                                          _error = null;
                                        }),
                                  icon: const Icon(Icons.close),
                                ),
                        ),
                    ],
                  ),
                  for (final (index, line) in _lines.indexed)
                    Column(
                      key: ObjectKey(line),
                      spacing: 10,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        ListTile(
                          contentPadding: EdgeInsets.zero,
                          title: Text('Line ${index + 1}'),
                          trailing: _lines.length > 1
                              ? IconButton(
                                  tooltip: 'Remove line',
                                  onPressed: _saving
                                      ? null
                                      : () => setState(
                                          () => _lines.removeAt(index),
                                        ),
                                  icon: const Icon(Icons.remove_circle_outline),
                                )
                              : null,
                        ),
                        _field(
                          line,
                          'description',
                          'Description',
                          maxLength: 500,
                        ),
                        TextButton(
                          onPressed: _saving
                              ? null
                              : () => _chooseProduct(index),
                          child: Text(
                            line['product_id'] == null
                                ? 'Choose product'
                                : 'Change product',
                          ),
                        ),
                        _field(
                          line,
                          'quantity',
                          'Quantity',
                          decimals: 2,
                          positive: true,
                        ),
                        _field(line, 'unit_price', 'Unit price', decimals: 2),
                        _field(
                          line,
                          'discount_amount',
                          'Discount amount',
                          decimals: 2,
                          required: false,
                        ),
                        _field(
                          line,
                          'tax_amount',
                          'Tax amount',
                          decimals: 2,
                          required: false,
                        ),
                      ],
                    ),
                  TextButton(
                    onPressed: _saving
                        ? null
                        : () => setState(() => _lines.add({'quantity': '1'})),
                    child: const Text('Add line'),
                  ),
                ],
              ),
            ),
          ),
          if (_error != null)
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 60),
              child: SingleChildScrollView(
                child: Text(
                  _error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
            ),
          SafeArea(
            top: false,
            minimum: const EdgeInsets.fromLTRB(16, 8, 16, 12),
            child: SizedBox(
              width: double.infinity,
              child: FilledButton(
                onPressed: _saving ? null : _save,
                child: Text(
                  _saving
                      ? 'Saving…'
                      : widget.offline
                      ? 'Save order draft'
                      : 'Create order',
                ),
              ),
            ),
          ),
        ],
      ),
    ),
  );
}

class SalesRecordPicker extends StatefulWidget {
  const SalesRecordPicker({
    super.key,
    required this.api,
    this.drafts,
    required this.offline,
    this.product = false,
    this.scopeHeaders = const {},
    this.activeOnly = false,
    this.batchProductId,
    this.vendor = false,
    this.purchaseCacheScope,
    this.orderPicker = false,
    this.orderBranch,
  });
  final ApiClient api;
  final SalesOrderDrafts? drafts;
  final bool offline;
  final bool product;
  final Map<String, String> scopeHeaders;
  final bool activeOnly;
  final int? batchProductId;
  final bool vendor;
  final String? purchaseCacheScope;
  final bool orderPicker;
  final String? orderBranch;

  @override
  State<SalesRecordPicker> createState() => _SalesRecordPickerState();
}

class _SalesRecordPickerState extends State<SalesRecordPicker> {
  late var _records = _load('', 1);
  String _search = '';
  String _submittedSearch = '';
  int _page = 1;
  bool get _batch => widget.batchProductId != null;
  bool get _paged => _batch || widget.activeOnly || widget.vendor;
  String get _kind => _batch
      ? 'batch'
      : widget.vendor
      ? 'vendor'
      : widget.product
      ? 'product'
      : 'customer';
  String get _nameField => _batch
      ? 'batch_number'
      : widget.product
      ? 'item_name'
      : 'name';

  bool _selectable(Json row) => !widget.activeOnly || row['active'] != false;

  Future<({List<Json> rows, bool next})> _load(String search, int page) async {
    final scope = widget.purchaseCacheScope;
    final cache = scope == null ? null : '$scope:$_kind';
    if (widget.offline && cache != null) {
      final saved = await SuiteReadCache.read(cache) ?? [];
      final term = search.toLowerCase();
      return (
        rows: saved
            .where(_selectable)
            .where(
              (row) =>
                  "${row[_nameField]} ${row['sku'] ?? ''} ${row['barcode'] ?? ''}"
                      .toLowerCase()
                      .contains(term),
            )
            .toList(),
        next: false,
      );
    }
    final drafts = widget.drafts;
    if (drafts != null &&
        widget.product &&
        widget.offline &&
        !widget.orderPicker) {
      final rows = await drafts.savedInventoryProducts(widget.api, search);
      return (rows: rows.where(_selectable).toList(), next: false);
    }
    if (drafts != null) {
      final rows = widget.product
          ? await drafts.products(
              widget.api,
              search,
              offline: widget.offline,
              branch: widget.orderBranch,
            )
          : await drafts.customers(
              widget.api,
              search,
              offline: widget.offline,
              branch: widget.orderBranch,
            );
      return (rows: rows.where(_selectable).toList(), next: false);
    }
    final revision = widget.api.sessionRevision;
    final data =
        await widget.api.request(
              'GET',
              _batch
                  ? '/srm/inventory/batches'
                  : widget.vendor
                  ? '/master-data/companies'
                  : widget.product
                  ? SalesOrderDrafts.productsEndpoint
                  : SalesOrderDrafts.customersEndpoint,
              scopeHeaders: {
                ...widget.scopeHeaders,
                if (widget.orderBranch case final String branch)
                  'X-Suite-Branch': branch,
              },
              query: _batch
                  ? {
                      'product_id': widget.batchProductId,
                      'page': page,
                      'per_page': 30,
                      if (search.isNotEmpty) 'search': search,
                    }
                  : widget.vendor
                  ? {
                      'source': 'srm',
                      'entity_kind': 'all',
                      'page': page,
                      'per_page': 50,
                      if (search.isNotEmpty) 'search': search,
                    }
                  : widget.product
                  ? {
                      'summary_only': !widget.activeOnly,
                      if (widget.orderPicker) 'for_sales_order': true,
                      'page': page,
                      'per_page': 50,
                      if (search.isNotEmpty) 'search': search,
                    }
                  : {if (search.isNotEmpty) 'q': search},
            )
            as Json;
    if (revision != widget.api.sessionRevision) {
      throw ApiFailure('Your session ended. Sign in again.', 401);
    }
    final rows = (data['items'] as List)
        .whereType<Json>()
        .where(_selectable)
        .toList();
    final total = data['total'];
    if (cache != null && rows.isNotEmpty) {
      try {
        await SuiteReadCache.write(cache, [
          for (final row in rows)
            {
              'id': row['id'],
              _nameField: row[_nameField],
              'sku': row['sku'],
              if (widget.product) 'barcode': row['barcode'],
              'active': row['active'],
            },
        ], retainRecent: 200);
      } catch (_) {
        // Live choices remain available if the device cache cannot be updated.
      }
    }
    return (
      rows: rows,
      next:
          data['has_more'] == true ||
          ((widget.activeOnly || widget.vendor) &&
              total is int &&
              page * 50 < total),
    );
  }

  void _searchRecords() {
    _submittedSearch = _search.trim();
    _selectPage(1);
  }

  void _selectPage(int page) => setState(() {
    _page = page;
    _records = _load(_submittedSearch, page);
  });

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text('Choose $_kind'),
    content: SizedBox(
      width: 360,
      height: 350,
      child: Column(
        children: [
          TextField(
            maxLength: 100,
            onChanged: (value) => _search = value,
            onSubmitted: (_) => _searchRecords(),
            textInputAction: TextInputAction.search,
            decoration: InputDecoration(
              labelText: _batch
                  ? 'Batch number'
                  : widget.vendor
                  ? 'Vendor name'
                  : widget.product
                  ? 'Product name, SKU or barcode'
                  : 'Customer name',
              counterText: '',
              suffixIcon: IconButton(
                tooltip: _batch ? 'Search batches' : 'Search ${_kind}s',
                onPressed: _searchRecords,
                icon: const Icon(Icons.search),
              ),
            ),
          ),
          Expanded(
            child: FutureBuilder<({List<Json> rows, bool next})>(
              future: _records,
              builder: (context, snapshot) {
                if (snapshot.connectionState != ConnectionState.done) {
                  return const Center(child: CircularProgressIndicator());
                }
                if (snapshot.hasError) {
                  return Center(
                    child: SuiteNotice(
                      '${snapshot.error}',
                      icon: Icons.info_outline,
                    ),
                  );
                }
                final data = snapshot.requireData;
                final rows = data.rows;
                if (rows.isEmpty && (!_paged || (_page == 1 && !data.next))) {
                  return Center(
                    child: Text(
                      'No matching ${widget.offline ? 'saved ' : ''}${_batch ? 'batches' : '${_kind}s'}',
                    ),
                  );
                }
                return ListView(
                  children: [
                    for (final row in rows)
                      if (row['id'] is int && row[_nameField] is String)
                        ListTile(
                          title: Text(row[_nameField] as String),
                          subtitle: widget.product && row['sku'] is String
                              ? Text(row['sku'] as String)
                              : null,
                          onTap: () => Navigator.pop(context, row),
                        ),
                    if (_paged && (_page > 1 || data.next))
                      Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          TextButton(
                            onPressed: _page > 1
                                ? () => _selectPage(_page - 1)
                                : null,
                            child: const Text('Previous'),
                          ),
                          TextButton(
                            onPressed: data.next
                                ? () => _selectPage(_page + 1)
                                : null,
                            child: const Text('Next'),
                          ),
                        ],
                      ),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
    ],
  );
}

class SalesOrderDraftsPage extends StatefulWidget {
  const SalesOrderDraftsPage({
    super.key,
    required this.api,
    required this.drafts,
    this.onSynced,
    this.correctPurchaseDraft,
    this.editGstDraft,
  });
  final ApiClient api;
  final SalesOrderDrafts drafts;
  final VoidCallback? onSynced;
  final Widget Function(Json draft)? correctPurchaseDraft;
  final Future<void> Function(BuildContext context, Json draft)? editGstDraft;

  @override
  State<SalesOrderDraftsPage> createState() => _SalesOrderDraftsPageState();
}

class _SalesOrderDraftsPageState extends State<SalesOrderDraftsPage> {
  late Future<List<Json>> _entries = widget.drafts.entries();
  bool _syncing = false;
  late final StreamSubscription<String> _changes;

  @override
  void initState() {
    super.initState();
    _changes = widget.drafts.changes.listen((_) {
      if (mounted && !_syncing) {
        setState(() {
          _entries = widget.drafts.entries();
        });
      }
    });
  }

  @override
  void dispose() {
    _changes.cancel();
    super.dispose();
  }

  Future<void> _correct(Json draft) async {
    if (widget.drafts.gst) {
      await widget.editGstDraft?.call(context, draft);
      return;
    }
    await Navigator.of(context).push<Object?>(
      MaterialPageRoute<Object?>(
        builder: (_) =>
            widget.correctPurchaseDraft?.call(draft) ??
            NewSalesOrderPage(
              api: widget.api,
              drafts: widget.drafts,
              offline: true,
              rejectedDraft: draft,
            ),
      ),
    );
  }

  Future<void> _discard(String operation) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Discard saved order draft?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Keep'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Discard'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      await widget.drafts.discard(operation);
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('$error')));
      }
    }
  }

  Future<void> _sync() async {
    setState(() => _syncing = true);
    var uploaded = false;
    try {
      await widget.drafts.sync(widget.api, onUploaded: () => uploaded = true);
      if (uploaded && mounted) widget.onSynced?.call();
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('$error')));
      }
    } finally {
      if (mounted) {
        setState(() {
          _entries = widget.drafts.entries();
          _syncing = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: workspaceBar(
      SuiteArea.sales,
      title: Text(
        widget.drafts.gst
            ? 'Saved GST drafts'
            : widget.drafts.purchase
            ? 'Purchase order drafts'
            : 'Sales order drafts',
      ),
    ),
    body: FutureBuilder<List<Json>>(
      future: _entries,
      builder: (context, snapshot) {
        if (_syncing || snapshot.connectionState != ConnectionState.done) {
          return const Center(child: CircularProgressIndicator());
        }
        if (snapshot.hasError)
          return Center(
            child: SuiteNotice('${snapshot.error}', icon: Icons.info_outline),
          );
        final rows = snapshot.requireData;
        if (rows.isEmpty) {
          return Center(
            child: SuiteNotice(
              widget.drafts.gst
                  ? 'No saved GST drafts'
                  : 'No saved order drafts',
              icon: Icons.drafts_outlined,
            ),
          );
        }
        return ListView(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
              child: FilledButton.icon(
                onPressed: _sync,
                icon: const Icon(Icons.sync),
                label: Text(
                  widget.drafts.gst ? 'Sync GST drafts' : 'Sync order drafts',
                ),
              ),
            ),
            for (final row in rows)
              ListTile(
                title: Text(
                  '${row['payload']['title'] ?? row['payload']['vendor_name'] ?? (widget.drafts.gst ? 'GST invoice' : 'Purchase order')}',
                ),
                subtitle: Text(
                  [
                    row['customer_name'],
                    row['error'] ?? 'Awaiting sync',
                  ].whereType<String>().join(' · '),
                ),
                onTap:
                    (widget.drafts.gst
                            ? widget.editGstDraft != null &&
                                  (row['unsent'] == true ||
                                      SalesOrderDrafts.gstDraftNeedsCorrection(
                                        row['status'],
                                      ))
                            : !widget.drafts.purchase ||
                                  widget.correctPurchaseDraft != null) &&
                        (widget.drafts.gst || row['status'] == 422)
                    ? () => _correct(row)
                    : null,
                trailing: IconButton(
                  tooltip: 'Discard order draft',
                  icon: const Icon(Icons.delete_outline),
                  onPressed: () => _discard(row['operation'] as String),
                ),
              ),
          ],
        );
      },
    ),
  );
}
