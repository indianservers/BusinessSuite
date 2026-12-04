import 'package:flutter/material.dart';

import '../core/api_client.dart';
import '../core/crm_detail_snapshot.dart';
import '../core/models.dart';
import '../core/suite_read_cache.dart';
import 'inventory_sales_product_links_page.dart';

typedef _Catalog = ({String path, String name, String code});
typedef _Result = ({Json? record, bool live});

const _items = (path: '/fam/inventory/items', name: 'item_name', code: 'sku');
const _ledgers = (
  path: '/fam/ledgers',
  name: 'ledger_name',
  code: 'ledger_code',
);
const _rates = (path: '/fam/gst/rates', name: 'rate_name', code: 'tax_type');
const _costs = (path: '/fam/cost-centers', name: 'name', code: 'code');
const _warehouses = (
  path: '/fam/inventory/warehouses',
  name: 'warehouse_name',
  code: 'warehouse_code',
);
const _branches = (
  path: '/fam/branches',
  name: 'branch_name',
  code: 'branch_code',
);
const _fields = {
  'inventory_ledger_id': ('Inventory ledger', _ledgers),
  'purchase_ledger_id': ('Purchase ledger', _ledgers),
  'sales_ledger_id': ('Sales ledger', _ledgers),
  'cogs_ledger_id': ('Cost of goods sold ledger', _ledgers),
  'adjustment_gain_ledger_id': ('Adjustment gain ledger', _ledgers),
  'adjustment_loss_ledger_id': ('Adjustment loss ledger', _ledgers),
  'grni_ledger_id': ('Goods received not invoiced ledger', _ledgers),
  'gst_rate_id': ('GST rate', _rates),
  'cost_center_id': ('Cost center', _costs),
  'default_warehouse_id': ('Default warehouse', _warehouses),
};

class InventoryLedgerMappingDirectory extends StatelessWidget {
  const InventoryLedgerMappingDirectory({
    super.key,
    required this.api,
    required this.headers,
    required this.cacheScope,
    required this.offline,
    required this.canEdit,
    this.salesProduct,
    this.canLinkSalesProducts = false,
    this.canRemoveSalesProductLinks = false,
  });

  final ApiClient api;
  final Map<String, String> headers;
  final String? cacheScope;
  final bool offline;
  final bool canEdit;
  final String? salesProduct;
  final bool canLinkSalesProducts, canRemoveSalesProductLinks;

  @override
  Widget build(BuildContext context) => _MappingChoices(
    title: 'Finance stock items',
    subtitle: salesProduct == null
        ? null
        : 'Finance ledger mapping for $salesProduct',
    load: (offline) => _loadCatalog(api, headers, cacheScope, _items, offline),
    offline: offline,
    onSelected: (row, live) => Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => _InventoryLedgerMappingPage(
          api: api,
          headers: headers,
          scope: cacheScope,
          item: row['id'] as int,
          offline: !live,
          canEdit: canEdit,
          canLinkSalesProducts: canLinkSalesProducts,
          canRemoveSalesProductLinks: canRemoveSalesProductLinks,
        ),
      ),
    ),
  );
}

Future<_Result> _loadCatalog(
  ApiClient api,
  Map<String, String> headers,
  String? scope,
  _Catalog catalog,
  bool offline,
) => loadCrmDetail(
  api: api,
  path: catalog.path,
  scope: scope,
  cacheKey: scope == null
      ? null
      : '$scope:${catalog.path}:${headers['X-Suite-Branch'] ?? ''}:ledger-mapping-choices',
  headers: headers,
  offline: offline,
  decode: (value) => {
    'items': [
      for (final row in _options(value is Json ? value : {'items': value}))
        if (row['id'] is int &&
            row['active'] != false &&
            row['is_active'] != false)
          {
            'id': row['id'],
            'label': row[catalog.name] ?? row['name'] ?? '#${row['id']}',
            'code': row[catalog.code],
          },
    ],
  },
  project: (record) => record,
);

Iterable<Json> _options(Json? record) =>
    (record?['items'] as List? ?? const []).whereType<Json>();

class _MappingChoices extends StatefulWidget {
  const _MappingChoices({
    required this.title,
    required this.load,
    required this.offline,
    required this.onSelected,
    this.subtitle,
    this.clear,
  });
  final String title;
  final String? subtitle;
  final Future<_Result> Function(bool offline) load;
  final bool offline;
  final void Function(Json row, bool live) onSelected;
  final VoidCallback? clear;

  @override
  State<_MappingChoices> createState() => _MappingChoicesState();
}

