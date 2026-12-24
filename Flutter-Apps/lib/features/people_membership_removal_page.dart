import 'package:flutter/material.dart';
import '../workspace_ui.dart';

import '../core/api_client.dart';
import '../core/models.dart';

class PeopleMembershipRemovalPage extends StatefulWidget {
  const PeopleMembershipRemovalPage({
    super.key,
    required this.api,
    required this.person,
    required this.membership,
    required this.isWorkspace,
  });

  final ApiClient api;
  final Json person;
  final Json membership;
  final bool isWorkspace;

  @override
  State<PeopleMembershipRemovalPage> createState() =>
      _PeopleMembershipRemovalPageState();
}

class _PeopleMembershipRemovalPageState
    extends State<PeopleMembershipRemovalPage> {
  static const _base = '/project-management/people-management';
  static const _impactFields = {
    'tasks': 'Open tasks',
    'projects': 'Project ownership',
    'approvals': 'Pending approvals',
    'workflow_approvals': 'Workflow approvals',
  };

  final _reason = TextEditingController();
  late final _session = widget.api.sessionRevision;
  late var _request = _load();
  int? _replacement;
  String _search = '';
  String? _error;
  bool _busy = false;
  bool _needsRefresh = false;

  int get _id => widget.person['id'] as int;
  String get _destinationKey =>
      widget.isWorkspace ? 'workspace_id' : 'project_id';
  Json get _destination => {
    _destinationKey: widget.membership[_destinationKey],
  };
  bool get _current => mounted && _session == widget.api.sessionRevision;

  List<Json> _rows(Json value, String key) =>
      (value[key] as List? ?? []).cast<Json>();

  bool _hasImpact(Json preview) =>
      _impactFields.keys.any((key) => _rows(preview, key).isNotEmpty);

  Future<({Json preview, List<Json> candidates})> _load() async {
    if (!_current) throw ApiFailure('Your session ended. Sign in again.', 401);
    final preview =
        await widget.api.request(
              'GET',
              '$_base/$_id/preview',
              query: _destination,
            )
            as Json;
    if (!_current) throw ApiFailure('Your session ended. Sign in again.', 401);
    if (!_hasImpact(preview)) {
      return (preview: preview, candidates: const <Json>[]);
    }
    final candidates =
        await widget.api.request(
              'GET',
              '$_base/directory',
              query: {..._destination, 'status': 'active'},
            )
            as Json;
    if (!_current) throw ApiFailure('Your session ended. Sign in again.', 401);
    return (
      preview: preview,
      candidates: _rows(
        candidates,
        'items',
      ).where((row) => row['id'] != _id).toList(),
    );
  }

  void _reload() => setState(() {
    _needsRefresh = false;
    _error = null;
    _replacement = null;
    _request = _load();
  });

  Future<void> _remove(Json preview) async {
    if (_busy || !_current || _needsRefresh) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.api.request(
        'POST',
        '$_base/$_id/actions',
        data: {
          ..._destination,
          'action': widget.isWorkspace ? 'remove_workspace' : 'remove_project',
          'reason': _reason.text.trim(),
          'preview_version': preview['version'],
          if (_replacement != null) 'replacement_user_id': _replacement,
        },
      );
      if (!mounted || _session != widget.api.sessionRevision) return;
      Navigator.of(context).pop(true);
    } catch (error) {
      if (_current) {
        setState(() {
          _error = '$error';
          _needsRefresh = error is ApiFailure && error.status == 409;
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_busy,
    child: Scaffold(
      appBar: workspaceBar(SuiteArea.hr,
        title: Text(
          widget.isWorkspace ? 'Remove from workspace' : 'Remove from project',
        ),
      ),
      body: FutureBuilder(
        future: _request,
        builder: (context, snapshot) {
          if (!_current) return const SizedBox.shrink();
          if (snapshot.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snapshot.hasError) {
            return ListTile(
              title: Text('${snapshot.error}'),
              trailing: TextButton(
                onPressed: _reload,
                child: const Text('Retry preview'),
              ),
            );
          }
          final result = snapshot.requireData;
          final preview = result.preview;
          final blockers = preview['blockers'] as List? ?? [];
          final ownsWorkspace =
              (preview['owned_workspace_ids'] as List? ?? []).isNotEmpty;
          final hasImpact = _hasImpact(preview);
          final query = _search.toLowerCase().trim();
          final candidates = result.candidates.where(
            (row) =>
                row['id'] == _replacement ||
                '${row['name']} ${row['email']}'.toLowerCase().contains(query),
          );
          final canApply =
              !_busy &&
              !_needsRefresh &&
              blockers.isEmpty &&
              !ownsWorkspace &&
              preview['version'] is String &&
              (!hasImpact || _replacement != null) &&
              _reason.text.trim().length >= 3;
          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Text(
                '${widget.person['name']} · ${widget.membership['name']}',
                style: Theme.of(context).textTheme.titleLarge,
              ),
              Text(
                widget.isWorkspace
                    ? 'This removes access to this workspace and its project teams.'
                    : 'This removes this project team membership.',
              ),
              if (_busy) const LinearProgressIndicator(),
              if (_error != null) Text(_error!),
              if (_needsRefresh)
                TextButton(
                  onPressed: _reload,
                  child: const Text('Refresh impact preview'),
                ),
              const ListTile(title: Text('Affected work')),
              if (!hasImpact) const Text('No open work requires handover.'),
              for (final field in _impactFields.entries)
                if (_rows(preview, field.key).isNotEmpty)
                  ExpansionTile(
                    initiallyExpanded: true,
                    title: Text(field.value),
                    children: [
                      for (final row in _rows(preview, field.key))
                        ListTile(
                          title: Text(
                            '${row['title'] ?? row['name'] ?? row['status'] ?? row['id']}',
                          ),
                        ),
                    ],
                  ),
              for (final blocker in blockers) Text('$blocker'),
              if (ownsWorkspace)
                const Text(
                  'Transfer workspace ownership before removing this person.',
                ),
              if (hasImpact && blockers.isEmpty && !ownsWorkspace) ...[
                TextField(
                  enabled: !_busy,
                  onChanged: (value) => setState(() => _search = value),
                  decoration: const InputDecoration(
                    labelText: 'Find a replacement',
                  ),
                ),
                DropdownButtonFormField<int>(
                  borderRadius: menuCorners,
                  menuMaxHeight: 360,
                  icon: const MenuChevron(),
                  key: ValueKey(_replacement),
                  initialValue: _replacement,
                  isExpanded: true,
                  decoration: const InputDecoration(
                    labelText: 'Transfer open work to',
                  ),
                  items: [
                    for (final row in candidates)
                      DropdownMenuItem(
                        value: row['id'] as int,
                        child: Text(
                          '${row['name']} · ${row['email']}',
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                  ],
                  onChanged: _busy || result.candidates.isEmpty
                      ? null
                      : (value) => setState(() => _replacement = value),
                ),
                if (result.candidates.isEmpty)
                  const Text(
                    'No active replacement is available in this scope.',
                  ),
              ],
              TextField(
                controller: _reason,
                enabled: !_busy,
                maxLength: 1000,
                onChanged: (_) => setState(() {}),
                decoration: const InputDecoration(labelText: 'Removal reason'),
              ),
              FilledButton(
                onPressed: canApply ? () => _remove(preview) : null,
                child: Text(
                  widget.isWorkspace
                      ? 'Remove workspace membership'
                      : 'Remove project membership',
                ),
              ),
            ],
          );
        },
      ),
    ),
  );
}
