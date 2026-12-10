import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:uuid/uuid.dart';

import '../core/config.dart';
import '../core/geo.dart';
import '../data/models/queued_action.dart';
import '../data/models/route.dart';
import '../data/models/trip.dart';
import '../services/location_service.dart';
import '../services/notification_service.dart';
import 'providers.dart';
import 'settings.dart';

/// Text of the SMS fallback when SOS cannot reach the server.
String buildSosSms({
  required String tripId,
  required LocationFix? fix,
  required DateTime time,
  String? routeName,
}) {
  final b = StringBuffer('SAFETREK SOS\n')..writeln('Trip ID: $tripId');
  if (routeName != null && routeName.isNotEmpty) b.writeln('Route: $routeName');
  if (fix != null) {
    b
      ..writeln('LAT: ${fix.lat.toStringAsFixed(6)}')
      ..writeln('LON: ${fix.lon.toStringAsFixed(6)}')
      ..writeln('Altitude: ${fix.altitude == null ? '?' : '${fix.altitude!.round()} m'}')
      ..writeln('Accuracy: ${fix.accuracy == null ? '?' : '±${fix.accuracy!.round()} m'}');
  } else {
    b.writeln('LAT/LON: unknown (no GPS fix)');
  }
  b.write('Time: ${time.toUtc().toIso8601String().split('.').first}Z');
  return b.toString();
}

/// `sms:` URI that opens the system SMS app with a pre-filled body.
Uri smsUri(String phone, String body) =>
    Uri.parse('sms:${phone.replaceAll(RegExp(r'[^0-9+]'), '')}?body=${Uri.encodeComponent(body)}');

/// The current trip (planned or active). Every state change is written to the Offline Action
/// Queue, so it works without signal and is delivered exactly once later.
class TripNotifier extends Notifier<LocalTrip?> {
  static const _uuid = Uuid();
  static const _key = 'active_trip';

  @override
  LocalTrip? build() {
    final q = ref.read(actionQueueProvider);
    q.onTripRegistered = _onRegistered;
    final raw = ref.watch(sharedPrefsProvider).getString(_key);
    if (raw == null) return null;
    return LocalTrip.fromJson((jsonDecode(raw) as Map).cast<String, dynamic>());
  }

  Future<void> _persist(LocalTrip? t) async {
    state = t;
    final p = ref.read(sharedPrefsProvider);
    if (t == null) {
      await p.remove(_key);
    } else {
      await p.setString(_key, t.encode());
    }
  }

  List<LocalTrip> history() {
    final raw = ref.read(sharedPrefsProvider).getStringList('trip_history') ?? const [];
    return raw.map((e) => LocalTrip.fromJson((jsonDecode(e) as Map).cast<String, dynamic>())).toList();
  }

  Future<void> _archive(LocalTrip t) async {
    final p = ref.read(sharedPrefsProvider);
    final list = [t.encode(), ...(p.getStringList('trip_history') ?? const <String>[])].take(20).toList();
    await p.setStringList('trip_history', list);
    await _persist(null);
  }

  Future<void> _onRegistered(String localId, Map<String, dynamic> server) async {
    final t = state;
    if (t == null || t.localId != localId) return;
    final token = server['share_token'] as String?;
    var url = server['share_url'] as String?;
    final base = ref.read(settingsProvider).apiBaseUrl;
    if (token != null && (url == null || url.contains('localhost') || url.contains('127.0.0.1'))) {
      url = '$base/trip/$token';
    }
    await _persist(t.copyWith(
      serverId: (server['id'] as num).toInt(),
      shareToken: token,
      shareUrl: url,
      serverStatus: server['status'] as String?,
      alertLevel: (server['current_alert_level'] as num?)?.toInt(),
    ));
  }

  Future<QueuedAction> _enqueue(QueueActionType type, [Map<String, dynamic> payload = const {}]) {
    final t = state!;
    return ref.read(actionQueueProvider).enqueue(type, tripLocalId: t.localId, tripServerId: t.serverId, payload: payload);
  }

