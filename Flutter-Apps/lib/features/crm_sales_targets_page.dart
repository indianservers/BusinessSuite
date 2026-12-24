import 'dart:convert';

import 'package:flutter/material.dart';
import '../workspace_ui.dart';
import 'package:uuid/uuid.dart';

import '../core/api_client.dart';
import '../core/crm_detail_snapshot.dart';
import '../core/models.dart';

typedef _TargetReport = ({Json? record, bool live});

class CrmSalesTargetsPage extends StatefulWidget {
  const CrmSalesTargetsPage({
    super.key,
    required this.api,
    required this.headers,
    required this.scope,
    required this.offline,
    required this.canCreate,
    this.userId,
  });
  final ApiClient api;
  final Map<String, String> headers;
  final String? scope;
  final bool offline, canCreate;
  final int? userId;

  @override
  State<CrmSalesTargetsPage> createState() => _CrmSalesTargetsPageState();
}

class _CrmSalesTargetsPageState extends State<CrmSalesTargetsPage> {
  static const _targets = '/crm/targets';
  bool _performance = false;
  late bool _offline = widget.offline;
  late var _report = _load();
  Json? _saved;
  int _generation = 0;

  Future<_TargetReport> _load() {
    final generation = ++_generation;
    final path = _performance ? '$_targets/performance' : _targets;
    final scope = widget.scope;
    return loadCrmDetail(
      api: widget.api,
      path: path,
      scope: scope,
      headers: widget.headers,
      offline: _offline,
      project: (record) => record,
      clearDeniedSnapshots: scope == null
          ? null
          : () => clearCrmDetailSnapshots('$scope:$_targets'),
      onUnavailable: () {
        if (mounted && generation == _generation) _offline = true;
      },
      onCached: (record) {
        if (mounted && generation == _generation)
          setState(() => _saved = record);
      },
    );
  }

  void _reload() {
    _saved = null;
    _report = _load();
  }

