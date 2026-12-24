import 'dart:async';
import 'dart:convert';

import 'package:sqflite/sqflite.dart';

import 'models.dart';

class SuiteReadCache {
  static bool hasNewerVersion(Json candidate, Json existing) {
    final version = candidate['version'] ?? candidate['updated_at'];
    final prior = existing['version'] ?? existing['updated_at'];
    if (version is int && prior is int) return version > prior;
    if (version is String && prior is String) {
      final timestamp = DateTime.tryParse(version);
      final previous = DateTime.tryParse(prior);
      return timestamp != null &&
          previous != null &&
          timestamp.isAfter(previous);
    }
    return false;
  }

  static const reuseWindow = Duration(seconds: 15);
  static const _retention = Duration(days: 1);
  static const _pruneInterval = Duration(hours: 1);
  static Future<Database>? _opening;
  static DateTime? _lastPrune;

  // Store the future before a synchronous plugin failure can clear it.
  static Future<Database> _open() =>
      _opening ??= Future<Database>.microtask(_create);

  static Future<Database> _create() async {
    try {
      return await openDatabase(
        '${await getDatabasesPath()}/business_suite_read_cache.db',
        version: 3,
        onCreate: (db, _) async {
          await db.execute(
            'CREATE TABLE snapshots (scope TEXT PRIMARY KEY, saved_at INTEGER NOT NULL, rows TEXT NOT NULL, invalidated INTEGER NOT NULL DEFAULT 0)',
          );
          await db.execute(_createExpiryIndex);
        },
        onUpgrade: (db, oldVersion, _) async {
          if (oldVersion < 2) {
            await db.execute(
              'ALTER TABLE snapshots ADD COLUMN invalidated INTEGER NOT NULL DEFAULT 0',
            );
          }
          if (oldVersion < 3) await db.execute(_createExpiryIndex);
        },
      );
    } catch (_) {
      _opening = null;
      rethrow;
    }
  }

  static const _createExpiryIndex =
      'CREATE INDEX snapshots_saved_at_idx ON snapshots(saved_at)';

  static Future<List<Json>?> read(String scope) async {
    return (await snapshot(scope))?.rows;
  }

  static Future<({List<Json> rows, DateTime savedAt, bool invalidated})?>
  snapshot(String scope) async {
    final entries = await (await _open()).query(
      'snapshots',
      where: 'scope = ? AND saved_at >= ?',
      whereArgs: [
        scope,
        DateTime.now().subtract(_retention).millisecondsSinceEpoch,
      ],
      limit: 1,
    );
    if (entries.isEmpty) return null;
    final entry = entries.single;
    return (
      rows: (jsonDecode(entry['rows'] as String) as List).cast<Json>(),
      savedAt: DateTime.fromMillisecondsSinceEpoch(entry['saved_at'] as int),
      invalidated: entry['invalidated'] == 1,
    );
  }

  static Future<void> write(
    String scope,
    List<Json> rows, {
    int? retainRecent,
  }) async {
    final db = await _open();
    final now = DateTime.now();
    final cutoff = now.subtract(_retention).millisecondsSinceEpoch;
    Future<int> save(DatabaseExecutor executor, List<Json> snapshot) =>
        executor.insert('snapshots', {
          'scope': scope,
          'saved_at': now.millisecondsSinceEpoch,
          'rows': jsonEncode(snapshot),
        }, conflictAlgorithm: ConflictAlgorithm.replace);

    if (retainRecent == null) {
      await save(db, rows);
    } else {
      await db.transaction((tx) async {
        final older = await tx.query(
          'snapshots',
          columns: ['rows'],
          where: 'scope = ? AND saved_at >= ?',
          whereArgs: [scope, cutoff],
        );
        final previous = older.isEmpty
            ? const <Json>[]
            : (jsonDecode(older.single['rows'] as String) as List).cast<Json>();
        final unique = <int, Json>{};
        for (final row in [...rows, ...previous]) {
          if (row['id'] case final int id) {
            final existing = unique[id];
            if (existing == null || hasNewerVersion(row, existing)) {
              unique[id] = row;
            }
          }
        }
        await save(tx, unique.values.take(retainRecent).toList());
      });
    }
    if (_lastPrune == null || now.difference(_lastPrune!) >= _pruneInterval) {
      _lastPrune = now;
      unawaited(_prune(db, cutoff));
    }
  }

