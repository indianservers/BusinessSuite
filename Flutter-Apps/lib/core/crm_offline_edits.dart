import 'dart:async';
import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:uuid/uuid.dart';

import 'api_client.dart';
import 'crm_detail_snapshot.dart';
import 'models.dart';
import 'suite_read_cache.dart';

class CrmOfflineEdits {
  static const _calendarTaskPrefix = 'calendar-task:';
  static const _projectTaskDraftPrefix = 'project-task-draft:';
  CrmOfflineEdits(String scope, {this.onTaskSynced})
    : _scope = scope,
      _key = 'crm_edits_${Uri.encodeComponent(scope)}',
      _company = '${(jsonDecode(scope) as List)[2]}';
  final String _key;
  final String _scope;
  final String _company;
  final Future<void> Function(int taskId, String branch, Json record)?
  onTaskSynced;

  factory CrmOfflineEdits.withTaskSnapshots(String scope) => CrmOfflineEdits(
    scope,
    onTaskSynced: (id, branch, record) async {
      final status = record['status'];
      final updatedAt = record['updated_at'];
      if (status is! String || updatedAt is! String) return;
      const path = '/project-management/tasks';
      final detailScope = '$scope:$path/$id:$branch';
      await flushCrmDetailWrite(detailScope);
      await SuiteReadCache.updateTaskStatus(
        listScope: '$scope:$path',
        detailScope: detailScope,
        id: id,
        status: status,
        updatedAt: updatedAt,
        workspacePrefix: '$scope:pms:overview:',
        details: {
          for (final key in ['title', 'description', 'priority'])
            if (record[key] is String) key: record[key],
        },
      );
    },
  );
  static const _storage = FlutterSecureStorage();
  static final Map<String, Future<void>> _running = {};
  static final _customerUpdates =
      StreamController<(String, String)>.broadcast();

  Stream<void> customerUpdates(int id) => _customerUpdates.stream
      .where((event) => event == (_key, 'customer:$id'))
      .map<void>((_) {});
  static final _taskUpdates =
      StreamController<
        ({String key, int id, ({bool synced, Json? record}) result})
      >.broadcast();

  Stream<({bool synced, Json? record})> taskUpdates(int id) => _taskUpdates
      .stream
      .where((update) => update.key == _key && update.id == id)
      .map((update) => update.result);

  Future<Json> _read() async {
    final raw = await _storage.read(key: _key);
    return raw == null ? <String, dynamic>{} : jsonDecode(raw) as Json;
  }

  Future<Json?> pending(int id) async => (await _read())['$id'] as Json?;
  Future<Json?> pendingCustomer(int id) async =>
      (await _read())['customer:$id'] as Json?;

  Future<void> enqueueCustomer(int id, Json body, String branch) =>
      _serialized(() async {
        final rows = await _read();
        if (rows.containsKey('customer:$id')) {
          throw StateError('This customer already has a saved edit.');
        }
        rows['customer:$id'] = {
          'body': body,
          'branch': branch,
          'operation': const Uuid().v4(),
        };
        await _storage.write(key: _key, value: jsonEncode(rows));
      });

  Future<void> discardCustomer(int id) => _serialized(() async {
    final rows = await _read();
    rows.remove('customer:$id');
    await _storage.write(key: _key, value: jsonEncode(rows));
  });
  Future<Json?> pendingTask(int id) async =>
      (await _read())['task:$id'] as Json?;

  Future<void> enqueueProjectTask(int workspace, int project, Json body) =>
      _serialized(() async {
        final rows = await _read();
        final operation = const Uuid().v4();
        rows['$_projectTaskDraftPrefix$operation'] = {
          'operation': operation,
          'workspace': workspace,
          'project': project,
          'body': body,
        };
        await _storage.write(key: _key, value: jsonEncode(rows));
      });

  Future<List<Json>> projectTaskDrafts(int workspace) async => [
    for (final row in (await _read()).entries)
      if (row.key.startsWith(_projectTaskDraftPrefix) &&
          (row.value as Json)['workspace'] == workspace)
        row.value as Json,
  ];

