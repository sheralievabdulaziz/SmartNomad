import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';

/// Tracks whether the device has any network interface. The action queue flushes when it flips
/// to online. (A captive portal or dead uplink still counts as "online" — the queue then simply
/// retries with backoff.)
class ConnectivityService extends ChangeNotifier {
  ConnectivityService({Connectivity? connectivity, bool initialOnline = true})
      : _connectivity = connectivity,
        _online = initialOnline;

  final Connectivity? _connectivity;
  StreamSubscription<List<ConnectivityResult>>? _sub;
  bool _online;
  bool _forcedOffline = false;

  bool get isOnline => _online && !_forcedOffline;

  /// Debug/demo switch: behave as if in airplane mode.
  bool get forcedOffline => _forcedOffline;
  set forcedOffline(bool v) {
    _forcedOffline = v;
    notifyListeners();
  }

  Future<void> start() async {
    final c = _connectivity;
    if (c == null) return;
    try {
      _apply(await c.checkConnectivity());
    } catch (_) {/* plugin unavailable (tests) */}
    _sub = c.onConnectivityChanged.listen(_apply, onError: (_) {});
  }

  void _apply(List<ConnectivityResult> r) {
    final online = r.any((e) => e != ConnectivityResult.none);
    if (online != _online) {
      _online = online;
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }
}
