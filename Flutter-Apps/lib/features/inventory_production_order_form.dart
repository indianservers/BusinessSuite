import 'package:flutter/material.dart';
import '../workspace_ui.dart';
import 'package:uuid/uuid.dart';

import '../core/api_client.dart';
import '../core/models.dart';
import '../core/sales_order_drafts.dart';
import 'inventory_warehouse_form.dart';

class InventoryProductionOrderForm extends StatefulWidget {
  const InventoryProductionOrderForm({
    super.key,
    required this.api,
    required this.scopeHeaders,
    required Json bom,
    this.offline = false,
    this.drafts,
  }) : record = bom,
       posting = false;

  const InventoryProductionOrderForm.post({
    super.key,
    required this.api,
    required this.scopeHeaders,
    required Json order,
  }) : record = order,
       posting = true,
       offline = false,
       drafts = null;

  static const endpoint = SalesOrderDrafts.productionOrdersEndpoint;
  final ApiClient api;
  final Map<String, String> scopeHeaders;
  final Json record;
  final bool posting;
  final bool offline;
  final SalesOrderDrafts? drafts;

  @override
  State<InventoryProductionOrderForm> createState() =>
      _InventoryProductionOrderFormState();
}

class _InventoryProductionOrderFormState
    extends State<InventoryProductionOrderForm> {
  final _form = GlobalKey<FormState>();
  late final int _revision = widget.api.sessionRevision;
  late var _warehouses = _loadWarehouses();
  DateTime _date = DateUtils.dateOnly(DateTime.now());
  String _quantity = '1';
  String _notes = '';
  int? _warehouse;
  bool _saving = false;
  bool _uncertain = false;
  String? _operation;
  String? _error;

  num? get _remaining {
    final planned = num.tryParse("${widget.record['planned_quantity'] ?? ''}");
    final completed = num.tryParse(
      "${widget.record['completed_quantity'] ?? 0}",
    );
    return planned == null || completed == null ? null : planned - completed;
  }

  Future<List<Json>> _loadWarehouses() {
    if (widget.offline) return Future.value(const []);
    final result = loadActiveInventoryWarehouses(
      widget.api,
      widget.scopeHeaders,
    );
    result.ignore();
    return result;
  }

  Future<void> _chooseDate() async {
    final selected = await showDatePicker(
      context: context,
      initialDate: _date,
      firstDate: DateTime(1900),
      lastDate: DateTime(2100),
    );
    if (mounted && selected != null) setState(() => _date = selected);
  }

  Future<void> _create() async {
    if (_saving || !_form.currentState!.validate()) {
      return;
    }
    if (widget.api.sessionRevision != _revision) {
      setState(() => _error = 'Your session changed. Reopen the form.');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final payload = <String, dynamic>{
        if (widget.posting)
          'completed_quantity': _quantity
        else ...{
          'bom_id': widget.record['id'],
          'planned_quantity': _quantity,
          'order_date': _date.toIso8601String().split('T').first,
          if (_notes.isNotEmpty) 'notes': _notes,
        },
        if (_warehouse != null) 'warehouse_id': _warehouse,
      };
      if (widget.offline) {
        final drafts = widget.drafts!;
        await drafts.save(
          _operation ??= const Uuid().v4(),
          payload,
          scopeHeaders: widget.scopeHeaders,
        );
        if (mounted && widget.api.sessionRevision == _revision) {
          Navigator.pop(context, {'queued': true});
        }
        return;
      }
      final saved =
          await widget.api.request(
                'POST',
                widget.posting
                    ? "${InventoryProductionOrderForm.endpoint}/${widget.record['id']}/post"
                    : InventoryProductionOrderForm.endpoint,
                scopeHeaders: {
                  ...widget.scopeHeaders,
                  'X-Offline-Operation': _operation ??= const Uuid().v4(),
                },
                data: payload,
              )
              as Json;
      if (mounted && widget.api.sessionRevision == _revision) {
        Navigator.pop(context, saved);
      }
    } on ApiFailure catch (error) {
      if (mounted && widget.api.sessionRevision == _revision) {
        setState(() {
          _uncertain = error.status == null || error.status! >= 500;
          if (!_uncertain) _operation = null;
          _error = _uncertain
              ? (widget.posting
                    ? 'Posting could not be confirmed. Retry to check this same request.'
                    : 'Creation could not be confirmed. Retry to check this same request.')
              : error.message;
        });
      }
    } catch (_) {
      if (mounted && widget.api.sessionRevision == _revision) {
        setState(() => _error = 'Could not save the production order.');
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final revision = _revision;
    final warehouseDefault = widget.posting
        ? 'Use order or product default'
        : 'Use finished product default';
    final disabled =
        _saving || _uncertain || widget.api.sessionRevision != revision;
    return PopScope(
      canPop: !_saving,
      child: Scaffold(
        appBar: workspaceBar(SuiteArea.stock,
          title: Text(
            widget.posting ? 'Post production' : 'Create production order',
          ),
        ),
        body: Form(
          key: _form,
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ListTile(
                  title: Text(
                    widget.posting
                        ? "${widget.record['production_number']}"
                        : "${widget.record['bom_name'] ?? 'Bill of materials'}",
                  ),
                  subtitle: Text(
                    widget.posting
                        ? 'Remaining quantity ${_remaining ?? 'unavailable'}'
                        : "${widget.record['bom_number'] ?? ''}",
                  ),
                ),
                TextFormField(
                  enabled: !disabled,
                  initialValue: _quantity,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  decoration: InputDecoration(
                    labelText: widget.posting
                        ? 'Completed quantity'
                        : 'Planned quantity',
                  ),
                  onChanged: (value) => _quantity = value.trim(),
                  validator: (value) {
                    final amount = num.tryParse(value?.trim() ?? '');
                    if (amount == null || !amount.isFinite || amount <= 0) {
                      return 'Enter a quantity greater than zero.';
                    }
                    final remaining = _remaining;
                    return widget.posting &&
                            remaining != null &&
                            amount > remaining
                        ? 'Enter a quantity no greater than $remaining.'
                        : null;
                  },
                ),
                if (!widget.posting)
                  ListTile(
                    title: const Text('Order date'),
                    subtitle: Text(
                      MaterialLocalizations.of(context).formatShortDate(_date),
                    ),
                    trailing: const Icon(Icons.calendar_today_outlined),
                    onTap: disabled ? null : _chooseDate,
                  ),
                if (!widget.posting)
                  TextFormField(
                    enabled: !disabled,
                    decoration: const InputDecoration(labelText: 'Notes'),
                    maxLines: 2,
                    onChanged: (value) => _notes = value.trim(),
                  ),
                FutureBuilder<List<Json>>(
                  future: _warehouses,
                  builder: (context, snapshot) {
                    if (snapshot.connectionState != ConnectionState.done) {
                      return const LinearProgressIndicator();
                    }
                    if (snapshot.hasError) {
                      return TextButton(
                        onPressed: () {
                          setState(() {
                            _warehouses = _loadWarehouses();
                          });
                        },
                        child: const Text('Retry warehouses'),
                      );
                    }
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (widget.offline)
                          const ListTile(
                            title: Text('Output warehouse'),
                            subtitle: Text('Use finished product default'),
                          )
                        else
                          DropdownButtonFormField<int>(
                            borderRadius: menuCorners,
                            menuMaxHeight: 360,
                            icon: const MenuChevron(),
                            decoration: const InputDecoration(
                              labelText: 'Output warehouse',
                            ),
                            isExpanded: true,
                            initialValue: _warehouse,
                            hint: Text(warehouseDefault),
                            items: [
                              DropdownMenuItem(
                                value: null,
                                child: Text(warehouseDefault),
                              ),
                              for (final row in snapshot.data ?? const <Json>[])
                                DropdownMenuItem(
                                  value: row['id'] as int,
                                  child: Text("${row['warehouse_name']}"),
                                ),
                            ],
                            onChanged: disabled
                                ? null
                                : (id) => setState(() => _warehouse = id),
                          ),
                        if (_error case final error?) Text(error),
                        const SizedBox(height: 12),
                        FilledButton(
                          onPressed:
                              _saving || widget.api.sessionRevision != revision
                              ? null
                              : _create,
                          child: Text(
                            widget.posting
                                ? (_saving
                                      ? 'Posting…'
                                      : _uncertain
                                      ? 'Retry posting'
                                      : 'Post stock')
                                : (_saving
                                      ? 'Creating…'
                                      : _uncertain
                                      ? 'Retry create'
                                      : widget.offline
                                      ? 'Save for sync'
                                      : 'Create order'),
                          ),
                        ),
                      ],
                    );
                  },
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
