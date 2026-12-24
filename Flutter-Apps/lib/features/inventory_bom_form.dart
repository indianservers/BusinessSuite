import 'package:flutter/material.dart';
import '../workspace_ui.dart';
import 'package:uuid/uuid.dart';

import '../core/api_client.dart';
import '../core/models.dart';
import '../core/sales_order_drafts.dart';
import 'inventory_warehouse_form.dart';
import 'sales_order_drafts_page.dart';

class InventoryBomForm extends StatefulWidget {
  const InventoryBomForm({
    super.key,
    required this.api,
    required this.headers,
    this.offline = false,
    this.drafts,
  });

  static const endpoint = SalesOrderDrafts.bomsEndpoint;
  final ApiClient api;
  final Map<String, String> headers;
  final bool offline;
  final SalesOrderDrafts? drafts;

  @override
  State<InventoryBomForm> createState() => _InventoryBomFormState();
}

class _InventoryBomFormState extends State<InventoryBomForm> {
  final _form = GlobalKey<FormState>();
  final _values = {'output': '1', 'quantity': '1', 'cost': '0'};
  late final int _revision = widget.api.sessionRevision;
  late var _warehouses = _loadWarehouses();
  Json? _finished, _component;
  int? _warehouse;
  bool _saving = false, _uncertain = false;
  String? _error;
  String? _operation;

  String _value(String key) => _values[key] ?? '';

  Future<List<Json>> _loadWarehouses() {
    if (widget.offline) return Future.value(const []);
    final result = loadActiveInventoryWarehouses(widget.api, widget.headers);
    result.ignore();
    return result;
  }

  Future<void> _pick({required bool finished}) async {
    final product = await showDialog<Json>(
      context: context,
      builder: (_) => SalesRecordPicker(
        api: widget.api,
        scopeHeaders: widget.headers,
        offline: widget.offline,
        drafts: widget.offline ? widget.drafts : null,
        product: true,
        activeOnly: true,
      ),
    );
    if (!mounted ||
        product == null ||
        widget.api.sessionRevision != _revision) {
      return;
    }
    setState(() {
      if (finished) {
        _finished = product;
      } else {
        _component = product;
      }
    });
  }

  Future<void> _save() async {
    if (_saving || !_form.currentState!.validate()) return;
    final finished = _finished?['id'];
    final component = _component?['id'];
    if (finished is! int || component is! int || finished == component) {
      setState(
        () => _error = finished == component && finished != null
            ? 'Choose a different product for the component.'
            : 'Choose a finished product and a component.',
      );
      return;
    }
    if (widget.api.sessionRevision != _revision) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final operation = _operation ??= const Uuid().v4();
      final payload = <String, dynamic>{
        if (_value('number').isNotEmpty) 'bom_number': _value('number'),
        'bom_name': _value('name'),
        'finished_product_id': finished,
        'output_quantity': _value('output'),
        'status': 'active',
        if (_value('notes').isNotEmpty) 'notes': _value('notes'),
        'components': [
          {
            'component_product_id': component,
            if (_warehouse != null) 'warehouse_id': _warehouse,
            'quantity': _value('quantity'),
            'unit_cost': _value('cost'),
          },
        ],
      };
      if (widget.offline) {
        await widget.drafts!.save(
          operation,
          payload,
          scopeHeaders: widget.headers,
        );
        if (mounted && widget.api.sessionRevision == _revision) {
          Navigator.pop(context, {'queued': true});
        }
        return;
      }
      final saved =
          await widget.api.request(
                'POST',
                InventoryBomForm.endpoint,
                scopeHeaders: {
                  ...widget.headers,
                  'X-Offline-Operation': operation,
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
              ? 'Save could not be confirmed. Retry to check this same request.'
              : error.message;
        });
      }
    } catch (_) {
      if (mounted && widget.api.sessionRevision == _revision) {
        setState(() => _error = 'Could not save the bill of materials.');
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Widget _field(String key, String label, {int? limit, bool decimal = false}) =>
      TextFormField(
        initialValue: _values[key],
        enabled: !_saving && !_uncertain,
        maxLength: limit,
        keyboardType: decimal
            ? const TextInputType.numberWithOptions(decimal: true)
            : TextInputType.text,
        decoration: InputDecoration(labelText: label),
        onChanged: (value) => _values[key] = value.trim(),
        validator: (_) {
          if (key == 'name' && _value(key).isEmpty) return 'Enter a BOM name.';
          if (!decimal) return null;
          final value = num.tryParse(_value(key));
          if (value == null ||
              !value.isFinite ||
              (key == 'cost' ? value < 0 : value <= 0)) {
            return key == 'cost'
                ? 'Enter a nonnegative cost.'
                : 'Enter a quantity greater than zero.';
          }
          return null;
        },
      );

  @override
  Widget build(BuildContext context) {
    final disabled =
        _saving || _uncertain || widget.api.sessionRevision != _revision;
    return PopScope(
      canPop: !_saving,
      child: Scaffold(
        appBar: workspaceBar(SuiteArea.stock, title: const Text('Create BOM')),
        body: Form(
          key: _form,
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _field('number', 'BOM number (optional)', limit: 80),
                _field('name', 'BOM name', limit: 180),
                ListTile(
                  title: const Text('Finished product'),
                  subtitle: Text(
                    "${_finished?['item_name'] ?? 'Choose product'}",
                  ),
                  onTap: disabled ? null : () => _pick(finished: true),
                ),
                _field('output', 'Output quantity', decimal: true),
                ListTile(
                  title: const Text('Component product'),
                  subtitle: Text(
                    "${_component?['item_name'] ?? 'Choose product'}",
                  ),
                  onTap: disabled ? null : () => _pick(finished: false),
                ),
                _field('quantity', 'Component quantity', decimal: true),
                _field('cost', 'Unit cost', decimal: true),
                _field('notes', 'Notes'),
                FutureBuilder<List<Json>>(
                  future: _warehouses,
                  builder: (context, snapshot) {
                    if (snapshot.connectionState != ConnectionState.done) {
                      return const LinearProgressIndicator();
                    }
                    if (snapshot.hasError) {
                      return TextButton(
                        onPressed: () => setState(() {
                          _warehouses = _loadWarehouses();
                        }),
                        child: const Text('Retry warehouses'),
                      );
                    }
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (widget.offline)
                          const ListTile(
                            title: Text('Component warehouse'),
                            subtitle: Text('Use component product default'),
                          )
                        else
                          DropdownButtonFormField<int>(
                            borderRadius: menuCorners,
                            menuMaxHeight: 360,
                            icon: const MenuChevron(),
                            decoration: const InputDecoration(
                              labelText: 'Component warehouse',
                            ),
                            initialValue: _warehouse,
                            isExpanded: true,
                            items: [
                              const DropdownMenuItem(
                                value: null,
                                child: Text('Use component product default'),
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
                        FilledButton(
                          onPressed:
                              _saving || widget.api.sessionRevision != _revision
                              ? null
                              : _save,
                          child: Text(
                            _saving
                                ? 'Saving…'
                                : _uncertain
                                ? 'Retry save'
                                : widget.offline
                                ? 'Save BOM for sync'
                                : 'Save BOM',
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
