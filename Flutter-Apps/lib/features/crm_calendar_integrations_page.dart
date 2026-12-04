import 'package:flutter/material.dart';

import '../core/api_client.dart';
import '../core/models.dart';

class CrmCalendarIntegrationsPage extends StatefulWidget {
  const CrmCalendarIntegrationsPage({
    super.key,
    required this.api,
    required this.headers,
  });

  final ApiClient api;
  final Map<String, String> headers;

  @override
  State<CrmCalendarIntegrationsPage> createState() =>
      _CrmCalendarIntegrationsPageState();
}

class _CrmCalendarIntegrationsPageState
    extends State<CrmCalendarIntegrationsPage> {
  static const _path = '/crm/calendar-integrations';
  static const _providers = {
    'google': 'Google Calendar',
    'outlook': 'Outlook Calendar',
    'mock': 'Development calendar',
  };
  late final _session = widget.api.sessionRevision;
  late Future<List<Json>> _connections = _load();
  bool _busy = false;
  String? _message;
  String? _error;

  Future<List<Json>> _load() async {
    final response =
        await widget.api.request('GET', _path, scopeHeaders: widget.headers)
            as Json;
    return (response['items'] as List).cast<Json>();
  }

  Future<void> _change(String method, String path, {Json? data}) async {
    if (_busy || _session != widget.api.sessionRevision) return;
    setState(() {
      _busy = true;
      _message = null;
      _error = null;
    });
    try {
      final response =
          await widget.api.request(
                method,
                path,
                data: data,
                scopeHeaders: widget.headers,
              )
              as Json;
      if (!mounted || _session != widget.api.sessionRevision) return;
      setState(() {
        _message = switch (method) {
          'DELETE' => 'Calendar disconnected.',
          'PUT' => 'Sync settings saved.',
          _ when path.endsWith('/connect') => 'Development calendar connected.',
          _ when response['skipped'] == true =>
            'Calendar sync is already running.',
          _ =>
            "${response['imported'] ?? 0} imported, ${response['exported'] ?? 0} exported.",
        };
        _connections = _load();
      });
    } on ApiFailure catch (error) {
      if (mounted && _session == widget.api.sessionRevision) {
        setState(() => _error = error.message);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _disconnect(int id, String name) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Disconnect $name?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Disconnect'),
          ),
        ],
      ),
    );
    if (confirmed == true && mounted) await _change('DELETE', '$_path/$id');
  }

  Widget _provider(String provider, String name, Json? connection) {
    final id = connection?['id'];
    final sync = connection?['sync'] as Json?;
    final connected = connection?['connected'] == true && id is int;
    final syncPath = '$_path/$id/sync';
    final enabled = sync?['enabled'] == true;
    final target = sync?['importTarget'] == 'pms' ? 'pms' : 'crm';
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(name, style: Theme.of(context).textTheme.titleMedium),
            Text(connected ? 'Connected' : 'Disconnected'),
            if (!connected && provider == 'mock')
              OutlinedButton(
                onPressed: _busy
                    ? null
                    : () => _change(
                        'POST',
                        '$_path/connect',
                        data: {'provider': 'mock', 'mock': true},
                      ),
                child: const Text('Connect development calendar'),
              ),
            if (connected && provider != 'mock' && sync != null) ...[
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Automatic sync'),
                value: enabled,
                onChanged: _busy
                    ? null
                    : (value) => _change(
                        'PUT',
                        syncPath,
                        data: {'enabled': value, 'import_target': target},
                      ),
              ),
              DropdownButtonFormField<String>(
                key: ValueKey((id, target)),
                initialValue: target,
                decoration: const InputDecoration(
                  labelText: 'Import external events to',
                ),
                items: const [
                  DropdownMenuItem(
                    value: 'crm',
                    child: Text('Sales / CRM meetings'),
                  ),
                  DropdownMenuItem(value: 'pms', child: Text('PMS calendar')),
                ],
                onChanged: _busy
                    ? null
                    : (value) => _change(
                        'PUT',
                        syncPath,
                        data: {'enabled': enabled, 'import_target': value},
                      ),
              ),
              if (sync['lastSyncedAt'] case final String time)
                Text('Last sync ${DateTime.tryParse(time)?.toLocal() ?? time}'),
              if (sync['lastError'] case final String error) Text(error),
              if (sync['conflicts'] case final int count when count > 0)
                Text('$count calendar conflicts need review in the web app.'),
              OutlinedButton(
                onPressed: _busy ? null : () => _change('POST', syncPath),
                child: const Text('Sync now'),
              ),
            ],
            if (connected)
              TextButton(
                onPressed: _busy ? null : () => _disconnect(id, name),
                child: const Text('Disconnect'),
              ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('Calendar Integrations'),
      actions: [
        IconButton(
          tooltip: 'Refresh connections',
          onPressed: _busy
              ? null
              : () => setState(() {
                  _connections = _load();
                }),
          icon: const Icon(Icons.refresh),
        ),
      ],
    ),
    body: FutureBuilder(
      future: _connections,
      builder: (context, snapshot) {
        if (_session != widget.api.sessionRevision) {
          return const SizedBox.shrink();
        }
        if (snapshot.connectionState != ConnectionState.done) {
          return const Center(child: CircularProgressIndicator());
        }
        if (snapshot.hasError) return Center(child: Text('${snapshot.error}'));
        final byProvider = {
          for (final row in snapshot.requireData) row['provider']: row,
        };
        return ListView(
          padding: const EdgeInsets.all(16),
          children: [
            if (_message != null) Text(_message!),
            if (_error != null) Text(_error!),
            const Text(
              'Connect Google Calendar or Outlook Calendar in the web app to enable two-way sync.',
            ),
            for (final entry in _providers.entries)
              _provider(entry.key, entry.value, byProvider[entry.key]),
          ],
        );
      },
    ),
  );
}
