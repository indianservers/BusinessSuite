import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:uuid/uuid.dart';

import 'api_client.dart';
import 'crm_detail_snapshot.dart';
import 'models.dart';
import 'suite_read_cache.dart';

class InventoryLedgerMappingDrafts {
  InventoryLedgerMappingDrafts(this.scope);

  final String scope;
  static const _storage = FlutterSecureStorage();
  static final _running = <String, Future<void>>{};
  String get _key => 'inventory_ledger_mapping_${Uri.encodeComponent(scope)}';

  Future<List<Json>> _entries() async {
    final raw = await _storage.read(key: _key);
    return raw == null ? <Json>[] : (jsonDecode(raw) as List).cast<Json>();
  }

  Future<Json?> pending(int item, String? branch) async => (await _entries())
      .where((row) => row['item'] == item && row['branch'] == branch)
      .firstOrNull;

  Future<void> enqueue(int item, String? branch, Json payload) =>
      _serialize(() async {
        final rows = await _entries();
        if (rows.any((row) => row['item'] == item && row['branch'] == branch)) {
          throw StateError('This stock item already has a saved mapping edit.');
        }
        rows.add({
          'item': item,
          'branch': branch,
          'operation': const Uuid().v4(),
          'payload': payload,
        });
        await _write(rows);
      });

  Future<void> discardRejected(String operation) => _serialize(() async {
    final rows = await _entries();
    rows.removeWhere(
      (row) => row['operation'] == operation && row['error'] != null,
    );
    await _write(rows);
  });

  Future<void> remember(int item, String? branch, Json record) async {
    final key =
        '$scope:/fam/inventory/items/$item/ledger-mapping:${branch ?? ''}';
    await flushCrmDetailWrite(key);
    await SuiteReadCache.write(key, [record]);
  }

  Future<void> sync(ApiClient api, {int? item, String? branch}) {
    final revision = api.sessionRevision;
    final organization = '${(jsonDecode(scope) as List)[2]}';
    return _serialize(() async {
      final rows = await _entries();
      for (final row in rows.toList()) {
        if (!api.hasSession || revision != api.sessionRevision) return;
        if (row['error'] != null ||
            (item != null &&
                (row['item'] != item || row['branch'] != branch))) {
          continue;
        }
        final itemId = row['item'] as int;
        final branchId = row['branch'] as String?;
        try {
          final record =
              await api.request(
                    'PUT',
                    '/fam/inventory/items/$itemId/ledger-mapping',
                    data: row['payload'],
                    scopeHeaders: {
                      'X-Suite-Organization': organization,
                      if (branchId != null) 'X-Suite-Branch': branchId,
                      'X-Offline-Operation': row['operation'] as String,
                    },
                  )
                  as Json;
          if (revision != api.sessionRevision) return;
          try {
            await remember(itemId, branchId, record);
          } catch (_) {
            // The server has accepted the edit.
          }
          rows.remove(row);
        } on ApiFailure catch (error) {
          if (revision != api.sessionRevision) return;
          if (!const {400, 403, 404, 409, 422}.contains(error.status)) return;
          row['error'] = error.message;
        }
        await _write(rows);
      }
    });
  }

  Future<void> _write(List<Json> rows) =>
      _storage.write(key: _key, value: jsonEncode(rows));

  Future<void> _serialize(Future<void> Function() action) async {
    final previous = _running[_key] ?? Future<void>.value();
    final next = previous.then(
      (_) => action(),
      onError: (Object _) => action(),
    );
    _running[_key] = next;
    try {
      await next;
    } finally {
      if (identical(_running[_key], next)) _running.remove(_key);
    }
  }
}