  Future<void> _create() async {
    final revision = widget.api.sessionRevision;
    final created = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _CreateSalesTarget(
        api: widget.api,
        headers: widget.headers,
        userId: widget.userId,
      ),
    );
    if (!mounted || created != true || revision != widget.api.sessionRevision)
      return;
    if (widget.scope case final String scope) {
      try {
        await clearCrmDetailSnapshots('$scope:$_targets');
      } catch (_) {
        // The target is already stored on the server.
      }
    }
    if (!mounted || revision != widget.api.sessionRevision) return;
    setState(() {
      _performance = false;
      _offline = false;
      _reload();
    });
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(const SnackBar(content: Text('Sales target created.')));
  }

  String _amount(Json row, String field) => row[field] == null
      ? '—'
      : '${row['currency'] ?? 'Unknown'} ${row[field]}';

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: workspaceBar(SuiteArea.crm,
      title: const Text('Sales Targets'),
      actions: [
        IconButton(
          tooltip: 'Refresh sales targets',
          onPressed: () => setState(() {
            _offline = false;
            _reload();
          }),
          icon: const Icon(Icons.refresh),
        ),
      ],
    ),
    body: FutureBuilder<_TargetReport>(
      future: _report,
      builder: (context, snapshot) {
        final loading = snapshot.connectionState != ConnectionState.done;
        final data = loading ? _saved : snapshot.data?.record;
        final live = !loading && snapshot.data?.live == true;
        final rows = (data?['items'] as List? ?? const []).whereType<Json>();
        final filters = data?['filters'] as Json?;
        return ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Wrap(
              spacing: 8,
              children: [
                for (final (label, performance) in [
                  ('Targets', false),
                  ('Target Performance', true),
                ])
                  ChoiceChip(
                    label: Text(label),
                    selected: _performance == performance,
                    onSelected: _performance == performance
                        ? null
                        : (_) => setState(() {
                            _performance = performance;
                            _reload();
                          }),
                  ),
              ],
            ),
            if (live && widget.canCreate)
              OutlinedButton(
                onPressed: _create,
                child: const Text('Create target'),
              ),
            if (loading) const LinearProgressIndicator(),
            if (!loading && snapshot.hasError)
              SuiteNotice('${snapshot.error}',icon:Icons.info_outline)
            else if (data != null) ...[
              if (!live)
                const ListTile(
                  leading: Icon(Icons.history),
                  title: Text('Saved sales targets'),
                ),
              if (filters?['startDate'] != null && filters?['endDate'] != null)
                ListTile(
                  title: Text(
                    '${filters!['startDate']} to ${filters['endDate']}',
                  ),
                ),
              if (rows.isEmpty)
                const SuiteNotice('No sales targets in this report.', icon: Icons.inbox_outlined),
              for (final row in rows)
                Card(
                  child: ExpansionTile(
                    key: ValueKey((_performance, row['id'])),
                    title: Text(
                      '${row['targetOwnerType'] ?? 'Owner'} #${row['targetOwnerId'] ?? '—'}',
                    ),
                    subtitle: Text(_amount(row, 'targetAmount')),
                    children: [
                      ListTile(
                        title: Text('${row['periodType'] ?? 'Target period'}'),
                        subtitle: Text(
                          '${row['periodStart'] ?? '—'} to ${row['periodEnd'] ?? '—'}',
                        ),
                      ),
                      if (_performance) ...[
                        for (final metric in const {
                          'achievedAmount': 'Achieved',
                          'weightedAmount': 'Weighted',
                          'invoicedAmount': 'Invoiced',
                          'collectedAmount': 'Collected',
                        }.entries)
                          ListTile(
                            title: Text(metric.value),
                            trailing: Text(_amount(row, metric.key)),
                          ),
                        for (final metric in const {
                          'achievementPercent': 'Achievement',
                          'invoicePercent': 'Invoiced against target',
                          'collectionPercent': 'Collected against target',
                        }.entries)
                          if (row[metric.key] != null)
                            ListTile(
                              title: Text(metric.value),
                              trailing: Text('${row[metric.key]}%'),
                            ),
                      ],
                    ],
                  ),
                ),
            ] else if (!loading)
              const SuiteNotice('No saved targets for this view.', icon: Icons.cloud_off_outlined, hint: 'Connect and refresh to load the latest data.'),
          ],
        );
      },
    ),
  );
}

class _CreateSalesTarget extends StatefulWidget {
  const _CreateSalesTarget({
    required this.api,
    required this.headers,
    required this.userId,
  });
  final ApiClient api;
  final Map<String, String> headers;
  final int? userId;

  @override
  State<_CreateSalesTarget> createState() => _CreateSalesTargetState();
}

class _CreateSalesTargetState extends State<_CreateSalesTarget> {
  final _form = GlobalKey<FormState>();
  late final int _revision;
  late final Json _draft;
  bool _saving = false;
  String? _error;
  String? _lastPayload;
  String? _operation;

  @override
  void initState() {
    super.initState();
    _revision = widget.api.sessionRevision;
    final now = DateTime.now();
    _draft = {
      'periodType': 'monthly',
      'periodStart': _date(DateTime(now.year, now.month, 1)),
      'periodEnd': _date(DateTime(now.year, now.month + 1, 0)),
      'targetOwnerType': 'user',
      if (widget.userId != null) 'targetOwnerId': '${widget.userId}',
    };
  }

  String _date(DateTime value) => value.toIso8601String().split('T').first;

