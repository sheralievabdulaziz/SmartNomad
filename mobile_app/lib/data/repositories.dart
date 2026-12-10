import 'dart:convert';

import 'package:flutter/services.dart';

import 'api_client.dart';
import 'local_db.dart';
import 'models/route.dart';

enum DataSource { online, cache, bundled }

class RoutesResult {
  const RoutesResult(this.routes, this.source);
  final List<TrekRoute> routes;
  final DataSource source;

  TrekRoute? byId(int id) {
    for (final r in routes) {
      if (r.id == id) return r;
    }
    return null;
  }
}

/// Routes: network → SQLite cache → bundled seed (`assets/data/routes_seed.json`), so Explore and
/// the map always work, even on first launch in airplane mode.
class RouteRepository {
  RouteRepository({required this.api, required this.kv, AssetBundle? bundle}) : _bundle = bundle ?? rootBundle;

  final ApiClient Function() api;
  final KvStore kv;
  final AssetBundle _bundle;
  static const _cacheKey = 'routes_v1';

  Future<RoutesResult> load({bool online = true}) async {
    if (online) {
      try {
        final list = await api().routes();
        final details = await Future.wait([
          for (final r in list) api().route(((r as Map)['id'] as num).toInt()),
        ]);
        await kv.putJson(_cacheKey, details);
        return RoutesResult(details.map(TrekRoute.new).toList(), DataSource.online);
      } on ApiException catch (_) {/* fall through to cache */}
    }
    final cached = await kv.getJson(_cacheKey);
    if (cached is List && cached.isNotEmpty) {
      return RoutesResult(
          cached.map((e) => TrekRoute((e as Map).cast<String, dynamic>())).toList(), DataSource.cache);
    }
    return RoutesResult(await bundled(), DataSource.bundled);
  }

  Future<List<TrekRoute>> bundled() async {
    final data = jsonDecode(await _bundle.loadString('assets/data/routes_seed.json')) as Map<String, dynamic>;
    return [for (final r in data['routes'] as List) TrekRoute((r as Map).cast<String, dynamic>())];
  }
}

/// Weather (Open-Meteo through the backend) with an offline cache filled by online requests and
/// by offline package downloads.
class WeatherRepository {
  WeatherRepository({required this.api, required this.kv});
  final ApiClient Function() api;
  final KvStore kv;

  Future<Map<String, dynamic>?> forRoute(int routeId, {bool online = true}) async {
    if (online) {
      try {
        final w = await api().weatherForRoute(routeId);
        await kv.putJson('weather_$routeId', w);
        return w;
      } on ApiException catch (_) {}
    }
    final c = await kv.getJson('weather_$routeId');
    return c is Map ? c.cast<String, dynamic>() : null;
  }
}
