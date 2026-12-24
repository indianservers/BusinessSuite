import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import '../workspace_ui.dart';
import 'package:uuid/uuid.dart';

import '../core/api_client.dart';
import '../core/inventory_stock_receipts.dart';
import '../core/models.dart';
import '../core/suite_read_cache.dart';

enum InventoryMovementMode {
  standard('Record stock movement'),
  delivery('Delivery note'),
  transfer('Stock transfer'),
  adjustment('Stock adjustment'),
  opening('Opening stock'),
  stockIn('Stock in'),
  stockOut('Stock out'),
  purchaseReceipt('Purchase receipt');

  const InventoryMovementMode(this.title);
  final String title;
}

class InventoryStockMovementPage extends StatefulWidget {
  const InventoryStockMovementPage({
    super.key,
    required this.api,
    required this.productId,
    required this.scopeHeaders,
    this.cacheScope,
    this.offline = false,
    this.mode = InventoryMovementMode.standard,
    this.pendingOnly = false,
  });

  final ApiClient api;
  final int productId;
  final Map<String, String> scopeHeaders;
  final String? cacheScope;
  final bool offline;
  final InventoryMovementMode mode;
  final bool pendingOnly;

  @override
  State<InventoryStockMovementPage> createState() =>
      _InventoryStockMovementPageState();
}

