import 'dart:convert';

import 'package:flutter/material.dart';
import '../workspace_ui.dart';
import 'package:uuid/uuid.dart';

import '../core/api_client.dart';
import '../core/models.dart';
import '../core/sales_collection_drafts.dart';

class SalesCollectionPlanDialog extends StatefulWidget {
  const SalesCollectionPlanDialog({
    super.key,
    required this.api,
    required this.headers,
    required this.invoiceId,
    required this.invoice,
    required this.owners,
    this.offlineDrafts,
  });

  final ApiClient api;
  final Map<String, String> headers;
  final int invoiceId;
  final Json invoice;
  final List<Json> owners;
  final SalesCollectionDrafts? offlineDrafts;

  static int? minorUnits(String amount) {
    if (!RegExp(r'^\d{1,12}(\.\d{1,2})?$').hasMatch(amount)) return null;
    final parts = amount.split('.');
    final whole = int.parse(parts.first);
    final fraction = parts.length == 1
        ? 0
        : int.parse(parts.last.padRight(2, '0'));
    return whole * 100 + fraction;
  }

  @override
  State<SalesCollectionPlanDialog> createState() =>
      _SalesCollectionPlanDialogState();
}

class _SalesCollectionPlanDialogState extends State<SalesCollectionPlanDialog> {
  final _form = GlobalKey<FormState>();
  late final int _revision;
  String _date = '', _amount = '', _action = '';
  int? _owner;
  String? _error;
  String? _lastPayload;
  String? _operation;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _revision = widget.api.sessionRevision;
  }

  String? _validateDate(String? input) {
    final value = input?.trim() ?? '';
    final date = DateTime.tryParse(value);
    if (date == null ||
        date.year < 1 ||
        date.toIso8601String().split('T').first != value) {
      return 'Enter a date as YYYY-MM-DD.';
    }
    return null;
  }

  String? _validateAmount(String? input) {
    final amount = SalesCollectionPlanDialog.minorUnits(input?.trim() ?? '');
    final balance = SalesCollectionPlanDialog.minorUnits(
      '${widget.invoice['balance']}',
    );
    if (amount == null || amount <= 0)
      return 'Enter a positive amount with up to two decimal places.';
    if (balance != null && amount > balance)
      return 'Amount exceeds the outstanding balance.';
    return null;
  }

  Future<void> _save() async {
    if (_saving || !_form.currentState!.validate()) return;
    if (_revision != widget.api.sessionRevision) {
      setState(() => _error = 'Your session changed. Reopen this invoice.');
      return;
    }
    _form.currentState!.save();
    final payload = {
      'promised_date': _date,
      'amount': _amount,
      'next_action': _action,
      'owner_id': _owner,
      if (widget.invoice.containsKey('commitment_id'))
        'expected_commitment_id': widget.invoice['commitment_id'],
    };
    final fingerprint = jsonEncode(payload);
    if (_lastPayload != fingerprint) {
      _lastPayload = fingerprint;
      _operation = const Uuid().v4();
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      if (widget.offlineDrafts case final SalesCollectionDrafts drafts) {
        await drafts.enqueue(
          invoice: widget.invoiceId,
          label: '${widget.invoice['label']}',
          branch: widget.headers['X-Suite-Branch'],
          operation: _operation!,
          payload: payload,
        );
      } else {
        await widget.api.request(
          'PUT',
          '/srm/dashboard-workspace/invoices/${widget.invoiceId}/commitment',
          data: payload,
          scopeHeaders: {...widget.headers, 'X-Offline-Operation': _operation!},
        );
      }
      if (mounted && _revision == widget.api.sessionRevision) {
        Navigator.of(context).pop(true);
      }
    } on ApiFailure catch (error) {
      if (mounted) setState(() => _error = error.message);
    } on StateError catch (error) {
      if (mounted) setState(() => _error = '${error.message}');
    } catch (_) {
      if (mounted)
        setState(() => _error = 'Could not save the payment promise.');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !_saving,
      child: AlertDialog(
        title: Text('Payment promise · ${widget.invoice['label']}'),
        content: SingleChildScrollView(
          child: Form(
            key: _form,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Outstanding ${widget.invoice['currency'] ?? ''} ${widget.invoice['balance']}',
                ),
                TextFormField(
                  enabled: !_saving,
                  decoration: const InputDecoration(
                    labelText: 'Promised payment date',
                    hintText: 'YYYY-MM-DD',
                  ),
                  keyboardType: TextInputType.datetime,
                  validator: _validateDate,
                  onSaved: (value) => _date = value!.trim(),
                ),
                TextFormField(
                  enabled: !_saving,
                  decoration: const InputDecoration(
                    labelText: 'Promised amount',
                  ),
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  validator: _validateAmount,
                  onSaved: (value) => _amount = value!.trim(),
                ),
                DropdownButtonFormField<int>(
                  borderRadius: menuCorners,
                  menuMaxHeight: 360,
                  icon: const MenuChevron(),
                  initialValue: _owner,
                  decoration: const InputDecoration(
                    labelText: 'Collection owner',
                  ),
                  isExpanded: true,
                  items: [
                    const DropdownMenuItem<int>(child: Text('Me')),
                    for (final row in widget.owners)
                      if (row['id'] case final int id)
                        DropdownMenuItem(
                          value: id,
                          child: Text(
                            '${row['name']}',
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                  ],
                  onChanged: _saving ? null : (id) => _owner = id,
                ),
                TextFormField(
                  enabled: !_saving,
                  decoration: const InputDecoration(
                    labelText: 'Next collection action',
                  ),
                  maxLength: 500,
                  validator: (value) => (value?.trim().length ?? 0) < 3
                      ? 'Enter at least three characters.'
                      : null,
                  onSaved: (value) => _action = value!.trim(),
                ),
                if (_error case final String error)
                  Text(
                    error,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: _saving ? null : () => Navigator.of(context).pop(),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: _saving ? null : _save,
            child: Text(
              _saving
                  ? 'Saving…'
                  : widget.offlineDrafts == null
                  ? 'Save payment promise'
                  : 'Save promise for sync',
            ),
          ),
        ],
      ),
    );
  }
}
