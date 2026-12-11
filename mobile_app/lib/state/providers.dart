import 'dart:io';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:sqflite/sqflite.dart';

import '../data/api_client.dart';
import '../data/local_db.dart';
import '../data/models/route.dart';
import '../data/repositories.dart';
import '../services/action_queue.dart';
import '../services/connectivity_service.dart';
import '../services/local_tile_server.dart';
import '../services/location_service.dart';
import '../services/notification_service.dart';
import '../services/offline_map_manager.dart';
import '../services/phrasebook.dart';
import '../services/sms_service.dart';
import '../services/tile_sources.dart';
import '../services/tts_service.dart';
import '../services/voice_recorder.dart';
import 'settings.dart';

/// Things that must be loaded asynchronously before the first frame (see main.dart).
class BootstrapData {
  const BootstrapData({
    required this.tileRoot,
    this.db,
    this.secure,
    this.token,
    this.devicePassword,
    this.medical = const {},
  });

  /// null in widget tests → in-memory stores are used.
  final Database? db;
  final Directory tileRoot;
  final FlutterSecureStorage? secure;
  final String? token;
  final String? devicePassword;
  final Map<String, dynamic> medical;
}

final bootstrapProvider = Provider<BootstrapData>((ref) => throw UnimplementedError('override in main'));

/// JWT + generated device password, persisted in the platform keystore.
class AuthStore {
  AuthStore(this._secure, {this.token, this.password});
  final FlutterSecureStorage? _secure;
  String? token;
  String? password;

  bool get hasToken => token != null && token!.isNotEmpty;

  Future<void> save({String? token, String? password}) async {
    if (token != null) this.token = token;
    if (password != null) this.password = password;
    try {
      if (token != null) await _secure?.write(key: 'jwt', value: token);
      if (password != null) await _secure?.write(key: 'device_password', value: password);
    } on PlatformException catch (_) {}
  }

  Future<void> clear() async {
    token = null;
    password = null;
    try {
      await _secure?.deleteAll();
    } on PlatformException catch (_) {}
  }
}

final authStoreProvider = Provider<AuthStore>((ref) {
  final b = ref.watch(bootstrapProvider);
  return AuthStore(b.secure, token: b.token, password: b.devicePassword);
});

final kvStoreProvider = Provider<KvStore>((ref) {
  final db = ref.watch(bootstrapProvider).db;
  return db == null ? MemoryKvStore() : SqliteKvStore(db);
});

final queueStoreProvider = Provider<QueueStore>((ref) {
  final db = ref.watch(bootstrapProvider).db;
  return db == null ? MemoryQueueStore() : SqliteQueueStore(db);
});

final apiClientProvider = Provider<ApiClient>((ref) {
  final base = ref.watch(settingsProvider.select((s) => s.apiBaseUrl));
  final auth = ref.watch(authStoreProvider);
  return ApiClient(baseUrl: base, tokenGetter: () => auth.token);
});

final connectivityProvider = ChangeNotifierProvider<ConnectivityService>((ref) {
  final s = ConnectivityService(connectivity: Connectivity());
  s.start();
  return s;
});

final isOnlineProvider = Provider<bool>((ref) => ref.watch(connectivityProvider.select((c) => c.isOnline)));

final locationProvider = ChangeNotifierProvider<LocationService>((ref) => LocationService());

final notificationsProvider = Provider<NotificationService>((ref) => NotificationService());

final ttsProvider = Provider<TtsService>((ref) => TtsService());

final smsServiceProvider = Provider<SmsService>((ref) => SmsService());

final voiceRecorderProvider = Provider<VoiceRecorder>((ref) => RecordVoiceRecorder());

final phrasebookProvider = FutureProvider<Phrasebook>(
    (ref) async => Phrasebook.parse(await rootBundle.loadString('assets/data/phrasebook.json')));

final routeRepositoryProvider = Provider<RouteRepository>(
    (ref) => RouteRepository(api: () => ref.read(apiClientProvider), kv: ref.watch(kvStoreProvider)));

final weatherRepositoryProvider = Provider<WeatherRepository>(
    (ref) => WeatherRepository(api: () => ref.read(apiClientProvider), kv: ref.watch(kvStoreProvider)));

final routesProvider = FutureProvider<RoutesResult>((ref) async {
  ref.watch(settingsProvider.select((s) => s.apiBaseUrl));
  return ref.read(routeRepositoryProvider).load(online: ref.read(connectivityProvider).isOnline);
});

final routeProvider = FutureProvider.family<TrekRoute?, int>((ref, id) async {
  final r = await ref.watch(routesProvider.future);
  return r.byId(id);
});

final weatherProvider = FutureProvider.family<Map<String, dynamic>?, int>((ref, routeId) async =>
    ref.read(weatherRepositoryProvider).forRoute(routeId, online: ref.read(connectivityProvider).isOnline));

final tileCacheProvider = Provider<TileCache>((ref) => TileCache(ref.watch(bootstrapProvider).tileRoot));

final tileServerProvider = Provider<LocalTileServer>((ref) {
  final server = LocalTileServer(
    cache: ref.watch(tileCacheProvider),
    isOnline: () => ref.read(connectivityProvider).isOnline,
  );
  ref.onDispose(server.stop);
  return server;
});

final offlineManagerProvider = ChangeNotifierProvider<OfflineMapManager>((ref) {
  final m = OfflineMapManager(
    db: ref.watch(bootstrapProvider).db,
    kv: ref.watch(kvStoreProvider),
    cache: ref.watch(tileCacheProvider),
    apiGetter: () => ref.read(apiClientProvider),
    isOnline: () => ref.read(connectivityProvider).isOnline,
  );
  m.load();
  return m;
});

final actionQueueProvider = ChangeNotifierProvider<ActionQueue>((ref) {
  final q = ActionQueue(
    store: ref.watch(queueStoreProvider),
    transport: ApiSyncTransport(ref.read(apiClientProvider)),
    isOnline: () => ref.read(connectivityProvider).isOnline,
  );
  // Follow server URL changes.
  ref.listen(apiClientProvider, (_, api) => q.transport = ApiSyncTransport(api));
  // Flush as soon as the connection comes back.
  ref.listen(isOnlineProvider, (prev, online) {
    if (online && prev != true) q.flush(force: true);
  });
  q.refresh();
  return q;
});