  /// Plan a trip (and optionally start it right away). Works offline.
  Future<LocalTrip> create({
    required TrekRoute route,
    required DateTime expectedReturn,
    int groupSize = 1,
    String? notes,
    bool startNow = false,
  }) async {
    final now = DateTime.now();
    final trip = LocalTrip(
      localId: _uuid.v4(),
      routeId: route.id,
      routeName: (route.json['name'] as Map?)?.cast<String, dynamic>() ?? const {},
      groupSize: groupSize,
      startTime: now,
      expectedReturn: expectedReturn,
      status: startNow ? 'active' : 'planned',
      actualStart: startNow ? now : null,
      notes: notes,
    );
    await _persist(trip);
    ref.read(settingsProvider.notifier).selectRoute(route.id);
    await _enqueue(QueueActionType.createTrip, {
      'route_id': route.id,
      'group_size': groupSize,
      'start_time': now.toUtc().toIso8601String(),
      'expected_return_time': expectedReturn.toUtc().toIso8601String(),
      if (notes != null && notes.trim().isNotEmpty) 'notes': notes.trim(),
      'start_now': startNow,
    });
    return trip;
  }

  Future<void> start() async {
    final t = state;
    if (t == null || !t.isPlanned) return;
    await _persist(t.copyWith(status: 'active', actualStart: DateTime.now()));
    await _enqueue(QueueActionType.startTrip);
  }

  Future<void> returned() async {
    final t = state;
    if (t == null) return;
    await _enqueue(QueueActionType.returned);
    await _archive(t.copyWith(status: 'returned', returnedAt: DateTime.now()));
  }

  Future<void> cancel() async {
    final t = state;
    if (t == null) return;
    await _enqueue(QueueActionType.cancel);
    await _archive(t.copyWith(status: 'cancelled'));
  }

  Future<void> extend(Duration by) async {
    final t = state;
    if (t == null) return;
    final base = t.expectedReturn.isAfter(DateTime.now()) ? t.expectedReturn : DateTime.now();
    final newReturn = base.add(by);
    await _persist(t.copyWith(expectedReturn: newReturn));
    await _enqueue(QueueActionType.extend, {'new_expected_return_time': newReturn.toUtc().toIso8601String()});
  }

  Future<QueuedAction?> checkIn(LocationFix? fix) async {
    if (state == null) return null;
    return _enqueue(QueueActionType.checkIn, {'location': ?fix?.toApi()});
  }

  Future<QueuedAction?> sos(LocationFix? fix, {String? message}) async {
    if (state == null) return null;
    return _enqueue(QueueActionType.sos, {
      'location': ?fix?.toApi(),
      'message': message ?? 'SOS from the Safe Trek KG app',
    });
  }

  Future<QueuedAction?> gps(LocationFix fix) async {
    final t = state;
    if (t == null || !t.isActive) return null;
    return _enqueue(QueueActionType.gps, fix.toApi());
  }
}

final tripProvider = NotifierProvider<TripNotifier, LocalTrip?>(TripNotifier.new);

/// App-wide trip monitor: picks the GPS source (device / DEMO walker), uploads GPS fixes during an
/// active trip, detects leaving the trail and fires "return soon" / "overdue" notifications.
class TripMonitor extends ChangeNotifier {
  TripMonitor(this.ref) {
    _fixSub = ref.read(locationProvider).fixes.listen(_onFix);
    _timer = Timer.periodic(const Duration(seconds: 30), (_) => _tick());
  }

  final Ref ref;
  StreamSubscription<LocationFix>? _fixSub;
  Timer? _timer;
  DateTime? _lastUpload;
  DateTime? _lastOffRouteNotice;
  String? _notifiedReturnSoonFor;
  String? _notifiedOverdueFor;

  RouteLine? line;
  TrackProjection? projection;

