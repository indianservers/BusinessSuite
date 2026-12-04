import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'api_client.dart';
import 'models.dart';

class CrmTicketDrafts {
  CrmTicketDrafts(String scope)
    : _prefix = 'crm_ticket_draft_${Uri.encodeComponent(scope)}:';

  static const endpoint = '/crm/tickets';
  static const _storage = FlutterSecureStorage();
  static final _running = <String, Future<void>>{};
  final String _prefix;

  Future<void> save(Json ticket, Map<String, String> headers) => _storage.write(
    key: '$_prefix${ticket['ticket_number']}',
    value: jsonEncode({'ticket': ticket, 'headers': headers}),
  );

  Future<Map<String, Json>> _entries() async => {
    for (final entry in (await _storage.readAll()).entries)
      if (entry.key.startsWith(_prefix))
        entry.key: jsonDecode(entry.value) as Json,
  };

  Future<List<Json>> entries(String? branch) async => [
    for (final item in (await _entries()).values)
      if (item['headers']['X-Suite-Branch'] == branch) item,
  ];

  Future<void> sync(
    ApiClient api, {
    String? branch,
    bool allBranches = false,
  }) async {
    final revision = api.sessionRevision;
    for (final entry in (await _entries()).entries) {
      if (revision != api.sessionRevision) return;
      if (!allBranches && entry.value['headers']['X-Suite-Branch'] != branch) {
        continue;
      }
      if (allBranches && entry.value['error'] != null) continue;
      await (_running[entry.key] ??=
          _send(api, revision, entry.key, entry.value).whenComplete(() {
            _running.remove(entry.key);
          }));
    }
  }

  Future<void> _send(
    ApiClient api,
    int revision,
    String key,
    Json entry,
  ) async {
    final headers = (entry['headers'] as Map).cast<String, String>();
    final ticket = entry['ticket'] as Json;
    try {
      try {
        await api.request(
          'POST',
          endpoint,
          data: ticket,
          scopeHeaders: headers,
        );
      } on ApiFailure catch (error) {
        if (error.status != 409 || revision != api.sessionRevision) rethrow;
        final existing =
            await api.request(
                  'GET',
                  endpoint,
                  query: {
                    'ticket_number': ticket['ticket_number'],
                    'per_page': 1,
                  },
                  scopeHeaders: headers,
                )
                as Json;
        if (!(existing['items'] as List).any(
          (row) =>
              row is Json && row['ticket_number'] == ticket['ticket_number'],
        )) {
          rethrow;
        }
      }
      if (revision == api.sessionRevision) await _storage.delete(key: key);
    } on ApiFailure catch (error) {
      if (revision == api.sessionRevision &&
          const {403, 404, 409, 422}.contains(error.status)) {
        await _storage.write(
          key: key,
          value: jsonEncode({...entry, 'error': '$error'}),
        );
      }
    }
  }
}
