import 'dart:convert';

import 'package:flutter/material.dart';
import '../workspace_ui.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../core/api_client.dart';
import '../core/models.dart';
import '../core/suite_read_cache.dart';
import 'people_membership_page.dart';

class PeopleDirectoryPage extends StatefulWidget {
  const PeopleDirectoryPage({
    super.key,
    required this.api,
    this.cacheScope,
    this.offline = false,
  });

  final ApiClient api;
  final String? cacheScope;
  final bool offline;

  @override
  State<PeopleDirectoryPage> createState() => _PeopleDirectoryPageState();
}

class _PeopleDirectoryPageState extends State<PeopleDirectoryPage> {
  static const _path = '/users/directory';
  static const _pageSize = 200;
  static const _storage = FlutterSecureStorage();
  final _search = TextEditingController();
  late final _session = widget.api.sessionRevision;
  final _categories = <String>{};
  String? _role;
  int? _workspace;
  int? _team;
  Json? _directory;
  bool _loading = false;
  bool _saved = false;
  String? _error;
  List<Json> _views = [];
  bool _savingViews = false;

  String? get _viewsKey => widget.cacheScope == null
      ? null
      : 'people_directory_views_${Uri.encodeComponent(widget.cacheScope!)}';

  List<Json> _rows(String key) =>
      (_directory?[key] as List? ?? []).cast<Json>();
  List<Json> get _people => _rows('items');
  List<Json> get _workspaces => _rows('workspaces');
  List<Json> get _teams => _rows('teams');

  String? get _cacheKey =>
      widget.cacheScope == null ? null : '${widget.cacheScope}:$_path';

  @override
  void initState() {
    super.initState();
    _load(offline: widget.offline);
    _loadViews();
  }

  Future<void> _loadViews() async {
    final key = _viewsKey;
    if (key == null) return;
    _savingViews = true;
    try {
      final raw = await _storage.read(key: key);
      if (raw != null && mounted && _session == widget.api.sessionRevision) {
        _views = (jsonDecode(raw) as List).whereType<Json>().toList();
      }
    } catch (_) {
      // A local storage read failure does not affect directory results.
    } finally {
      if (mounted) setState(() => _savingViews = false);
    }
  }

  Future<void> _writeViews(List<Json> views) async {
    final key = _viewsKey;
    if (key == null || _savingViews || _session != widget.api.sessionRevision) {
      return;
    }
    setState(() => _savingViews = true);
    try {
      await _storage.write(key: key, value: jsonEncode(views));
      if (mounted && _session == widget.api.sessionRevision) {
        setState(() => _views = views);
      }
    } catch (_) {
      if (mounted && _session == widget.api.sessionRevision) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Could not update saved directory views.'),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _savingViews = false);
    }
  }

