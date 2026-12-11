import 'dart:convert';
import 'dart:math';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/api_client.dart';
import '../data/models/user_profile.dart';
import 'providers.dart';
import 'settings.dart';

enum AccountSyncResult { synced, offline, failed }

/// The server accepts `+` and 5–32 digits / spaces / brackets / dashes; anything else is left out
/// (the device id still identifies the account).
String? cleanPhoneNumber(String? v) {
  final t = (v ?? '').trim();
  return RegExp(r'^\+?[0-9 ()-]{5,32}$').hasMatch(t) ? t : null;
}

/// The local profile (source of truth on the device) + server account synchronisation.
class ProfileNotifier extends Notifier<UserProfile?> {
  @override
  UserProfile? build() {
    final raw = ref.watch(sharedPrefsProvider).getString('profile');
    if (raw == null) return null;
    final medical = ref.watch(bootstrapProvider).medical;
    return UserProfile.fromJson((jsonDecode(raw) as Map).cast<String, dynamic>(), medical);
  }

  Future<void> save(UserProfile p) async {
    state = p;
    await ref.read(sharedPrefsProvider).setString('profile', p.encode());
    try {
      await ref.read(bootstrapProvider).secure?.write(key: 'medical', value: jsonEncode(p.medicalJson()));
    } on PlatformException catch (_) {}
  }

  Future<void> acceptPledge() async {
    final p = state;
    if (p == null || p.pledgeAccepted) return;
    await save(p.copyWith(pledgeAcceptedAt: DateTime.now().toUtc()));
    // Best effort; syncAccount() re-sends it later otherwise.
    final auth = ref.read(authStoreProvider);
    if (auth.hasToken) {
      try {
        await ref.read(apiClientProvider).updateMe({'pledge_accepted': true});
      } on ApiException catch (_) {}
    }
  }

  /// Stable install id: the server signs this device in without any password.
  String deviceId() {
    final prefs = ref.read(sharedPrefsProvider);
    var id = prefs.getString('device_id');
    if (id == null || id.length < 8) {
      final r = Random.secure();
      id = 'dev-${List.generate(24, (_) => r.nextInt(16).toRadixString(16)).join()}';
      prefs.setString('device_id', id);
    }
    return id;
  }

  Future<AccountSyncResult>? _running;

  /// Passwordless account sync: the server upserts by phone / device id and always returns a token,
  /// so there is no "phone already registered" error and nothing for the user to type.
  /// Runs automatically (app start, connection back, trip start); concurrent calls share one request.
  Future<AccountSyncResult> syncAccount() => _running ??= _sync().whenComplete(() => _running = null);

  Future<AccountSyncResult> _sync() async {
    final p = state;
    if (p == null || !p.isComplete) return AccountSyncResult.failed;
    if (!ref.read(connectivityProvider).isOnline) return AccountSyncResult.offline;
    final api = ref.read(apiClientProvider);
    final auth = ref.read(authStoreProvider);
    final lang = ref.read(settingsProvider).languageCode ?? 'en';
    final body = {
      ...p.toRegisterJson(const {'ky', 'ru', 'en'}.contains(lang) ? lang : 'en'),
      'device_id': deviceId(),
    };
    if (cleanPhoneNumber(body['phone'] as String?) == null) body.remove('phone');
    try {
      final res = await api.register(body);
      await auth.save(token: res['access_token'] as String);
      await applyServerUser((res['user'] as Map).cast<String, dynamic>());
      return AccountSyncResult.synced;
    } on ApiException catch (e) {
      return e.isNetwork ? AccountSyncResult.offline : AccountSyncResult.failed;
    }
  }

  /// Makes sure there is a server token before the queue sends anything. Never throws.
  Future<bool> ensureSignedIn() async {
    if (ref.read(authStoreProvider).hasToken) return true;
    return await syncAccount() == AccountSyncResult.synced;
  }

  /// The server rejected the token (expired / other server): forget it, the next sync signs in again.
  void tokenRejected() => ref.read(authStoreProvider).token = null;

  /// Stores the server's view of the account (id and Telegram links) in the local profile.
  Future<void> applyServerUser(Map<String, dynamic> user) async {
    final p = state;
    if (p == null) return;
    bool flag(String key, String oldKey) => (user[key] ?? user[oldKey]) == true;
    String name(String key) => '${user[key] ?? ''}'.trim().replaceFirst(RegExp('^@'), '');
    await save(p.copyWith(
      serverUserId: (user['id'] as num?)?.toInt(),
      telegramContactLinked: flag('contact_telegram_connected', 'emergency_contact_telegram_linked'),
      telegramSelfLinked: flag('user_telegram_connected', 'telegram_linked'),
      telegramContactUsername: name('emergency_telegram_username'),
      telegramSelfUsername: name('telegram_username'),
    ));
  }

  /// Re-reads the Telegram links from `GET /api/auth/me` (profile tab opened, app resumed after the
  /// user came back from Telegram, refresh button). Returns false when offline / unreachable.
  Future<bool> refreshFromServer() async {
    if (state == null || !ref.read(connectivityProvider).isOnline) return false;
    if (!await ensureSignedIn()) return false;
    try {
      await applyServerUser(await ref.read(apiClientProvider).me());
      return true;
    } on ApiException catch (e) {
      if (e.statusCode != 401) return false;
      tokenRejected(); // another server / expired token: sign in again (the upsert keeps the links)
      return await syncAccount() == AccountSyncResult.synced;
    }
  }

  /// Refresh Telegram link flags from the server.
  Future<Map<String, dynamic>?> telegramLinks() async {
    if (!ref.read(authStoreProvider).hasToken) {
      final r = await syncAccount();
      if (r != AccountSyncResult.synced) return null;
    }
    try {
      final links = await ref.read(apiClientProvider).telegramLink();
      final p = state;
      if (p != null) {
        await save(p.copyWith(
          telegramContactLinked: links['contact_linked'] == true,
          telegramSelfLinked: links['self_linked'] == true,
          telegramContactUsername: links.containsKey('contact_username') ? '${links['contact_username'] ?? ''}' : null,
          telegramSelfUsername: links.containsKey('self_username') ? '${links['self_username'] ?? ''}' : null,
        ));
      }
      return links;
    } on ApiException catch (_) {
      return null;
    }
  }
}

final profileProvider = NotifierProvider<ProfileNotifier, UserProfile?>(ProfileNotifier.new);