  Future<void> _save() async {
    if (_saving || !_form.currentState!.validate()) return;
    if (_revision != widget.api.sessionRevision) {
      setState(() => _error = 'Your session changed. Reopen the form.');
      return;
    }
    _form.currentState!.save();
    final payload = {
      ..._draft,
      'targetOwnerId': int.parse(_draft['targetOwnerId'] as String),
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
      await widget.api.request(
        'POST',
        '/crm/targets',
        data: payload,
        scopeHeaders: {...widget.headers, 'X-Offline-Operation': _operation!},
      );
      if (mounted && _revision == widget.api.sessionRevision)
        Navigator.of(context).pop(true);
    } on ApiFailure catch (error) {
      if (mounted) setState(() => _error = error.message);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Widget _dateField(String key, String label) => TextFormField(
    initialValue: _draft[key] as String?,
    enabled: !_saving,
    decoration: InputDecoration(labelText: label, hintText: 'YYYY-MM-DD'),
    keyboardType: TextInputType.datetime,
    onChanged: (value) => _draft[key] = value.trim(),
    validator: (input) {
      final raw = input?.trim() ?? '';
      final value = DateTime.tryParse(raw);
      if (value == null || value.year < 1 || _date(value) != raw) {
        return 'Enter a date as YYYY-MM-DD.';
      }
      if (key == 'periodEnd' && raw.compareTo('${_draft['periodStart']}') < 0) {
        return 'End date must be on or after start date.';
      }
      return null;
    },
  );

  Widget _choice(String key, String label, Map<String, String> options) =>
      DropdownButtonFormField<String>(
        borderRadius: menuCorners,
        menuMaxHeight: 360,
        icon: const MenuChevron(),
        isExpanded: true,
        initialValue: _draft[key] as String,
        decoration: InputDecoration(labelText: label),
        items: [
          for (final entry in options.entries)
            DropdownMenuItem(value: entry.key, child: Text(entry.value)),
        ],
        onChanged: _saving ? null : (value) => _draft[key] = value,
      );

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_saving,
    child: AlertDialog(
      title: const Text('Create sales target'),
      content: SingleChildScrollView(
        child: Form(
          key: _form,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _choice('periodType', 'Target period', const {
                'monthly': 'Monthly',
                'quarterly': 'Quarterly',
                'yearly': 'Yearly',
              }),
              _dateField('periodStart', 'Start date'),
              _dateField('periodEnd', 'End date'),
              _choice('targetOwnerType', 'Owner type', const {
                'user': 'User',
                'team': 'Team',
                'territory': 'Territory',
                'company': 'Company',
              }),
              TextFormField(
                enabled: !_saving,
                initialValue: _draft['targetOwnerId'] as String?,
                decoration: const InputDecoration(labelText: 'Owner ID'),
                keyboardType: TextInputType.number,
                validator: (value) =>
                    (int.tryParse(value?.trim() ?? '') ?? 0) < 1
                    ? 'Enter a positive owner ID.'
                    : null,
                onSaved: (value) => _draft['targetOwnerId'] = value!.trim(),
              ),
              TextFormField(
                enabled: !_saving,
                decoration: const InputDecoration(labelText: 'Target amount'),
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                validator: (value) {
                  final amount = value?.trim() ?? '';
                  return RegExp(r'^\d{1,12}(\.\d{1,2})?$').hasMatch(amount) &&
                          double.parse(amount) > 0
                      ? null
                      : 'Enter a positive amount with up to two decimal places.';
                },
                onSaved: (value) => _draft['targetAmount'] = value!.trim(),
              ),
              TextFormField(
                enabled: !_saving,
                initialValue: _draft['currency'] as String?,
                textCapitalization: TextCapitalization.characters,
                maxLength: 3,
                decoration: const InputDecoration(labelText: 'Currency'),
                validator: (value) =>
                    RegExp(r'^[A-Za-z]{3}$').hasMatch(value?.trim() ?? '')
                    ? null
                    : 'Enter a three-letter currency code.',
                onSaved: (value) =>
                    _draft['currency'] = value!.trim().toUpperCase(),
              ),
              if (_error case final String error)
                Text(
                  error,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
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
          child: Text(_saving ? 'Saving…' : 'Save target'),
        ),
      ],
    ),
  );
}
