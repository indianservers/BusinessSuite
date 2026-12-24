import 'dart:convert';

import 'package:flutter/material.dart';
import '../workspace_ui.dart';

import '../core/api_client.dart';
import '../core/crm_detail_snapshot.dart';
import '../core/models.dart';

typedef _Forecast = ({Json? record, bool live});

class CrmForecastPage extends StatefulWidget {
  const CrmForecastPage({
    super.key,
    required this.api,
    required this.headers,
    required this.scope,
    required this.offline,
    required this.canSnapshot,
  });
  final ApiClient api;
  final Map<String, String> headers;
  final String? scope;
  final bool offline, canSnapshot;

  @override
  State<CrmForecastPage> createState() => _CrmForecastPageState();
}

class _CrmForecastPageState extends State<CrmForecastPage> {
  static const _paths = {
    'Owner': '/crm/forecast',
    'Team': '/crm/forecast/by-team',
    'Territory': '/crm/forecast/by-territory',
  };
  static const _metrics = {
    'pipelineAmount': 'Total pipeline',
    'weightedAmount': 'Weighted forecast',
    'committedAmount': 'Committed',
    'bestCaseAmount': 'Best case',
    'upsideAmount': 'Upside',
    'invoicedAmount': 'Invoiced',
    'collectedAmount': 'Collected',
  };
  static const _scenarios = {
    'conservative': 'Conservative',
    'expected': 'Expected',
    'aggressive': 'Aggressive',
  };
  String _group = 'Owner';
  Json _filters = {};
  late bool _offline = widget.offline;
  late var _forecast = _load();
  Json? _saved;
  int _generation = 0;
  bool _saving = false;
  String? _error;

  Future<_Forecast> _load() {
    final generation = ++_generation;
    final path = _paths[_group]!;
    final prefix = widget.scope == null
        ? null
        : '${widget.scope}:$path:${widget.headers['X-Suite-Branch'] ?? ''}:forecast:';
    return loadCrmDetail(
      api: widget.api,
      path: path,
      scope: widget.scope,
      cacheKey: prefix == null ? null : '$prefix${jsonEncode(_filters)}',
      headers: widget.headers,
      query: _filters,
      offline: _offline,
      onCached: (record) {
        if (mounted && generation == _generation)
          setState(() => _saved = record);
      },
      clearDeniedSnapshots: prefix == null
          ? null
          : () => clearCrmDetailSnapshots(prefix),
      project: (record) => record,
    );
  }

  void _reload({bool reconnect = false}) {
    if (reconnect) _offline = false;
    _saved = null;
    _error = null;
    _forecast = _load();
  }

