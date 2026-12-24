import 'package:flutter/material.dart';
import '../workspace_ui.dart';

import '../core/api_client.dart';
import '../core/crm_detail_snapshot.dart';
import '../core/models.dart';

class CrmRecordPicker extends StatefulWidget {
  const CrmRecordPicker({
    super.key,
    required this.api,
    required this.headers,
    required this.entities,
    this.cacheScope,
    this.offline = false,
  });

  final ApiClient api;
  final Map<String, String> headers;
  final Map<String, String> entities;
  final String? cacheScope;
  final bool offline;

  @override
  State<CrmRecordPicker> createState() => _CrmRecordPickerState();
}

class _CrmRecordPickerState extends State<CrmRecordPicker> {
  final _search = TextEditingController();
  late final _session = widget.api.sessionRevision;
  late String _type = widget.entities.keys.first;
  late var _choices = _load();

  String _name(Json row) =>
      '${row['fullName'] ?? row['full_name'] ?? row['name'] ?? row['title'] ?? '#${row['id']}'}';

  Future<({List<Json> rows, bool live})> _load() async {
    final revision = _session;
    final path = '/crm/${widget.entities[_type]}';
    final search = _search.text.trim();
    final scope = widget.cacheScope;
    final branch = widget.headers['X-Suite-Branch'] ?? '';
    final prefix = scope == null ? null : '$scope:$path:$branch:picker:';
    Future<({Json? record, bool live})> findRecords(
      String term,
      bool offline,
    ) => loadCrmDetail(
      api: widget.api,
      path: path,
      scope: scope,
      headers: widget.headers,
      offline: offline,
      query: {'search': term, 'per_page': 50},
      cacheKey: prefix == null ? null : '$prefix${Uri.encodeComponent(term)}',
      clearDeniedSnapshots: prefix == null
          ? null
          : () => clearCrmDetailSnapshots(prefix),
      project: (record) => {
        'items': [
          for (final row in (record['items'] as List).cast<Json>())
            {'id': row['id'], 'name': _name(row)},
        ],
      },
    );
    var result = await findRecords(search, widget.offline);
    var filterLocally = false;
    if (!result.live &&
        result.record == null &&
        search.isNotEmpty &&
        prefix != null) {
      result = await findRecords('', true);
      filterLocally = true;
    }
    if (revision != widget.api.sessionRevision) {
      throw ApiFailure('Your session ended. Sign in again.', 401);
    }
    final rows = (result.record?['items'] as List? ?? []).cast<Json>();
    return (
      rows: filterLocally
          ? rows
                .where(
                  (row) =>
                      _name(row).toLowerCase().contains(search.toLowerCase()),
                )
                .toList()
          : rows,
      live: result.live,
    );
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  void _searchRecords() {
    FocusScope.of(context).unfocus();
    setState(() {
      _choices = _load();
    });
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Link a CRM record'),
    content: SizedBox(
      width: 400,
      height: 360,
      child: Column(
        children: [
          if (widget.entities.length > 1)
            DropdownButtonFormField<String>(
              borderRadius: menuCorners,
              menuMaxHeight: 360,
              icon: const MenuChevron(),
              isExpanded: true,
              initialValue: _type,
              decoration: const InputDecoration(labelText: 'Record type'),
              items: [
                for (final type in widget.entities.keys)
                  DropdownMenuItem(value: type, child: Text(type)),
              ],
              onChanged: (value) => setState(() {
                _type = value!;
                _search.clear();
                _choices = _load();
              }),
            ),
          TextField(
            controller: _search,
            textInputAction: TextInputAction.search,
            onSubmitted: (_) => _searchRecords(),
            decoration: InputDecoration(
              labelText: 'Find related record',
              suffixIcon: IconButton(
                tooltip: 'Search related records',
                onPressed: _searchRecords,
                icon: const Icon(Icons.search),
              ),
            ),
          ),
          Expanded(
            child: FutureBuilder(
              future: _choices,
              builder: (context, snapshot) {
                if (snapshot.connectionState != ConnectionState.done) {
                  return const Center(child: CircularProgressIndicator());
                }
                if (snapshot.hasError) return Text('${snapshot.error}');
                if (_session != widget.api.sessionRevision) {
                  return const SizedBox.shrink();
                }
                final result = snapshot.requireData;
                final rows = result.rows;
                if (rows.isEmpty) {
                  return Center(
                    child: Text(
                      result.live
                          ? 'No matching records.'
                          : 'No matching saved records.',
                    ),
                  );
                }
                return ListView.builder(
                  itemCount: rows.length,
                  itemBuilder: (context, index) {
                    final row = rows[index];
                    final name = _name(row);
                    return ListTile(
                      title: Text(name),
                      subtitle: result.live ? null : const Text('Saved record'),
                      onTap: () => Navigator.pop(context, {
                        'key': '${_type}_id',
                        'id': row['id'],
                        'name': name,
                      }),
                    );
                  },
                );
              },
            ),
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      TextButton(
        onPressed: () => Navigator.pop(context, <String, dynamic>{}),
        child: const Text('Remove link'),
      ),
    ],
  );
}