  static Future<void> _prune(Database db, int cutoff) async {
    try {
      await db.delete('snapshots', where: 'saved_at < ?', whereArgs: [cutoff]);
    } catch (_) {
      // Reads still enforce retention if background cleanup fails.
    }
  }

  static Future<void> clear(String scope) async => (await _open()).delete(
    'snapshots',
    where: 'scope = ?',
    whereArgs: [scope],
  );

  static Future<void> clearPrefix(String prefix) async {
    await (await _open()).delete(
      'snapshots',
      where: 'substr(scope, 1, length(?)) = ?',
      whereArgs: [prefix, prefix],
    );
  }

  static Future<void> invalidate(String scope) async => (await _open()).update(
    'snapshots',
    {'invalidated': 1},
    where: 'scope = ?',
    whereArgs: [scope],
  );

  static Future<void> invalidateInventoryReports(String scope) async {
    final prefix = '$scope:';
    await (await _open()).update(
      'snapshots',
      {'invalidated': 1},
      where:
          'scope >= ? AND scope < ? AND instr(substr(scope, length(?) + 1), ?) > 0',
      whereArgs: [prefix, '$scope;', prefix, ':/srm/inventory/reports:'],
    );
  }

  static Future<void> invalidateInventoryItem(String scope, int product) async {
    final key = '$scope:/srm/inventory/items/$product';
    await (await _open()).update(
      'snapshots',
      {'invalidated': 1},
      where: 'scope >= ? AND scope < ?',
      whereArgs: ['$key:', '$key;'],
    );
  }

  static Future<void> clearInventoryReportSnapshots(
    String scope,
    String endpoint,
    String branch,
  ) async {
    final suffix = ':$endpoint:$branch';
    await (await _open()).delete(
      'snapshots',
      where: 'scope >= ? AND scope < ? AND substr(scope, -length(?)) = ?',
      whereArgs: ['$scope:', '$scope;', suffix, suffix],
    );
  }

  static String _pagePrefix(String scope) => '$scope:page:';
  static const _pageScopeFilter = 'scope = ? OR (scope >= ? AND scope < ?)';

  // A bounded range lets SQLite use the snapshot primary-key index.
  static List<String> _pageScopeArgs(String scope) => [
    scope,
    _pagePrefix(scope),
    '$scope:page;',
  ];

  static Future<void> updateTaskStatus({
    required String listScope,
    required String detailScope,
    required int id,
    required String status,
    required String updatedAt,
    String? workspacePrefix,
    Json details = const {},
  }) async {
    final confirmedAt = DateTime.tryParse(updatedAt);
    if (confirmedAt == null) return;
    await (await _open()).transaction((tx) async {
      final snapshots = await tx.query(
        'snapshots',
        columns: ['scope', 'rows'],
        where: '($_pageScopeFilter) OR scope = ?'
            '${workspacePrefix == null ? '' : ' OR substr(scope, 1, length(?)) = ?'}',
        whereArgs: [
          ..._pageScopeArgs(listScope),
          detailScope,
          if (workspacePrefix != null) ...[workspacePrefix, workspacePrefix],
        ],
      );
      for (final snapshot in snapshots) {
        final detail = snapshot['scope'] == detailScope;
        final rows = (jsonDecode(snapshot['rows'] as String) as List)
            .cast<Json>();
        final workspace = workspacePrefix != null &&
            (snapshot['scope'] as String).startsWith(workspacePrefix);
        final tasks = workspace
            ? (rows.firstOrNull?['tasks'] as List?)?.cast<Json>() ?? const <Json>[]
            : rows;
        var changed = false;
        for (final row in tasks) {
          if (!detail && row['id'] != id) continue;
          final previous = DateTime.tryParse(
            row['updated_at']?.toString() ?? '',
          );
          if (previous != null && previous.isAfter(confirmedAt)) continue;
          row['status'] = status;
          row['updated_at'] = updatedAt;
          row.addAll(details);
          changed = true;
        }
        if (changed) {
          await tx.update(
            'snapshots',
            {'rows': jsonEncode(rows)},
            where: 'scope = ?',
            whereArgs: [snapshot['scope']],
          );
        }
      }
    });
  }

