import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:safe_trek_kg/data/models/route.dart';
import 'package:safe_trek_kg/features/map/map_data.dart';
import 'package:safe_trek_kg/services/location_service.dart';
import 'package:safe_trek_kg/services/offline_map_manager.dart';
import 'package:safe_trek_kg/services/tile_sources.dart';
import 'package:safe_trek_kg/core/geo.dart';

void main() {
  final routes = [
    for (final r in (jsonDecode(File('assets/data/routes_seed.json').readAsStringSync()) as Map)['routes'] as List)
      TrekRoute((r as Map).cast<String, dynamic>()),
  ];
  const labels = {'start': 'Start', 'finish': 'Finish'};

  test('bundled seed contains the 4 demo routes with geometry', () {
    expect(routes.length, 4);
    for (final r in routes) {
      expect(r.line.isEmpty, isFalse, reason: r.slug);
      expect(r.elevationProfile.length, greaterThan(5));
      expect(r.disclaimer, contains('DEMO'));
    }
  });

  test('map data: markers, danger sections and bbox', () {
    for (final r in routes) {
      final d = buildMapData(r, 'en', markerLabels: labels);
      final markers = (d['markers'] as List).cast<Map>();
      expect(markers.first['type'], 'start');
      expect(markers.any((m) => m['type'] == 'finish'), isTrue);
      expect(markers.any((m) => m['type'] == 'danger'), isTrue);
      expect(markers.where((m) => m['type'] == 'trailhead'), isEmpty);
      final danger = (d['danger'] as Map)['features'] as List;
      expect(danger, isNotEmpty, reason: r.slug);
      final bbox = (d['bbox'] as List).cast<double>();
      final line = r.line;
      for (final p in line.points) {
        expect(p.lon, inInclusiveRange(bbox[0], bbox[2]));
        expect(p.lat, inInclusiveRange(bbox[1], bbox[3]));
      }
    }
  });

  test('danger section is ~300 m long around the waypoint', () {
    final r = routes.first;
    final line = r.line;
    final along = line.lengthM / 2;
    final seg = subLine(line, along - kDangerHalfLengthM, along + kDangerHalfLengthM);
    var len = 0.0;
    for (var i = 1; i < seg.length; i++) {
      len += haversineM(GeoPoint(seg[i - 1][1], seg[i - 1][0]), GeoPoint(seg[i][1], seg[i][0]));
    }
    expect(len, closeTo(300, 5));
  });

  test('offline estimate: zoom 11–14, grows with the buffer, imagery optional', () {
    final r = routes.first;
    final e2 = OfflineMapManager.estimate(r, 2, false);
    final e5 = OfflineMapManager.estimate(r, 5, false);
    final e5i = OfflineMapManager.estimate(r, 5, true);
    expect(e5.tiles, greaterThan(e2.tiles));
    expect(e5i.tiles, e5.tiles * 2);
    expect(e5i.bytes, greaterThan(e5.bytes));
    expect(OfflineMapManager.sourcesFor(false).single.id, 'terrain');
  });

  test('tile URLs use the right scheme per source', () {
    const t = TileXYZ(12, 2897, 1520);
    expect(TileSources.terrain.url(t), 'https://s3.amazonaws.com/elevation-tiles-prod/terrarium/12/2897/1520.png');
    expect(TileSources.satellite.url(t), endsWith('/tile/12/1520/2897'));
    expect(TileSources.terrain.offlineAllowedByDefault, isTrue);
    expect(TileSources.satellite.offlineAllowedByDefault, isFalse);
  });

  test('demo walker moves along the trail and can leave it', () {
    final line = routes.first.line;
    final w = SimulatedWalker(line, speedFactor: 10);
    final t0 = DateTime(2026);
    final a = w.step(const Duration(seconds: 10), t0);
    expect(w.alongM, closeTo(120, 0.1));
    expect(line.project(a.point).distanceFromTrackM, lessThan(1));
    expect(a.simulated, isTrue);
    w.deviationM = 220;
    final b = w.step(const Duration(seconds: 1), t0);
    expect(line.project(b.point).distanceFromTrackM, greaterThan(120));
    for (var i = 0; i < 1000; i++) {
      w.step(const Duration(seconds: 10), t0);
    }
    expect(w.alongM, line.lengthM);
  });
}
