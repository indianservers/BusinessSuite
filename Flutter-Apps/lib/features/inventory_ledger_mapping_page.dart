import 'package:flutter/material.dart';
import '../workspace_ui.dart';

import '../core/api_client.dart';
import '../core/crm_detail_snapshot.dart';
import '../core/inventory_ledger_mapping_drafts.dart';
import '../core/models.dart';
import '../core/suite_read_cache.dart';
import 'inventory_sales_product_links_page.dart';

typedef _Catalog = ({String path, String name, String code});
typedef _Result = ({Json? record, bool live});
typedef _MappingResult = ({Json? record, bool live, Json? pending});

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
    this.allowSavedSelection = false,
  });
  final String title;
  final String? subtitle;
  final Future<_Result> Function(bool offline) load;
  final bool offline;
  final void Function(Json row, bool live) onSelected;
  final VoidCallback? clear;
  final bool allowSavedSelection;

  @override
  State<_MappingChoices> createState() => _MappingChoicesState();
}

class _MappingChoicesState extends State<_MappingChoices> {
  late var _choices = widget.load(widget.offline);
  String _search = '';

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: workspaceBar(SuiteArea.stock,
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
        if (snapshot.hasError) return Center(child: SuiteNotice('${snapshot.error}',icon:Icons.info_outline));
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
            if (widget.clear != null &&
                (data?.live == true || widget.allowSavedSelection))
              ListTile(title: const Text('Not assigned'), onTap: widget.clear),
            Expanded(
              child: ListView(
                children: [
                  if (rows.isEmpty)
                    const SuiteNotice('No matching choices.', icon: Icons.search_off_rounded, hint: 'Try a different search or filter.'),
                  for (final row in rows)
                    ListTile(
                      title: Text('${row['label']}'),
                      subtitle: row['code'] == null
                          ? null
                          : Text('${row['code']}'),
                      onTap:
                          widget.clear == null ||
                              data?.live == true ||
                              widget.allowSavedSelection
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
  late final _drafts = widget.scope == null
      ? null
      : InventoryLedgerMappingDrafts(widget.scope!);
  String? get _branch => widget.headers['X-Suite-Branch'];

  Future<_Result> _readMapping(bool offline) => loadCrmDetail(
    api: widget.api,
    path: _path,
    scope: widget.scope,
    headers: widget.headers,
    offline: offline,
    project: (record) => record,
  );

  Future<_MappingResult> _load(bool offline, {bool sync = false}) async {
    final revision = widget.api.sessionRevision;
    var mapping = await _readMapping(offline);
    Json? pending;
    try {
      pending = await _drafts?.pending(widget.item, _branch);
      if (sync &&
          mapping.live &&
          widget.canEdit &&
          revision == widget.api.sessionRevision &&
          pending != null &&
          pending['error'] == null) {
        await _drafts!.sync(widget.api, item: widget.item, branch: _branch);
        pending = await _drafts.pending(widget.item, _branch);
        if (pending == null && revision == widget.api.sessionRevision) {
          mapping = await _readMapping(false);
        }
      }
    } catch (_) {
      // The saved or online mapping remains readable.
    }
    if (revision != widget.api.sessionRevision) {
      throw ApiFailure('Your session ended. Sign in again.', 401);
    }
    return (record: mapping.record, live: mapping.live, pending: pending);
  }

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
    bool live,
  ) async {
    final revision = widget.api.sessionRevision;
    final selection = await Navigator.of(context).push<({int? id})>(
      MaterialPageRoute(
        builder: (context) => _MappingChoices(
          title: label,
          load: (offline) => _catalog(reference, offline),
          offline: !live,
          allowSavedSelection: !live,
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

  Future<void> _save(Json record, bool live) async {
    final revision = widget.api.sessionRevision;
    final payload = {
      ..._changes,
      if (record['version'] case final String version)
        'expected_version': version,
    };
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      if (!live) {
        await _drafts!.enqueue(widget.item, _branch, payload);
        final pending = await _drafts.pending(widget.item, _branch);
        if (!mounted || revision != widget.api.sessionRevision) return;
        setState(() {
          _changes.clear();
          _mapping = Future.value((
            record: record,
            live: false,
            pending: pending,
          ));
        });
        return;
      }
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
        _mapping = Future.value((record: updated, live: true, pending: null));
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Inventory ledger mapping saved.')),
      );
    } on ApiFailure catch (error) {
      if (mounted) setState(() => _error = error.message);
    } on StateError catch (error) {
      if (mounted) setState(() => _error = '${error.message}');
    } catch (_) {
      if (mounted) setState(() => _error = 'Could not save the mapping edit.');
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
          onTap: editable
              ? () => _choose(key, label, catalog, record, live)
              : null,
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: workspaceBar(SuiteArea.stock,
      title: const Text('Ledger mapping'),
      actions: [
        IconButton(
          tooltip: 'Refresh mapping',
          icon: const Icon(Icons.refresh),
          onPressed: _saving || _changes.isNotEmpty
              ? null
              : () => setState(() {
                  _choices.clear();
                  _mapping = _load(false, sync: true);
                }),
        ),
      ],
    ),
    body: FutureBuilder<_MappingResult>(
      future: _mapping,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const Center(child: CircularProgressIndicator());
        }
        if (snapshot.hasError) return Center(child: SuiteNotice('${snapshot.error}',icon:Icons.info_outline));
        final data = snapshot.data;
        final record = data?.record;
        if (record == null)
          return const Center(child: Text('No saved ledger mapping.'));
        final live = data!.live;
        final pending = data.pending;
        final canSave =
            widget.canEdit &&
            (live || (_drafts != null && record['version'] is String));
        final editable = canSave && pending == null && !_saving;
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
              ListTile(
                title: Text(
                  canSave
                      ? 'Saved ledger mapping'
                      : 'Saved ledger mapping · Read-only',
                ),
              ),
            if (pending != null)
              ListTile(
                title: Text(
                  pending['error'] as String? ?? 'Mapping edit awaiting sync',
                ),
                subtitle: Text(
                  (pending['payload'] as Json).entries
                      .where((entry) => entry.key != 'expected_version')
                      .map(
                        (entry) =>
                            '${_fields[entry.key]?.$1 ?? (entry.key == 'hsn_code' ? 'HSN code' : 'Valuation method')}: ${entry.value ?? 'Not assigned'}',
                      )
                      .join('\n'),
                ),
                trailing: pending['error'] == null
                    ? null
                    : TextButton(
                        onPressed: _saving
                            ? null
                            : () async {
                                setState(() => _saving = true);
                                try {
                                  await _drafts!.discardRejected(
                                    pending['operation'] as String,
                                  );
                                  if (mounted)
                                    setState(() {
                                      _mapping = _load(!live);
                                    });
                                } catch (_) {
                                  if (mounted)
                                    setState(
                                      () => _error =
                                          'Could not discard the saved mapping edit.',
                                    );
                                } finally {
                                  if (mounted) setState(() => _saving = false);
                                }
                              },
                        child: const Text('Discard'),
                      ),
              ),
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
              key: ValueKey((record['hsn_code'], pending?['operation'])),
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
            if (canSave && pending == null)
              FilledButton(
                onPressed: editable && _changes.isNotEmpty && weightedAverage
                    ? () => _save(record, live)
                    : null,
                child: Text(
                  _saving
                      ? 'Saving…'
                      : live
                      ? 'Save mapping'
                      : 'Save mapping for sync',
                ),
              ),
          ],
        );
      },
    ),
  );
}
