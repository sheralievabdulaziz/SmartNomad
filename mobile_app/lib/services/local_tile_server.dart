import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../core/geo.dart';
import 'tile_sources.dart';

/// Loopback HTTP server (127.0.0.1, random port) that makes the MapLibre 3D map work in full
/// airplane mode:
///
/// * `/map/<file>`                 → bundled `assets/maplibre/<file>` (MapLibre JS/CSS, map.html)
/// * `/tiles/<source>/<z>/<x>/<y>` → offline tile from [TileCache]; when missing and online, fetched
///   from upstream (terrain tiles are also stored, so every viewed area becomes available offline).
///
/// The WebView loads `http://127.0.0.1:<port>/map/map.html`, so the page and its tiles share one
/// origin and no CDN is ever needed.
class LocalTileServer {
  LocalTileServer({required this.cache, required this.isOnline, Dio? dio, AssetBundle? bundle})
      : _dio = dio ??
            Dio(BaseOptions(
              connectTimeout: const Duration(seconds: 6),
              receiveTimeout: const Duration(seconds: 15),
              responseType: ResponseType.bytes,
              headers: {'User-Agent': 'SafeTrekKG/1.0 (offline-first hiking safety app)'},
            )),
        _bundle = bundle ?? rootBundle;

  final TileCache cache;
  final bool Function() isOnline;
  final Dio _dio;
  final AssetBundle _bundle;
  HttpServer? _server;
  Completer<void>? _starting;

  int? get port => _server?.port;
  String get baseUrl => 'http://127.0.0.1:${_server?.port ?? 0}';
  bool get isRunning => _server != null;

  Future<void> start() async {
    if (_server != null) return;
    if (_starting != null) return _starting!.future;
    _starting = Completer<void>();
    try {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      _server = server;
      server.listen(_handle, onError: (Object e) => debugPrint('tile server: $e'));
      _starting!.complete();
    } catch (e) {
      _starting!.completeError(e);
      _starting = null;
      rethrow;
    }
  }

  Future<void> stop() async {
    await _server?.close(force: true);
    _server = null;
    _starting = null;
  }

  Future<void> _handle(HttpRequest req) async {
    final res = req.response;
    res.headers.set('Access-Control-Allow-Origin', '*');
    try {
      final seg = req.uri.pathSegments;
      if (seg.length >= 2 && seg.first == 'map') {
        await _serveAsset(res, seg.sublist(1).join('/'));
      } else if (seg.length == 5 && seg.first == 'tiles') {
        await _serveTile(res, seg[1], int.parse(seg[2]), int.parse(seg[3]), int.parse(seg[4].split('.').first));
      } else {
        res.statusCode = HttpStatus.notFound;
      }
    } catch (e) {
      res.statusCode = HttpStatus.notFound;
    } finally {
      await res.close();
    }
  }

  static const _types = {
    'html': 'text/html; charset=utf-8',
    'js': 'application/javascript; charset=utf-8',
    'css': 'text/css; charset=utf-8',
    'json': 'application/json; charset=utf-8',
    'png': 'image/png',
  };

  Future<void> _serveAsset(HttpResponse res, String name) async {
    if (name.contains('..')) {
      res.statusCode = HttpStatus.forbidden;
      return;
    }
    final data = await _bundle.load('assets/maplibre/$name');
    res.headers.contentType = ContentType.parse(_types[name.split('.').last] ?? 'application/octet-stream');
    res.headers.set('Cache-Control', 'no-cache');
    res.add(data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes));
  }

  Future<void> _serveTile(HttpResponse res, String sourceId, int z, int x, int y) async {
    final source = TileSources.byId(sourceId);
    if (source == null) {
      res.statusCode = HttpStatus.notFound;
      return;
    }
    final t = TileXYZ(z, x, y);
    final f = cache.file(source, t);
    if (await f.exists()) {
      res.headers.contentType = ContentType.parse(source.contentType);
      res.headers.set('Cache-Control', 'max-age=86400');
      res.add(await f.readAsBytes());
      return;
    }
    if (!isOnline()) {
      res.statusCode = HttpStatus.notFound;
      return;
    }
    final r = await _dio.get<List<int>>(source.url(t));
    final bytes = r.data;
    if (r.statusCode != 200 || bytes == null) {
      res.statusCode = HttpStatus.notFound;
      return;
    }
    if (source.offlineAllowedByDefault) {
      unawaited(cache.write(source, t, bytes).catchError((_) {}));
    }
    res.headers.contentType = ContentType.parse(source.contentType);
    res.add(bytes);
  }
}
