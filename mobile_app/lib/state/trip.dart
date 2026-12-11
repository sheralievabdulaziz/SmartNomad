import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:uuid/uuid.dart';

import '../core/config.dart';
import '../core/geo.dart';
import '../core/l10n.dart' show localized;
import '../data/api_client.dart';
import '../data/models/queued_action.dart';
import '../data/models/route.dart';
import '../data/models/trip.dart';
import '../services/location_service.dart';
import '../services/notification_service.dart';
import '../services/sms_service.dart';
import 'profile.dart';
import 'providers.dart';
import 'settings.dart';

export '../services/sms_service.dart' show SmsSendResult, buildSosSms, cleanPhone, smsUri;

/// Telegram chat id (numeric; negative for groups) — same rule as the backend.
final telegramChatIdPattern = RegExp(r'^-?\d{3,20}$');

/// Telegram username without "@" (5–32 letters, digits, underscore).
final telegramUsernamePattern = RegExp(r'^[A-Za-z0-9_]{5,32}$');

String? normalizeTelegramUsername(String? v) {
  if (v == null) return null;
  var u = v.trim();
  for (final p in ['https://t.me/', 'http://t.me/', 't.me/', '@']) {
    if (u.toLowerCase().startsWith(p)) u = u.substring(p.length);
  }
  return u;
}

/// Random URL-safe token (sent as `client_share_token`).
String newClientToken([Random? rnd]) {
  const chars = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789';
  final r = rnd ?? Random.secure();
  return List.generate(16, (_) => chars[r.nextInt(chars.length)]).join();
}

/// `https://t.me/<bot>?start=watch_<trip_token>` — a relative opens it and presses Start.
String telegramWatchLink(String botUsername, String token) =>
    'https://t.me/${botUsername.replaceFirst('@', '')}?start=watch_$token';

/// The number the offline SOS SMS goes to: the user's setting, else the build-time demo rescue number,
/// else the profile's emergency contact.
String effectiveSmsPhone(AppSettings s, String? contactPhone) {
  for (final v in [s.emergencySmsPhone, AppConfig.defaultRescueSmsNumber, contactPhone]) {
    if (v != null && v.trim().isNotEmpty) return v.trim();
  }
  return '';
}

/// The current trip (planned or active). Every state change is written to the Offline Action
/// Queue, so it works without signal and is delivered exactly once later.
class TripNotifier extends Notifier<LocalTrip?> {
  static const _uuid = Uuid();
  static const _key = 'active_trip';

