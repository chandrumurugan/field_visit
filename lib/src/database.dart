// Persistence boundary: visits are the durable queue, while stub_receipts
// records IDs accepted by the local mock API. The gateway never uploads photos.
import 'dart:convert';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';
import 'visit.dart';

class SqliteVisitStore implements VisitStore {
  SqliteVisitStore(this.db);
  final Database db;
  static Future<SqliteVisitStore> open() async {
    final db = await openDatabase(
      p.join(await getDatabasesPath(), 'field_visits.db'),
      version: 1,
      onCreate: (db, _) async {
        // Store visit details and sync metadata together so pending work and
        // retry timing survive app restarts.
        await db.execute('''CREATE TABLE visits (
          id TEXT PRIMARY KEY, shop TEXT NOT NULL, outcome TEXT NOT NULL,
          note TEXT NOT NULL, created_at INTEGER NOT NULL, photo_path TEXT,
          synced INTEGER NOT NULL DEFAULT 0, attempts INTEGER NOT NULL DEFAULT 0,
          retry_at INTEGER
        )''');
        await db
            .execute('CREATE INDEX visits_pending ON visits(synced, retry_at)');
        // The visit ID is the receipt key, making repeated mock sends idempotent.
        await db.execute(
            'CREATE TABLE stub_receipts (id TEXT PRIMARY KEY, payload TEXT NOT NULL)');
      },
    );
    return SqliteVisitStore(db);
  }

  @override
  Future<List<Visit>> all() async =>
      (await db.query('visits', orderBy: 'created_at DESC'))
          .map(Visit.fromMap)
          .toList();

  // Inserts begin as pending; SyncEngine updates the same row on success/failure.
  @override
  Future<void> insert(Visit visit) async {
    await db.insert('visits', visit.toMap(),
        conflictAlgorithm: ConflictAlgorithm.abort);
  }

  @override
  Future<void> markSynced(String id) async {
    await db.update('visits', {'synced': 1, 'retry_at': null},
        where: 'id = ?', whereArgs: [id]);
  }

  @override
  Future<void> markFailed(String id, int attempts, DateTime nextRetry) async {
    await db.update('visits',
        {'attempts': attempts, 'retry_at': nextRetry.millisecondsSinceEpoch},
        where: 'id = ? AND synced = 0', whereArgs: [id]);
  }
}

/// A local stand-in for a remote endpoint. Receipts use the stable visit ID
/// as an idempotency key; retries cannot create duplicate server records.
/// Photos remain on device; a real backend would upload their bytes.
class LocalStubGateway implements VisitGateway {
  LocalStubGateway(this.db, {required this.canSend});
  final Database db;
  final bool Function() canSend;
  bool failNext = false;
  @override
  Future<void> send(Visit visit) async {
    await Future<void>.delayed(const Duration(milliseconds: 450));
    if (!canSend()) throw StateError('Connection unavailable');
    if (failNext) {
      failNext = false;
      throw StateError('Simulated temporary server failure');
    }
    final payload = Map<String, Object?>.of(visit.toMap())
      ..remove('photo_path')
      ..remove('synced')
      ..remove('attempts')
      ..remove('retry_at');
    await db.insert(
        'stub_receipts', {'id': visit.id, 'payload': jsonEncode(payload)},
        conflictAlgorithm: ConflictAlgorithm.ignore);
  }
}