class _MappingChoicesState extends State<_MappingChoices> {
  late var _choices = widget.load(widget.offline);
  String _search = '';

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(widget.title),
      actions: [
        IconButton(
          tooltip: 'Refresh choices',
          onPressed: () => setState(() => _choices = widget.load(false)),
          icon: const Icon(Icons.refresh),
        ),
      ],
    ),
    body: FutureBuilder<_Result>(
      future: _choices,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const Center(child: CircularProgressIndicator());
        }
        if (snapshot.hasError) return Center(child: Text('${snapshot.error}'));
        final data = snapshot.data;
        final rows = _options(data?.record).where(
          (row) => '${row['label']} ${row['code'] ?? ''}'
              .toLowerCase()
              .contains(_search),
        );
        return Column(
          children: [
            if (widget.subtitle case final String subtitle)
              ListTile(title: Text(subtitle)),
            if (data?.record != null && data?.live == false)
              const ListTile(
                title: Text('Saved choices'),
                leading: Icon(Icons.history),
              ),
            Padding(
              padding: const EdgeInsets.all(12),
              child: TextField(
                decoration: const InputDecoration(labelText: 'Search choices'),
                onChanged: (value) =>
                    setState(() => _search = value.trim().toLowerCase()),
              ),
            ),
            if (widget.clear != null && data?.live == true)
              ListTile(title: const Text('Not assigned'), onTap: widget.clear),
            Expanded(
              child: ListView(
                children: [
                  if (rows.isEmpty)
                    const ListTile(title: Text('No matching choices.')),
                  for (final row in rows)
                    ListTile(
                      title: Text('${row['label']}'),
                      subtitle: row['code'] == null
                          ? null
                          : Text('${row['code']}'),
                      onTap: widget.clear == null || data?.live == true
                          ? () => widget.onSelected(row, data?.live == true)
                          : null,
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

class _InventoryLedgerMappingPage extends StatefulWidget {
  const _InventoryLedgerMappingPage({
    required this.api,
    required this.headers,
    required this.scope,
    required this.item,
    required this.offline,
    required this.canEdit,
    required this.canLinkSalesProducts,
    required this.canRemoveSalesProductLinks,
  });
  final ApiClient api;
  final Map<String, String> headers;
  final String? scope;
  final int item;
  final bool offline;
  final bool canEdit;
  final bool canLinkSalesProducts, canRemoveSalesProductLinks;

  @override
  State<_InventoryLedgerMappingPage> createState() =>
      _InventoryLedgerMappingPageState();
}

class _InventoryLedgerMappingPageState
    extends State<_InventoryLedgerMappingPage> {
  String get _path => '/fam/inventory/items/${widget.item}/ledger-mapping';
  late var _mapping = _load(widget.offline);
  final _choices = <_Catalog, Future<_Result>>{};
  final _changes = <String, dynamic>{};
  String? _error;
  bool _saving = false;

  Future<_Result> _load(bool offline) => loadCrmDetail(
    api: widget.api,
    path: _path,
    scope: widget.scope,
    headers: widget.headers,
    offline: offline,
    project: (record) => record,
  );

  Future<_Result> _catalog(_Catalog reference, bool offline) => _loadCatalog(
    widget.api,
    widget.headers,
    widget.scope,
    reference,
    offline,
  );

  Future<void> _choose(
    String key,
    String label,
    _Catalog reference,
    Json record,
  ) async {
    final revision = widget.api.sessionRevision;
    final selection = await Navigator.of(context).push<({int? id})>(
      MaterialPageRoute(
        builder: (context) => _MappingChoices(
          title: label,
          load: (offline) => _catalog(reference, offline),
          offline: false,
          onSelected: (row, _) =>
              Navigator.pop(context, (id: row['id'] as int?)),
          clear: () => Navigator.pop(context, (id: null)),
        ),
      ),
    );
    if (!mounted || selection == null || revision != widget.api.sessionRevision)
      return;
    setState(() {
      _choices[reference] = _catalog(reference, true);
      _update(key, selection.id, record);
    });
  }

  void _update(String key, Object? value, Json original) {
    if (value == original[key]) {
      _changes.remove(key);
    } else {
      _changes[key] = value;
    }
  }

  Future<void> _save() async {
    final revision = widget.api.sessionRevision;
    final payload = {..._changes};
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final updated =
          await widget.api.request(
                'PUT',
                _path,
                scopeHeaders: widget.headers,
                data: payload,
              )
              as Json;
      if (!mounted || revision != widget.api.sessionRevision) return;
      if (widget.scope case final String scope) {
        final key = '$scope:$_path:${widget.headers['X-Suite-Branch'] ?? ''}';
        try {
          await flushCrmDetailWrite(key);
          await SuiteReadCache.write(key, [updated]);
        } catch (_) {
          // The saved mapping remains available from the server.
        }
      }
      if (!mounted || revision != widget.api.sessionRevision) return;
      setState(() {
        _changes.clear();
        _mapping = Future.value((record: updated, live: true));
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Inventory ledger mapping saved.')),
      );
    } on ApiFailure catch (error) {
      if (mounted) setState(() => _error = error.message);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Widget _reference({
    required String key,
    required String label,
    required _Catalog catalog,
    required Json record,
    required bool live,
    required bool editable,
  }) {
    final id = _changes.containsKey(key) ? _changes[key] : record[key];
    return FutureBuilder<_Result>(
      future: id == null
          ? null
          : _choices.putIfAbsent(catalog, () => _catalog(catalog, !live)),
      builder: (context, snapshot) {
        final row = _options(
          snapshot.data?.record,
        ).where((choice) => choice['id'] == id).firstOrNull;
        final detail = id == null
            ? 'Not assigned'
            : row == null
            ? '#$id'
            : [row['label'], row['code']]
                  .whereType<String>()
                  .where((text) => text.isNotEmpty)
                  .join(' · ');
        return ListTile(
          title: Text(label),
          subtitle: Text(detail),
          trailing: editable ? const Icon(Icons.chevron_right) : null,
          onTap: editable ? () => _choose(key, label, catalog, record) : null,
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('Ledger mapping'),
      actions: [
        IconButton(
          tooltip: 'Refresh mapping',
          icon: const Icon(Icons.refresh),
          onPressed: _saving || _changes.isNotEmpty
              ? null
              : () => setState(() {
                  _choices.clear();
                  _mapping = _load(false);
                }),
        ),
      ],
    ),
    body: FutureBuilder<_Result>(
      future: _mapping,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const Center(child: CircularProgressIndicator());
        }
        if (snapshot.hasError) return Center(child: Text('${snapshot.error}'));
        final data = snapshot.data;
        final record = data?.record;
        if (record == null)
          return const Center(child: Text('No saved ledger mapping.'));
        final live = data!.live;
        final editable = live && widget.canEdit && !_saving;
        final weightedAverage =
            (_changes['valuation_method'] ?? record['valuation_method']) ==
            'weighted_average';
        return ListView(
          padding: const EdgeInsets.all(16),
          children: [
            ListTile(
              title: Text('${record['item_name'] ?? 'Stock item'}'),
              subtitle: Text('${record['sku'] ?? ''}'),
            ),
            ListTile(
              title: const Text('Linked Sales products'),
              leading: const Icon(Icons.link),
              trailing: const Icon(Icons.chevron_right),
              onTap: _saving
                  ? null
                  : () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => InventorySalesProductLinksPage(
                          api: widget.api,
                          headers: widget.headers,
                          cacheScope: widget.scope,
                          item: widget.item,
                          itemName: '${record['item_name'] ?? 'Stock item'}',
                          offline: !live,
                          canLink: widget.canLinkSalesProducts,
                          canRemove: widget.canRemoveSalesProductLinks,
                        ),
                      ),
                    ),
            ),
            if (!live)
              const ListTile(title: Text('Saved ledger mapping · Read-only')),
            for (final field in _fields.entries)
              _reference(
                key: field.key,
                label: field.value.$1,
                catalog: field.value.$2,
                record: record,
                live: live,
                editable: editable,
              ),
            _reference(
              key: 'branch_id',
              label: 'Branch',
              catalog: _branches,
              record: record,
              live: live,
              editable: false,
            ),
            TextFormField(
              key: ValueKey(record['hsn_code']),
              enabled: editable,
              initialValue: '${record['hsn_code'] ?? ''}',
              maxLength: 30,
              decoration: const InputDecoration(labelText: 'HSN code'),
              onChanged: (value) => setState(
                () => _update(
                  'hsn_code',
                  value.trim().isEmpty ? null : value.trim(),
                  record,
                ),
              ),
            ),
            ListTile(
              title: const Text('Valuation method'),
              subtitle: Text(
                weightedAverage
                    ? 'Weighted average'
                    : '${record['valuation_method'] ?? 'Not assigned'}',
              ),
              trailing:
                  editable &&
                      record['valuation_method'] != 'weighted_average' &&
                      !_changes.containsKey('valuation_method')
                  ? TextButton(
                      onPressed: () => setState(
                        () => _update(
                          'valuation_method',
                          'weighted_average',
                          record,
                        ),
                      ),
                      child: const Text('Use weighted average'),
                    )
                  : null,
            ),
            if (_error case final String error) ListTile(title: Text(error)),
            if (widget.canEdit && live)
              FilledButton(
                onPressed: editable && _changes.isNotEmpty && weightedAverage
                    ? _save
                    : null,
                child: Text(_saving ? 'Saving…' : 'Save mapping'),
              ),
          ],
        );
      },
    ),
  );
}