  Future<void> discardRejectedProjectTask(String operation) => _serialized(() async {
    final rows = await _read();
    final key = '$_projectTaskDraftPrefix$operation';
    if ((rows[key] as Json?)?['error'] == null) return;
    rows.remove(key);
    await _storage.write(key: _key, value: jsonEncode(rows));
  });

  Future<void> syncProjectTasks(ApiClient api, {int? workspace}) {
    final revision = api.sessionRevision;
    return _serialized(() async {
      final rows = await _read();
      for (final key in rows.keys.where((key) => key.startsWith(_projectTaskDraftPrefix)).toList()) {
        if (!api.hasSession || api.sessionRevision != revision) return;
        final draft = rows[key] as Json;
        if (draft['error'] != null ||
            (workspace != null && draft['workspace'] != workspace)) continue;
        try {
          final task = await api.request(
            'POST',
            '/project-management/projects/${draft['project']}/tasks',
            data: draft['body'],
            scopeHeaders: creationHeaders(draft['operation'] as String),
          ) as Json;
          if (api.sessionRevision != revision) return;
          try {
            await SuiteReadCache.mergeWorkspaceTask(
              '$_scope:pms:overview:${draft['workspace']}',
              task,
            );
          } catch (_) {
            // The server has accepted the task even if the local snapshot cannot update.
          }
          rows.remove(key);
        } on ApiFailure catch (failure) {
          if (!const {400, 403, 404, 409, 422}.contains(failure.status)) return;
          if (api.sessionRevision != revision) return;
          draft['error'] = failure.message;
        }
        await _storage.write(key: _key, value: jsonEncode(rows));
      }
    });
  }

  Future<Set<int>> pendingTaskIds(Set<int> candidates) async {
    final rows = await _read();
    return {
      for (final id in candidates)
        if (rows['task:$id'] case final Json edit when edit['error'] == null)
          id,
    };
  }

  Future<void> enqueueTaskStatus(
    int id,
    String status,
    String updatedAt,
    String branch,
  ) => enqueueTaskEdit(id, {'status': status}, updatedAt, branch);

  Future<void> enqueueTaskEdit(
    int id,
    Json changes,
    String updatedAt,
    String branch,
  ) => _serialized(() async {
    final rows = await _read();
    if (rows.containsKey('task:$id')) {
      throw StateError('This task already has a saved status change.');
    }
    rows['task:$id'] = {
      'operation': const Uuid().v4(),
      'branch': branch,
      'body': {...changes, 'expected_updated_at': updatedAt},
    };
    await _storage.write(key: _key, value: jsonEncode(rows));
  });
  Map<String, String> creationHeaders(String operation) => {
    'X-Suite-Organization': _company,
    'X-Offline-Operation': operation,
  };
  Future<List<Json>> creations() async => [
    for (final row in (await _read()).entries)
      if (row.key.startsWith('create:')) {...row.value as Json, 'key': row.key},
  ];

  Future<List<Json>> calendarTaskDrafts(String branch) async => [
    for (final row in (await _read()).entries)
      if (row.key.startsWith(_calendarTaskPrefix) &&
          (row.value as Json)['branch'] == branch)
        {...row.value as Json, 'key': row.key},
  ];

  Future<void> enqueueCalendarTask(
    String operation,
    Json body,
    String branch,
  ) => _serialized(() async {
    final rows = await _read();
    rows['$_calendarTaskPrefix$operation'] = {'body': body, 'branch': branch};
    await _storage.write(key: _key, value: jsonEncode(rows));
  });

  Future<void> enqueueCalendarActivity({
    required String operation,
    required String entity,
    required Json body,
    required String branch,
    required bool allowOverlap,
  }) => _serialized(() async {
    if (entity != 'calls' && entity != 'meetings') {
      throw ArgumentError.value(entity, 'entity');
    }
    final rows = await _read();
    rows['$_calendarTaskPrefix$operation'] ??= {
      'body': body,
      'branch': branch,
      'entity': entity,
      'operation': operation,
      if (allowOverlap) 'allow_overlap': true,
    };
    await _storage.write(key: _key, value: jsonEncode(rows));
  });

