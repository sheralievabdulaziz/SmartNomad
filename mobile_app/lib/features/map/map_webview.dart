import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../../core/l10n.dart';
import '../../state/providers.dart';
import 'map_bridge.dart';

/// Realistic 3D satellite map: MapLibre GL JS (bundled asset) in a WebView, served by the in-app
/// loopback server so it also works in airplane mode.
class MapWebView extends ConsumerStatefulWidget {
  const MapWebView({
    super.key,
    required this.bridge,
    required this.onReady,
    required this.onUnsupported,
    this.onUserPan,
    this.onCamera,
    this.onNearbyTap,
    this.start3D = true,
  });

  final MapBridge bridge;
  final VoidCallback onReady;
  final VoidCallback onUnsupported;
  final VoidCallback? onUserPan;
  final ValueChanged<double>? onCamera; // bearing
  final ValueChanged<int>? onNearbyTap; // trip id of a person tapped on the map (route hiker or nearby)
  final bool start3D;

  @override
  ConsumerState<MapWebView> createState() => _MapWebViewState();
}

class _MapWebViewState extends ConsumerState<MapWebView> {
  WebViewController? _controller;
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _init();
  }

  Future<void> _init() async {
    final server = ref.read(tileServerProvider);
    try {
      await server.start();
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
      widget.onUnsupported();
      return;
    }
    final online = ref.read(connectivityProvider).isOnline;
    final c = WebViewController();
    try {
      await c.setJavaScriptMode(JavaScriptMode.unrestricted);
      await c.setBackgroundColor(const Color(0xFF1D2B24));
      await c.addJavaScriptChannel('SafeTrek', onMessageReceived: _onMessage);
      await c.setNavigationDelegate(NavigationDelegate(
        onNavigationRequest: (req) =>
            req.url.startsWith(server.baseUrl) ? NavigationDecision.navigate : NavigationDecision.prevent,
        onWebResourceError: (e) {
          if (e.isForMainFrame ?? false) widget.onUnsupported();
        },
      ));
      await c.loadRequest(
        Uri.parse('${server.baseUrl}/map/map.html?offline=${online ? 0 : 1}&mode=${widget.start3D ? '3d' : '2d'}'),
      );
    } catch (e) {
      debugPrint('WebView init failed: $e');
      widget.onUnsupported();
      return;
    }
    widget.bridge.attach(c);
    if (mounted) setState(() => _controller = c);
  }

  void _onMessage(JavaScriptMessage m) {
    Map<String, dynamic> msg;
    try {
      msg = (jsonDecode(m.message) as Map).cast<String, dynamic>();
    } catch (_) {
      return;
    }
    switch (msg['type']) {
      case 'ready':
        widget.bridge.markReady();
        if (mounted) setState(() => _loading = false);
        widget.onReady();
      case 'webgl_unsupported':
        widget.onUnsupported();
      case 'user_pan':
        widget.onUserPan?.call();
      case 'camera':
        widget.onCamera?.call((msg['bearing'] as num?)?.toDouble() ?? 0);
      case 'nearby' || 'person':
        final id = (msg['id'] as num?)?.toInt();
        if (id != null) widget.onNearbyTap?.call(id);
      case 'error':
        debugPrint('map: ${msg['message']}');
    }
  }

  @override
  void dispose() {
    widget.bridge.detach();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = _controller;
    return Stack(fit: StackFit.expand, children: [
      if (c != null)
        WebViewWidget(
          controller: c,
          gestureRecognizers: const {Factory<OneSequenceGestureRecognizer>(EagerGestureRecognizer.new)},
        ),
      if (_loading)
        ColoredBox(
          color: const Color(0xFF1D2B24),
          child: Center(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              const CircularProgressIndicator(color: Colors.white),
              const SizedBox(height: 12),
              Text(_error ?? context.l10n.mapLoading, style: const TextStyle(color: Colors.white)),
            ]),
          ),
        ),
    ]);
  }
}
