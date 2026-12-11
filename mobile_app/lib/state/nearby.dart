import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';

import '../core/config.dart';
import '../data/api_client.dart';
import 'providers.dart';

/// An active hiker nearby who opted in (`share_location_nearby`) — from `GET /api/trips/nearby`.
@immutable
class NearbyHiker {
  const NearbyHiker({
    required this.tripId,
    required this.name,
    required this.lat,
    required this.lon,
    required this.distanceKm,
    this.routeName = '',
    this.telegramUsername,
    this.groupSize = 1,
    this.lastSeen,
    this.needsHelp = false,
  });

  final int tripId;
  final String name;
  final double lat;
  final double lon;
  final double distanceKm;
  final String routeName;
  final String? telegramUsername;
  final int groupSize;
  final DateTime? lastSeen;
  final bool needsHelp;

  Uri? get telegramUri => (telegramUsername == null || telegramUsername!.isEmpty)
      ? null
      : Uri.parse('https://t.me/${telegramUsername!.replaceFirst('@', '')}');

  factory NearbyHiker.fromJson(Map<String, dynamic> j) => NearbyHiker(
        tripId: (j['trip_id'] as num).toInt(),
        name: j['name'] as String? ?? '?',
        lat: (j['lat'] as num).toDouble(),
        lon: (j['lon'] as num).toDouble(),
        distanceKm: (j['distance_km'] as num?)?.toDouble() ?? 0,
        routeName: j['route_name'] as String? ?? '',
        telegramUsername: j['telegram_username'] as String?,
        groupSize: (j['group_size'] as num?)?.toInt() ?? 1,
        lastSeen: DateTime.tryParse(j['last_seen_at'] as String? ?? ''),
        needsHelp: j['needs_help'] == true,
      );
}

/// Polls nearby hikers while the map is open (every minute, from the current GPS fix).
class NearbyController extends ChangeNotifier {
  NearbyController(this.ref) {
    _first = Timer(const Duration(seconds: 2), refresh);
    _timer = Timer.periodic(const Duration(seconds: 60), (_) => refresh());
  }

  final Ref ref;
  Timer? _first;
  Timer? _timer;
  bool _disposed = false;
  List<NearbyHiker> hikers = const [];
  bool needsAccount = false;
  bool loading = false;

  Future<void> refresh() async {
    final fix = ref.read(locationProvider).fix;
    if (fix == null || !ref.read(connectivityProvider).isOnline) return;
    if (!ref.read(authStoreProvider).hasToken) {
      needsAccount = true;
      _notify();
      return;
    }
    needsAccount = false;
    loading = true;
    _notify();
    try {
      final res = await ref.read(apiClientProvider).nearbyHikers(fix.lat, fix.lon, radiusKm: AppConfig.nearbyRadiusKm);
      hikers = [
        for (final h in (res['hikers'] as List? ?? const [])) NearbyHiker.fromJson((h as Map).cast<String, dynamic>()),
      ];
    } on ApiException catch (e) {
      debugPrint('nearby: $e');
    } finally {
      loading = false;
      _notify();
    }
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _first?.cancel();
    _timer?.cancel();
    super.dispose();
  }
}

final nearbyProvider = ChangeNotifierProvider.autoDispose<NearbyController>((ref) => NearbyController(ref));
