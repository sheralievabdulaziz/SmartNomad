import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';

import '../data/models/route.dart';
import 'providers.dart';
import 'settings.dart';
import 'trip.dart';

/// Map fullscreen hides the bottom navigation bar.
final mapFullscreenProvider = StateProvider<bool>((ref) => false);

/// Set when the WebView reports that WebGL is unavailable → 2D fallback for this session.
final webglUnsupportedProvider = StateProvider<bool>((ref) => false);

/// Route shown on the map / tracked by the monitor: active trip route, else the selected route,
/// else the first route.
final focusRouteProvider = Provider<TrekRoute?>((ref) {
  final routes = ref.watch(routesProvider).value;
  if (routes == null || routes.routes.isEmpty) return null;
  final trip = ref.watch(tripProvider);
  final selected = ref.watch(settingsProvider.select((s) => s.selectedRouteId));
  return routes.byId(trip?.routeId ?? selected ?? -1) ?? routes.routes.first;
});
