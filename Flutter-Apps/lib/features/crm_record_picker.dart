import 'package:flutter/material.dart';

import '../core/api_client.dart';
import '../core/models.dart';

class CrmRecordPicker extends StatefulWidget {
  const CrmRecordPicker({
    super.key,
    required this.api,
    required this.headers,
    required this.entities,
  });

  final ApiClient api;
  final Map<String, String> headers;
  final Map<String, String> entities;

  @override
  State<CrmRecordPicker> createState() => _CrmRecordPickerState();
}

class _CrmRecordPickerState extends State<CrmRecordPicker> {
  final _search = TextEditingController();
  late final _session = widget.api.sessionRevision;
  late String _type = widget.entities.keys.first;
  late var _choices = _load();

  Future<List<Json>> _load() async {
    final revision = _session;
    final result =
        await widget.api.request(
              'GET',
              '/crm/${widget.entities[_type]}',
              query: {'search': _search.text.trim(), 'per_page': 50},
              scopeHeaders: widget.headers,
            )
            as Json;
    if (revision != widget.api.sessionRevision) {
      throw ApiFailure('Your session ended. Sign in again.', 401);
    }
    return (result['items'] as List).cast<Json>();
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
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
            onSubmitted: (_) => setState(() => _choices = _load()),
            decoration: InputDecoration(
              labelText: 'Find related record',
              suffixIcon: IconButton(
                tooltip: 'Search related records',
                onPressed: () => setState(() => _choices = _load()),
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
                final rows = snapshot.requireData;
                if (rows.isEmpty) {
                  return const Center(child: Text('No matching records.'));
                }
                return ListView.builder(
                  itemCount: rows.length,
                  itemBuilder: (context, index) {
                    final row = rows[index];
                    final name =
                        '${row['fullName'] ?? row['full_name'] ?? row['name'] ?? row['title'] ?? '#${row['id']}'}';
                    return ListTile(
                      title: Text(name),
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
