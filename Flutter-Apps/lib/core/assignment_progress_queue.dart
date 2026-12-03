import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:uuid/uuid.dart';

import 'api_client.dart';
import 'models.dart';

class AssignmentProgressQueue {
  AssignmentProgressQueue(this.scope)
    : _prefix = 'assignment_progress_${Uri.encodeComponent(scope)}_';

  static const _storage = FlutterSecureStorage();
  static final _running = <String, Future<void>>{};
  final String scope;
  final String _prefix;

  String _key(int task) => '$_prefix$task';

  Future<Json?> pending(int task) async {
    final raw = await _storage.read(key: _key(task));
    return raw == null ? null : jsonDecode(raw) as Json;
  }

  Future<void> enqueue(int task, Json progress) async {
    if (await pending(task) != null) {
      throw StateError('This assignment already has queued progress.');
    }
    await _storage.write(
      key: _key(task),
      value: jsonEncode({'operation': const Uuid().v4(), 'progress': progress}),
    );
  }

  Future<void> discardConflict(int task) async {
    final key = _key(task);
    await _running[key];
    if ((await pending(task))?['error'] != null) {
      await _storage.delete(key: key);
    }
  }

  Future<void> sync(ApiClient api) async {
    final revision = api.sessionRevision;
    final keys = (await _storage.readAll()).keys
        .where((key) => key.startsWith(_prefix))
        .toList();
    for (final key in keys) {
      if (api.sessionRevision != revision) return;
      final task = int.parse(key.substring(_prefix.length));
      final identity = jsonDecode(scope) as List;
      await (_running[key] ??= _send(api, revision, identity[2], task)
          .whenComplete(() {
            _running.remove(key);
          }));
    }
  }

  Future<void> _send(
    ApiClient api,
    int revision,
    Object? company,
    int task,
  ) async {
    final entry = await pending(task);
    if (entry == null ||
        entry['error'] != null ||
        api.sessionRevision != revision) {
      return;
    }
    try {
      await api.request(
        'POST',
        '/project-management/work/tasks/$task/progress',
        data: entry['progress'],
        scopeHeaders: {
          'X-Suite-Organization': '$company',
          'X-Offline-Operation': entry['operation'] as String,
        },
      );
      if (api.sessionRevision == revision) {
        await _storage.delete(key: _key(task));
      }
    } on ApiFailure catch (error) {
      if (api.sessionRevision == revision &&
          const {403, 404, 409, 422}.contains(error.status)) {
        await _storage.write(
          key: _key(task),
          value: jsonEncode({...entry, 'error': '$error'}),
        );
      }
    }
  }
}
