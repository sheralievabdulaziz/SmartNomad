import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:sqflite/sqflite.dart';

import '../core/config.dart';
import '../core/geo.dart';
import '../data/api_client.dart';
import '../data/local_db.dart';
import '../data/models/route.dart';
import 'tile_sources.dart';

enum PackStatus { none, downloading, paused, ready, failed }

class OfflinePackState {
  const OfflinePackState({
    required this.routeId,
    this.status = PackStatus.none,
    this.bufferKm = 3,
    this.minZoom = AppConfig.offlineMinZoom,
    this.maxZoom = AppConfig.offlineMaxZoom,
    this.includeImagery = false,
    this.totalTiles = 0,
    this.doneTiles = 0,
    this.bytes = 0,
    this.bbox,
    this.error,
    this.updatedAt,
  });

  final int routeId;
  final PackStatus status;
  final double bufferKm;
  final int minZoom;
  final int maxZoom;
  final bool includeImagery;
  final int totalTiles;
  final int doneTiles;
  final int bytes;
  final List<double>? bbox;
  final String? error;
  final DateTime? updatedAt;

  double get progress => totalTiles == 0 ? 0 : doneTiles / totalTiles;
  double get megabytes => bytes / 1e6;

  OfflinePackState copyWith({
    PackStatus? status,
    double? bufferKm,
    bool? includeImagery,
    int? totalTiles,
    int? doneTiles,
    int? bytes,
    List<double>? bbox,
    String? error,
    bool clearError = false,
  }) =>
      OfflinePackState(
        routeId: routeId,
        status: status ?? this.status,
        bufferKm: bufferKm ?? this.bufferKm,
        minZoom: minZoom,
        maxZoom: maxZoom,
        includeImagery: includeImagery ?? this.includeImagery,
        totalTiles: totalTiles ?? this.totalTiles,
        doneTiles: doneTiles ?? this.doneTiles,
        bytes: bytes ?? this.bytes,
        bbox: bbox ?? this.bbox,
        error: clearError ? null : (error ?? this.error),
        updatedAt: DateTime.now(),
      );

  Map<String, dynamic> toJson() => {
        'bufferKm': bufferKm,
        'minZoom': minZoom,
        'maxZoom': maxZoom,
        'includeImagery': includeImagery,
        'totalTiles': totalTiles,
        'doneTiles': doneTiles,
        'bytes': bytes,
        'bbox': bbox,
        'error': error,
      };

  factory OfflinePackState.fromRow(Map<String, Object?> r) {
    final j = jsonDecode(r['data'] as String) as Map<String, dynamic>;
    var status = PackStatus.values.byName(r['state'] as String);
    // A download interrupted by app shutdown resumes as "paused".
    if (status == PackStatus.downloading) status = PackStatus.paused;
    return OfflinePackState(
      routeId: r['route_id'] as int,
      status: status,
      bufferKm: (j['bufferKm'] as num?)?.toDouble() ?? 3,
      minZoom: (j['minZoom'] as num?)?.toInt() ?? AppConfig.offlineMinZoom,
      maxZoom: (j['maxZoom'] as num?)?.toInt() ?? AppConfig.offlineMaxZoom,
      includeImagery: j['includeImagery'] == true,
      totalTiles: (j['totalTiles'] as num?)?.toInt() ?? 0,
      doneTiles: (j['doneTiles'] as num?)?.toInt() ?? 0,
      bytes: (j['bytes'] as num?)?.toInt() ?? 0,
      bbox: (j['bbox'] as List?)?.map((e) => (e as num).toDouble()).toList(),
      error: j['error'] as String?,
      updatedAt: DateTime.fromMillisecondsSinceEpoch(r['updated_at'] as int),
    );
  }
}

/// Download estimate for the UI before starting.
class PackEstimate {
  const PackEstimate(this.tiles, this.bytes);
  final int tiles;
  final int bytes;
  double get megabytes => bytes / 1e6;
}

