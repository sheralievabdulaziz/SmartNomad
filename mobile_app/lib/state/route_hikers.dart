import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';

import '../data/api_client.dart';
import 'profile.dart';
import 'providers.dart';
import 'trip.dart';
import 'ui.dart';

/// Another hiker in progress on the same route — from `GET /api/routes/{id}/active-hikers`.
@immutable
class RouteHiker {
  const RouteHiker({
    required this.tripId,
    required this.name,
    required this.lat,
    required this.lon,
    this.status = 'active',
    this.lastPing,
    this.secondsSincePing,
    this.groupSize = 1,
    this.telegramUsername,
    this.altitudeM,
  });

  final int tripId;
  final String name;
  final double lat;
  final double lon;

  /// 'active' | 'overdue' | 'sos'
  final String status;
  final DateTime? lastPing;
  final int? secondsSincePing;
  final int groupSize;
  final String? telegramUsername;
  final double? altitudeM;

  bool get isSos => status == 'sos';
  bool get isOverdue => status == 'overdue';

  Uri? get telegramUri => (telegramUsername == null || telegramUsername!.isEmpty)
      ? null
      : Uri.parse('https://t.me/${telegramUsername!.replaceFirst('@', '')}');

  factory RouteHiker.fromJson(Map<String, dynamic> j) => RouteHiker(
        tripId: (j['trip_id'] as num).toInt(),
        name: j['name'] as String? ?? '?',
        lat: (j['lat'] as num).toDouble(),
        lon: (j['lon'] as num).toDouble(),
        status: const {'active', 'overdue', 'sos'}.contains(j['status']) ? j['status'] as String : 'active',
        lastPing: DateTime.tryParse(j['last_ping_at'] as String? ?? ''),
        secondsSincePing: (j['seconds_since_ping'] as num?)?.toInt(),
        groupSize: (j['group_size'] as num?)?.toInt() ?? 1,
        telegramUsername: j['telegram_username'] as String?,
        altitudeM: (j['altitude_m'] as num?)?.toDouble(),
      );
}

/// Live positions of the other hikers on the route shown on the map. Polls every [interval] while a
/// map is visible or a trip is in progress, so a hiker who started first also sees everyone who joins
/// the route later.
class RouteHikersController extends ChangeNotifier {
  RouteHikersController(this.ref, {Duration interval = defaultInterval}) {
    _timer = Timer.periodic(interval, (_) => _tick());
  }

  static const defaultInterval = Duration(seconds: 5);

  final Ref ref;
  Timer? _timer;
  bool _disposed = false;
  bool _inFlight = false;
  final Set<Object> _mapViewers = {};

  int? routeId;
  List<RouteHiker> hikers = const [];
  DateTime? updatedAt;

  /// Set by "show on map" in the trip screen; the map flies there and clears it.
  int? focusTripId;

  bool get mapVisible => _mapViewers.isNotEmpty;

  /// A map widget became visible / hidden (tabs keep the map alive while hidden).
  void setMapVisible(Object viewer, bool visible) {
    final was = mapVisible;
    visible ? _mapViewers.add(viewer) : _mapViewers.remove(viewer);
    // Show people at once rather than after 5 s, but outside the widget build phase
    // (this is called from didChangeDependencies/dispose).
    if (!was && mapVisible) Future.microtask(refresh);
  }

  bool get _tripInProgress => ref.read(tripProvider)?.isActive == true;

  bool get shouldPoll => mapVisible || _tripInProgress;

  Future<void> _tick() async {
    if (shouldPoll) await refresh();
  }

  void focus(int tripId) {
    focusTripId = tripId;
    _notify();
  }

  Future<void> refresh() async {
    if (_inFlight || _disposed || !ref.read(connectivityProvider).isOnline) return;
    final route = ref.read(focusRouteProvider);
    if (route == null) return;
    _inFlight = true;
    try {
      if (route.id != routeId) {
        routeId = route.id;
        hikers = const [];
        _notify();
      }
      if (!await ref.read(profileProvider.notifier).ensureSignedIn()) return;
      final res = await ref.read(apiClientProvider).routeHikers(route.id, excludeTripId: ref.read(tripProvider)?.serverId);
      if (_disposed || routeId != route.id) return;
      hikers = [
        for (final h in (res['hikers'] as List? ?? const [])) RouteHiker.fromJson((h as Map).cast<String, dynamic>()),
      ];
      updatedAt = DateTime.now();
      _notify();
    } on ApiException catch (e) {
      if (e.statusCode == 401) ref.read(profileProvider.notifier).tokenRejected();
      debugPrint('route hikers: $e');
    } finally {
      _inFlight = false;
    }
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    super.dispose();
  }
}

/// Kept alive for the whole app session: polling continues during a trip even when the map is closed.
final routeHikersProvider = ChangeNotifierProvider<RouteHikersController>((ref) => RouteHikersController(ref));
