import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'api_client.dart';
import 'crm_detail_snapshot.dart';
import 'models.dart';
import 'suite_read_cache.dart';

class CrmTicketDrafts {
  CrmTicketDrafts(this._scope)
    : _prefix = 'crm_ticket_draft_${Uri.encodeComponent(_scope)}:';

  static const endpoint = '/crm/tickets';
  static const _storage = FlutterSecureStorage();
  static final _running = <String, Future<void>>{};
  final String _prefix;
  final String _scope;

  Future<void> save(Json ticket, Map<String, String> headers) => _storage.write(
    key: '$_prefix${ticket['ticket_number']}',
    value: jsonEncode({'ticket': ticket, 'headers': headers}),
  );

  static bool canCorrect(Json entry) =>
      entry['record_id'] == null &&
      const {404, 422}.contains(entry['error_status']);

  Future<void> saveEdit(
    ApiClient api,
    Json ticket,
    Json changes,
    Map<String, String> headers,
  ) async {
    final revision = api.sessionRevision;
    final id = ticket['id'] as int;
    final expected = (ticket['updated_at'] ?? ticket['created_at']) as String;
    final key = '${_prefix}status:${headers['X-Suite-Branch'] ?? ''}:$id';
    while (_running[key] != null) {
      await _running[key];
    }
    final write = () async {
      final existing = await _read(key);
      if (revision != api.sessionRevision) {
        throw ApiFailure('Your session ended. Sign in again.', 401);
      }
      if (existing != null) {
        throw ApiFailure('This ticket already has pending changes.');
      }
      await _storage.write(
        key: key,
        value: jsonEncode({
          'record_id': id,
          'expected_ticket_revision': expected,
          'ticket': {...ticket, ...changes},
          'changes': changes,
          'headers': headers,
        }),
      );
    }();
    _running[key] = write;
    try {
      await write;
    } finally {
      _running.remove(key);
    }
  }

  Future<void> discardConflictedEdit(
    ApiClient api,
    int id,
    String? branch,
  ) async {
    final key = '${_prefix}status:${branch ?? ''}:$id';
    final revision = api.sessionRevision;
    while (_running[key] != null) {
      await _running[key];
    }
    final deletion = () async {
      final entry = await _read(key);
      if (revision == api.sessionRevision && entry?['error_status'] == 409) {
        await _storage.delete(key: key);
      }
    }();
    _running[key] = deletion;
    try {
      await deletion;
    } finally {
      _running.remove(key);
    }
  }

  Future<void> correct(ApiClient api, Json ticket, String? branch) async {
    final revision = api.sessionRevision;
    final key = '$_prefix${ticket['ticket_number']}';
    while (_running[key] != null) {
      await _running[key];
    }
    final correction = _correct(api, revision, key, ticket, branch);
    _running[key] = correction;
    try {
      await correction;
    } finally {
      _running.remove(key);
    }
  }

  Future<void> _correct(
    ApiClient api,
    int revision,
    String key,
    Json ticket,
    String? branch,
  ) async {
    final entry = await _read(key);
    if (revision != api.sessionRevision) {
      throw ApiFailure('Your session ended. Sign in again.', 401);
    }
    if (entry == null ||
        entry['headers']['X-Suite-Branch'] != branch ||
        !canCorrect(entry)) {
      throw ApiFailure(
        'This draft changed. Close it and reopen pending tickets.',
      );
    }
    await _storage.write(
      key: key,
      value: jsonEncode({'ticket': ticket, 'headers': entry['headers']}),
    );
  }

  Future<Json?> _read(String key) async {
    final raw = await _storage.read(key: key);
    return raw == null ? null : jsonDecode(raw) as Json;
  }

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
    bool allowCreates = true,
    bool allowEdits = true,
  }) async {
    final revision = api.sessionRevision;
    for (final entry in (await _entries()).entries) {
      if (revision != api.sessionRevision) return;
      if (entry.value['record_id'] == null ? !allowCreates : !allowEdits) {
        continue;
      }
      if (!allBranches && entry.value['headers']['X-Suite-Branch'] != branch) {
        continue;
      }
      await (_running[entry.key] ??=
          _send(
            api,
            revision,
            entry.key,
            skipRejected: allBranches,
          ).whenComplete(() {
            _running.remove(entry.key);
          }));
    }
  }

  Future<void> _send(
    ApiClient api,
    int revision,
    String key, {
    required bool skipRejected,
  }) async {
    final entry = await _read(key);
    if (entry == null ||
        revision != api.sessionRevision ||
        (skipRejected && entry['error'] != null)) {
      return;
    }
    final headers = (entry['headers'] as Map).cast<String, String>();
    final ticket = entry['ticket'] as Json;
    try {
      if (entry['record_id'] case final int id) {
        final confirmed = await api.request(
          'PATCH',
          '$endpoint/$id',
          data: {
            ...((entry['changes'] as Json?) ?? {'status': ticket['status']}),
            'expected_ticket_revision': entry['expected_ticket_revision'],
          },
          scopeHeaders: headers,
        );
        if (confirmed is Json &&
            confirmed['id'] == id &&
            revision == api.sessionRevision) {
          final branch = headers['X-Suite-Branch'] ?? '';
          final detailKey = '$_scope:$endpoint/$id:$branch';
          try {
            await flushCrmDetailWrite(detailKey);
            if (revision == api.sessionRevision) {
              await SuiteReadCache.mergeConfirmedTicket(
                listPrefix: '$_scope:$endpoint:$branch:',
                detailScope: detailKey,
                ticket: confirmed,
              );
            }
          } catch (_) {
            // A cache failure cannot undo a confirmed server edit.
          }
        }
      } else {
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
      }
      if (revision == api.sessionRevision) await _storage.delete(key: key);
    } on ApiFailure catch (error) {
      if (revision == api.sessionRevision &&
          const {403, 404, 409, 422}.contains(error.status)) {
        await _storage.write(
          key: key,
          value: jsonEncode({
            ...entry,
            'error': '$error',
            'error_status': error.status,
          }),
        );
      }
    }
  }
}
