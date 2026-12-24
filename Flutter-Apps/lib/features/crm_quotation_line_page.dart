import 'package:flutter/material.dart';
import '../workspace_ui.dart';

import '../core/api_client.dart';
import '../core/models.dart';
import 'crm_quotation_catalog_page.dart';

class CrmQuotationLinePage extends StatefulWidget {
  const CrmQuotationLinePage({
    super.key,
    required this.api,
    required this.quoteId,
    required this.scopeHeaders,
    this.line,
    this.currency,
  });
  final ApiClient api;
  final int quoteId;
  final Map<String, String> scopeHeaders;
  final Json? line;
  final String? currency;

  @override
  State<CrmQuotationLinePage> createState() => _CrmQuotationLinePageState();
}

class _CrmQuotationLinePageState extends State<CrmQuotationLinePage> {
  final _form = GlobalKey<FormState>();
  final _values = <String, dynamic>{};
  bool _saving = false;
  String? _error;
  Json? _catalogItem;
  String get _initialDiscountType =>
      const {'percent', 'percentage'}.contains(widget.line?['discount_type'])
      ? 'percent'
      : 'amount';
  late String _discountType = _initialDiscountType;
  static const _fields = {
    'name': 'Item name',
    'quantity': 'Quantity',
    'unit_price': 'Unit price',
    'discount_value': 'Discount',
    'tax_rate': 'Tax rate (%)',
  };
  static const _catalogFields = {
    'name': 'name',
    'unit_price': 'price',
    'tax_rate': 'tax',
  };

  Future<void> _chooseCatalogItem() async {
    final item = await Navigator.of(context).push<Json>(
      MaterialPageRoute(
        builder: (_) => CrmQuotationCatalogPage(
          api: widget.api,
          scopeHeaders: widget.scopeHeaders,
          currency: widget.currency,
        ),
      ),
    );
    if (mounted && item != null) setState(() => _catalogItem = item);
  }

  String? _validate(String field, String? value) {
    final text = value?.trim() ?? '';
    if (field == 'name') return text.isEmpty ? 'Enter an item name' : null;
    if (const {'tax_rate', 'discount_value'}.contains(field) && text.isEmpty) {
      return null;
    }
    final number = num.tryParse(text);
    if (number == null || !number.isFinite || number < 0) {
      return 'Enter a valid number';
    }
    if (field == 'quantity' && number == 0) return 'Quantity must be positive';
    if (field == 'tax_rate' && number > 100) return 'Enter a rate up to 100';
    if (field == 'discount_value' &&
        _discountType == 'percent' &&
        number > 100) {
      return 'Enter a percentage up to 100';
    }
    return null;
  }

  Future<void> _save() async {
    if (_saving || _form.currentState?.validate() != true) return;
    _values.clear();
    _form.currentState!.save();
    if (_discountType != _initialDiscountType) {
      _values['discount_type'] = _discountType;
    }
    if (_catalogItem case final item?) {
      final kind = item['kind'];
      _values['item_type'] = kind;
      _values['${kind}_id'] = item['id'];
    }
    if (_values.isEmpty) {
      Navigator.pop(context, false);
      return;
    }
    final id = widget.line?['id'];
    final revision = widget.api.sessionRevision;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.api.request(
        id == null ? 'POST' : 'PATCH',
        id == null
            ? '/crm/quotes/${widget.quoteId}/lines'
            : '/crm/quote-lines/$id',
        scopeHeaders: widget.scopeHeaders,
        data: _values,
      );
      if (mounted && revision == widget.api.sessionRevision) {
        Navigator.pop(context, true);
      }
    } on ApiFailure catch (error) {
      if (mounted) setState(() => _error = error.message);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _remove() async {
    final line = widget.line;
    if (_saving || line == null || line['id'] is! int) return;
    final revision = widget.api.sessionRevision;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Remove quotation item?'),
        content: Text(
          "${line['name'] ?? 'Item'} will be removed from this quotation.",
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Remove item'),
          ),
        ],
      ),
    );
    if (!mounted ||
        confirmed != true ||
        revision != widget.api.sessionRevision) {
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.api.request(
        'DELETE',
        "/crm/quote-lines/${line['id']}",
        scopeHeaders: widget.scopeHeaders,
      );
      if (mounted && revision == widget.api.sessionRevision) {
        Navigator.pop(context, true);
      }
    } on ApiFailure catch (error) {
      if (mounted) setState(() => _error = error.message);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: workspaceBar(
      SuiteArea.crm,
      title: Text(widget.line == null ? 'Add item' : 'Edit item'),
    ),
    body: Form(
      key: _form,
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 10,
          children: [
            if (widget.line == null)
              OutlinedButton(
                onPressed: _saving ? null : _chooseCatalogItem,
                child: const Text('Choose from catalog'),
              ),
            if (_catalogItem case final item?)
              Text('${item['name']} · ${item['code'] ?? ''}'),
            for (final field in _fields.entries) ...[
              if (field.key == 'discount_value')
                DropdownButtonFormField<String>(
                  borderRadius: menuCorners,
                  menuMaxHeight: 360,
                  icon: const MenuChevron(),
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: 'Discount type'),
                  initialValue: _discountType,
                  items: const [
                    DropdownMenuItem(
                      value: 'amount',
                      child: Text('Fixed amount'),
                    ),
                    DropdownMenuItem(
                      value: 'percent',
                      child: Text('Percentage'),
                    ),
                  ],
                  onChanged: _saving
                      ? null
                      : (value) => setState(() => _discountType = value!),
                ),
              TextFormField(
                key: ValueKey((
                  field.key,
                  _catalogFields.containsKey(field.key) ? _catalogItem : null,
                )),
                enabled: !_saving,
                initialValue:
                    widget.line?[field.key]?.toString() ??
                    _catalogItem?[_catalogFields[field.key]]?.toString() ??
                    (field.key == 'quantity' ? '1' : null),
                maxLength: field.key == 'name' ? 180 : null,
                keyboardType: field.key == 'name'
                    ? TextInputType.text
                    : const TextInputType.numberWithOptions(decimal: true),
                decoration: InputDecoration(labelText: field.value),
                validator: (value) => _validate(field.key, value),
                onSaved: (value) {
                  final text = value?.trim() ?? '';
                  final previous = widget.line?[field.key]?.toString() ?? '';
                  if (field.key == 'discount_value') {
                    if (text != previous) {
                      _values[field.key] = num.tryParse(text) ?? 0;
                    }
                  } else if (widget.line == null || text != previous) {
                    _values[field.key] = field.key == 'name'
                        ? text
                        : num.tryParse(text);
                  }
                },
              ),
            ],
            if (_error case final error?) Text(error),
            FilledButton(
              onPressed: _saving ? null : _save,
              child: Text(_saving ? 'Saving…' : 'Save item'),
            ),
            if (widget.line != null)
              TextButton(
                onPressed: _saving ? null : _remove,
                child: const Text('Remove item'),
              ),
          ],
        ),
      ),
    ),
  );
}