  Future<void> _editFilters(bool offline) async {
    final form = GlobalKey<FormState>();
    final draft = {..._filters};
    final result = await showDialog<Json>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('Forecast filters'),
        content: SingleChildScrollView(
          child: Form(
            key: form,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final (key, label) in [
                  ('startDate', 'Start date'),
                  ('endDate', 'End date'),
                ])
                  TextFormField(
                    initialValue: draft[key] as String?,
                    decoration: InputDecoration(
                      labelText: label,
                      hintText: 'YYYY-MM-DD',
                    ),
                    keyboardType: TextInputType.datetime,
                    onChanged: (value) => draft[key] = value.trim(),
                    validator: (input) {
                      final value = input?.trim() ?? '';
                      if (value.isEmpty) return null;
                      final date = DateTime.tryParse(value);
                      if (date == null ||
                          date.year < 1 ||
                          date.toIso8601String().split('T').first != value) {
                        return 'Enter a date as YYYY-MM-DD.';
                      }
                      final start = draft['startDate'] as String?;
                      if (key == 'endDate' &&
                          start != null &&
                          start.isNotEmpty &&
                          value.compareTo(start) < 0) {
                        return 'End date must be on or after start date.';
                      }
                      return null;
                    },
                  ),
                TextFormField(
                  initialValue: draft['currency'] as String?,
                  maxLength: 3,
                  textCapitalization: TextCapitalization.characters,
                  decoration: const InputDecoration(
                    labelText: 'Currency',
                    hintText: 'Company default',
                  ),
                  onChanged: (value) =>
                      draft['currency'] = value.trim().toUpperCase(),
                  validator: (input) {
                    final value = input?.trim() ?? '';
                    return value.isEmpty ||
                            RegExp(r'^[a-zA-Z]{3}$').hasMatch(value)
                        ? null
                        : 'Enter a three-letter currency code.';
                  },
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog, <String, dynamic>{}),
            child: const Text('Clear filters'),
          ),
          FilledButton(
            onPressed: () {
              if (!form.currentState!.validate()) return;
              Navigator.pop(dialog, {
                for (final field in ['startDate', 'endDate', 'currency'])
                  if (draft[field] case final String value
                      when value.isNotEmpty)
                    field: value,
              });
            },
            child: const Text('Apply filters'),
          ),
        ],
      ),
    );
    if (!mounted || result == null) return;
    setState(() {
      _offline = offline;
      _filters = result;
      _reload();
    });
  }

  Future<void> _snapshot(Json filters) async {
    final revision = widget.api.sessionRevision;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('Snapshot forecast'),
        content: Text(
          '${filters['startDate']} to ${filters['endDate']} · ${filters['currency']}',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: const Text('Save snapshot'),
          ),
        ],
      ),
    );
    if (!mounted ||
        confirmed != true ||
        _saving ||
        revision != widget.api.sessionRevision)
      return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.api.request(
        'POST',
        '/crm/forecast/snapshot',
        scopeHeaders: widget.headers,
        data: {
          'snapshotName': 'Manual CRM forecast snapshot',
          for (final key in ['startDate', 'endDate', 'currency'])
            if (filters[key] != null) key: filters[key],
        },
      );
      if (mounted && revision == widget.api.sessionRevision)
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Forecast snapshot saved.')),
        );
    } on ApiFailure catch (error) {
      if (mounted && revision == widget.api.sessionRevision)
        setState(() => _error = error.message);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  String _money(Json row, String key, String? currency) =>
      row[key] == null ? '—' : '${currency ?? ''} ${row[key]}'.trim();

  @override
  Widget build(BuildContext context) => FutureBuilder<_Forecast>(
    future: _forecast,
    builder: (context, snapshot) {
      final loading = snapshot.connectionState != ConnectionState.done;
      final report = loading ? _saved : snapshot.data?.record;
      final live = !loading && snapshot.data?.live == true;
      final offline = !loading && snapshot.data?.live == false;
      final filters = report?['filters'] as Json? ?? {};
      final currency = filters['currency'] as String?;
      final summary = report?['summary'] as Json? ?? {};
      final scenarios = summary['scenarios'] as Json? ?? {};
      final rows = (report?['items'] as List? ?? const []).whereType<Json>();
      return Scaffold(
        appBar: workspaceBar(SuiteArea.crm,
          title: const Text('Forecasting'),
          actions: [
            IconButton(
              tooltip: 'Forecast filters',
              onPressed: _saving || loading
                  ? null
                  : () => _editFilters(_offline || offline),
              icon: const Icon(Icons.tune),
            ),
            IconButton(
              tooltip: 'Refresh forecast',
              onPressed: _saving
                  ? null
                  : () => setState(() => _reload(reconnect: true)),
              icon: const Icon(Icons.refresh),
            ),
          ],
        ),
        body: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Wrap(
              spacing: 8,
              children: [
                for (final group in _paths.keys)
                  ChoiceChip(
                    label: Text(group),
                    selected: _group == group,
                    onSelected: _saving || group == _group
                        ? null
                        : (_) => setState(() {
                            _offline = _offline || offline;
                            _group = group;
                            _reload();
                          }),
                  ),
              ],
            ),
            if (loading) const LinearProgressIndicator(),
            if (!loading && snapshot.hasError)
              SuiteNotice('${snapshot.error}',icon:Icons.info_outline)
            else if (report != null) ...[
              if (!live)
                const ListTile(
                  leading: Icon(Icons.history),
                  title: Text('Saved forecast'),
                ),
              if (filters['startDate'] != null && filters['endDate'] != null)
                ListTile(
                  title: Text(
                    '${filters['startDate']} to ${filters['endDate']}',
                  ),
                ),
              if (live && widget.canSnapshot)
                OutlinedButton(
                  onPressed: _saving ? null : () => _snapshot(filters),
                  child: Text(
                    _saving ? 'Saving snapshot…' : 'Snapshot forecast',
                  ),
                ),
              if (_error case final String error) ListTile(title: Text(error)),
              for (final metric in _metrics.entries)
                ListTile(
                  title: Text(metric.value),
                  trailing: Text(_money(summary, metric.key, currency)),
                ),
              const ListTile(title: Text('Scenario forecast')),
              for (final scenario in _scenarios.entries)
                ListTile(
                  title: Text(scenario.value),
                  trailing: Text(_money(scenarios, scenario.key, currency)),
                ),
              ListTile(title: Text('Forecast by $_group')),
              if (rows.isEmpty)
                const SuiteNotice('No deals for these filters.', icon: Icons.search_off_rounded, hint: 'Try a different search or filter.'),
              for (final row in rows)
                ExpansionTile(
                  title: Text('${row['label']}'),
                  subtitle: Text(
                    '${row['dealCount'] ?? 0} deals · ${_money(row, 'weightedAmount', currency)} weighted',
                  ),
                  children: [
                    for (final metric in _metrics.entries)
                      ListTile(
                        title: Text(metric.value),
                        trailing: Text(_money(row, metric.key, currency)),
                      ),
                  ],
                ),
            ] else if (!loading)
              const SuiteNotice('No saved forecast for these filters.',icon:Icons.cloud_off_outlined, hint:'Connect and refresh to load the latest data.'),
          ],
        ),
      );
    },
  );
}
