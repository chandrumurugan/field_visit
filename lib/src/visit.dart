// Domain model shared by the UI, SQLite store, and sync engine.
// VisitStore and VisitGateway keep persistence and delivery independently testable.
enum Outcome { completed, followUp, closed }

extension OutcomeLabel on Outcome {
  String get label => switch (this) {
        Outcome.completed => 'Completed',
        Outcome.followUp => 'Follow-up needed',
        Outcome.closed => 'Shop closed',
      };
}

class Visit {
  const Visit({
    required this.id,
    required this.shop,
    required this.outcome,
    required this.note,
    required this.createdAt,
    this.photoPath,
    this.synced = false,
    this.attempts = 0,
    this.nextRetryAt,
    this.lastAttemptAt,
  });
  final String id, shop, note;
  final Outcome outcome;
  final DateTime createdAt;
  final String? photoPath;
  final bool synced;
  final int attempts;
  final DateTime? nextRetryAt, lastAttemptAt;

  String get syncLabel => synced
      ? 'Synced'
      : attempts > 0
          ? 'Retry pending'
          : 'Pending sync';

  // Map keys mirror the SQLite columns; dates and booleans use SQLite values.
  Map<String, Object?> toMap() => {
        'id': id,
        'shop': shop,
        'outcome': outcome.name,
        'note': note,
        'created_at': createdAt.millisecondsSinceEpoch,
        'photo_path': photoPath,
        'synced': synced ? 1 : 0,
        'attempts': attempts,
        'last_attempt_at': lastAttemptAt?.millisecondsSinceEpoch,
        'retry_at': nextRetryAt?.millisecondsSinceEpoch,
      };

  factory Visit.fromMap(Map<String, Object?> row) => Visit(
        id: row['id'] as String,
        shop: row['shop'] as String,
        outcome: Outcome.values.byName(row['outcome'] as String),
        note: row['note'] as String,
        createdAt:
            DateTime.fromMillisecondsSinceEpoch(row['created_at'] as int),
        photoPath: row['photo_path'] as String?,
        synced: row['synced'] == 1,
        attempts: row['attempts'] as int,
        lastAttemptAt: row['last_attempt_at'] == null
            ? null
            : DateTime.fromMillisecondsSinceEpoch(
                row['last_attempt_at'] as int),
        nextRetryAt: row['retry_at'] == null
            ? null
            : DateTime.fromMillisecondsSinceEpoch(row['retry_at'] as int),
      );
}

abstract interface class VisitStore {
  Future<List<Visit>> all();
  Future<void> insert(Visit visit);
  Future<void> markSynced(String id, DateTime attemptedAt);
  Future<void> markFailed(
      String id, int attempts, DateTime attemptedAt, DateTime nextRetry);
}

abstract interface class VisitGateway {
  Future<void> send(Visit visit);
}