  double? get offRouteM {
    final p = projection;
    if (p == null) return null;
    final acc = ref.read(locationProvider).fix?.accuracy ?? 0;
    final d = p.distanceFromTrackM - acc.clamp(0, 50);
    return d > AppConfig.offRouteThresholdM ? p.distanceFromTrackM : null;
  }

  double? get alongM => projection?.alongM;
  double? get remainingM => (line == null || projection == null) ? null : (line!.lengthM - projection!.alongM).clamp(0, double.infinity);

  void setRoute(TrekRoute? route) {
    final l = route?.line;
    if (identical(l, line)) return;
    line = (l == null || l.isEmpty) ? null : l;
    projection = null;
    final f = ref.read(locationProvider).fix;
    if (f != null) _onFix(f);
    notifyListeners();
  }

  /// Choose device GPS or the DEMO walker.
  void syncSource({required bool demo, required double speed, required bool deviation, required bool tripActive}) {
    final loc = ref.read(locationProvider);
    if (demo && line != null) {
      if (loc.isSimulating && identical(loc.walker!.line, line)) {
        loc.updateSimulation(speedFactor: speed, deviationM: deviation ? 220 : 0);
      } else {
        loc.startSimulation(line!, speedFactor: speed, deviationM: deviation ? 220 : 0);
      }
    } else {
      if (loc.isSimulating) loc.stopSimulation();
      loc.startDevice(tripMode: tripActive);
    }
  }

  void _onFix(LocationFix fix) {
    final l = line;
    final wasOff = offRouteM != null;
    projection = l?.project(fix.point);
    final off = offRouteM;
    if (off != null && !wasOff) {
      final now = DateTime.now();
      if (_lastOffRouteNotice == null || now.difference(_lastOffRouteNotice!) > const Duration(minutes: 2)) {
        _lastOffRouteNotice = now;
        final s = _strings();
        ref.read(notificationsProvider).show(NotificationIds.offRoute, s.$1, s.$2.replaceAll('{m}', '${off.round()}'));
      }
    }
    final trip = ref.read(tripProvider);
    if (trip != null && trip.isActive) {
      final now = DateTime.now();
      if (_lastUpload == null || now.difference(_lastUpload!) >= AppConfig.gpsUploadInterval) {
        _lastUpload = now;
        ref.read(tripProvider.notifier).gps(fix);
      }
    }
    notifyListeners();
  }

  /// Localized notification texts are injected by the UI (see AppShell) — English fallback here.
  (String, String) Function() _strings = () => ('Off the trail!', 'You are {m} m from the trail.');
  (String, String, String) Function() _timerStrings =
      () => ('Return time is close', 'Press "I Returned" or extend the trip.', 'You are overdue');

  void setStrings((String, String) Function() offRoute, (String, String, String) Function() timer) {
    _strings = offRoute;
    _timerStrings = timer;
  }

  void _tick() {
    final t = ref.read(tripProvider);
    if (t == null || !t.isActive) return;
    final left = t.timeLeft(DateTime.now());
    final s = _timerStrings();
    final key = '${t.localId}-${t.expectedReturn.millisecondsSinceEpoch}';
    if (left <= Duration.zero) {
      if (_notifiedOverdueFor != key) {
        _notifiedOverdueFor = key;
        ref.read(notificationsProvider).show(NotificationIds.overdue, s.$3, s.$2);
      }
    } else if (left <= const Duration(minutes: 30) && _notifiedReturnSoonFor != key) {
      _notifiedReturnSoonFor = key;
      ref.read(notificationsProvider).show(NotificationIds.returnSoon, s.$1, s.$2);
    }
    notifyListeners();
  }

  @override
  void dispose() {
    _fixSub?.cancel();
    _timer?.cancel();
    super.dispose();
  }
}

final tripMonitorProvider = ChangeNotifierProvider<TripMonitor>((ref) => TripMonitor(ref));
