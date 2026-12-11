import '../../core/geo.dart';
import '../../core/l10n.dart';

double _d(Object? v, [double fallback = 0]) => v is num ? v.toDouble() : fallback;

/// A hiking route as served by `GET /api/routes/{id}` (multilingual fields are `{ky, ru, en}` maps).
class TrekRoute {
  TrekRoute(this.json);

  final Map<String, dynamic> json;

  int get id => json['id'] as int;
  String get slug => json['slug'] as String? ?? '';
  String name(String lang) => localized(json['name'], lang);
  String region(String lang) => localized(json['region'], lang);
  String description(String lang) => localized(json['description'], lang);
  String durationText(String lang) => localized(json['duration_text'], lang);
  String bestSeason(String lang) => localized(json['best_season'], lang);
  List<String> hazards(String lang) => localizedList(json['hazards'], lang);
  String get difficulty => json['difficulty'] as String? ?? 'medium';
  int get maxAltitudeM => (json['max_altitude_m'] as num?)?.toInt() ?? 0;
  int get elevationGainM => (json['elevation_gain_m'] as num?)?.toInt() ?? 0;
  double get distanceKm => _d(json['distance_km']);
  double get durationHoursMin => _d(json['duration_hours_min'], 4);
  double get durationHoursMax => _d(json['duration_hours_max'], durationHoursMin);
  bool get requiresOvernight => json['requires_overnight'] == true;
  String get disclaimer => json['disclaimer'] as String? ?? 'DEMO ROUTE — NOT FOR REAL NAVIGATION';
  bool get hasDetails => json['geojson'] != null;

  GeoPoint get startPoint {
    final sp = json['start_point'] as Map? ?? const {};
    return GeoPoint(_d(sp['lat']), _d(sp['lon']), _d(sp['alt']));
  }

  BBox get bbox {
    final b = (json['bbox'] as List?)?.map((e) => _d(e)).toList();
    if (b == null || b.length != 4) return BBox.ofPoints(line.points);
    return BBox(b[0], b[1], b[2], b[3]);
  }

  Map<String, dynamic> get geojson =>
      (json['geojson'] as Map?)?.cast<String, dynamic>() ?? const {'type': 'FeatureCollection', 'features': []};

  /// The main route LineString.
  RouteLine get line {
    for (final f in (geojson['features'] as List? ?? const [])) {
      final g = (f as Map)['geometry'] as Map?;
      final kind = (f['properties'] as Map?)?['kind'];
      if (g?['type'] == 'LineString' && (kind == null || kind == 'route')) {
        return RouteLine.fromLonLat(g!['coordinates'] as List);
      }
    }
    return RouteLine(const []);
  }

  /// `[{distance_km, altitude_m}]`
  List<(double km, double alt)> get elevationProfile => [
        for (final p in (json['elevation_profile'] as List? ?? const []))
          (_d((p as Map)['distance_km']), _d(p['altitude_m'])),
      ];

  List<Map<String, dynamic>> get waypoints =>
      [for (final w in (json['waypoints'] as List? ?? const [])) (w as Map).cast<String, dynamic>()];

  /// Signal checkpoints (stages) in walking order: `{id, name, lat, lon, radius_m, has_signal, ...}`.
  List<Map<String, dynamic>> get checkpoints => [
        for (final c in (json['checkpoints'] as List? ?? const []))
          if (c is Map && c['lat'] is num && c['lon'] is num) c.cast<String, dynamic>(),
      ];

  List<Map<String, dynamic>> get noSignalZones =>
      [for (final w in (json['no_signal_zones'] as List? ?? const [])) (w as Map).cast<String, dynamic>()];
}