  static bool canCorrectCalendarActivity(Json entry) =>
      entry['record_id'] == null &&
      (entry['entity'] == 'meetings' || entry['entity'] == 'calls') &&
      (entry['status'] == 422 || entry['error_code'] == 'meeting_overlap');

  Future<void> correctCalendarActivity(String key, Json body, String branch) =>
      _serialized(() async {
        final rows = await _read();
        final draft = rows[key] as Json?;
        if (!key.startsWith(_calendarTaskPrefix) ||
            draft == null ||
            draft['branch'] != branch ||
            !canCorrectCalendarActivity(draft)) {
          throw StateError('This calendar draft changed. Reopen it first.');
        }
        rows[key] = {
          'body': body,
          'branch': branch,
          'entity': draft['entity'],
          'operation': draft['operation'],
        };
        await _storage.write(key: _key, value: jsonEncode(rows));
      });

  Future<void> enqueueCalendarReschedule({
    required int id,
    required String title,
    required String revision,
    required DateTime date,
    required String branch,
    String entity = 'tasks',
    DateTime? end,
  }) => _serialized(() async {
    final fields = switch (entity) {
      'tasks' => {'due_date': date.toUtc().toIso8601String()},
      'calls' => {'call_time': date.toUtc().toIso8601String()},
      'meetings' when end != null => {
        'start_time': date.toUtc().toIso8601String(),
        'end_time': end.toUtc().toIso8601String(),
      },
      _ => throw ArgumentError.value(
        entity,
        'entity',
        'Unsupported calendar schedule',
      ),
    };
    final rows = await _read();
    final target = entity == 'tasks' ? '$id' : '$entity:$id';
    final key = '${_calendarTaskPrefix}reschedule:$branch:$target';
    if (rows.containsKey(key)) {
      throw StateError(
        'This calendar item already has a pending schedule change.',
      );
    }
    rows[key] = {
      'body': {
        ...fields,
        (entity == 'tasks'
                ? 'expected_task_revision'
                : 'expected_activity_revision'):
            revision,
      },
      'branch': branch,
      'record_id': id,
      if (entity != 'tasks') 'entity': entity,
      'title': title,
    };
    await _storage.write(key: _key, value: jsonEncode(rows));
  });

  Future<void> enqueueCalendarCompletion({
    required int id,
    required String title,
    required String revision,
    required DateTime completedAt,
    required String branch,
  }) => _serialized(() async {
    final rows = await _read();
    final key = '${_calendarTaskPrefix}reschedule:$branch:$id';
    if (rows.containsKey(key)) {
      throw StateError('This task already has a pending calendar change.');
    }
    rows[key] = {
      'body': {
        'status': 'Completed',
        'completed_at': completedAt.toUtc().toIso8601String(),
        'expected_completion_revision': revision,
      },
      'branch': branch,
      'record_id': id,
      'title': title,
    };
    await _storage.write(key: _key, value: jsonEncode(rows));
  });

  Future<void> discardCalendarConflict(String key, String branch) =>
      _serialized(() async {
        final rows = await _read();
        final draft = rows[key] as Json?;
        if (!key.startsWith(_calendarTaskPrefix) ||
            draft?['branch'] != branch ||
            draft?['status'] != 409) {
          return;
        }
        rows.remove(key);
        await _storage.write(key: _key, value: jsonEncode(rows));
      });

  Future<void> enqueueCreation(
    String operation,
    Json payload, {
    String? replaceRejected,
  }) => _serialized(() async {
    final rows = await _read();
    if (replaceRejected != null) {
      final old = rows[replaceRejected] as Json?;
      if (!replaceRejected.startsWith('create:') || old?['status'] != 422) {
        throw StateError('This saved lead draft has changed. Reopen it first.');
      }
      rows.remove(replaceRejected);
    }
    rows['create:$operation'] = payload;
    await _storage.write(key: _key, value: jsonEncode(rows));
  });
  Future<bool> get hasPending async =>
      (await _read()).values.any((row) => (row as Json)['error'] == null);

