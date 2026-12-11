import 'dart:convert';

/// Kinds of offline actions. [wire] is the `type` accepted by `POST /api/sync`
/// (`createTrip` is special: it goes to `POST /api/trips`).
enum QueueActionType {
  createTrip('create_trip'),
  startTrip('start'),
  returned('return'),
  extend('extend'),
  sos('sos'),
  gps('location'),
  checkIn('check_in'),
  cancel('cancel'),
  updateTrip('update');

  const QueueActionType(this.wire);
  final String wire;

  static QueueActionType fromName(String n) => QueueActionType.values.firstWhere((e) => e.name == n);

  /// SOS and trip state changes are sent before GPS points.
  int get priority => switch (this) {
        QueueActionType.createTrip => 0,
        QueueActionType.sos => 1,
        QueueActionType.startTrip ||
        QueueActionType.returned ||
        QueueActionType.extend ||
        QueueActionType.cancel ||
        QueueActionType.updateTrip =>
          2,
        QueueActionType.checkIn => 3,
        QueueActionType.gps => 4,
      };
}

/// User-visible delivery status.
enum QueueStatus {
  /// Created while the device had no connection.
  savedOffline,

  /// Connection available (or retrying after an error) — waiting to be delivered.
  pendingSync,

  /// Server confirmed (`applied` or `duplicate`).
  delivered,

  /// Server refused it permanently (e.g. trip already finished). Not retried.
  rejected;

  bool get isOpen => this == savedOffline || this == pendingSync;
}

class QueuedAction {
  const QueuedAction({
    required this.id,
    required this.idempotencyKey,
    required this.type,
    required this.tripLocalId,
    required this.payload,
    required this.status,
    required this.createdAt,
    this.tripServerId,
    this.attempts = 0,
    this.nextAttemptAt,
    this.lastError,
    this.deliveredAt,
  });

  final int? id;
  final String idempotencyKey;
  final QueueActionType type;
  final String tripLocalId;
  final int? tripServerId;
  final Map<String, dynamic> payload;
  final QueueStatus status;
  final int attempts;
  final DateTime createdAt;
  final DateTime? nextAttemptAt;
  final String? lastError;
  final DateTime? deliveredAt;

  QueuedAction copyWith({
    int? id,
    int? tripServerId,
    QueueStatus? status,
    int? attempts,
    DateTime? nextAttemptAt,
    String? lastError,
    DateTime? deliveredAt,
  }) =>
      QueuedAction(
        id: id ?? this.id,
        idempotencyKey: idempotencyKey,
        type: type,
        tripLocalId: tripLocalId,
        tripServerId: tripServerId ?? this.tripServerId,
        payload: payload,
        status: status ?? this.status,
        attempts: attempts ?? this.attempts,
        createdAt: createdAt,
        nextAttemptAt: nextAttemptAt ?? this.nextAttemptAt,
        lastError: lastError ?? this.lastError,
        deliveredAt: deliveredAt ?? this.deliveredAt,
      );

  /// Item for `POST /api/sync`.
  Map<String, dynamic> toSyncItem() => {
        'idempotency_key': idempotencyKey,
        'type': type.wire,
        'trip_id': tripServerId,
        'payload': payload,
        'client_timestamp': createdAt.toUtc().toIso8601String(),
      };

  Map<String, Object?> toRow() => {
        if (id != null) 'id': id,
        'idempotency_key': idempotencyKey,
        'type': type.name,
        'trip_local_id': tripLocalId,
        'trip_server_id': tripServerId,
        'payload': jsonEncode(payload),
        'status': status.name,
        'attempts': attempts,
        'created_at': createdAt.millisecondsSinceEpoch,
        'next_attempt_at': nextAttemptAt?.millisecondsSinceEpoch,
        'last_error': lastError,
        'delivered_at': deliveredAt?.millisecondsSinceEpoch,
      };

  factory QueuedAction.fromRow(Map<String, Object?> r) {
    DateTime? ts(Object? v) => v == null ? null : DateTime.fromMillisecondsSinceEpoch(v as int);
    return QueuedAction(
      id: r['id'] as int?,
      idempotencyKey: r['idempotency_key'] as String,
      type: QueueActionType.fromName(r['type'] as String),
      tripLocalId: r['trip_local_id'] as String,
      tripServerId: r['trip_server_id'] as int?,
      payload: (jsonDecode(r['payload'] as String) as Map).cast<String, dynamic>(),
      status: QueueStatus.values.byName(r['status'] as String),
      attempts: r['attempts'] as int? ?? 0,
      createdAt: ts(r['created_at'])!,
      nextAttemptAt: ts(r['next_attempt_at']),
      lastError: r['last_error'] as String?,
      deliveredAt: ts(r['delivered_at']),
    );
  }
}