  Future<void> _saveView() async {
    var name = '';
    final savedName = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Save directory view'),
        content: TextField(
          autofocus: true,
          maxLength: 60,
          onChanged: (value) => name = value.trim(),
          decoration: const InputDecoration(labelText: 'View name'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () {
              if (name.isNotEmpty) Navigator.pop(context, name);
            },
            child: const Text('Save'),
          ),
        ],
      ),
    );
    if (savedName == null ||
        !mounted ||
        _session != widget.api.sessionRevision) {
      return;
    }
    final next = [
      ..._views.where((view) => view['name'] != savedName),
      {
        'name': savedName,
        'query': _search.text,
        'workspace': _workspace,
        'team': _team,
        'role': _role,
        'categories': _categories.toList(),
      },
    ];
    await _writeViews(
      next.skip(next.length > 20 ? next.length - 20 : 0).toList(),
    );
  }

  void _restoreView(Json view) => setState(() {
    _search.text = view['query'] as String? ?? '';
    _workspace = _workspaces.any((row) => row['id'] == view['workspace'])
        ? view['workspace'] as int?
        : null;
    _team =
        _teams.any(
          (row) =>
              row['id'] == view['team'] &&
              (_workspace == null || row['workspace_id'] == _workspace),
        )
        ? view['team'] as int?
        : null;
    _role = _people.any((row) => row['role'] == view['role'])
        ? view['role'] as String?
        : null;
    final available = _people
        .expand(
          (row) => (row['work_categories'] as List? ?? []).whereType<String>(),
        )
        .toSet();
    _categories
      ..clear()
      ..addAll(
        (view['categories'] as List? ?? []).whereType<String>().where(
          available.contains,
        ),
      );
  });

  Widget _savedViews() => ExpansionTile(
    title: const Text('Saved directory views'),
    children: [
      for (final view in _views)
        ListTile(
          title: Text('${view['name']}'),
          onTap: _savingViews ? null : () => _restoreView(view),
          trailing: IconButton(
            tooltip: 'Remove ${view['name']}',
            onPressed: _savingViews
                ? null
                : () => _writeViews(
                    _views
                        .where((item) => item['name'] != view['name'])
                        .toList(),
                  ),
            icon: const Icon(LucideIcons.trash2),
          ),
        ),
      TextButton(
        onPressed: _savingViews ? null : _saveView,
        child: const Text('Save current filters'),
      ),
    ],
  );

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _load({bool offline = false}) async {
    if (_loading) return;
    final revision = _session;
    if (revision != widget.api.sessionRevision) return;
    final key = _cacheKey;
    setState(() {
      _loading = true;
      _error = null;
    });
    bool current() => mounted && revision == widget.api.sessionRevision;
    Future<Json?> readSaved() async {
      if (key == null) return null;
      try {
        return (await SuiteReadCache.read(key))?.firstOrNull;
      } catch (_) {
        return null;
      }
    }

    var pending = !offline;
    final cached = readSaved().then((saved) {
      if (saved != null && pending && current() && _directory == null) {
        setState(() {
          _directory = saved;
          _saved = true;
        });
      }
      return saved;
    });
    try {
      if (!offline) {
        try {
          final records = <int, Json>{};
          var page = 1;
          Json? initial;
          do {
            final data =
                await widget.api.request(
                      'GET',
                      _path,
                      query: {'page': page++, 'page_size': _pageSize},
                    )
                    as Json;
            if (!current()) return;
            initial ??= data;
            final items = (data['items'] as List).cast<Json>();
            for (final row in items) {
              records[row['id'] as int] = {
                for (final field in [
                  'id',
                  'name',
                  'email',
                  'role',
                  'is_active',
                  'work_categories',
                  'workspace_ids',
                ])
                  field: row[field],
              };
            }
            if (items.length < _pageSize) break;
          } while ((page - 1) * _pageSize < (initial['total'] as int));
          final directory = {
            'items': records.values.toList(),
            'workspaces': initial['workspaces'],
            'teams': initial['teams'],
            'total': initial['total'],
          };
          pending = false;
          setState(() {
            _directory = directory;
            _saved = false;
          });
          if (key != null) {
            try {
              await SuiteReadCache.write(key, [directory]);
            } catch (_) {}
          }
          return;
        } on ApiFailure catch (error) {
          if (!error.connectionFailure && (error.status ?? 0) < 500) {
            if (key != null && const {401, 403, 404}.contains(error.status)) {
              try {
                await SuiteReadCache.clear(key);
              } catch (_) {}
            }
            rethrow;
          }
        }
      }
      pending = false;
      final saved = await cached;
      if (!current()) return;
      if (saved == null) {
        throw ApiFailure('Connect to load the people directory.');
      }
      setState(() {
        _directory = saved;
        _saved = true;
      });
    } catch (error) {
      if (current()) {
        setState(() {
          _directory = null;
          _error = '$error';
        });
      }
    } finally {
      pending = false;
      if (mounted) setState(() => _loading = false);
    }
  }

  List<Json> _memberTeams(Json person) => _teams
      .where(
        (team) => (team['member_ids'] as List? ?? []).contains(person['id']),
      )
      .toList();

  List<Json> _memberWorkspaces(Json person) => _workspaces
      .where(
        (workspace) =>
            (person['workspace_ids'] as List? ?? []).contains(workspace['id']),
      )
      .toList();

  String _roleLabel(Object? role) => '${role ?? 'User'}'.replaceAll('_', ' ');

  bool _matches(Json person, String query, Set<Object?>? members) {
    return '${person['name']} ${person['email']}'.toLowerCase().contains(
          query,
        ) &&
        (_role == null || person['role'] == _role) &&
        (_workspace == null ||
            (person['workspace_ids'] as List? ?? []).contains(_workspace)) &&
        (members == null || members.contains(person['id'])) &&
        (_categories.isEmpty ||
            (person['work_categories'] as List? ?? []).any(
              _categories.contains,
            ));
  }

  Future<void> _open(Json person) async {
    final manage = await _preview(person);
    if (!mounted || manage != true || _session != widget.api.sessionRevision) {
      return;
    }
    final changed = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => PeopleMembershipPage(api: widget.api, person: person),
      ),
    );
    if (changed == true && mounted) await _load();
  }

  Future<bool?> _preview(Json person) => showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (context) => SafeArea(
      child: FractionallySizedBox(
        heightFactor: .7,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Text(
              '${person['name']}',
              style: Theme.of(context).textTheme.headlineSmall,
            ),
            SelectableText('${person['email']}'),
            Text(
              '${_roleLabel(person['role'])} · ${person['is_active'] == true ? 'Active' : 'Inactive'}',
            ),
            const SizedBox(height: 16),
            const Text('Employee categories'),
            Wrap(
              spacing: 8,
              children: [
                for (final category
                    in (person['work_categories'] as List? ?? []))
                  Chip(label: Text('$category')),
                if ((person['work_categories'] as List? ?? []).isEmpty)
                  const Text('Unassigned'),
              ],
            ),
            const SizedBox(height: 16),
            const Text('Workspaces'),
            for (final workspace in _memberWorkspaces(person))
              ListTile(
                leading: const Icon(LucideIcons.briefcase),
                title: Text('${workspace['name']}'),
              ),
            if (_memberWorkspaces(person).isEmpty)
              const Text('No workspace membership'),
            const Text('Teams'),
            for (final team in _memberTeams(person))
              ListTile(
                leading: const Icon(LucideIcons.users),
                title: Text('${team['name']}'),
              ),
            if (_memberTeams(person).isEmpty) const Text('No team membership'),
            if (!_saved && person['is_active'] == true)
              OutlinedButton(
                onPressed: () => Navigator.of(context).pop(true),
                child: const Text('Add to workspace / project'),
              ),
          ],
        ),
      ),
    ),
  );

  Widget _filters() {
    final roles =
        _people
            .map((person) => person['role'])
            .whereType<String>()
            .toSet()
            .toList()
          ..sort();
    final categories =
        _people
            .expand(
              (person) => (person['work_categories'] as List? ?? [])
                  .whereType<String>(),
            )
            .toSet()
            .toList()
          ..sort();
    final teams = _teams
        .where(
          (team) => _workspace == null || team['workspace_id'] == _workspace,
        )
        .toList();
    return ExpansionTile(
      title: const Text('Filters'),
      childrenPadding: const EdgeInsets.symmetric(horizontal: 16),
      children: [
        DropdownButtonFormField<int>(
          borderRadius: menuCorners,
          menuMaxHeight: 360,
          icon: const MenuChevron(),
          key: ValueKey(('workspace', _workspace)),
          initialValue: _workspaces.any((row) => row['id'] == _workspace)
              ? _workspace
              : null,
          isExpanded: true,
          decoration: const InputDecoration(labelText: 'Workspace'),
          items: [
            const DropdownMenuItem(child: Text('All workspaces')),
            for (final workspace in _workspaces)
              DropdownMenuItem(
                value: workspace['id'] as int,
                child: Text('${workspace['name']}'),
              ),
          ],
          onChanged: (value) => setState(() {
            _workspace = value;
            _team = null;
          }),
        ),
        DropdownButtonFormField<int>(
          borderRadius: menuCorners,
          menuMaxHeight: 360,
          icon: const MenuChevron(),
          key: ValueKey(('team', _team, _workspace)),
          initialValue: teams.any((row) => row['id'] == _team) ? _team : null,
          isExpanded: true,
          decoration: const InputDecoration(labelText: 'Team'),
          items: [
            const DropdownMenuItem(child: Text('All teams')),
            for (final team in teams)
              DropdownMenuItem(
                value: team['id'] as int,
                child: Text('${team['name']}'),
              ),
          ],
          onChanged: (value) => setState(() => _team = value),
        ),
        DropdownButtonFormField<String>(
          borderRadius: menuCorners,
          menuMaxHeight: 360,
          icon: const MenuChevron(),
          key: ValueKey(('role', _role)),
          isExpanded: true,
          initialValue: roles.contains(_role) ? _role : null,
          decoration: const InputDecoration(labelText: 'Role'),
          items: [
            const DropdownMenuItem(child: Text('All roles')),
            for (final role in roles)
              DropdownMenuItem(value: role, child: Text(_roleLabel(role))),
          ],
          onChanged: (value) => setState(() => _role = value),
        ),
        if (categories.isNotEmpty) ...[
          const ListTile(title: Text('Employee categories')),
          Wrap(
            spacing: 8,
            children: [
              for (final category in categories)
                FilterChip(
                  label: Text(category),
                  selected: _categories.contains(category),
                  onSelected: (selected) => setState(() {
                    if (selected) {
                      _categories.add(category);
                    } else {
                      _categories.remove(category);
                    }
                  }),
                ),
            ],
          ),
        ],
        TextButton(
          onPressed: () => setState(() {
            _search.clear();
            _workspace = null;
            _team = null;
            _role = null;
            _categories.clear();
          }),
          child: const Text('Clear filters'),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_session != widget.api.sessionRevision) return const SizedBox.shrink();
    final query = _search.text.toLowerCase().trim();
    final selectedTeam = _teams
        .where((team) => team['id'] == _team)
        .firstOrNull;
    final members = (selectedTeam?['member_ids'] as List?)?.toSet();
    final people = _people
        .where((person) => _matches(person, query, members))
        .toList();
    return Scaffold(
      appBar: workspaceBar(SuiteArea.hr,
        title: const Text('People directory'),
        actions: [
          IconButton(
            tooltip: 'Refresh people',
            icon: const Icon(LucideIcons.refreshCw),
            onPressed: _loading ? null : _load,
          ),
        ],
      ),
      body: CustomScrollView(
        slivers: [
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (_loading) const LinearProgressIndicator(),
                  if (_error != null) Text(_error!),
                  if (_saved && _directory != null)
                    Text(
                      _loading
                          ? 'Saved people directory · refreshing'
                          : 'Saved people directory · offline',
                    ),
                  if (_directory != null) ...[
                    TextField(
                      controller: _search,
                      onChanged: (_) => setState(() {}),
                      decoration: const InputDecoration(
                        labelText: 'Search name or email',
                        prefixIcon: Icon(LucideIcons.search),
                      ),
                    ),
                    _filters(),
                    if (_viewsKey != null) _savedViews(),
                    Text('${people.length} of ${_directory!['total']} users'),
                    if (people.isEmpty)
                      const Text('No users match these filters.'),
                  ],
                ],
              ),
            ),
          ),
          SliverList.builder(
            itemCount: people.length,
            itemBuilder: (context, index) {
              final person = people[index];
              return ListTile(
                leading: const Icon(LucideIcons.userRound),
                title: Text('${person['name']}'),
                subtitle: Text(
                  '${_roleLabel(person['role'])} · ${person['email']}',
                ),
                trailing: const Icon(LucideIcons.chevronRight),
                onTap: () => _open(person),
              );
            },
          ),
        ],
      ),
    );
  }
}