  Future<void> _serialized(Future<void> Function() action) async {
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

  Future<void> enqueue(
    int id,
    int version,
    Json values, {
    int? rejectedVersion,
  }) => _serialized(() async {
    final rows = await _read();
    final existing = rows['$id'] as Json?;
    if (rejectedVersion != null) {
      if (existing?['error'] == null ||
          existing?['version'] != rejectedVersion) {
        throw StateError('This saved edit has changed. Refresh the lead.');
      }
    } else if (existing != null) {
      throw StateError(
        'This lead already has a saved edit awaiting review or sync.',
      );
    }
    rows['$id'] = {'version': version, 'values': values};
    await _storage.write(key: _key, value: jsonEncode(rows));
  });

  Future<void> sync(
    ApiClient api, {
    int? leadId,
    int? onlyTask,
    bool onlyTasks = false,
    Set<int>? taskIds,
    int? onlyCustomer,
    bool onlyCalendarTasks = false,
    String? calendarBranch,
    bool allowCalendarCreates = true,
    bool allowCalendarReschedules = true,
    void Function()? onCreated,
  }) {
    final session = api.sessionRevision;
    return _serialized(() async {
      final rows = await _read();
      final ids = onlyTask != null
          ? ['task:$onlyTask']
          : onlyCustomer != null
          ? ['customer:$onlyCustomer']
          : leadId == null
          ? rows.keys.toList()
          : ['$leadId'];
      for (final id in ids) {
        if (!api.hasSession || session != api.sessionRevision) return;
        if (id.startsWith(_projectTaskDraftPrefix)) continue;
        final edit = rows[id] as Json?;
        if (edit == null || edit['error'] != null) continue;
        final calendarTask = id.startsWith(_calendarTaskPrefix);
        if (onlyCalendarTasks != calendarTask) continue;
        final calendarRecordId = calendarTask
            ? edit['record_id'] as int?
            : null;
        if (calendarTask &&
            (calendarRecordId == null
                ? !allowCalendarCreates
                : !allowCalendarReschedules)) {
          continue;
        }
        final calendarEntity = edit['entity'] as String? ?? 'tasks';
        final creating = id.startsWith('create:');
        final customer = id.startsWith('customer:');
        if (customer && edit['operation'] == null) {
          edit['operation'] = const Uuid().v4();
          await _storage.write(key: _key, value: jsonEncode(rows));
          if (!api.hasSession || session != api.sessionRevision) return;
        }
        final customerPath = '/master-data/companies/${id.split(':').last}';
        final branch = edit['branch'] as String? ?? '';
        if (calendarTask &&
            calendarBranch != null &&
            calendarBranch != branch) {
          continue;
        }
        final taskId = id.startsWith('task:')
            ? int.tryParse(id.substring(5))
            : null;
        if (onlyTasks && taskId == null) continue;
        if (taskIds != null && !taskIds.contains(taskId)) continue;
        Json? confirmedTask;
        Json? confirmedCustomer;
        try {
          final response = await api.request(
            creating || (calendarTask && calendarRecordId == null)
                ? 'POST'
                : 'PATCH',
            calendarTask
                ? '/crm/$calendarEntity${calendarRecordId == null ? '' : '/$calendarRecordId'}'
                : taskId != null
                ? '/project-management/tasks/$taskId'
                : creating
                ? '/crm/lead-management/leads'
                : customer
                ? customerPath
                : '/crm/lead-management/leads/$id',
            query: customer ? const {'source': 'crm'} : null,
            scopeHeaders: calendarTask
                ? {
                    'X-Suite-Organization': _company,
                    if (branch.isNotEmpty) 'X-Suite-Branch': branch,
                    if (edit['operation'] case final String operation)
                      'X-Offline-Operation': operation,
                    if (edit['allow_overlap'] == true)
                      'X-CRM-Allow-Overlap': 'true',
                  }
                : taskId != null
                ? {
                    ...creationHeaders(edit['operation'] as String),
                    if (edit['branch'] case final String branch
                        when branch.isNotEmpty)
                      'X-Suite-Branch': branch,
                  }
                : creating
                ? creationHeaders(id.substring('create:'.length))
                : {
                    'X-Suite-Organization': _company,
                    if (customer && branch.isNotEmpty) 'X-Suite-Branch': branch,
                    if (customer)
                      'X-Offline-Operation': edit['operation'] as String,
                  },
            data: taskId == null && !customer && !calendarTask
                ? edit
                : edit['body'],
          );
          if (taskId != null && response is Json) confirmedTask = response;
          if (customer && response is Json) confirmedCustomer = response;
          rows.remove(id);
        } on ApiFailure catch (failure) {
          if (failure.connectionFailure ||
              failure.status == 401 ||
              failure.status == 429 ||
              (failure.status ?? 500) >= 500) {
            return;
          }
          edit['error'] = failure.toString();
          if (creating || calendarTask) edit['status'] = failure.status;
          if (calendarTask && failure.code != null) {
            edit['error_code'] = failure.code;
          }
        }
        if (taskId != null && session == api.sessionRevision) {
          if (confirmedTask != null) {
            try {
              await onTaskSynced?.call(
                taskId,
                edit['branch'] as String,
                confirmedTask,
              );
            } catch (_) {
              // A cache failure cannot roll back a confirmed task change.
            }
          }
        }
        await _storage.write(key: _key, value: jsonEncode(rows));
        if (customer &&
            !rows.containsKey(id) &&
            session == api.sessionRevision) {
          try {
            final key = '$_scope:$customerPath:$branch';
            await flushCrmDetailWrite(key);
            final saved = await SuiteReadCache.read(key);
            final changes = edit['body'] as Json;
            if (saved != null &&
                saved.isNotEmpty &&
                saved.first['version'] == changes['version']) {
              final previous = saved.first;
              await SuiteReadCache.write(key, [
                {
                  for (final entry in previous.entries)
                    entry.key: confirmedCustomer?.containsKey(entry.key) == true
                        ? confirmedCustomer![entry.key]
                        : changes.containsKey(entry.key)
                        ? changes[entry.key]
                        : entry.value,
                  'canEdit':
                      previous['canEdit'] == true &&
                      confirmedCustomer?['version'] is String,
                },
              ]);
            }
            await SuiteReadCache.invalidate(
              '$_scope:/master-data/company-directory/query',
            );
          } catch (_) {
            // The server has already accepted the saved edit.
          }
        }
        if (customer && session == api.sessionRevision) {
          _customerUpdates.add((_key, id));
        }
        if (taskId != null && session == api.sessionRevision) {
          _taskUpdates.add((
            key: _key,
            id: taskId,
            result: (synced: !rows.containsKey(id), record: confirmedTask),
          ));
        }
        if (creating &&
            !rows.containsKey(id) &&
            session == api.sessionRevision) {
          onCreated?.call();
        }
      }
    });
  }

  Future<void> discard(int id) => _serialized(() async {
    final rows = await _read();
    rows.remove('$id');
    await _storage.write(key: _key, value: jsonEncode(rows));
  });

  Future<void> discardTask(int id) => _serialized(() async {
    final rows = await _read();
    if ((rows['task:$id'] as Json?)?['error'] == null) return;
    rows.remove('task:$id');
    await _storage.write(key: _key, value: jsonEncode(rows));
  });

  Future<void> discardCreation(String key) => _serialized(() async {
    if (!key.startsWith('create:')) return;
    final rows = await _read();
    rows.remove(key);
    await _storage.write(key: _key, value: jsonEncode(rows));
  });
}
