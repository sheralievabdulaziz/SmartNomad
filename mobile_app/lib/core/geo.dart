import 'dart:math' as math;

/// Pure geo helpers (no Flutter imports — unit tested in test/geo_test.dart).
class GeoPoint {
  const GeoPoint(this.lat, this.lon, [this.alt]);
  final double lat;
  final double lon;
  final double? alt;

  @override
  String toString() => 'GeoPoint($lat, $lon${alt == null ? '' : ', $alt'})';
}

const double _earthRadiusM = 6371008.8;

double _rad(double d) => d * math.pi / 180.0;

/// Great-circle distance in metres.
double haversineM(GeoPoint a, GeoPoint b) {
  final dLat = _rad(b.lat - a.lat);
  final dLon = _rad(b.lon - a.lon);
  final h = math.pow(math.sin(dLat / 2), 2) +
      math.cos(_rad(a.lat)) * math.cos(_rad(b.lat)) * math.pow(math.sin(dLon / 2), 2);
  return 2 * _earthRadiusM * math.asin(math.min(1.0, math.sqrt(h.toDouble())));
}

/// Result of snapping a point onto a polyline.
class TrackProjection {
  const TrackProjection({
    required this.distanceFromTrackM,
    required this.alongM,
    required this.segmentIndex,
    required this.snapped,
  });
  final double distanceFromTrackM;
  final double alongM;
  final int segmentIndex;
  final GeoPoint snapped;
}

/// A route line with cumulative distances, used for off-route detection, remaining distance,
/// the elevation chart ↔ camera link and the demo GPS simulator.
class RouteLine {
  RouteLine(List<GeoPoint> points)
      : points = List.unmodifiable(points),
        cumulativeM = _cumulative(points);

  /// Build from GeoJSON `[lon, lat, alt?]` coordinates.
  factory RouteLine.fromLonLat(List<dynamic> coords) => RouteLine([
        for (final c in coords)
          GeoPoint(
            (c[1] as num).toDouble(),
            (c[0] as num).toDouble(),
            (c as List).length > 2 && c[2] != null ? (c[2] as num).toDouble() : null,
          ),
      ]);

  final List<GeoPoint> points;
  final List<double> cumulativeM;

  double get lengthM => cumulativeM.isEmpty ? 0 : cumulativeM.last;
  bool get isEmpty => points.length < 2;

  static List<double> _cumulative(List<GeoPoint> pts) {
    final out = <double>[];
    var acc = 0.0;
    for (var i = 0; i < pts.length; i++) {
      if (i > 0) acc += haversineM(pts[i - 1], pts[i]);
      out.add(acc);
    }
    return out;
  }

  /// Snap [p] to the nearest point of the line (local equirectangular projection — accurate
  /// to well under a metre at trail scale).
  TrackProjection project(GeoPoint p) {
    if (points.isEmpty) {
      return TrackProjection(distanceFromTrackM: double.infinity, alongM: 0, segmentIndex: 0, snapped: p);
    }
    if (points.length == 1) {
      return TrackProjection(distanceFromTrackM: haversineM(p, points.first), alongM: 0, segmentIndex: 0, snapped: points.first);
    }
    final cosLat = math.cos(_rad(p.lat));
    double x(GeoPoint g) => _rad(g.lon) * cosLat * _earthRadiusM;
    double y(GeoPoint g) => _rad(g.lat) * _earthRadiusM;
    final px = x(p), py = y(p);
    var best = double.infinity;
    var bestAlong = 0.0;
    var bestIdx = 0;
    var bestPt = points.first;
    for (var i = 0; i < points.length - 1; i++) {
      final a = points[i], b = points[i + 1];
      final ax = x(a), ay = y(a), bx = x(b), by = y(b);
      final dx = bx - ax, dy = by - ay;
      final len2 = dx * dx + dy * dy;
      var t = len2 == 0 ? 0.0 : ((px - ax) * dx + (py - ay) * dy) / len2;
      t = t.clamp(0.0, 1.0);
      final sx = ax + t * dx, sy = ay + t * dy;
      final d = math.sqrt((px - sx) * (px - sx) + (py - sy) * (py - sy));
      if (d < best) {
        best = d;
        bestIdx = i;
        bestAlong = cumulativeM[i] + t * (cumulativeM[i + 1] - cumulativeM[i]);
        bestPt = _lerp(a, b, t);
      }
    }
    return TrackProjection(distanceFromTrackM: best, alongM: bestAlong, segmentIndex: bestIdx, snapped: bestPt);
  }

