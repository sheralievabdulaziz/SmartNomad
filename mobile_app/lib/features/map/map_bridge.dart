import 'dart:collection';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:webview_flutter/webview_flutter.dart';

/// Flutter → JS calls into `assets/maplibre/bridge.js` (`window.stk`). Calls made before the map
/// reports `ready` are buffered (only the latest call per function is kept).
class MapBridge {
  WebViewController? _controller;
  bool _ready = false;
  final LinkedHashMap<String, String> _pending = LinkedHashMap();

  bool get isReady => _ready;

  void attach(WebViewController c) {
    _controller = c;
    _ready = false;
  }

  void detach() {
    _controller = null;
    _ready = false;
  }

  void markReady() {
    _ready = true;
    final calls = _pending.values.toList();
    _pending.clear();
    for (final js in calls) {
      _exec(js);
    }
  }

  void _call(String fn, [List<Object?> args = const []]) {
    final js = 'window.stk && window.stk.$fn(${args.map(jsonEncode).join(',')});';
    if (!_ready || _controller == null) {
      _pending.remove(fn);
      _pending[fn] = js;
      return;
    }
    _exec(js);
  }

  void _exec(String js) {
    _controller?.runJavaScript(js).catchError((Object e) => debugPrint('map js: $e'));
  }

  void setData(Map<String, dynamic> data) {
    _pending.remove('setProgress');
    _call('setData', [data]);
  }

  void setProgress(List<List<double>> walked, List<List<double>> remaining) => _call('setProgress', [walked, remaining]);
  /// [label] is shown above the user's person marker ("Вы" / "You").
  void setUser(double lat, double lon, double? accuracy, double? heading, [String? label]) =>
      _call('setUser', [lat, lon, accuracy, heading, label]);
  void clearUser() => _call('clearUser');
  void flyTo(double lon, double lat, [double? zoom]) => _call('flyTo', [lon, lat, zoom]);
  void showCursor(double lon, double lat) => _call('showCursor', [lon, lat]);
  void fitRoute() => _call('fitRoute');
  void set3D(bool on) => _call('set3D', [on]);
  void resetNorth() => _call('resetNorth');
  void setFollow(bool on) => _call('setFollow', [on]);
  void setOffline(bool offline) => _call('setOffline', [offline]);
  void resize() => _call('resize');

  /// [{id, lat, lon, label, help}] — nearby hikers who opted in.
  void setNearby(List<Map<String, Object?>> hikers) => _call('setNearby', [hikers]);

  /// Other people on the map: [{id, lat, lon, name, status: active|overdue|sos}]. Markers move smoothly.
  void setPeople(List<Map<String, Object?>> people) => _call('setPeople', [people]);
}