  static Future<void> mergeWorkspaceTask(String scope, Json task) async {
    final db = await _open();
    await db.transaction((tx) async {
      final snapshots = await tx.query(
        'snapshots',
        columns: ['rows'],
        where: 'scope = ?',
        whereArgs: [scope],
        limit: 1,
      );
      if (snapshots.isEmpty) return;
      final rows = (jsonDecode(snapshots.single['rows'] as String) as List).cast<Json>();
      if (rows.length != 1 || rows.single['tasks'] is! List) return;
      final tasks = (rows.single['tasks'] as List).cast<Json>();
      if (tasks.any((row) => row['id'] == task['id'])) return;
      tasks.add(task);
      await tx.update(
        'snapshots',
        {'rows': jsonEncode(rows)},
        where: 'scope = ?',
        whereArgs: [scope],
      );
    });
  }

  static Future<void> mergeConfirmedTicket({
    required String listPrefix,
    required String detailScope,
    required Json ticket,
  }) async {
    final id = ticket['id'];
    final confirmedAt = _ticketRevision(ticket);
    if (id is! int || confirmedAt == null) return;
    bool isNewer(Json row) {
      final current = _ticketRevision(row);
      return current?.isAfter(confirmedAt) ?? false;
    }

    await (await _open()).transaction((tx) async {
      final snapshots = await tx.query(
        'snapshots',
        columns: ['scope', 'rows'],
        where: 'substr(scope, 1, length(?)) = ? OR scope = ?',
        whereArgs: [listPrefix, listPrefix, detailScope],
      );
      var writeDetail = true;
      for (final snapshot in snapshots) {
        final key = snapshot['scope'] as String;
        final rows = (jsonDecode(snapshot['rows'] as String) as List)
            .cast<Json>();
        if (key == detailScope) {
          writeDetail = rows.isEmpty || !isNewer(rows.first);
          continue;
        }
        if (rows.length != 1 || rows.first['items'] is! List) continue;
        final items = (rows.first['items'] as List).cast<Json>();
        final index = items.indexWhere((row) => row['id'] == id);
        if (index < 0 || isNewer(items[index])) continue;
        final query =
            jsonDecode(Uri.decodeComponent(key.substring(listPrefix.length)))
                as Json;
        if (_ticketMatches(
          ticket,
          query['status'] as String?,
          '${query['search'] ?? ''}',
        )) {
          items[index] = ticket;
        } else {
          items.removeAt(index);
        }
        await tx.update(
          'snapshots',
          {'rows': jsonEncode(rows), 'invalidated': 1},
          where: 'scope = ?',
          whereArgs: [key],
        );
      }
      if (writeDetail) {
        await tx.insert('snapshots', {
          'scope': detailScope,
          'saved_at': DateTime.now().millisecondsSinceEpoch,
          'rows': jsonEncode([ticket]),
        }, conflictAlgorithm: ConflictAlgorithm.replace);
      }
    });
  }

  static DateTime? _ticketRevision(Json ticket) =>
      _ticketTime(ticket['updated_at'] ?? ticket['created_at']);

  static DateTime? _ticketTime(Object? value) {
    if (value is! String) return null;
    final time = DateTime.tryParse(value);
    return time == null || time.isUtc ? time : DateTime.tryParse('${value}Z');
  }

  static bool _ticketMatches(Json row, String? status, String search) {
    final term = search.toLowerCase();
    return (status == null || status == row['status']) &&
        (term.isEmpty ||
            const [
              'ticket_number',
              'subject',
              'description',
              'priority',
              'status',
              'category',
              'source',
            ].any(
              (field) => '${row[field] ?? ''}'.toLowerCase().contains(term),
            ));
  }

