import 'package:flutter/material.dart';
import '../workspace_ui.dart';

import '../core/api_client.dart';
import '../core/models.dart';

class EmployeeCategoryServices extends StatefulWidget {
  const EmployeeCategoryServices({
    super.key,
    required this.api,
    required this.target,
    required this.category,
    required this.links,
    required this.scopeHeaders,
    required this.branchName,
    required this.editable,
  });

  final ApiClient api;
  final Json target;
  final Json category;
  final Map<int, Json> links;
  final Map<String, String> scopeHeaders;
  final String branchName;
  final bool editable;

  @override
  State<EmployeeCategoryServices> createState() =>
      _EmployeeCategoryServicesState();
}

class _EmployeeCategoryServicesState extends State<EmployeeCategoryServices> {
  final _search = TextEditingController();
  late final _links = Map<int, Json>.of(widget.links);
  late final _revision = widget.api.sessionRevision;
  var _page = 1;
  var _query = '';
  late Future<Json> _results = _fetch();

  bool get _parent => widget.target['id'] == widget.category['id'];

  Set<String> get _targetIds => {
    widget.target['id'] as String,
    if (_parent)
      for (final child in (widget.category['children'] as List? ?? []))
        child['id'] as String,
  };

  Future<Json> _fetch() async {
    final result =
        await widget.api.request(
              'GET',
              '/access/services/employee-category-services',
              query: {'search': _query, 'page': _page},
              scopeHeaders: widget.scopeHeaders,
            )
            as Json;
    if (_revision != widget.api.sessionRevision) {
      throw ApiFailure('Your session ended. Sign in again.', 401);
    }
    return result;
  }

  void _load(int page, {String? search}) => setState(() {
    _page = page;
    _query = search ?? _query;
    _results = _fetch();
  });

  Set<String> _values(Json row) =>
      ((_links[row['id']] ?? row)['category_ids'] as List)
          .cast<String>()
          .toSet();

  void _toggle(Json row, bool checked) {
    final id = row['id'] as int;
    final prior = _values(row);
    final next = {...prior}..removeAll(_targetIds);
    if (checked) {
      if (!_parent) next.remove(widget.category['id']);
      next.add(widget.target['id'] as String);
    }
    if (next.length > 20) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('A service can have at most 20 employee categories.'),
        ),
      );
      return;
    }
    setState(() {
      final original = (row['category_ids'] as List).cast<String>().toSet();
      if (next.length == original.length && next.containsAll(original)) {
        _links.remove(id);
      } else {
        _links[id] = {
          'service_id': id,
          'category_ids': next.toList(),
          'expected_revision': _links.containsKey(id)
              ? _links[id]!['expected_revision']
              : row['revision'],
        };
      }
    });
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: workspaceBar(SuiteArea.hr, title: Text('Services for ${widget.target['name']}')),
    body: Column(
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Text(widget.branchName),
        ),
        Padding(
          padding: const EdgeInsets.all(16),
          child: TextField(
            controller: _search,
            maxLength: 180,
            textInputAction: TextInputAction.search,
            onSubmitted: (value) => _load(1, search: value.trim()),
            decoration: InputDecoration(
              labelText: 'Service name or code',
              counterText: '',
              suffixIcon: IconButton(
                tooltip: 'Search services',
                onPressed: () => _load(1, search: _search.text.trim()),
                icon: const Icon(Icons.search),
              ),
            ),
          ),
        ),
        Expanded(
          child: FutureBuilder<Json>(
            future: _results,
            builder: (context, snapshot) {
              if (snapshot.connectionState != ConnectionState.done) {
                return const Center(child: CircularProgressIndicator());
              }
              if (snapshot.hasError) {
                return Center(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text('${snapshot.error}'),
                        TextButton(
                          onPressed: () => _load(_page),
                          child: const Text('Retry services'),
                        ),
                      ],
                    ),
                  ),
                );
              }
              final data = snapshot.data!;
              final rows = (data['items'] as List).cast<Json>();
              final pages = (data['pages'] as int).clamp(1, 2147483647);
              return Column(
                children: [
                  Expanded(
                    child: rows.isEmpty
                        ? const Center(child: Text('No matching services.'))
                        : ListView.builder(
                            itemCount: rows.length,
                            itemBuilder: (context, index) {
                              final row = rows[index];
                              final checked = _values(
                                row,
                              ).any(_targetIds.contains);
                              final active =
                                  widget.target['active'] != false &&
                                  widget.category['active'] != false;
                              return CheckboxListTile(
                                title: Text('${row['name']}'),
                                subtitle: Text('${row['code']}'),
                                value: checked,
                                onChanged:
                                    widget.editable && (active || checked)
                                    ? (value) => _toggle(row, value == true)
                                    : null,
                              );
                            },
                          ),
                  ),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      IconButton(
                        tooltip: 'Previous page',
                        onPressed: _page > 1 ? () => _load(_page - 1) : null,
                        icon: const Icon(Icons.chevron_left),
                      ),
                      Text('Page $_page of $pages'),
                      IconButton(
                        tooltip: 'Next page',
                        onPressed: _page < pages
                            ? () => _load(_page + 1)
                            : null,
                        icon: const Icon(Icons.chevron_right),
                      ),
                    ],
                  ),
                ],
              );
            },
          ),
        ),
      ],
    ),
    bottomNavigationBar: widget.editable
        ? SafeArea(
            minimum: const EdgeInsets.all(16),
            child: FilledButton(
              onPressed: () {
                if (_revision != widget.api.sessionRevision) return;
                Navigator.pop(context, _links);
              },
              child: const Text('Done'),
            ),
          )
        : null,
  );
}