  /// Interpolated point at [alongM] metres from the start (clamped).
  GeoPoint pointAt(double alongM) {
    if (points.isEmpty) return const GeoPoint(0, 0);
    if (alongM <= 0 || points.length == 1) return points.first;
    if (alongM >= lengthM) return points.last;
    var i = 0;
    while (i < cumulativeM.length - 2 && cumulativeM[i + 1] < alongM) {
      i++;
    }
    final seg = cumulativeM[i + 1] - cumulativeM[i];
    final t = seg == 0 ? 0.0 : (alongM - cumulativeM[i]) / seg;
    return _lerp(points[i], points[i + 1], t);
  }

  /// Split the line at [alongM]: (walked part, remaining part) as `[lon, lat]` lists for GeoJSON.
  (List<List<double>>, List<List<double>>) splitAt(double alongM) {
    final cut = pointAt(alongM);
    final walked = <List<double>>[];
    final rest = <List<double>>[];
    for (var i = 0; i < points.length; i++) {
      if (cumulativeM[i] <= alongM) walked.add([points[i].lon, points[i].lat]);
    }
    walked.add([cut.lon, cut.lat]);
    rest.add([cut.lon, cut.lat]);
    for (var i = 0; i < points.length; i++) {
      if (cumulativeM[i] > alongM) rest.add([points[i].lon, points[i].lat]);
    }
    return (walked, rest);
  }

  static GeoPoint _lerp(GeoPoint a, GeoPoint b, double t) {
    double? alt;
    if (a.alt != null && b.alt != null) alt = a.alt! + (b.alt! - a.alt!) * t;
    return GeoPoint(a.lat + (b.lat - a.lat) * t, a.lon + (b.lon - a.lon) * t, alt);
  }
}

/// Point offset by metres north/east (used by the demo "leave the trail" simulation).
GeoPoint offsetM(GeoPoint p, {double northM = 0, double eastM = 0}) {
  final dLat = northM / _earthRadiusM * 180 / math.pi;
  final dLon = eastM / (_earthRadiusM * math.cos(_rad(p.lat))) * 180 / math.pi;
  return GeoPoint(p.lat + dLat, p.lon + dLon, p.alt);
}

/// [west, south, east, north]
class BBox {
  const BBox(this.west, this.south, this.east, this.north);
  final double west, south, east, north;

  factory BBox.ofPoints(Iterable<GeoPoint> pts) {
    var w = 180.0, s = 90.0, e = -180.0, n = -90.0;
    for (final p in pts) {
      w = math.min(w, p.lon);
      e = math.max(e, p.lon);
      s = math.min(s, p.lat);
      n = math.max(n, p.lat);
    }
    return BBox(w, s, e, n);
  }

  /// Expand by [km] on every side.
  BBox buffered(double km) {
    final dLat = km * 1000 / _earthRadiusM * 180 / math.pi;
    final midLat = (south + north) / 2;
    final dLon = km * 1000 / (_earthRadiusM * math.cos(_rad(midLat))) * 180 / math.pi;
    return BBox(west - dLon, math.max(-85.0, south - dLat), east + dLon, math.min(85.0, north + dLat));
  }

  List<double> toList() => [west, south, east, north];
}

/// Slippy-map tile coordinates (Web Mercator, XYZ scheme).
class TileXYZ {
  const TileXYZ(this.z, this.x, this.y);
  final int z, x, y;

  @override
  bool operator ==(Object other) => other is TileXYZ && other.z == z && other.x == x && other.y == y;

  @override
  int get hashCode => Object.hash(z, x, y);

  @override
  String toString() => '$z/$x/$y';
}

int lonToTileX(double lon, int z) => ((lon + 180.0) / 360.0 * (1 << z)).floor().clamp(0, (1 << z) - 1);

int latToTileY(double lat, int z) {
  final r = _rad(lat);
  final y = ((1.0 - math.log(math.tan(r) + 1 / math.cos(r)) / math.pi) / 2.0 * (1 << z)).floor();
  return y.clamp(0, (1 << z) - 1);
}

/// Number of tiles covering [box] for zooms [minZ]..[maxZ].
int tileCount(BBox box, int minZ, int maxZ) {
  var n = 0;
  for (var z = minZ; z <= maxZ; z++) {
    final x0 = lonToTileX(box.west, z), x1 = lonToTileX(box.east, z);
    final y0 = latToTileY(box.north, z), y1 = latToTileY(box.south, z);
    n += (x1 - x0 + 1) * (y1 - y0 + 1);
  }
  return n;
}

/// Lazily enumerate every tile covering [box] for zooms [minZ]..[maxZ].
Iterable<TileXYZ> tilesFor(BBox box, int minZ, int maxZ) sync* {
  for (var z = minZ; z <= maxZ; z++) {
    final x0 = lonToTileX(box.west, z), x1 = lonToTileX(box.east, z);
    final y0 = latToTileY(box.north, z), y1 = latToTileY(box.south, z);
    for (var x = x0; x <= x1; x++) {
      for (var y = y0; y <= y1; y++) {
        yield TileXYZ(z, x, y);
      }
    }
  }
}
