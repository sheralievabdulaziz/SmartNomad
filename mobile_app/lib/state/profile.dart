import 'dart:convert';
import 'dart:math';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/api_client.dart';
import '../data/models/user_profile.dart';
import 'providers.dart';
import 'settings.dart';

enum AccountSyncResult { synced, offline, phoneTaken, failed }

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

  static String _generatePassword() {
    final r = Random.secure();
    const chars = 'abcdefghijkmnpqrstuvwxyzABCDEFGHJKLMNPQRSTUVWXYZ23456789';
    return List.generate(24, (_) => chars[r.nextInt(chars.length)]).join();
  }

  /// Create the server account (or push profile changes). The account password is generated on the
  /// device and stored in the keystore; [password] is only used to sign in to an existing account.
  Future<AccountSyncResult> syncAccount({String? password}) async {
    final p = state;
    if (p == null || !p.isComplete) return AccountSyncResult.failed;
    if (!ref.read(connectivityProvider).isOnline) return AccountSyncResult.offline;
    final api = ref.read(apiClientProvider);
    final auth = ref.read(authStoreProvider);
    final lang = ref.read(settingsProvider).languageCode ?? 'en';
    final body = p.toRegisterJson(const {'ky', 'ru', 'en'}.contains(lang) ? lang : 'en');
    try {
      Map<String, dynamic> user;
      if (password != null) {
        final res = await api.login(p.phone, password);
        await auth.save(token: res['access_token'] as String, password: password);
        user = await api.updateMe(Map.of(body)..remove('phone'));
      } else if (auth.hasToken) {
        user = await api.updateMe(Map.of(body)..remove('phone'));
      } else {
        final pw = auth.password ?? _generatePassword();
        try {
          final res = await api.register({...body, 'password': pw});
          await auth.save(token: res['access_token'] as String, password: pw);
          user = (res['user'] as Map).cast<String, dynamic>();
        } on ApiException catch (e) {
          if (e.statusCode != 409) rethrow;
          // Same phone registered from this device before (e.g. app reinstalled with keystore intact)?
          if (auth.password == null) return AccountSyncResult.phoneTaken;
          final res = await api.login(p.phone, auth.password!);
          await auth.save(token: res['access_token'] as String);
          user = await api.updateMe(Map.of(body)..remove('phone'));
        }
      }
      await save(state!.copyWith(
        serverUserId: (user['id'] as num?)?.toInt(),
        telegramContactLinked: user['emergency_contact_telegram_linked'] == true,
        telegramSelfLinked: user['telegram_linked'] == true,
      ));
      return AccountSyncResult.synced;
    } on ApiException catch (e) {
      if (e.statusCode == 401 && password != null) return AccountSyncResult.phoneTaken;
      if (e.statusCode == 401) {
        // Token expired → sign in again with the device password.
        final pw = auth.password;
        if (pw != null) {
          auth.token = null;
          return syncAccount(password: pw);
        }
      }
      return e.isNetwork ? AccountSyncResult.offline : AccountSyncResult.failed;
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
        ));
      }
      return links;
    } on ApiException catch (_) {
      return null;
    }
  }
}

final profileProvider = NotifierProvider<ProfileNotifier, UserProfile?>(ProfileNotifier.new);
