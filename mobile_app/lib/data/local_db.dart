import 'dart:convert';

import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

import 'models/queued_action.dart';

/// Opens the on-device SQLite database.
///
/// Tables:
/// * `kv`            — JSON cache (routes, weather, offline package payloads, trips)
/// * `action_queue`  — Offline Action Queue (idempotency_key UNIQUE)
/// * `offline_packs` — offline map download state per route
class LocalDb {
  LocalDb._();

  static const int version = 1;

  static Future<Database> open({String name = 'safetrek.db'}) async {
    final dir = await getDatabasesPath();
    return openDatabase(
      p.join(dir, name),
      version: version,
      onCreate: (db, _) async {
        await db.execute('CREATE TABLE kv (key TEXT PRIMARY KEY, value TEXT NOT NULL, updated_at INTEGER NOT NULL)');
        await db.execute('''
          CREATE TABLE action_queue (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            idempotency_key TEXT NOT NULL UNIQUE,
            type TEXT NOT NULL,
            trip_local_id TEXT NOT NULL,
            trip_server_id INTEGER,
            payload TEXT NOT NULL,
            status TEXT NOT NULL,
            attempts INTEGER NOT NULL DEFAULT 0,
            created_at INTEGER NOT NULL,
            next_attempt_at INTEGER,
            last_error TEXT,
            delivered_at INTEGER
          )''');
        await db.execute('CREATE INDEX idx_queue_status ON action_queue(status)');
        await db.execute('''
          CREATE TABLE offline_packs (
            route_id INTEGER PRIMARY KEY,
            state TEXT NOT NULL,
            data TEXT NOT NULL,
            updated_at INTEGER NOT NULL
          )''');
      },
    );
  }
}

// ---------------------------------------------------------------------------------------------
// Key-value JSON cache
// ---------------------------------------------------------------------------------------------

abstract class KvStore {
  Future<String?> get(String key);
  Future<void> put(String key, String value);
  Future<void> delete(String key);

  Future<Object?> getJson(String key) async {
    final v = await get(key);
    return v == null ? null : jsonDecode(v);
  }

  Future<void> putJson(String key, Object? value) => put(key, jsonEncode(value));
}

class SqliteKvStore extends KvStore {
  SqliteKvStore(this.db);
  final Database db;

  @override
  Future<String?> get(String key) async {
    final rows = await db.query('kv', columns: ['value'], where: 'key = ?', whereArgs: [key], limit: 1);
    return rows.isEmpty ? null : rows.first['value'] as String;
  }

  @override
  Future<void> put(String key, String value) => db.insert(
        'kv',
        {'key': key, 'value': value, 'updated_at': DateTime.now().millisecondsSinceEpoch},
        conflictAlgorithm: ConflictAlgorithm.replace,
      );

  @override
  Future<void> delete(String key) => db.delete('kv', where: 'key = ?', whereArgs: [key]);
}

class MemoryKvStore extends KvStore {
  final Map<String, String> data = {};
  @override
  Future<String?> get(String key) async => data[key];
  @override
  Future<void> put(String key, String value) async => data[key] = value;
  @override
  Future<void> delete(String key) async => data.remove(key);
}

// ---------------------------------------------------------------------------------------------
// Action queue persistence
// ---------------------------------------------------------------------------------------------

abstract class QueueStore {
  Future<QueuedAction> insert(QueuedAction a);
  Future<void> update(QueuedAction a);
  Future<List<QueuedAction>> all();

  /// Not yet delivered or rejected.
  Future<List<QueuedAction>> open();

  /// After a trip is registered on the server, attach its id to queued actions.
  Future<void> assignServerTrip(String tripLocalId, int serverId);
  Future<void> deleteFinished();
  Future<void> clear();
}

class SqliteQueueStore implements QueueStore {
  SqliteQueueStore(this.db);
  final Database db;

  @override
  Future<QueuedAction> insert(QueuedAction a) async {
    final id = await db.insert('action_queue', a.toRow(), conflictAlgorithm: ConflictAlgorithm.ignore);
    return a.copyWith(id: id);
  }

  @override
  Future<void> update(QueuedAction a) =>
      db.update('action_queue', a.toRow(), where: 'idempotency_key = ?', whereArgs: [a.idempotencyKey]);

  @override
  Future<List<QueuedAction>> all() async =>
      (await db.query('action_queue', orderBy: 'created_at DESC', limit: 500)).map(QueuedAction.fromRow).toList();

  @override
  Future<List<QueuedAction>> open() async => (await db.query(
        'action_queue',
        where: 'status IN (?, ?)',
        whereArgs: [QueueStatus.savedOffline.name, QueueStatus.pendingSync.name],
        orderBy: 'created_at ASC',
      ))
          .map(QueuedAction.fromRow)
          .toList();

  @override
  Future<void> assignServerTrip(String tripLocalId, int serverId) => db.update(
        'action_queue',
        {'trip_server_id': serverId},
        where: 'trip_local_id = ? AND trip_server_id IS NULL',
        whereArgs: [tripLocalId],
      );

  @override
  Future<void> deleteFinished() => db.delete(
        'action_queue',
        where: 'status IN (?, ?)',
        whereArgs: [QueueStatus.delivered.name, QueueStatus.rejected.name],
      );

  @override
  Future<void> clear() => db.delete('action_queue');
}

/// In-memory implementation used by unit tests.
class MemoryQueueStore implements QueueStore {
  final List<QueuedAction> items = [];
  int _seq = 0;

  @override
  Future<QueuedAction> insert(QueuedAction a) async {
    if (items.any((e) => e.idempotencyKey == a.idempotencyKey)) {
      return items.firstWhere((e) => e.idempotencyKey == a.idempotencyKey);
    }
    final saved = a.copyWith(id: ++_seq);
    items.add(saved);
    return saved;
  }

  @override
  Future<void> update(QueuedAction a) async {
    final i = items.indexWhere((e) => e.idempotencyKey == a.idempotencyKey);
    if (i >= 0) items[i] = a;
  }

  @override
  Future<List<QueuedAction>> all() async => items.reversed.toList();

  @override
  Future<List<QueuedAction>> open() async => items.where((e) => e.status.isOpen).toList();

  @override
  Future<void> assignServerTrip(String tripLocalId, int serverId) async {
    for (var i = 0; i < items.length; i++) {
      if (items[i].tripLocalId == tripLocalId && items[i].tripServerId == null) {
        items[i] = items[i].copyWith(tripServerId: serverId);
      }
    }
  }

  @override
  Future<void> deleteFinished() async => items.removeWhere((e) => !e.status.isOpen);

  @override
  Future<void> clear() async => items.clear();
}