class _InventoryStockMovementPageState
    extends State<InventoryStockMovementPage> {
  final _form = GlobalKey<FormState>();
  final _quantity = TextEditingController();
  final _rate = TextEditingController();
  final _reference = TextEditingController();
  final _notes = TextEditingController();
  final _reason = TextEditingController();
  DateTime _date = DateUtils.dateOnly(DateTime.now());
  late Future<dynamic> _warehouses = _loadWarehouses();
  int? _warehouse;
  int? _destination;
  bool get _transfer => widget.mode == InventoryMovementMode.transfer;
  bool get _adjustment => widget.mode == InventoryMovementMode.adjustment;
  bool get _document => widget.mode != InventoryMovementMode.standard;
  late String _type = switch (widget.mode) {
    InventoryMovementMode.delivery => 'delivery_note',
    InventoryMovementMode.stockOut => 'stock_out',
    InventoryMovementMode.purchaseReceipt => 'purchase_receipt',
    _ => 'stock_in',
  };
  String? _error;
  bool _saving = false;
  bool _queued = false;
  ({String id, Json payload})? _uncertainAttempt;
  static const _storage = InventoryStockReceipts.storage;
  static const _warehousesPath = '/srm/inventory/warehouses';
  String? get _receiptKey {
    final scope = widget.cacheScope;
    final branch = widget.scopeHeaders['X-Suite-Branch'] ?? '';
    return scope == null
        ? null
        : InventoryStockReceipts(scope).key(branch, widget.productId);
  }

  Future<dynamic> _loadWarehouses() async {
    final key = _receiptKey;
    final session = widget.api.sessionRevision;
    if (key != null) {
      final stored = await _storage.read(key: key);
      if (!mounted || session != widget.api.sessionRevision) return null;
      if (stored != null) {
        final data = jsonDecode(stored) as Json;
        _uncertainAttempt = (
          id: data['id'] as String,
          payload: data['payload'] as Json,
        );
        _error = data['error'] as String?;
        _queued = data['queuedBranch'] is String;
        return null;
      }
    }
    if (widget.pendingOnly) return null;
    final scope = widget.cacheScope;
    final branch = widget.scopeHeaders['X-Suite-Branch'] ?? '';
    final cacheKey = scope == null ? null : '$scope:$_warehousesPath:$branch';
    if (widget.offline) {
      final saved = cacheKey == null
          ? null
          : await SuiteReadCache.read(cacheKey);
      return saved == null ? null : {'items': saved};
    }
    final Object? result;
    try {
      result = await widget.api.request(
        'GET',
        _warehousesPath,
        scopeHeaders: widget.scopeHeaders,
      );
    } on ApiFailure catch (error) {
      if (cacheKey != null &&
          session == widget.api.sessionRevision &&
          const {401, 403}.contains(error.status)) {
        try {
          await SuiteReadCache.clear(cacheKey);
        } catch (_) {}
      }
      rethrow;
    }
    if (cacheKey != null &&
        session == widget.api.sessionRevision &&
        result is Json &&
        result['items'] is List) {
      unawaited(
        _cacheWarehouses(cacheKey, [
          for (final row in (result['items'] as List).whereType<Json>())
            if (row['id'] is int)
              {
                'id': row['id'],
                'warehouse_name': row['warehouse_name'],
                'active': row['active'],
              },
        ]),
      );
    }
    return result;
  }

  Future<void> _cacheWarehouses(String key, List<Json> rows) async {
    try {
      await SuiteReadCache.write(key, rows);
    } catch (_) {
      // Online warehouse choices can still be used.
    }
  }

  Future<void> _clearReceipt(String? key) async {
    if (key == null) return;
    try {
      await _storage.delete(key: key);
    } catch (_) {
      // If a receipt survives, replaying it is safe.
    }
  }

  Future<void> _save() async {
    if (_saving ||
        (_uncertainAttempt == null && _form.currentState?.validate() != true)) {
      return;
    }
    final session = widget.api.sessionRevision;
    final key = _receiptKey;
    final retrying = _uncertainAttempt != null;
    if (widget.offline && (key == null || retrying)) return;
    final attempt =
        _uncertainAttempt ??
        (
          id: const Uuid().v4(),
          payload: <String, dynamic>{
            'product_id': widget.productId,
            if (_transfer) ...{
              'from_warehouse_id': _warehouse,
              'to_warehouse_id': _destination,
            } else if (_adjustment) ...{
              'warehouse_id': _warehouse,
              'quantity_in': _type == 'stock_in' ? _quantity.text.trim() : '0',
              'quantity_out': _type == 'stock_out'
                  ? _quantity.text.trim()
                  : '0',
              'reason': _reason.text.trim(),
            } else ...{
              'warehouse_id': _warehouse,
              if (widget.mode != InventoryMovementMode.opening)
                'movement_type': _type,
            },
            if (!_adjustment) 'quantity': _quantity.text.trim(),
            if (_rate.text.trim().isNotEmpty) 'rate': _rate.text.trim(),
            if (_reference.text.trim().isNotEmpty)
              'reference_number': _reference.text.trim(),
            if (_document)
              'movement_date': _date.toIso8601String().split('T').first,
            if (_document && _notes.text.trim().isNotEmpty)
              'notes': _notes.text.trim(),
          },
        );
    setState(() {
      _saving = true;
      _error = null;
    });
    Future<void> submit() async {
      if (!mounted || session != widget.api.sessionRevision) return;
      if (key != null) {
        final stored = await _storage.read(key: key);
        if (!mounted || session != widget.api.sessionRevision) return;
        final current = stored == null ? null : jsonDecode(stored) as Json;
        if (retrying && current?['id'] != attempt.id) {
          if (mounted && session == widget.api.sessionRevision) {
            Navigator.pop(context, true);
          }
          return;
        }
        if (!retrying && current != null) {
          setState(() {
            _uncertainAttempt = (
              id: current['id'] as String,
              payload: current['payload'] as Json,
            );
            _error = current['error'] as String?;
            _queued = current['queuedBranch'] is String;
          });
          return;
        }
      }
      try {
        if (!retrying && key != null) {
          await _storage.write(
            key: key,
            value: jsonEncode({
              'id': attempt.id,
              'payload': attempt.payload,
              'queuedBranch': widget.scopeHeaders['X-Suite-Branch'] ?? '',
            }),
          );
        }
        if (!mounted || session != widget.api.sessionRevision) return;
        if (widget.offline) {
          setState(() {
            _uncertainAttempt = attempt;
            _queued = true;
          });
          return;
        }
        await widget.api.request(
          'POST',
          InventoryStockReceipts.endpointFor(attempt.payload),
          scopeHeaders: {
            ...widget.scopeHeaders,
            'X-Offline-Operation': attempt.id,
          },
          data: attempt.payload,
        );
        await _clearReceipt(key);
        if (!mounted || session != widget.api.sessionRevision) return;
        Navigator.pop(context, true);
      } on ApiFailure catch (error) {
        final uncertain =
            error.connectionFailure ||
            error.status == 429 ||
            (error.status ?? 0) >= 500;
        if (!retrying && !uncertain) await _clearReceipt(key);
        if (mounted) {
          setState(() {
            if (uncertain) {
              _uncertainAttempt = attempt;
              if (!retrying) _queued = key != null;
              _error = _queued
                  ? 'Could not confirm the movement. The app will retry when it can reach the server.'
                  : 'Could not confirm the movement. Retry this same movement or check the product ledger.';
            } else {
              _error = error.message;
            }
          });
        }
      }
    }

    try {
      if (key == null) {
        await submit();
      } else {
        await InventoryStockReceipts.serialize(key, submit);
      }
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'Could not save the movement on this device.');
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  void dispose() {
    _quantity.dispose();
    _rate.dispose();
    _reference.dispose();
    _notes.dispose();
    _reason.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_saving,
    child: Scaffold(
      appBar: workspaceBar(SuiteArea.stock, title: Text(widget.mode.title)),
      body: FutureBuilder(
        future: _warehouses,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snapshot.hasError) {
            return Center(child: SuiteNotice('${snapshot.error}',icon:Icons.info_outline));
          }
          final data = snapshot.data;
          if (_uncertainAttempt case final attempt?) {
            return ListView(
              padding: const EdgeInsets.all(16),
              children: [
                const Text('Pending stock movement'),
                Text(
                  "${switch (attempt.payload['movement_type']) {
                    'stock_in' => 'Stock in',
                    'delivery_note' => 'Delivery note',
                    'purchase_receipt' => 'Purchase receipt',
                    'stock_out' => 'Stock out',
                    _ => attempt.payload.containsKey('quantity_in')
                        ? 'Stock adjustment'
                        : attempt.payload.containsKey('from_warehouse_id')
                        ? 'Stock transfer'
                        : 'Opening stock',
                  }}"
                  " · ${attempt.payload['quantity'] ?? (attempt.payload['quantity_in'] == '0' ? '-${attempt.payload['quantity_out']}' : '+${attempt.payload['quantity_in']}')} · "
                  "${attempt.payload.containsKey('from_warehouse_id') ? 'Warehouse #${attempt.payload['from_warehouse_id']} → #${attempt.payload['to_warehouse_id']}' : 'Warehouse #${attempt.payload['warehouse_id']}'}",
                ),
                if (attempt.payload['movement_date'] != null)
                  Text('Movement date: ${attempt.payload['movement_date']}'),
                if (attempt.payload['reference_number'] != null)
                  Text('Reference: ${attempt.payload['reference_number']}'),
                if (_error != null) Text(_error!),
                const SizedBox(height: 16),
                if (widget.offline && _error == null)
                  Text(
                    _queued
                        ? 'Saved on this device. It will sync when you reconnect.'
                        : 'Saved on this device. Reconnect to retry.',
                  ),
                if (!widget.offline)
                  FilledButton(
                    onPressed: _saving ? null : _save,
                    child: Text(_saving ? 'Saving…' : 'Retry same movement'),
                  ),
              ],
            );
          }
          if (data is! Json || data['items'] is! List) {
            if (widget.pendingOnly) {
              return const Center(
                child: Text('This movement is no longer pending.'),
              );
            }
            if (widget.offline) {
              return const Center(
                child: Text('Connect to load warehouse choices.'),
              );
            }
            return Center(
              child: TextButton(
                onPressed: () => setState(() {
                  _warehouses = _loadWarehouses();
                }),
                child: const Text('Retry loading warehouses'),
              ),
            );
          }
          final items = (data['items'] as List)
              .whereType<Json>()
              .where((row) => row['active'] != false)
              .toList();
          if (items.isEmpty) {
            return const Center(child: Text('No active warehouses'));
          }
          return Form(
            key: _form,
            child: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                if (!_document || _adjustment)
                  DropdownButtonFormField<String>(
                    borderRadius: menuCorners,
                    menuMaxHeight: 360,
                    icon: const MenuChevron(),
                    isExpanded: true,
                    initialValue: _type,
                    decoration: InputDecoration(
                      labelText: _adjustment
                          ? 'Adjustment direction'
                          : 'Movement',
                    ),
                    items: const [
                      DropdownMenuItem(
                        value: 'stock_in',
                        child: Text('Stock in'),
                      ),
                      DropdownMenuItem(
                        value: 'stock_out',
                        child: Text('Stock out'),
                      ),
                    ],
                    onChanged: _saving
                        ? null
                        : (value) => setState(() => _type = value!),
                  ),
                if (_adjustment)
                  TextFormField(
                    controller: _reason,
                    enabled: !_saving,
                    decoration: const InputDecoration(
                      labelText: 'Adjustment reason',
                    ),
                    validator: (value) => value == null || value.trim().isEmpty
                        ? 'Enter an adjustment reason'
                        : null,
                  ),
                if (_document)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Movement date'),
                    subtitle: Text(
                      MaterialLocalizations.of(context).formatMediumDate(_date),
                    ),
                    trailing: const Icon(Icons.calendar_today_outlined),
                    onTap: _saving
                        ? null
                        : () async {
                            final date = await showDatePicker(
                              context: context,
                              initialDate: _date,
                              firstDate: DateTime(2000),
                              lastDate: DateTime(2100, 12, 31),
                            );
                            if (date != null && mounted) {
                              setState(() => _date = date);
                            }
                          },
                  ),
                DropdownButtonFormField<int>(
                  borderRadius: menuCorners,
                  menuMaxHeight: 360,
                  icon: const MenuChevron(),
                  isExpanded: true,
                  initialValue: _warehouse,
                  decoration: InputDecoration(
                    labelText: _transfer ? 'Source warehouse' : 'Warehouse',
                  ),
                  items: [
                    for (final item in items)
                      DropdownMenuItem(
                        value: item['id'] as int,
                        child: Text('${item['warehouse_name']}'),
                      ),
                  ],
                  validator: (value) =>
                      value == null ? 'Choose a warehouse' : null,
                  onChanged: _saving
                      ? null
                      : (value) => setState(() => _warehouse = value),
                ),
                if (_transfer)
                  DropdownButtonFormField<int>(
                    borderRadius: menuCorners,
                    menuMaxHeight: 360,
                    icon: const MenuChevron(),
                    isExpanded: true,
                    initialValue: _destination,
                    decoration: const InputDecoration(
                      labelText: 'Destination warehouse',
                    ),
                    items: [
                      for (final item in items)
                        DropdownMenuItem(
                          value: item['id'] as int,
                          child: Text('${item['warehouse_name']}'),
                        ),
                    ],
                    validator: (value) => value == null
                        ? 'Choose a destination warehouse'
                        : value == _warehouse
                        ? 'Choose a different destination warehouse'
                        : null,
                    onChanged: _saving ? null : (value) => _destination = value,
                  ),
                TextFormField(
                  controller: _quantity,
                  enabled: !_saving,
                  decoration: const InputDecoration(labelText: 'Quantity'),
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  validator: (text) {
                    final quantity = double.tryParse(text?.trim() ?? '');
                    return quantity != null && quantity.isFinite && quantity > 0
                        ? null
                        : 'Enter a quantity greater than zero';
                  },
                ),
                TextFormField(
                  controller: _rate,
                  enabled: !_saving,
                  decoration: const InputDecoration(
                    labelText: 'Rate (optional)',
                  ),
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  validator: (text) {
                    if (text == null || text.trim().isEmpty) return null;
                    final rate = double.tryParse(text.trim());
                    return rate != null && rate.isFinite && rate >= 0
                        ? null
                        : 'Enter a non-negative rate';
                  },
                ),
                TextFormField(
                  controller: _reference,
                  enabled: !_saving,
                  decoration: const InputDecoration(
                    labelText: 'Reference (optional)',
                  ),
                ),
                if (_document)
                  TextFormField(
                    controller: _notes,
                    enabled: !_saving,
                    decoration: const InputDecoration(
                      labelText: 'Notes (optional)',
                    ),
                  ),
                if (_error != null) Text(_error!),
                const SizedBox(height: 16),
                FilledButton(
                  onPressed: _saving ? null : _save,
                  child: Text(
                    _saving
                        ? 'Saving…'
                        : widget.offline
                        ? 'Save for later'
                        : switch (widget.mode) {
                            InventoryMovementMode.delivery =>
                              'Post delivery note',
                            InventoryMovementMode.transfer => 'Post transfer',
                            InventoryMovementMode.adjustment =>
                              'Post adjustment',
                            InventoryMovementMode.opening =>
                              'Save opening stock',
                            _ => 'Save movement',
                          },
                  ),
                ),
              ],
            ),
          );
        },
      ),
    ),
  );
}
