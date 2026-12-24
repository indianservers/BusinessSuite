import 'dart:convert';

import 'package:flutter/material.dart';
import '../workspace_ui.dart';

import '../core/api_client.dart';
import '../core/inventory_stock_receipts.dart';
import '../core/models.dart';
import 'inventory_stock_movement_page.dart';

class InventoryPendingMovementsPage extends StatefulWidget {
  const InventoryPendingMovementsPage({
    super.key,
    required this.api,
    required this.receipts,
    this.offline = false,
  });

  final ApiClient api;
  final InventoryStockReceipts receipts;
  final bool offline;

  @override
  State<InventoryPendingMovementsPage> createState() =>
      _InventoryPendingMovementsPageState();
}

class _InventoryPendingMovementsPageState
    extends State<InventoryPendingMovementsPage> {
  late final _session = widget.api.sessionRevision;
  late var _entries = widget.receipts.pending();
  bool _syncing = false;
  String? _error;

  bool get _current => mounted && _session == widget.api.sessionRevision;

  void _refresh() {
    if (_current) setState(() => _entries = widget.receipts.pending());
  }

  Future<void> _sync() async {
    if (!_current || _syncing || !widget.api.hasSession) return;
    setState(() {
      _syncing = true;
      _error = null;
    });
    try {
      await widget.receipts.sync(widget.api);
    } catch (error) {
      if (_current) setState(() => _error = '$error');
    } finally {
      if (_current) {
        setState(() {
          _syncing = false;
          _entries = widget.receipts.pending();
        });
      }
    }
  }

  Future<void> _open(Json payload, String branch) async {
    final company = (jsonDecode(widget.receipts.scope) as List)[2];
    await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => InventoryStockMovementPage(
          api: widget.api,
          productId: payload['product_id'] as int,
          scopeHeaders: {
            'X-Suite-Organization': '$company',
            if (branch.isNotEmpty) 'X-Suite-Branch': branch,
          },
          cacheScope: widget.receipts.scope,
          offline: widget.offline,
          pendingOnly: true,
        ),
      ),
    );
    _refresh();
  }

  String _title(Json payload) => switch (payload['movement_type']) {
    'stock_in' => 'Stock in',
    'stock_out' => 'Stock out',
    'delivery_note' => 'Delivery note',
    'purchase_receipt' => 'Purchase receipt',
    _ when payload.containsKey('from_warehouse_id') => 'Stock transfer',
    _ when payload.containsKey('quantity_in') => 'Stock adjustment',
    _ => 'Opening stock',
  };

  String _warehouse(Json payload) => payload.containsKey('from_warehouse_id')
      ? 'Warehouse #${payload['from_warehouse_id']} to #${payload['to_warehouse_id']}'
      : 'Warehouse #${payload['warehouse_id']}';

  @override
  Widget build(BuildContext context) {
    if (!_current) return const SizedBox.shrink();
    return Scaffold(
      appBar: workspaceBar(SuiteArea.stock,
        title: const Text('Pending Stock Movements'),
        actions: [
          IconButton(
            tooltip: 'Refresh pending movements',
            onPressed: _syncing ? null : _refresh,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: FutureBuilder(
        future: _entries,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snapshot.hasError) {
            return Center(child: SuiteNotice('${snapshot.error}',icon:Icons.info_outline));
          }
          final entries = snapshot.requireData;
          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              if (_syncing) const LinearProgressIndicator(),
              if (_error != null) Text(_error!),
              if (entries.isEmpty) const SuiteNotice('No pending stock movements.',icon:Icons.task_alt_rounded),
              if (entries.any((row) => row.queued && row.error == null))
                OutlinedButton(
                  onPressed: _syncing || !widget.api.hasSession ? null : _sync,
                  child: const Text('Sync queued movements'),
                ),
              for (final entry in entries)
                Card(
                  child: ListTile(
                    title: Text(
                      '${_title(entry.payload)} · Item #${entry.payload['product_id']}',
                    ),
                    subtitle: Text(
                      [
                        _warehouse(entry.payload),
                        if (entry.branch.isNotEmpty) 'Branch #${entry.branch}',
                        if (entry.payload['reference_number']
                            case final String reference)
                          reference,
                        entry.error ??
                            (entry.queued
                                ? 'Queued for sync'
                                : 'Awaiting confirmation'),
                      ].join('\n'),
                    ),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: _syncing
                        ? null
                        : () => _open(entry.payload, entry.branch),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}
