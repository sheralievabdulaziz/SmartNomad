import 'dart:io';

import 'package:path/path.dart' as p;

import '../core/geo.dart';

/// Upstream tile sources used by the 3D map and the offline downloader.
class TileSource {
  const TileSource({
    required this.id,
    required this.urlTemplate,
    required this.ext,
    required this.avgBytes,
    required this.attribution,
    required this.offlineAllowedByDefault,
    this.maxZoom = 18,
  });

  final String id;
  final String urlTemplate;
  final String ext;
  final int avgBytes;
  final String attribution;
  final int maxZoom;

  /// AWS Open Data terrain is public domain-like (Mapzen / AWS Open Data terms) → always cached.
  /// Esri imagery / CARTO labels are only cached for offline use when the user opts in and their
  /// licence allows it (see docs/OFFLINE_MAPS.md).
  final bool offlineAllowedByDefault;

  String url(TileXYZ t) =>
      urlTemplate.replaceAll('{z}', '${t.z}').replaceAll('{x}', '${t.x}').replaceAll('{y}', '${t.y}');

  String get contentType => ext == 'png' ? 'image/png' : 'image/jpeg';
}

class TileSources {
  TileSources._();

  static const terrain = TileSource(
    id: 'terrain',
    urlTemplate: 'https://s3.amazonaws.com/elevation-tiles-prod/terrarium/{z}/{x}/{y}.png',
    ext: 'png',
    avgBytes: 70000,
    maxZoom: 15,
    attribution: 'Terrain: Mapzen / AWS Open Data',
    offlineAllowedByDefault: true,
  );

  static const satellite = TileSource(
    id: 'satellite',
    urlTemplate: 'https://server.arcgisonline.com/ArcGIS/rest/services/World_Imagery/MapServer/tile/{z}/{y}/{x}',
    ext: 'jpg',
    avgBytes: 25000,
    maxZoom: 19,
    attribution: 'Imagery © Esri, Maxar, Earthstar Geographics',
    offlineAllowedByDefault: false,
  );

  static const labels = TileSource(
    id: 'labels',
    urlTemplate: 'https://basemaps.cartocdn.com/rastertiles/voyager_only_labels/{z}/{x}/{y}.png',
    ext: 'png',
    avgBytes: 6000,
    maxZoom: 18,
    attribution: '© OpenStreetMap contributors © CARTO',
    offlineAllowedByDefault: false,
  );

  static const all = [terrain, satellite, labels];

  static TileSource? byId(String id) {
    for (final s in all) {
      if (s.id == id) return s;
    }
    return null;
  }
}

/// On-disk tile store: `<root>/<source>/<z>/<x>/<y>.<ext>`.
class TileCache {
  TileCache(this.root);
  final Directory root;

  File file(TileSource s, TileXYZ t) => File(p.join(root.path, s.id, '${t.z}', '${t.x}', '${t.y}.${s.ext}'));

  Future<bool> has(TileSource s, TileXYZ t) => file(s, t).exists();

  Future<void> write(TileSource s, TileXYZ t, List<int> bytes) async {
    final f = file(s, t);
    await f.parent.create(recursive: true);
    final tmp = File('${f.path}.part');
    await tmp.writeAsBytes(bytes, flush: true);
    await tmp.rename(f.path);
  }

  Future<int> sizeBytes() async {
    if (!await root.exists()) return 0;
    var total = 0;
    await for (final e in root.list(recursive: true, followLinks: false)) {
      if (e is File) total += await e.length();
    }
    return total;
  }
}
