// Sync flow: read the local queue, skip work that is offline or not yet due,
// send eligible visits serially, then persist success or retry metadata.
import 'dart:math' as math;
import 'visit.dart';

/// Local records are the durable queue. No in-flight state is persisted;
/// a crash before acknowledgement simply causes a safe idempotent retry.
class SyncEngine {
  SyncEngine(this.store, this.gateway,
      {required this.online, DateTime Function()? clock})
      : clock = clock ?? DateTime.now;
  final VisitStore store;
  final VisitGateway gateway;
  final bool Function() online;
  final DateTime Function() clock;
  bool _running = false;
  bool get running => _running;

  Future<void> sync({bool force = false}) async {
    // Prevent overlapping sends and keep all delivery decisions online-aware.
    if (_running || !online()) return;
    _running = true;
    try {
      final records = (await store.all()).reversed;
      for (final visit in records) {
        if (!online()) break;
        if (visit.synced) continue;
        if (!force && (visit.nextRetryAt?.isAfter(clock()) ?? false)) continue;
        final attemptedAt = clock();
        try {
          await gateway.send(visit).timeout(const Duration(seconds: 10));
        } catch (_) {
          final attempts = visit.attempts + 1;
          final seconds =
              math.min(60, 2 * math.pow(2, math.min(attempts - 1, 5))).toInt();
          await store.markFailed(visit.id, attempts, attemptedAt,
              clock().add(Duration(seconds: seconds)));
          continue;
        }
        await store.markSynced(visit.id, attemptedAt);
      }
    } finally {
      _running = false;
    }
  }
}
