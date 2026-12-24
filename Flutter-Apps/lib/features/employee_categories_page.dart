import 'package:flutter/material.dart';
import '../workspace_ui.dart';
import 'package:uuid/uuid.dart';

import '../core/api_client.dart';
import '../core/models.dart';
import '../core/suite_read_cache.dart';
import 'employee_category_services.dart';

class EmployeeCategoriesPage extends StatefulWidget {
  const EmployeeCategoriesPage({
    super.key,
    required this.api,
    this.cacheScope,
    this.offline = false,
  });

  final ApiClient api;
  final String? cacheScope;
  final bool offline;

  @override
  State<EmployeeCategoriesPage> createState() => _EmployeeCategoriesPageState();
}

class _EmployeeCategoriesPageState extends State<EmployeeCategoriesPage> {
  static const _path = '/access/services/employee-categories';
  Json? _snapshot;
  List<Json>? _draft;
  Map<int, Json> _serviceLinks = {};
  Json? _serviceBranch;
  bool _cached = false;
  bool _busy = true;
  String? _message;

  String? get _cacheKey =>
      widget.cacheScope == null ? null : '${widget.cacheScope}:$_path';

  List<Json> get _rows =>
      _draft ?? (_snapshot?['categories'] as List? ?? []).cast<Json>();
  bool get _editable => !_busy && !_cached && _snapshot?['can_manage'] == true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  bool _current(int revision) =>
      mounted && revision == widget.api.sessionRevision;

  Future<void> _cache(Json data) async {
    final key = _cacheKey;
    if (key == null) return;
    try {
      await SuiteReadCache.write(key, [data]);
    } catch (_) {}
  }