  @override
  LocalTrip? build() {
    final q = ref.read(actionQueueProvider);
    q.onTripRegistered = _onRegistered;
    // Passwordless: the queue signs the device in on its own before sending (no manual sync button).
    q.ensureAuth = () => ref.read(profileProvider.notifier).ensureSignedIn();
    q.onUnauthorized = () => ref.read(profileProvider.notifier).tokenRejected();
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
      contactLinked: server['emergency_contact_linked'] as bool?,
    ));
  }

  /// Pull the server view of the trip (status, alert level, whether a relative linked Telegram).
  Future<void> refreshFromServer() async {
    final t = state;
    if (t == null || t.serverId == null || !ref.read(connectivityProvider).isOnline) return;
    try {
      final server = await ref.read(apiClientProvider).trip(t.serverId!);
      final cur = state;
      if (cur == null || cur.localId != t.localId) return;
      await _persist(cur.copyWith(
        serverStatus: server['status'] as String?,
        alertLevel: (server['current_alert_level'] as num?)?.toInt(),
        contactLinked: server['emergency_contact_linked'] as bool?,
        shareToken: server['share_token'] as String?,
      ));
    } on ApiException catch (_) {}
    try {
      final st = await ref.read(apiClientProvider).telegramStatus();
      final bot = st['bot_username'] as String?;
      if (bot != null) ref.read(settingsProvider.notifier).setTelegramBotUsername(bot);
    } on ApiException catch (_) {}
  }

  /// Emergency Telegram chat id / own username / nearby opt-in. Works offline (queued `update`).
  Future<void> updateContacts({String? chatId, String? username, bool? shareNearby}) async {
    final t = state;
    if (t == null) return;
    final user = username == null ? null : (normalizeTelegramUsername(username) ?? '');
    await _persist(t.withContacts(chatId: chatId, username: user, shareNearby: shareNearby));
    await _enqueue(QueueActionType.updateTrip, {
      if (chatId != null) 'emergency_telegram_chat_id': chatId.trim(),
      'telegram_username': ?user,
      'share_location_nearby': ?shareNearby,
    });
  }

  /// The offline SOS SMS text for the current trip.
  Future<String> sosSmsText(LocationFix? fix) async {
    final t = state;
    final profile = ref.read(profileProvider);
    final battery = await ref.read(smsServiceProvider).batteryLevel();
    final lang = ref.read(settingsProvider).languageCode;
    return buildSosSms(
      name: profile?.name ?? '',
      route: t == null ? '' : localized(t.routeName, const {'ky', 'ru', 'en'}.contains(lang) ? lang! : 'ru'),
      token: t?.token ?? '-',
      fix: fix,
      batteryPct: battery,
    );
  }

  /// Send the SOS through the SIM card (or open the SMS app pre-filled).
  Future<SmsSendResult> sendSosSms(LocationFix? fix) async {
    final phone = effectiveSmsPhone(ref.read(settingsProvider), ref.read(profileProvider)?.contactPhone);
    if (phone.isEmpty) return SmsSendResult.noNumber;
    return ref.read(smsServiceProvider).send(phone, await sosSmsText(fix));
  }

  /// SOS with automatic SMS fallback: the SOS is queued (delivered by the action queue); if the device
  /// is offline, or the server does not confirm it in [wait] (failure, timeout, cold start), the SMS is
  /// sent automatically. Returns null when the server confirmed the SOS (no SMS needed).
  Future<SmsSendResult?> sosFallbackIfUndelivered(QueuedAction action, LocationFix? fix,
      {Duration wait = AppConfig.sosServerWait}) async {
    if (await waitDelivered(action.idempotencyKey, wait: wait)) return null;
    return sendSosSms(fix);
  }

  /// true once the server confirmed the queued action; false when offline, rejected, after a failed
  /// delivery attempt or when [wait] runs out.
  Future<bool> waitDelivered(String key, {Duration wait = AppConfig.sosServerWait}) async {
    final q = ref.read(actionQueueProvider);
    final deadline = DateTime.now().add(wait);
    while (true) {
      if (!ref.read(connectivityProvider).isOnline) return false;
      QueuedAction? a;
      for (final x in q.items) {
        if (x.idempotencyKey == key) a = x;
      }
      if (a != null) {
        if (a.status == QueueStatus.delivered) return true;
        if (a.status == QueueStatus.rejected) return false;
        // One delivery attempt already failed (network error / timeout / 5xx): don't wait for backoff.
        if (a.attempts > 0 && a.status.isOpen && !q.isFlushing) return false;
      }
      if (DateTime.now().isAfter(deadline)) return false;
      await Future<void>.delayed(const Duration(milliseconds: 500));
    }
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
    String? emergencyTelegramChatId,
    String? telegramUsername,
    bool shareNearby = false,
  }) async {
    final now = DateTime.now();
    final token = newClientToken();
    final chat = (emergencyTelegramChatId ?? '').trim();
    final user = normalizeTelegramUsername(telegramUsername) ?? '';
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
      clientToken: token,
      emergencyTelegramChatId: chat.isEmpty ? null : chat,
      telegramUsername: user.isEmpty ? null : user,
      shareNearby: shareNearby,
      contactLinked: chat.isNotEmpty,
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
      'client_share_token': token,
      if (chat.isNotEmpty) 'emergency_telegram_chat_id': chat,
      if (user.isNotEmpty) 'telegram_username': user,
      'share_location_nearby': shareNearby,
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
