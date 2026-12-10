import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:safe_trek_kg/data/api_client.dart';
import 'package:safe_trek_kg/data/local_db.dart';
import 'package:safe_trek_kg/data/models/queued_action.dart';
import 'package:safe_trek_kg/services/action_queue.dart';

/// Server stand-in with exactly-once semantics like backend/app/services/sync.py.
class FakeServer implements SyncTransport {
  bool down = false;
  int? failStatus;
  final Set<String> applied = {};
  final List<List<String>> batches = [];
  int nextTripId = 100;
  final Set<String> rejectTypes = {};

  @override
  Future<Map<String, dynamic>> createTrip(Map<String, dynamic> body) async {
    if (down) throw ApiException('connection refused');
    if (failStatus != null) throw ApiException('nope', statusCode: failStatus);
    return {'id': nextTripId++, 'share_token': 'tok', 'status': body['start_now'] == true ? 'active' : 'draft'};
  }

  @override
  Future<Map<String, dynamic>> sync(List<Map<String, dynamic>> items) async {
    if (down) throw ApiException('timeout');
    batches.add([for (final i in items) i['type'] as String]);
    return {
      'results': [
        for (final i in items)
          {
            'idempotency_key': i['idempotency_key'],
            'type': i['type'],
            'status': rejectTypes.contains(i['type'])
                ? 'rejected'
                : (applied.add(i['idempotency_key'] as String) ? 'applied' : 'duplicate'),
            'error': rejectTypes.contains(i['type']) ? 'Trip is not in progress' : null,
          },
      ],
    };
  }
}

void main() {
  late MemoryQueueStore store;
  late FakeServer server;
  late bool online;
  late DateTime now;
  late ActionQueue q;

  setUp(() {
    store = MemoryQueueStore();
    server = FakeServer();
    online = false;
    now = DateTime.utc(2026, 12, 10, 8);
    q = ActionQueue(
      store: store,
      transport: server,
      isOnline: () => online,
      clock: () => now,
      backoff: const Backoff(jitter: 0),
    );
  });

  test('actions created offline are "Saved Offline" and survive until online', () async {
    await q.enqueue(QueueActionType.sos, tripLocalId: 'L1', tripServerId: 7, payload: {'message': 'help'});
    expect(q.items.single.status, QueueStatus.savedOffline);
    await q.flush();
    expect(server.batches, isEmpty);
    expect(q.items.single.status, QueueStatus.savedOffline);

    online = true;
    await q.flush();
    expect(q.items.single.status, QueueStatus.delivered);
    expect(server.batches.single, ['sos']);
  });

  test('every action has a unique idempotency key', () async {
    for (var i = 0; i < 20; i++) {
      await q.enqueue(QueueActionType.gps, tripLocalId: 'L1', tripServerId: 7);
    }
    expect(store.items.map((e) => e.idempotencyKey).toSet().length, 20);
    expect(store.items.first.idempotencyKey, startsWith('location-'));
  });

  test('trip registered offline: createTrip goes first, then queued actions get the server id', () async {
    await q.enqueue(QueueActionType.createTrip, tripLocalId: 'L1', payload: {'route_id': 1, 'start_now': true});
    await q.enqueue(QueueActionType.gps, tripLocalId: 'L1', payload: {'lat': 42.5, 'lon': 74.5});
    await q.enqueue(QueueActionType.sos, tripLocalId: 'L1');
    String? registered;
    q.onTripRegistered = (local, trip) async => registered = '$local→${trip['id']}';

    online = true;
    await q.flush();
    expect(registered, 'L1→100');
    expect(store.items.every((a) => a.status == QueueStatus.delivered), isTrue);
    expect(store.items.where((a) => a.type != QueueActionType.createTrip).every((a) => a.tripServerId == 100), isTrue);
    // SOS is prioritised before GPS points.
    expect(server.batches.single, ['sos', 'location']);
  });

  test('network failure → Pending Sync with exponential backoff, then delivered', () async {
    server.down = true;
    await q.enqueue(QueueActionType.returned, tripLocalId: 'L1', tripServerId: 7);
    online = true;
    await q.flush();
    var a = store.items.single;
    expect(a.status, QueueStatus.pendingSync);
    expect(a.attempts, 1);
    expect(a.nextAttemptAt, now.add(const Duration(seconds: 5)));

    await q.flush(); // not due yet → nothing happens
    expect(store.items.single.attempts, 1);

    now = now.add(const Duration(seconds: 6));
    await q.flush();
    a = store.items.single;
    expect(a.attempts, 2);
    expect(a.nextAttemptAt, now.add(const Duration(seconds: 10)));

    server.down = false;
    now = now.add(const Duration(seconds: 11));
    await q.flush();
    expect(store.items.single.status, QueueStatus.delivered);
  });

  test('re-sending a delivered key is reported as duplicate and still counts as delivered', () async {
    final a = await q.enqueue(QueueActionType.checkIn, tripLocalId: 'L1', tripServerId: 7);
    online = true;
    await q.flush();
    // Simulate a lost response: the item is retried with the same key.
    await store.update(store.items.single.copyWith(status: QueueStatus.pendingSync));
    await q.flush(force: true);
    expect(server.applied.where((k) => k == a.idempotencyKey).length, 1);
    expect(store.items.single.status, QueueStatus.delivered);
  });

  test('server rejection is final (not retried)', () async {
    server.rejectTypes.add('extend');
    await q.enqueue(QueueActionType.extend, tripLocalId: 'L1', tripServerId: 7, payload: {'minutes': 60});
    online = true;
    await q.flush();
    expect(store.items.single.status, QueueStatus.rejected);
    expect(store.items.single.lastError, contains('not in progress'));
  });

  test('rejected trip registration rejects its dependent actions', () async {
    server.failStatus = 422;
    await q.enqueue(QueueActionType.createTrip, tripLocalId: 'L2', payload: {'route_id': 1});
    await q.enqueue(QueueActionType.startTrip, tripLocalId: 'L2');
    online = true;
    await q.flush();
    expect(store.items.every((a) => a.status == QueueStatus.rejected), isTrue);
  });

  test('backoff grows exponentially, is capped and jittered', () {
    const b = Backoff();
    final r = Random(1);
    expect(b.delay(1, r).inMilliseconds, inInclusiveRange(4000, 6000));
    expect(b.delay(3, r).inMilliseconds, inInclusiveRange(16000, 24000));
    expect(b.delay(50, r), lessThanOrEqualTo(const Duration(minutes: 18)));
    expect(const Backoff(jitter: 0).delay(30), const Duration(minutes: 15));
  });

  test('sync item matches the backend SyncItem schema', () {
    final a = QueuedAction(
      id: 1,
      idempotencyKey: 'sos-1234567890',
      type: QueueActionType.sos,
      tripLocalId: 'L',
      tripServerId: 5,
      payload: const {'message': 'x'},
      status: QueueStatus.pendingSync,
      createdAt: DateTime.utc(2026, 1, 1),
    );
    final item = a.toSyncItem();
    expect(item['type'], 'sos');
    expect(item['trip_id'], 5);
    expect((item['idempotency_key'] as String).length, greaterThanOrEqualTo(8));
    expect(item['client_timestamp'], '2026-01-01T00:00:00.000Z');
    expect(QueuedAction.fromRow(a.toRow()).payload, {'message': 'x'});
  });
}
