import 'package:flutter/material.dart';

import '../core/api_client.dart';
import '../core/models.dart';
import 'inventory_warehouse_form.dart';

class InventoryProductionOrderForm extends StatefulWidget {
  const InventoryProductionOrderForm({
    super.key,
    required this.api,
    required this.scopeHeaders,
    required this.bom,
  });

  static const endpoint = '/srm/inventory/manufacturing/orders';
  final ApiClient api;
  final Map<String, String> scopeHeaders;
  final Json bom;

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
  String? _error;

  Future<List<Json>> _loadWarehouses() {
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
    if (_saving || _uncertain || !_form.currentState!.validate()) return;
    if (widget.api.sessionRevision != _revision) {
      setState(() => _error = 'Your session changed. Reopen the form.');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.api.request(
        'POST',
        InventoryProductionOrderForm.endpoint,
        scopeHeaders: widget.scopeHeaders,
        data: {
          'bom_id': widget.bom['id'],
          'planned_quantity': _quantity,
          'order_date': _date.toIso8601String().split('T').first,
          if (_warehouse != null) 'warehouse_id': _warehouse,
          if (_notes.isNotEmpty) 'notes': _notes,
        },
      );
      if (mounted && widget.api.sessionRevision == _revision) {
        Navigator.pop(context, true);
      }
    } on ApiFailure catch (error) {
      if (mounted && widget.api.sessionRevision == _revision) {
        setState(() {
          _uncertain = error.status == null || error.status! >= 500;
          _error = _uncertain
              ? 'Creation could not be confirmed. Check Production Orders before trying again.'
              : error.message;
        });
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final revision = _revision;
    final disabled =
        _saving || _uncertain || widget.api.sessionRevision != revision;
    return PopScope(
      canPop: !_saving,
      child: Scaffold(
        appBar: AppBar(title: const Text('Create production order')),
        body: Form(
          key: _form,
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ListTile(
                  title: Text(
                    "${widget.bom['bom_name'] ?? 'Bill of materials'}",
                  ),
                  subtitle: Text("${widget.bom['bom_number'] ?? ''}"),
                ),
                TextFormField(
                  enabled: !disabled,
                  initialValue: _quantity,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  decoration: const InputDecoration(
                    labelText: 'Planned quantity',
                  ),
                  onChanged: (value) => _quantity = value.trim(),
                  validator: (value) {
                    final amount = num.tryParse(value?.trim() ?? '');
                    return amount == null || !amount.isFinite || amount <= 0
                        ? 'Enter a quantity greater than zero.'
                        : null;
                  },
                ),
                ListTile(
                  title: const Text('Order date'),
                  subtitle: Text(
                    MaterialLocalizations.of(context).formatShortDate(_date),
                  ),
                  trailing: const Icon(Icons.calendar_today_outlined),
                  onTap: disabled ? null : _chooseDate,
                ),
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
                        DropdownButtonFormField<int>(
                          decoration: const InputDecoration(
                            labelText: 'Output warehouse',
                          ),
                          isExpanded: true,
                          initialValue: _warehouse,
                          hint: const Text('Use finished product default'),
                          items: [
                            const DropdownMenuItem(
                              value: null,
                              child: Text('Use finished product default'),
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
                          onPressed: disabled ? null : _create,
                          child: Text(_saving ? 'Creating…' : 'Create order'),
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
