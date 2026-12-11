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
    // load() + utf8 instead of loadString(): for assets over 50 KB loadString decodes in a separate
    // isolate, which is slower to start than parsing ~100 KB here (and never finishes in widget tests).
    final bytes = await _bundle.load('assets/data/routes_seed.json');
    final text = utf8.decode(bytes.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes));
    final data = jsonDecode(text) as Map<String, dynamic>;
    return [for (final r in data['routes'] as List) TrekRoute((r as Map).cast<String, dynamic>())];
  }
}

/// Mountain weather (Open-Meteo through the backend) with an offline copy on the phone: every
/// online answer (and every offline package download) is saved, so the last forecast is still
/// shown in the mountains with no signal.
class WeatherRepository {
  WeatherRepository({required this.api, required this.kv});
  final ApiClient Function() api;
  final KvStore kv;

  static String key(int routeId) => 'weather_$routeId';

  Future<Map<String, dynamic>?> forRoute(int routeId, {bool online = true}) async {
    if (online) {
      try {
        final w = await api().weatherForRoute(routeId);
        await kv.putJson(key(routeId), {...w, 'saved_at': DateTime.now().toUtc().toIso8601String()});
        return w;
      } on ApiException catch (_) {}
    }
    final c = await kv.getJson(key(routeId));
    if (c is! Map) return null;
    return {...c.cast<String, dynamic>(), 'from_cache': true};
  }
}
