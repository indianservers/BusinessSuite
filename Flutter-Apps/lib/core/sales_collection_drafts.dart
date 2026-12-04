import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'api_client.dart';
import 'crm_detail_snapshot.dart';
import 'models.dart';

class SalesCollectionDrafts {
  SalesCollectionDrafts(this.scope);

  final String scope;
  String get _key => 'sales_collection_drafts_${Uri.encodeComponent(scope)}';
  String get _organization => '${(jsonDecode(scope) as List)[2]}';
  static const _storage = FlutterSecureStorage();
  static final _running = <String, Future<void>>{};

  Future<List<Json>> entries() async {
    final raw = await _storage.read(key: _key);
    return raw == null ? <Json>[] : (jsonDecode(raw) as List).cast<Json>();
  }

  Future<void> enqueue({
    required int invoice,
    required String label,
    required String? branch,
    required String operation,
    required Json payload,
  }) => _serialize(() async {
    final drafts = await entries();
    if (drafts.any(
      (draft) => draft['invoice'] == invoice && draft['branch'] == branch,
    )) {
      throw StateError('This invoice already has a saved payment promise.');
    }
    drafts.add({
      'invoice': invoice,
      'label': label,
      'branch': branch,
      'operation': operation,
      'payload': payload,
    });
    await _write(drafts);
  });

  Future<void> discardRejected(String operation) => _serialize(() async {
    final drafts = await entries();
    drafts.removeWhere(
      (draft) => draft['operation'] == operation && draft['error'] != null,
    );
    await _write(drafts);
  });

  static Future<void> clearSavedCollections(String scope, String? branch) {
    final section = jsonEncode([branch, 'collections']);
    return clearCrmDetailSnapshots(
      '$scope:/srm/dashboard-workspace:${section.substring(0, section.length - 1)},',
    );
  }

  Future<void> sync(ApiClient api) {
    final revision = api.sessionRevision;
    return _serialize(() async {
      final drafts = await entries();
      for (final draft in drafts.toList()) {
        if (!api.hasSession || revision != api.sessionRevision) return;
        if (draft['error'] != null) continue;
        final branch = draft['branch'] as String?;
        try {
          await api.request(
            'PUT',
            '/srm/dashboard-workspace/invoices/${draft['invoice']}/commitment',
            data: draft['payload'],
            scopeHeaders: {
              'X-Suite-Organization': _organization,
              if (branch != null) 'X-Suite-Branch': branch,
              'X-Offline-Operation': draft['operation'] as String,
            },
          );
          if (revision != api.sessionRevision) return;
          try {
            await clearSavedCollections(scope, branch);
          } catch (_) {
            // A cache error does not undo the confirmed payment promise.
          }
          drafts.remove(draft);
        } on ApiFailure catch (failure) {
          if (revision != api.sessionRevision) return;
          if (!const {400, 403, 404, 409, 422}.contains(failure.status)) return;
          draft['error'] = failure.message;
        }
        await _write(drafts);
      }
    });
  }

  Future<void> _write(List<Json> drafts) =>
      _storage.write(key: _key, value: jsonEncode(drafts));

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