/// Offline map package manager: bounding box around the route (+2/3/5 km buffer), zoom 11–14,
/// DEM terrain tiles (+ optional imagery), the route GeoJSON / weather / sun times / phrasebook
/// package from `GET /api/offline/packages/{id}`, with progress, pause/resume and delete.
class OfflineMapManager extends ChangeNotifier {
  OfflineMapManager({
    required this.db,
    required this.kv,
    required this.cache,
    required this.apiGetter,
    required this.isOnline,
    Dio? dio,
  }) : _dio = dio ??
            Dio(BaseOptions(
              connectTimeout: const Duration(seconds: 8),
              receiveTimeout: const Duration(seconds: 20),
              responseType: ResponseType.bytes,
              headers: {'User-Agent': 'SafeTrekKG/1.0 (offline-first hiking safety app)'},
            ));

  final Database? db;
  final KvStore kv;
  final TileCache cache;
  final ApiClient Function() apiGetter;
  final bool Function() isOnline;
  final Dio _dio;
  final Map<int, OfflinePackState> _packs = {};
  final Set<int> _cancel = {};

  static const int concurrency = 6;

  Map<int, OfflinePackState> get packs => Map.unmodifiable(_packs);
  OfflinePackState stateFor(int routeId) => _packs[routeId] ?? OfflinePackState(routeId: routeId);

  Future<void> load() async {
    final d = db;
    if (d == null) return;
    for (final r in await d.query('offline_packs')) {
      final s = OfflinePackState.fromRow(r);
      _packs[s.routeId] = s;
    }
    notifyListeners();
  }

  static List<TileSource> sourcesFor(bool includeImagery) =>
      [TileSources.terrain, if (includeImagery) TileSources.satellite];

  static BBox packBox(TrekRoute route, double bufferKm) {
    final line = route.line;
    final base = line.isEmpty ? route.bbox : BBox.ofPoints(line.points);
    return base.buffered(bufferKm);
  }

  static PackEstimate estimate(TrekRoute route, double bufferKm, bool includeImagery,
      {int minZoom = AppConfig.offlineMinZoom, int maxZoom = AppConfig.offlineMaxZoom}) {
    final n = tileCount(packBox(route, bufferKm), minZoom, maxZoom);
    final sources = sourcesFor(includeImagery);
    return PackEstimate(n * sources.length, n * sources.fold<int>(0, (a, s) => a + s.avgBytes));
  }