  static Future<Json?> searchSavedTickets(
    String prefix, {
    required String search,
    required String? status,
    required int page,
    required int pageSize,
  }) async {
    final snapshots = await (await _open()).query(
      'snapshots',
      columns: ['rows'],
      where: 'substr(scope, 1, length(?)) = ? AND saved_at >= ?',
      whereArgs: [
        prefix,
        prefix,
        DateTime.now().subtract(_retention).millisecondsSinceEpoch,
      ],
      orderBy: 'saved_at DESC',
    );
    if (snapshots.isEmpty) return null;
    final latest = <int, Json>{};
    for (final snapshot in snapshots) {
      final payload = (jsonDecode(snapshot['rows'] as String) as List)
          .cast<Json>()
          .firstOrNull;
      for (final ticket in (payload?['items'] as List? ?? []).cast<Json>()) {
        if (ticket['id'] case final int id) {
          final previous = latest[id];
          final older = previous == null ? null : _ticketRevision(previous);
          final version = _ticketRevision(ticket);
          if (previous == null ||
              (version != null && (older == null || version.isAfter(older)))) {
            latest[id] = ticket;
          }
        }
      }
    }
    final rows =
        latest.values
            .where((row) => _ticketMatches(row, status, search))
            .toList()
          ..sort(_compareTickets);
    return {
      'items': rows.skip((page - 1) * pageSize).take(pageSize).toList(),
      'pages': (rows.length + pageSize - 1) ~/ pageSize,
    };
  }

  static int _compareTickets(Json left, Json right) {
    int closed(Json row) =>
        const {
          'Resolved',
          'Closed',
          'Done',
          'Completed',
        }.contains(row['status'])
        ? 1
        : 0;
    int priority(Json row) => switch (row['priority']) {
      'Critical' || 'Urgent' => 0,
      'High' => 1,
      'Medium' || 'Normal' => 2,
      'Low' => 3,
      _ => 4,
    };
    final byClosed = closed(left).compareTo(closed(right));
    if (byClosed != 0) return byClosed;
    final byPriority = priority(left).compareTo(priority(right));
    if (byPriority != 0) return byPriority;
    final leftDue = _ticketTime(left['due_date']);
    final rightDue = _ticketTime(right['due_date']);
    final byDue = leftDue == null
        ? (rightDue == null ? 0 : 1)
        : (rightDue == null ? -1 : leftDue.compareTo(rightDue));
    if (byDue != 0) return byDue;
    final byCreation =
        (_ticketTime(right['created_at'])?.millisecondsSinceEpoch ?? 0)
            .compareTo(
              _ticketTime(left['created_at'])?.millisecondsSinceEpoch ?? 0,
            );
    return byCreation != 0
        ? byCreation
        : (right['id'] as int).compareTo(left['id'] as int);
  }

  static Future<List<Json>?> readPages(String scope) async {
    final entries = await (await _open()).query(
      'snapshots',
      columns: ['rows'],
      where: '($_pageScopeFilter) AND saved_at >= ?',
      whereArgs: [
        ..._pageScopeArgs(scope),
        DateTime.now().subtract(_retention).millisecondsSinceEpoch,
      ],
      orderBy: 'saved_at DESC',
    );
    if (entries.isEmpty) return null;
    final unique = <int, Json>{};
    for (final entry in entries) {
      for (final row
          in (jsonDecode(entry['rows'] as String) as List).cast<Json>()) {
        if (row['id'] case final int id) {
          final existing = unique[id];
          if (existing == null || hasNewerVersion(row, existing)) {
            unique[id] = row;
          }
        }
      }
    }
    final ids = unique.keys.toList()..sort((a, b) => b.compareTo(a));
    return [for (final id in ids) unique[id]!];
  }

  static Future<void> writePage(String scope, int page, List<Json> rows) =>
      write(page == 1 ? scope : '${_pagePrefix(scope)}$page', rows);

  static Future<void> clearPages(String scope) async {
    await (await _open()).delete(
      'snapshots',
      where: _pageScopeFilter,
      whereArgs: _pageScopeArgs(scope),
    );
  }
}
