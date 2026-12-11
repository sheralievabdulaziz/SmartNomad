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
      final user = (res['user'] as Map).cast<String, dynamic>();
      await save(state!.copyWith(
        serverUserId: (user['id'] as num?)?.toInt(),
        telegramContactLinked: user['emergency_contact_telegram_linked'] == true,
        telegramSelfLinked: user['telegram_linked'] == true,
      ));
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
        ));
      }
      return links;
    } on ApiException catch (_) {
      return null;
    }
  }
}

final profileProvider = NotifierProvider<ProfileNotifier, UserProfile?>(ProfileNotifier.new);
