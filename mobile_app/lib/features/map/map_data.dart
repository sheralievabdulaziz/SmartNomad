import 'dart:math' as math;

import '../../core/geo.dart';
import '../../core/l10n.dart';
import '../../data/models/route.dart';

/// Half-length of the red "dangerous section" drawn around each danger waypoint.
const double kDangerHalfLengthM = 150;

/// Coordinates `[lon, lat]` of [line] between [fromM] and [toM] metres.
List<List<double>> subLine(RouteLine line, double fromM, double toM) {
  final a = math.max(0.0, fromM), b = math.min(line.lengthM, toM);
  if (b <= a) return const [];
  final out = <List<double>>[];
  final s = line.pointAt(a);
  out.add([s.lon, s.lat]);
  for (var i = 0; i < line.points.length; i++) {
    final d = line.cumulativeM[i];
    if (d > a && d < b) out.add([line.points[i].lon, line.points[i].lat]);
  }
  final e = line.pointAt(b);
  out.add([e.lon, e.lat]);
  return out;
}

/// Everything the JS map needs for one route (sent once via `stk.setData`).
Map<String, dynamic> buildMapData(TrekRoute route, String lang, {required Map<String, String> markerLabels}) {
  final line = route.line;
  final dangerFeatures = <Map<String, dynamic>>[];
  final markers = <Map<String, dynamic>>[];
  if (!line.isEmpty) {
    markers.add({'type': 'start', 'lon': line.points.first.lon, 'lat': line.points.first.lat, 'label': markerLabels['start']});
    markers.add({'type': 'finish', 'lon': line.points.last.lon, 'lat': line.points.last.lat, 'label': markerLabels['finish']});
  }
  for (final w in route.waypoints) {
    final type = w['type'] as String? ?? 'viewpoint';
    final lat = (w['lat'] as num).toDouble(), lon = (w['lon'] as num).toDouble();
    if (type == 'trailhead' && markers.isNotEmpty) continue; // same place as "start"
    final name = localized(w['name'], lang);
    markers.add({'type': type, 'lon': lon, 'lat': lat, 'label': name.isEmpty ? markerLabels[type] : name});
    if (type == 'danger' && !line.isEmpty) {
      final along = line.project(GeoPoint(lat, lon)).alongM;
      final coords = subLine(line, along - kDangerHalfLengthM, along + kDangerHalfLengthM);
      if (coords.length > 1) {
        dangerFeatures.add({
          'type': 'Feature',
          'properties': {'name': name},
          'geometry': {'type': 'LineString', 'coordinates': coords},
        });
      }
    }
  }
  final noSignal = [
    for (final z in route.noSignalZones)
      if (z['polygon'] is List)
        {
          'type': 'Feature',
          'properties': {'name': localized(z['name'], lang)},
          'geometry': {
            'type': 'Polygon',
            'coordinates': [z['polygon']],
          },
        },
  ];
  final box = line.isEmpty ? route.bbox : BBox.ofPoints(line.points);
  final cps = route.checkpoints;
  return {
    // Stages 1, 2, 3 ... drawn as small numbered circles (people are big icons with names).
    'checkpoints': [
      for (var i = 0; i < cps.length; i++)
        {
          'n': i + 1,
          'lat': (cps[i]['lat'] as num).toDouble(),
          'lon': (cps[i]['lon'] as num).toDouble(),
          'label': '${i + 1}. ${localized(cps[i]['name'], lang)}',
          'signal': cps[i]['has_signal'] != false,
        },
    ],
    'route': [for (final p in line.points) [p.lon, p.lat]],
    'danger': {'type': 'FeatureCollection', 'features': dangerFeatures},
    'noSignal': {'type': 'FeatureCollection', 'features': noSignal},
    'markers': markers,
    'bbox': box.buffered(0.3).toList(),
  };
}
