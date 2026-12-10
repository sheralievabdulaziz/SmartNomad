import 'package:flutter_test/flutter_test.dart';
import 'package:safe_trek_kg/core/geo.dart';

void main() {
  group('haversine', () {
    test('one degree of latitude ≈ 111 km', () {
      expect(haversineM(const GeoPoint(42, 74), const GeoPoint(43, 74)), closeTo(111195, 300));
    });
    test('zero distance', () {
      expect(haversineM(const GeoPoint(42.5, 74.5), const GeoPoint(42.5, 74.5)), 0);
    });
  });

  group('RouteLine', () {
    // ~1.1 km straight north, then ~0.8 km east.
    final line = RouteLine(const [GeoPoint(42.50, 74.50, 2000), GeoPoint(42.51, 74.50, 2200), GeoPoint(42.51, 74.51, 2400)]);

    test('length and cumulative distances', () {
      expect(line.cumulativeM.first, 0);
      expect(line.lengthM, closeTo(1112 + 820, 15));
    });

    test('point on the trail projects with ~0 distance', () {
      final p = line.project(const GeoPoint(42.505, 74.50));
      expect(p.distanceFromTrackM, lessThan(1));
      expect(p.alongM, closeTo(556, 3));
      expect(p.segmentIndex, 0);
    });

    test('point 200 m off the trail is detected', () {
      final off = offsetM(const GeoPoint(42.505, 74.50), eastM: -200);
      expect(line.project(off).distanceFromTrackM, closeTo(200, 2));
    });

    test('pointAt interpolates position and altitude', () {
      final half = line.pointAt(line.cumulativeM[1] / 2);
      expect(half.lat, closeTo(42.505, 1e-6));
      expect(half.alt, closeTo(2100, 0.5));
      expect(line.pointAt(-10).lat, 42.50);
      expect(line.pointAt(1e9).lon, 74.51);
    });

    test('splitAt returns walked and remaining parts that meet', () {
      final (walked, rest) = line.splitAt(1500);
      expect(walked.first, [74.50, 42.50]);
      expect(rest.last, [74.51, 42.51]);
      expect(walked.last, rest.first);
    });

    test('fromLonLat reads GeoJSON coordinates', () {
      final l = RouteLine.fromLonLat([
        [74.0, 42.0, 1000],
        [74.0, 42.001],
      ]);
      expect(l.points.first.alt, 1000);
      expect(l.points.last.alt, isNull);
      expect(l.points.first.lon, 74.0);
    });
  });

  group('tiles & bbox', () {
    test('tile x/y for Bishkek at z10', () {
      expect(lonToTileX(74.59, 10), 724);
      expect(latToTileY(42.87, 10), 376); // same as backend services/offline.py _lat2y
    });

    test('buffer expands the box by ~km on each side', () {
      const b = BBox(74.5, 42.5, 74.6, 42.6);
      final e = b.buffered(2);
      expect(haversineM(GeoPoint(b.south, b.west), GeoPoint(e.south, b.west)), closeTo(2000, 5));
      expect(e.west, lessThan(b.west));
      expect(e.north, greaterThan(b.north));
    });

    test('tile count matches enumeration and grows with zoom', () {
      const b = BBox(74.47, 42.53, 74.52, 42.58);
      final n = tileCount(b, 11, 14);
      expect(tilesFor(b, 11, 14).length, n);
      expect(tileCount(b, 14, 14), greaterThan(tileCount(b, 11, 11)));
      expect(tilesFor(b, 11, 11).toSet().length, tilesFor(b, 11, 11).length);
    });
  });
}
