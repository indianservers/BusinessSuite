import 'package:flutter/material.dart';
import '../workspace_ui.dart';

import '../core/api_client.dart';
import '../core/models.dart';
import '../core/sales_order_drafts.dart';
import 'inventory_stock_movement_page.dart';

class InventoryMovementProductsPage extends StatefulWidget {
  const InventoryMovementProductsPage({
    super.key,
    required this.api,
    required this.cacheScope,
    required this.headers,
    this.offline = false,
    required this.mode,
  });

  final ApiClient api;
  final String cacheScope;
  final Map<String, String> headers;
  final bool offline;
  final InventoryMovementMode mode;

  @override
  State<InventoryMovementProductsPage> createState() =>
      _InventoryMovementProductsPageState();
}

class _InventoryMovementProductsPageState
    extends State<InventoryMovementProductsPage> {
  final _search = TextEditingController();
  late final _session = widget.api.sessionRevision;
  late final _stock = SalesOrderDrafts(widget.cacheScope);
  late bool _offline = widget.offline;
  late var _products = _load('');

  Future<List<Json>> _load(String query) async {
    final revision = _session;
    final rows = await _stock.products(widget.api, query, offline: _offline);
    if (revision != widget.api.sessionRevision) {
      throw ApiFailure('Your session ended. Sign in again.', 401);
    }
    return rows
        .where(
          (row) =>
              row['id'] is int &&
              row['active'] != false &&
              !const {
                'inactive',
                'archived',
              }.contains('${row['status']}'.toLowerCase()),
        )
        .toList();
  }

  void _find({bool reconnect = false}) => setState(() {
    if (reconnect) _offline = false;
    _products = _load(_search.text.trim());
  });

  Future<void> _open(Json product) async {
    final saved = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => InventoryStockMovementPage(
          api: widget.api,
          productId: product['id'] as int,
          scopeHeaders: widget.headers,
          cacheScope: widget.cacheScope,
          offline: _offline,
          mode: widget.mode,
        ),
      ),
    );
    if (saved == true && mounted && _session == widget.api.sessionRevision) {
      Navigator.of(context).pop(product['id'] as int);
    }
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: workspaceBar(SuiteArea.stock,
      title: Text(switch (widget.mode) {
        InventoryMovementMode.transfer => 'Stock Transfers',
        InventoryMovementMode.adjustment => 'Stock Adjustments',
        InventoryMovementMode.opening => 'Opening Stock',
        InventoryMovementMode.delivery => 'Delivery Notes',
        InventoryMovementMode.purchaseReceipt => 'Purchase Receipts',
        _ => widget.mode.title,
      }),
      actions: [
        IconButton(
          tooltip: 'Refresh stock items',
          icon: const Icon(Icons.refresh),
          onPressed: () => _find(reconnect: true),
        ),
      ],
    ),
    body: Column(
      children: [
        Padding(
          padding: const EdgeInsets.all(16),
          child: TextField(
            controller: _search,
            textInputAction: TextInputAction.search,
            onSubmitted: (_) => _find(),
            decoration: InputDecoration(
              labelText: 'Stock item',
              hintText: 'Search item name or SKU',
              suffixIcon: IconButton(
                tooltip: 'Search stock items',
                onPressed: _find,
                icon: const Icon(Icons.search),
              ),
            ),
          ),
        ),
        if (_offline) const Text('Select from saved stock items.'),
        Expanded(
          child: FutureBuilder<List<Json>>(
            future: _products,
            builder: (context, snapshot) {
              if (_session != widget.api.sessionRevision) {
                return const SizedBox.shrink();
              }
              if (snapshot.connectionState != ConnectionState.done) {
                return const Center(child: CircularProgressIndicator());
              }
              if (snapshot.hasError) {
                return Center(child: SuiteNotice('${snapshot.error}',icon:Icons.info_outline));
              }
              final rows = snapshot.requireData;
              if (rows.isEmpty) {
                return const Center(child: Text('No matching stock items.'));
              }
              return ListView.builder(
                itemCount: rows.length,
                itemBuilder: (context, index) {
                  final product = rows[index];
                  return ListTile(
                    title: Text('${product['item_name']}'),
                    subtitle: Text('${product['sku'] ?? ''}'),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => _open(product),
                  );
                },
              );
            },
          ),
        ),
      ],
    ),
  );
}
