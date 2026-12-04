import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:uuid/uuid.dart';

import 'api_client.dart';
import 'models.dart';

class CustomerFollowUpDrafts {
  CustomerFollowUpDrafts(String scope)
    : _prefix = 'customer_follow_up_${Uri.encodeComponent(scope)}_',
      _organization = '${(jsonDecode(scope) as List)[2]}';

  static const _storage = FlutterSecureStorage();
  static final _sending = <String, Future<void>>{};
  final String _prefix, _organization;

  Future<List<Json>> _entries() async => [
    for (final saved in (await _storage.readAll()).entries)
      if (saved.key.startsWith(_prefix)) jsonDecode(saved.value) as Json,
  ];

  Future<List<Json>> entriesFor(int customer, String? branch) async => [
    for (final entry in await _entries())
      if (entry['customer_id'] == customer && entry['branch'] == branch) entry,
  ];

  Future<void> enqueue(Json payload, {required String? branch}) async {
    final operation = const Uuid().v4();
    await _storage.write(
      key: '$_prefix$operation',
      value: jsonEncode({
        'operation': operation,
        'customer_id': payload['customer_id'],
        'branch': branch,
        'payload': payload,
      }),
    );
  }

  Future<void> discardRejected(String operation) async {
    final key = '$_prefix$operation';
    final raw = await _storage.read(key: key);
    if (raw != null && (jsonDecode(raw) as Json)['error'] != null) {
      await _storage.delete(key: key);
    }
  }

  Future<void> sync(ApiClient api, {int? customer, String? branch}) async {
    final revision = api.sessionRevision;
    for (final entry in await _entries()) {
      if (!api.hasSession || revision != api.sessionRevision) return;
      if (entry['error'] != null ||
          (customer != null &&
              (entry['customer_id'] != customer ||
                  entry['branch'] != branch))) {
        continue;
      }
      final key = '$_prefix${entry['operation']}';
      await (_sending[key] ??= _send(api, revision, key, entry).whenComplete(
        () {
          _sending.remove(key);
        },
      ));
    }
  }

  Future<void> _send(
    ApiClient api,
    int revision,
    String key,
    Json entry,
  ) async {
    final raw = await _storage.read(key: key);
    if (raw == null ||
        (jsonDecode(raw) as Json)['error'] != null ||
        api.sessionRevision != revision) {
      return;
    }
    try {
      await api.request(
        'POST',
        '/follow-ups',
        data: entry['payload'],
        scopeHeaders: {
          'X-Suite-Organization': _organization,
          if (entry['branch'] case final String branch)
            'X-Suite-Branch': branch,
          'X-Offline-Operation': entry['operation'] as String,
        },
      );
      if (api.sessionRevision == revision) await _storage.delete(key: key);
    } on ApiFailure catch (error) {
      if (api.sessionRevision == revision &&
          const {400, 403, 404, 409, 422}.contains(error.status)) {
        await _storage.write(
          key: key,
          value: jsonEncode({...entry, 'error': error.message}),
        );
      }
    }
  }
}