  Future<void> _save(OfflinePackState s) async {
    _packs[s.routeId] = s;
    notifyListeners();
    await db?.insert(
      'offline_packs',
      {
        'route_id': s.routeId,
        'state': s.status.name,
        'data': jsonEncode(s.toJson()),
        'updated_at': DateTime.now().millisecondsSinceEpoch,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  /// The JSON package (GeoJSON, weather, sun times, phrasebook, checklist) saved for offline use.
  Future<Map<String, dynamic>?> packagePayload(int routeId) async =>
      (await kv.getJson('offline_pkg_$routeId') as Map?)?.cast<String, dynamic>();

  /// Start or resume (already downloaded tiles are skipped).
  Future<void> download(TrekRoute route, {double? bufferKm, bool? includeImagery}) async {
    final prev = stateFor(route.id);
    if (prev.status == PackStatus.downloading) return;
    final buffer = bufferKm ?? prev.bufferKm;
    final imagery = includeImagery ?? prev.includeImagery;
    final box = packBox(route, buffer);
    final sources = sourcesFor(imagery);
    final perSource = tileCount(box, prev.minZoom, prev.maxZoom);
    var state = prev.copyWith(
      status: PackStatus.downloading,
      bufferKm: buffer,
      includeImagery: imagery,
      totalTiles: perSource * sources.length,
      doneTiles: 0,
      bytes: 0,
      bbox: box.toList(),
      clearError: true,
    );
    _cancel.remove(route.id);
    await _save(state);

    if (!isOnline()) {
      await _save(state.copyWith(status: PackStatus.failed, error: 'offline'));
      return;
    }

    // 1) JSON package (route GeoJSON, weather, sun, phrasebook). Falls back to the route we have.
    try {
      final pkg = await apiGetter().offlinePackage(route.id);
      await kv.putJson('offline_pkg_${route.id}', pkg);
      if (pkg['weather'] != null) await kv.putJson('weather_${route.id}', pkg['weather']);
    } on ApiException catch (e) {
      debugPrint('offline package JSON unavailable: $e');
      await kv.putJson('offline_pkg_${route.id}', {'route': route.json, 'geojson': route.geojson, 'partial': true});
    }

    // 2) Tiles.
    var done = 0, bytes = 0, failures = 0;
    final jobs = <(TileSource, TileXYZ)>[
      for (final s in sources)
        for (final t in tilesFor(box, prev.minZoom, prev.maxZoom)) (s, t),
    ];
    var next = 0;
    var lastUi = DateTime.now();

    Future<void> worker() async {
      while (true) {
        if (_cancel.contains(route.id)) return;
        if (next >= jobs.length) return;
        final (source, tile) = jobs[next++];
        final f = cache.file(source, tile);
        try {
          if (await f.exists()) {
            bytes += await f.length();
          } else {
            final r = await _dio.get<List<int>>(source.url(tile));
            final data = r.data;
            if (r.statusCode == 200 && data != null) {
              await cache.write(source, tile, data);
              bytes += data.length;
            } else {
              failures++;
            }
          }
        } catch (_) {
          failures++;
          if (!isOnline()) _cancel.add(route.id);
        }
        done++;
        if (DateTime.now().difference(lastUi).inMilliseconds > 250) {
          lastUi = DateTime.now();
          state = state.copyWith(doneTiles: done, bytes: bytes);
          _packs[route.id] = state;
          notifyListeners();
        }
      }
    }

    await Future.wait(List.generate(concurrency, (_) => worker()));
    state = state.copyWith(doneTiles: done, bytes: bytes);
    if (_cancel.remove(route.id)) {
      await _save(state.copyWith(status: PackStatus.paused, error: isOnline() ? null : 'offline'));
      return;
    }
    // A handful of missing tiles (e.g. sea/void areas returning 404) is acceptable.
    final ok = failures <= jobs.length * 0.05;
    await _save(state.copyWith(
      status: ok ? PackStatus.ready : PackStatus.failed,
      error: ok ? null : '$failures tiles failed',
    ));
  }

  void pause(int routeId) {
    if (stateFor(routeId).status == PackStatus.downloading) _cancel.add(routeId);
  }

  /// Delete tiles that no other downloaded pack needs, plus the JSON package.
  Future<void> delete(int routeId) async {
    pause(routeId);
    final s = stateFor(routeId);
    final b = s.bbox;
    if (b != null) {
      final box = BBox(b[0], b[1], b[2], b[3]);
      final others = _packs.values
          .where((o) => o.routeId != routeId && o.bbox != null && o.status != PackStatus.none)
          .map((o) => BBox(o.bbox![0], o.bbox![1], o.bbox![2], o.bbox![3]))
          .toList();
      for (final source in TileSources.all) {
        for (final t in tilesFor(box, s.minZoom, s.maxZoom)) {
          final keep = others.any((o) =>
              t.x >= lonToTileX(o.west, t.z) &&
              t.x <= lonToTileX(o.east, t.z) &&
              t.y >= latToTileY(o.north, t.z) &&
              t.y <= latToTileY(o.south, t.z));
          if (keep) continue;
          final f = cache.file(source, t);
          if (await f.exists()) {
            try {
              await f.delete();
            } on FileSystemException catch (_) {}
          }
        }
      }
    }
    await kv.delete('offline_pkg_$routeId');
    _packs.remove(routeId);
    await db?.delete('offline_packs', where: 'route_id = ?', whereArgs: [routeId]);
    notifyListeners();
  }
}
