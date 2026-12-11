import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';

import '../data/api_client.dart';
import '../data/local_db.dart';
import '../data/models/queued_action.dart';

/// Exponential backoff with jitter: 5 s, 10 s, 20 s, … capped at 15 min (±20 %).
class Backoff {
  const Backoff({this.base = const Duration(seconds: 5), this.max = const Duration(minutes: 15), this.jitter = 0.2});
  final Duration base;
  final Duration max;
  final double jitter;

  Duration delay(int attempts, [math.Random? rnd]) {
    final exp = math.min(attempts - 1, 20).clamp(0, 20);
    final raw = math.min(base.inMilliseconds * math.pow(2, exp), max.inMilliseconds.toDouble());
    final r = rnd ?? math.Random();
    final factor = 1 - jitter + r.nextDouble() * 2 * jitter;
    return Duration(milliseconds: (raw * factor).round());
  }
}

/// The transport the queue needs (implemented by [ApiClient]; faked in tests).
abstract class SyncTransport {
  Future<Map<String, dynamic>> createTrip(Map<String, dynamic> body);
  Future<Map<String, dynamic>> sync(List<Map<String, dynamic>> items);
}

class ApiSyncTransport implements SyncTransport {
  ApiSyncTransport(this.api);
  final ApiClient api;
  @override
  Future<Map<String, dynamic>> createTrip(Map<String, dynamic> body) => api.createTrip(body);
  @override
  Future<Map<String, dynamic>> sync(List<Map<String, dynamic>> items) => api.sync(items);
}

/// Offline Action Queue.
///
/// Every safety action (Start Trip, I Returned, Extend Trip, SOS, GPS Update, Check-In) is first
/// written to SQLite with a unique `idempotency_key`, then delivered via `POST /api/sync`. The server
/// applies each key exactly once, so retries after timeouts are always safe.
class ActionQueue extends ChangeNotifier {
  ActionQueue({
    required this.store,
    required this.transport,
    required this.isOnline,
    this.backoff = const Backoff(),
    this.onTripRegistered,
    this.onDelivered,
    DateTime Function()? clock,
  }) : _now = clock ?? DateTime.now;

  final QueueStore store;
  SyncTransport? transport;
  final bool Function() isOnline;
  final Backoff backoff;

  /// Called after `createTrip` succeeded: (tripLocalId, server TripOut json).
  Future<void> Function(String tripLocalId, Map<String, dynamic> serverTrip)? onTripRegistered;

  /// Signs the device in (passwordless) before anything is sent; false = not possible right now.
  Future<bool> Function()? ensureAuth;

  /// The server answered 401: the token is stale, the next flush signs in again.
  void Function()? onUnauthorized;

  /// Called for each action the server confirmed.
  void Function(QueuedAction action, Map<String, dynamic>? result)? onDelivered;

  final DateTime Function() _now;
  static const _uuid = Uuid();
  bool _flushing = false;
  List<QueuedAction> _items = const [];

  List<QueuedAction> get items => _items;
  int get openCount => _items.where((e) => e.status.isOpen).length;
  bool get isFlushing => _flushing;

  Future<void> refresh() async {
    _items = await store.all();
    notifyListeners();
  }

  /// Persist an action. It is delivered immediately when online, otherwise on the next flush.
  Future<QueuedAction> enqueue(
    QueueActionType type, {
    required String tripLocalId,
    int? tripServerId,
    Map<String, dynamic> payload = const {},
  }) async {
    final online = isOnline();
    final action = await store.insert(QueuedAction(
      id: null,
      idempotencyKey: '${type.wire}-${_uuid.v4()}',
      type: type,
      tripLocalId: tripLocalId,
      tripServerId: tripServerId,
      payload: payload,
      status: online ? QueueStatus.pendingSync : QueueStatus.savedOffline,
      createdAt: _now().toUtc(),
    ));
    await refresh();
    if (online) unawaited(flush());
    return action;
  }

