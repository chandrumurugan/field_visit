// Sync flow tests use an in-memory queue and fake gateway to exercise offline
// retention, retries, duplicate prevention, and visit serialization deterministically.
import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:field_visit/src/visit.dart';
import 'package:field_visit/src/sync_engine.dart';

class MemoryStore implements VisitStore {
  final Map<String, Visit> records = {};
  @override
  Future<List<Visit>> all() async => records.values.toList();
  @override
  Future<void> insert(Visit visit) async {
    records[visit.id] = visit;
  }

  @override
  Future<void> markSynced(String id, DateTime attemptedAt) async {
    records[id] = Visit.fromMap({
      ...records[id]!.toMap(),
      'synced': 1,
      'retry_at': null,
      'last_attempt_at': attemptedAt.millisecondsSinceEpoch
    });
  }

  @override
  Future<void> markFailed(
      String id, int attempts, DateTime attemptedAt, DateTime nextRetry) async {
    records[id] = Visit.fromMap({
      ...records[id]!.toMap(),
      'attempts': attempts,
      'last_attempt_at': attemptedAt.millisecondsSinceEpoch,
      'retry_at': nextRetry.millisecondsSinceEpoch
    });
  }
}

class FakeGateway implements VisitGateway {
  int calls = 0;
  bool fail = false;
  Completer<void>? gate;
  final Set<String> receipts = {};
  @override
  Future<void> send(Visit visit) async {
    calls++;
    if (gate != null) await gate!.future;
    if (fail) throw StateError('Network failed');
    receipts.add(visit.id);
  }
}

void main() {
  late MemoryStore store;
  late FakeGateway gateway;
  late SyncEngine engine;
  late DateTime now;
  late bool online;
  Visit visit(String id) => Visit(
      id: id,
      shop: 'Local shop',
      outcome: Outcome.completed,
      note: 'Collected feedback',
      createdAt: now);

  setUp(() {
    now = DateTime(2026, 12, 18, 10);
    online = true;
    store = MemoryStore();
    gateway = FakeGateway();
    engine = SyncEngine(store, gateway, online: () => online, clock: () => now);
  });
  test('offline retains queued records; reconnect syncs them', () async {
    await store.insert(visit('a'));
    online = false;
    await engine.sync();
    expect(gateway.calls, 0);
    expect(store.records['a']!.synced, false);
    online = true;
    await engine.sync();
    expect(store.records['a']!.synced, true);
    expect(gateway.receipts, {'a'});
  });
  test('failed send persists retry metadata and respects backoff', () async {
    await store.insert(visit('a'));
    gateway.fail = true;
    await engine.sync();
    expect(store.records['a']!.attempts, 1);
    expect(store.records['a']!.lastAttemptAt, now);
    expect(
        store.records['a']!.nextRetryAt, now.add(const Duration(seconds: 2)));
    expect(store.records['a']!.synced, false);
    gateway.fail = false;
    await engine.sync();
    expect(gateway.calls, 1);
    now = now.add(const Duration(seconds: 2));
    await engine.sync();
    expect(gateway.calls, 2);
    expect(store.records['a']!.synced, true);
    expect(store.records['a']!.nextRetryAt, isNull);
  });
  test('manual retry bypasses backoff but not offline mode', () async {
    await store.insert(visit('a'));
    gateway.fail = true;
    await engine.sync();
    online = false;
    await engine.sync(force: true);
    expect(gateway.calls, 1);
    online = true;
    gateway.fail = false;
    await engine.sync(force: true);
    expect(store.records['a']!.synced, true);
  });
  test('overlapping sync requests do not send a visit twice', () async {
    await store.insert(visit('a'));
    gateway.gate = Completer<void>();
    final first = engine.sync();
    await Future<void>.delayed(Duration.zero);
    await engine.sync();
    expect(gateway.calls, 1);
    gateway.gate!.complete();
    await first;
    await engine.sync();
    expect(gateway.calls, 1);
  });
  test('already-synced records are not resent', () async {
    await store.insert(visit('a'));
    await engine.sync();
    await engine.sync(force: true);
    expect(gateway.calls, 1);
  });
  test('a failed first record does not block the rest of the queue', () async {
    await store.insert(visit('a'));
    await store.insert(visit('b'));
    final selective = _SelectiveGateway();
    await SyncEngine(store, selective, online: () => true, clock: () => now)
        .sync();
    expect(store.records['a']!.synced, false);
    expect(store.records['b']!.synced, true);
  });
  test('persisted visit map round-trips fields, photo and retries', () {
    final initial = Visit(
        id: 'a',
        shop: 'Shop',
        outcome: Outcome.followUp,
        note: 'Call back',
        createdAt: now,
        photoPath: '/local/photo.jpg',
        attempts: 2,
        lastAttemptAt: now,
        nextRetryAt: now.add(const Duration(seconds: 4)));
    expect(Visit.fromMap(initial.toMap()).toMap(), initial.toMap());
  });
}

class _SelectiveGateway implements VisitGateway {
  @override
  Future<void> send(Visit visit) async {
    if (visit.id == 'a') throw StateError('temporary failure');
  }
}
