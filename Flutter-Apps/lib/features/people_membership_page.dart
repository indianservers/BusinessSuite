import 'package:flutter/material.dart';

import '../core/api_client.dart';
import '../core/models.dart';

class PeopleMembershipPage extends StatefulWidget {
  const PeopleMembershipPage({
    super.key,
    required this.api,
    required this.person,
  });

  final ApiClient api;
  final Json person;

  @override
  State<PeopleMembershipPage> createState() => _PeopleMembershipPageState();
}

class _PeopleMembershipPageState extends State<PeopleMembershipPage> {
  static const _base = '/project-management/people-management';
  final _workspaceIds = <int>{};
  final _projectIds = <int>{};
  final _reason = TextEditingController();
  late final _revision = widget.api.sessionRevision;
  late var _options = _load();
  bool _busy = false;
  Json? _saved;
  String? _error;

  bool get _current => mounted && _revision == widget.api.sessionRevision;
  int get _personId => widget.person['id'] as int;

  Future<({Json person, Json options})> _load() async {
    final revision = _revision;
    final results = await Future.wait([
      widget.api.request('GET', '$_base/$_personId'),
      widget.api.request('GET', '$_base/options'),
    ]);
    if (revision != widget.api.sessionRevision) {
      throw ApiFailure('Your session ended. Sign in again.', 401);
    }
    return (person: results.first as Json, options: results.last as Json);
  }

  List<Json> _rows(Json data, String key) =>
      (data[key] as List? ?? []).cast<Json>();

  Future<void> _save() async {
    if (_busy || !_current || _saved != null) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final result =
          await widget.api.request(
                'POST',
                '$_base/memberships/bulk',
                data: {
                  'user_ids': [_personId],
                  'workspace_ids': _workspaceIds.toList(),
                  'project_ids': _projectIds.toList(),
                  'role': 'Member',
                  'reason': _reason.text.trim(),
                },
              )
              as Json;
      if (_current) setState(() => _saved = result);
    } catch (error) {
      if (_current) setState(() => _error = '$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _destination(
    Json row,
    Set<int> selected,
    int limit, {
    String? subtitle,
  }) {
    final id = row['id'] as int;
    final checked = selected.contains(id);
    return CheckboxListTile(
      title: Text('${row['name']}'),
      subtitle: subtitle == null ? null : Text(subtitle),
      value: checked,
      onChanged: _busy || (!checked && selected.length >= limit)
          ? null
          : (value) => setState(() {
              if (value == true) {
                selected.add(id);
              } else {
                selected.remove(id);
              }
            }),
    );
  }

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => PopScope<bool>(
    canPop: !_busy && _saved == null,
    onPopInvokedWithResult: (didPop, _) {
      if (!didPop && !_busy && _saved != null) Navigator.of(context).pop(true);
    },
    child: Scaffold(
      appBar: AppBar(title: const Text('Workspace & project assignments')),
      body: FutureBuilder(
        future: _options,
        builder: (context, snapshot) {
          if (!_current) return const SizedBox.shrink();
          if (snapshot.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snapshot.hasError) {
            return ListTile(
              title: Text('${snapshot.error}'),
              trailing: TextButton(
                onPressed: () => setState(() => _options = _load()),
                child: const Text('Retry'),
              ),
            );
          }
          final data = snapshot.requireData;
          final permissions = data.person['permissions'] as Json?;
          final allowed =
              permissions?['memberships'] == true &&
              data.person['status'] == 'active';
          final workspaceMemberships = _rows(
            data.person,
            'workspaces',
          ).map((row) => row['workspace_id']).toSet();
          final projectMemberships = _rows(
            data.person,
            'projects',
          ).map((row) => row['project_id']).toSet();
          final workspaces = _rows(
            data.options,
            'workspaces',
          ).where((row) => !workspaceMemberships.contains(row['id'])).toList();
          final projects = _rows(
            data.options,
            'projects',
          ).where((row) => !projectMemberships.contains(row['id'])).toList();
          final saved = _saved;
          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Text(
                '${widget.person['name']}',
                style: Theme.of(context).textTheme.titleLarge,
              ),
              if (_busy) const LinearProgressIndicator(),
              if (_error != null) Text(_error!),
              if (saved != null) ...[
                const Text('Memberships saved'),
                for (final warning in saved['warnings'] as List? ?? [])
                  Text('$warning'),
                FilledButton(
                  onPressed: _busy
                      ? null
                      : () => Navigator.of(context).pop(true),
                  child: const Text('Done'),
                ),
              ] else if (!allowed)
                Text(
                  '${(data.person['unavailable_reasons'] as Json?)?['memberships'] ?? 'Membership changes are unavailable for this account.'}',
                )
              else if (workspaces.isEmpty && projects.isEmpty)
                const Text('No additional destinations are available.')
              else ...[
                if (workspaces.isNotEmpty) const Text('Workspaces'),
                for (final row in workspaces)
                  _destination(row, _workspaceIds, 30),
                if (projects.isNotEmpty) const Text('Projects'),
                for (final row in projects)
                  _destination(
                    row,
                    _projectIds,
                    100,
                    subtitle: row['project_key'] as String?,
                  ),
                TextField(
                  controller: _reason,
                  enabled: !_busy,
                  maxLength: 1000,
                  decoration: const InputDecoration(labelText: 'Reason'),
                  onChanged: (_) => setState(() {}),
                ),
                FilledButton(
                  onPressed:
                      _busy ||
                          _reason.text.trim().length < 3 ||
                          (_workspaceIds.isEmpty && _projectIds.isEmpty)
                      ? null
                      : _save,
                  child: const Text('Add memberships'),
                ),
              ],
            ],
          );
        },
      ),
    ),
  );
}