  /// Deliver everything that is due. Safe to call often (re-entrant calls are ignored).
  Future<void> flush({bool force = false}) async {
    final t = transport;
    if (_flushing || t == null || !isOnline()) return;
    _flushing = true;
    notifyListeners();
    try {
      final auth = ensureAuth;
      if (auth != null && !await auth()) return;
      final now = _now();
      var open = await store.open();
      // Connection is back: everything saved offline is now pending.
      for (final a in open.where((a) => a.status == QueueStatus.savedOffline)) {
        await store.update(a.copyWith(status: QueueStatus.pendingSync));
      }
      open = await store.open();
      final due = open.where((a) => force || a.nextAttemptAt == null || !a.nextAttemptAt!.isAfter(now)).toList()
        ..sort((a, b) {
          final p = a.type.priority.compareTo(b.type.priority);
          return p != 0 ? p : a.createdAt.compareTo(b.createdAt);
        });

      // 1) Trip registrations (REST, not part of /api/sync).
      for (final a in due.where((a) => a.type == QueueActionType.createTrip)) {
        try {
          final trip = await t.createTrip(a.payload);
          final serverId = (trip['id'] as num).toInt();
          await store.assignServerTrip(a.tripLocalId, serverId);
          await store.update(a.copyWith(
            tripServerId: serverId,
            status: QueueStatus.delivered,
            deliveredAt: _now().toUtc(),
            attempts: a.attempts + 1,
          ));
          await onTripRegistered?.call(a.tripLocalId, trip);
          onDelivered?.call(a, trip);
        } on ApiException catch (e) {
          await _fail(a, e);
        }
      }

      // 2) Everything else through the idempotent batch endpoint.
      final refreshed = {for (final a in await store.open()) a.idempotencyKey: a};
      final batch = due
          .where((a) => a.type != QueueActionType.createTrip)
          .map((a) => refreshed[a.idempotencyKey])
          .whereType<QueuedAction>()
          .where((a) => a.tripServerId != null)
          .toList();
      for (var i = 0; i < batch.length; i += 100) {
        final chunk = batch.sublist(i, math.min(i + 100, batch.length));
        try {
          final res = await t.sync(chunk.map((a) => a.toSyncItem()).toList());
          final byKey = {
            for (final r in (res['results'] as List? ?? const []))
              (r as Map)['idempotency_key'] as String: r.cast<String, dynamic>(),
          };
          for (final a in chunk) {
            final r = byKey[a.idempotencyKey];
            if (r == null) {
              await _fail(a, ApiException('missing result'));
            } else if (r['status'] == 'rejected') {
              await store.update(a.copyWith(
                status: QueueStatus.rejected,
                attempts: a.attempts + 1,
                lastError: r['error']?.toString() ?? 'rejected',
              ));
            } else {
              await store.update(a.copyWith(
                status: QueueStatus.delivered,
                attempts: a.attempts + 1,
                deliveredAt: _now().toUtc(),
              ));
              onDelivered?.call(a, (r['result'] as Map?)?.cast<String, dynamic>());
            }
          }
        } on ApiException catch (e) {
          for (final a in chunk) {
            await _fail(a, e);
          }
          if (e.isNetwork) break;
        }
      }
    } finally {
      _flushing = false;
      await refresh();
    }
  }

  Future<void> _fail(QueuedAction a, ApiException e) async {
    if (e.statusCode == 401) onUnauthorized?.call();
    final attempts = a.attempts + 1;
    if (!e.isRetryable) {
      await store.update(a.copyWith(status: QueueStatus.rejected, attempts: attempts, lastError: e.toString()));
      if (a.type == QueueActionType.createTrip) {
        // Without a server trip the dependent actions can never be delivered.
        for (final d in await store.open()) {
          if (d.tripLocalId == a.tripLocalId && d.tripServerId == null) {
            await store.update(d.copyWith(status: QueueStatus.rejected, lastError: 'trip registration rejected: $e'));
          }
        }
      }
      return;
    }
    await store.update(a.copyWith(
      status: QueueStatus.pendingSync,
      attempts: attempts,
      nextAttemptAt: _now().add(backoff.delay(attempts)),
      lastError: e.toString(),
    ));
  }

  Future<void> clearFinished() async {
    await store.deleteFinished();
    await refresh();
  }
}