  Future<void> _load({bool retry = false}) async {
    final revision = widget.api.sessionRevision;
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      if (!widget.offline || retry) {
        try {
          final data = await widget.api.request('GET', _path) as Json;
          if (!_current(revision)) return;
          setState(() {
            _snapshot = data;
            _cached = false;
          });
          await _cache(data);
          return;
        } on ApiFailure catch (error) {
          if (!error.connectionFailure && (error.status ?? 0) < 500) {
            final key = _cacheKey;
            if (key != null && const {401, 403, 404}.contains(error.status)) {
              await SuiteReadCache.clear(key);
            }
            rethrow;
          }
        }
      }
      final key = _cacheKey;
      final rows = key == null ? null : await SuiteReadCache.read(key);
      if (!_current(revision)) return;
      if (rows == null || rows.isEmpty) {
        throw ApiFailure('Connect to load employee categories.');
      }
      setState(() {
        _snapshot = rows.first;
        _cached = true;
      });
    } catch (error) {
      if (_current(revision)) {
        setState(() {
          _snapshot = null;
          _message = '$error';
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Json _payload(Json node) => {
    'id': node['id'],
    'name': node['name'],
    'active': node['active'] ?? true,
  };

  Future<void> _save() async {
    final revision = widget.api.sessionRevision;
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      final result =
          await widget.api.request(
                'PUT',
                _path,
                data: {
                  'version': _snapshot!['version'],
                  if (_serviceLinks.isNotEmpty)
                    'service_links': _serviceLinks.values.toList(),
                  'categories': [
                    for (final row in _rows)
                      {
                        ..._payload(row),
                        'children': _children(row).map(_payload).toList(),
                      },
                  ],
                },
                scopeHeaders: _serviceLinks.isEmpty
                    ? const {}
                    : _serviceHeaders,
              )
              as Json;
      if (!_current(revision)) return;
      setState(() {
        _snapshot = result;
        _draft = null;
        _serviceLinks = {};
        _message = 'Employee categories saved.';
      });
      await _cache(result);
    } catch (error) {
      if (_current(revision)) setState(() => _message = '$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  List<Json> _children(Json category) =>
      (category['children'] as List? ?? []).cast<Json>();

  Future<void> _edit({Json? category, Json? node, bool child = false}) async {
    var name = node?['name'] as String? ?? '';
    final form = GlobalKey<FormState>();
    var active = node?['active'] != false;
    final label = child ? 'Subcategory' : 'Category';
    final result = await showDialog<Json>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: Text(
            '${node == null ? 'Add' : 'Edit'} ${label.toLowerCase()}',
          ),
          content: Form(
            key: form,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextFormField(
                    initialValue: name,
                    onChanged: (value) => name = value,
                    autofocus: true,
                    maxLength: 80,
                    decoration: InputDecoration(labelText: '$label name'),
                    validator: (value) {
                      final clean = value?.trim() ?? '';
                      if (clean.isEmpty || clean.contains('>')) {
                        return 'Enter a name without >.';
                      }
                      return null;
                    },
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(active ? 'Active' : 'Archived'),
                    value: active,
                    onChanged: (value) => setDialogState(() => active = value),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel'),
            ),
            if (node != null)
              TextButton(
                onPressed: () => Navigator.pop(context, <String, dynamic>{}),
                child: const Text('Delete'),
              ),
            FilledButton(
              onPressed: () {
                if (!form.currentState!.validate()) return;
                Navigator.pop(context, {
                  ...?node,
                  'id': node?['id'] ?? const Uuid().v4(),
                  'name': name.trim().replaceAll(RegExp(r'\s+'), ' '),
                  'active': active,
                });
              },
              child: const Text('Done'),
            ),
          ],
        ),
      ),
    );
    if (result == null || !mounted || !_editable) return;
    setState(() {
      _message = null;
      if (child) {
        _draft = _replace(_rows, category, {
          ...category!,
          'children': _replace(_children(category), node, result),
        });
      } else {
        _draft = _replace(_rows, node, result);
      }
    });
  }

  List<Json> _replace(List<Json> rows, Json? node, Json result) => [
    for (final row in rows)
      if (row['id'] != node?['id']) row else if (result.isNotEmpty) result,
    if (node == null && result.isNotEmpty) result,
  ];

  String _label(Json node) =>
      '${node['name']}${node['active'] == false ? ' (archived)' : ''}';

  Map<String, String> get _serviceHeaders => {
    'X-Suite-Branch': '${_serviceBranch!['id']}',
  };

  Future<Json?> _chooseServiceBranch() {
    final branches = widget.api
        .request('GET', '/branches/context')
        .then((value) => ((value as Json)['branches'] as List).cast<Json>());
    return showDialog<Json>(
      context: context,
      builder: (context) => SimpleDialog(
        title: const Text('Choose service branch'),
        children: [
          FutureBuilder<List<Json>>(
            future: branches,
            builder: (context, snapshot) {
              if (snapshot.hasError) {
                return SuiteNotice('${snapshot.error}',icon:Icons.info_outline);
              }
              if (snapshot.connectionState != ConnectionState.done) {
                return const Center(child: CircularProgressIndicator());
              }
              final active = snapshot.data!.where(
                (row) => row['id'] is int && row['is_active'] == true,
              );
              return Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (active.isEmpty)
                    const SuiteNotice('No active branches found.', icon: Icons.store_outlined),
                  for (final branch in active)
                    ListTile(
                      title: Text('${branch['name']}'),
                      subtitle: branch['can_write'] == true
                          ? null
                          : const Text('View only'),
                      onTap: () => Navigator.pop(context, branch),
                    ),
                ],
              );
            },
          ),
        ],
      ),
    );
  }

  Future<void> _assignServices(Json category, Json target) async {
    final revision = widget.api.sessionRevision;
    final branch = _serviceLinks.isEmpty
        ? await _chooseServiceBranch()
        : _serviceBranch;
    if (!mounted || branch == null || revision != widget.api.sessionRevision) {
      return;
    }
    _serviceBranch = branch;
    final links = await Navigator.of(context).push<Map<int, Json>>(
      MaterialPageRoute(
        builder: (_) => EmployeeCategoryServices(
          api: widget.api,
          category: category,
          target: target,
          links: _serviceLinks,
          scopeHeaders: _serviceHeaders,
          branchName: '${branch['name']}',
          editable: _editable && branch['can_write'] == true,
        ),
      ),
    );
    if (links == null || !_current(revision)) return;
    setState(() {
      _serviceLinks = links;
      _message = null;
    });
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: workspaceBar(
      SuiteArea.hr,
      title: const Text('Employee categories'),
      actions: [
        IconButton(
          tooltip: 'Reload categories',
          onPressed: _busy || _draft != null || _serviceLinks.isNotEmpty
              ? null
              : () => _load(retry: true),
          icon: const Icon(Icons.refresh),
        ),
      ],
    ),
    body: ListView(
      padding: const EdgeInsets.all(16),
      children: [
        if (_busy) const LinearProgressIndicator(),
        if (_message != null)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Card(
              child: ListTile(
                leading: const Icon(Icons.info_outline_rounded),
                title: Text(_message!),
                subtitle:
                    _snapshot == null &&
                        !_busy &&
                        _draft == null &&
                        _serviceLinks.isEmpty
                    ? Align(
                        alignment: Alignment.centerLeft,
                        child: TextButton.icon(
                          onPressed: () => _load(retry: true),
                          icon: const Icon(Icons.refresh),
                          label: const Text('Try again'),
                        ),
                      )
                    : null,
              ),
            ),
          ),
        if (_cached) const Text('Saved employee categories · offline'),
        if (!_cached && _snapshot?['can_manage'] == false)
          const Text(
            'View only. Employee-update permission is required to manage categories.',
          ),
        if (_snapshot != null && _rows.isEmpty)
          const Text('No categories yet.'),
        for (final category in _rows)
          ExpansionTile(
            key: ValueKey(category['id']),
            title: Text(_label(category)),
            trailing: _editable
                ? IconButton(
                    tooltip: 'Edit ${category['name']}',
                    onPressed: () => _edit(node: category),
                    icon: const Icon(Icons.edit_outlined),
                  )
                : null,
            children: [
              if (!_cached && !_busy)
                ListTile(
                  title: const Text('Services for this category'),
                  onTap: () => _assignServices(category, category),
                ),
              for (final child in _children(category))
                ListTile(
                  title: Text(_label(child)),
                  trailing: !_cached && !_busy
                      ? IconButton(
                          tooltip: 'Services for ${child['name']}',
                          icon: const Icon(Icons.room_service_outlined),
                          onPressed: () => _assignServices(category, child),
                        )
                      : null,
                  onTap: _editable
                      ? () =>
                            _edit(category: category, node: child, child: true)
                      : null,
                ),
              if (_editable && _children(category).length < 100)
                TextButton(
                  onPressed: () => _edit(category: category, child: true),
                  child: const Text('Add subcategory'),
                ),
            ],
          ),
        if (_editable && _rows.length < 100)
          OutlinedButton(
            onPressed: () => _edit(),
            child: const Text('Add category'),
          ),
        if (_draft != null || _serviceLinks.isNotEmpty)
          Wrap(
            spacing: 8,
            children: [
              TextButton(
                onPressed: _editable
                    ? () => setState(() {
                        _draft = null;
                        _serviceLinks = {};
                        _message = null;
                      })
                    : null,
                child: const Text('Discard changes'),
              ),
              FilledButton(
                onPressed: _editable ? _save : null,
                child: const Text('Save HRMS categories'),
              ),
            ],
          ),
      ],
    ),
  );
}
