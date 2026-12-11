import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/geo.dart';
import '../../core/l10n.dart';
import '../../core/theme.dart';
import '../../data/models/route.dart';
import '../../services/location_service.dart';
import '../../state/nearby.dart';
import '../../state/providers.dart';
import '../../state/settings.dart';
import '../../state/trip.dart';
import '../../state/ui.dart';
import '../../widgets/common.dart';
import '../../widgets/elevation_chart.dart';
import 'map_2d.dart';
import 'map_bridge.dart';
import 'map_data.dart';
import 'map_webview.dart';

class MapScreen extends ConsumerStatefulWidget {
  const MapScreen({super.key});

  @override
  ConsumerState<MapScreen> createState() => _MapScreenState();
}

class _MapScreenState extends ConsumerState<MapScreen> {
  final _bridge = MapBridge();
  bool _is3D = true;
  bool _follow = false;
  double _bearing = 0;
  int? _routeIdOnMap;
  Map<String, dynamic>? _data;
  GeoPoint? _cursor;
  double? _cursorKm;

  Map<String, String> _markerLabels(BuildContext context) => {
        'start': context.l10n.markerStart,
        'finish': context.l10n.markerFinish,
        'water': context.l10n.markerWater,
        'camp': context.l10n.markerCamp,
        'danger': context.l10n.markerDanger,
        'viewpoint': context.l10n.markerViewpoint,
      };

  void _pushRoute(TrekRoute route) {
    if (_routeIdOnMap == route.id && _data != null) return;
    _routeIdOnMap = route.id;
    _data = buildMapData(route, context.contentLang, markerLabels: _markerLabels(context));
    _cursor = null;
    _cursorKm = null;
    _bridge.setData(_data!);
    final fix = ref.read(locationProvider).fix;
    if (fix != null) _pushFix(fix);
  }

  void _pushFix(LocationFix fix) {
    _bridge.setUser(fix.lat, fix.lon, fix.accuracy, fix.heading);
    final monitor = ref.read(tripMonitorProvider);
    final along = monitor.alongM;
    final line = monitor.line;
    final tracking = ref.read(tripProvider)?.isActive == true || ref.read(settingsProvider).demoGps;
    if (line != null && along != null && tracking && monitor.offRouteM == null) {
      final (walked, rest) = line.splitAt(along);
      _bridge.setProgress(walked, rest);
    }
  }

  void _myLocation() {
    final fix = ref.read(locationProvider).fix;
    if (fix == null) {
      ref.read(locationProvider).ensurePermission().then((p) {
        if (!mounted) return;
        if (p != LocationPermissionState.granted) showSnack(context, context.l10n.permLocationDenied);
      });
      return;
    }
    _bridge.flyTo(fix.lon, fix.lat, 15);
  }

  void _onChartSelect(TrekRoute route, double km) {
    final line = route.line;
    if (line.isEmpty) return;
    final p = line.pointAt(km * 1000);
    setState(() {
      _cursor = p;
      _cursorKm = km;
    });
    _bridge.showCursor(p.lon, p.lat);
  }

  void _pushNearby(List<NearbyHiker> hikers) {
    _bridge.setNearby([
      for (final h in hikers)
        {
          'id': h.tripId,
          'lat': h.lat,
          'lon': h.lon,
          'label': '${h.name} · ${context.l10n.nearbyDistance(h.distanceKm.toStringAsFixed(1))}',
          'help': h.needsHelp,
        },
    ]);
  }

  Future<void> _showNearby({int? focusTripId}) async {
    final l = context.l10n;
    final c = ref.read(nearbyProvider);
    if (c.hikers.isEmpty) c.refresh();
    var list = c.hikers;
    if (focusTripId != null) {
      list = [...list.where((h) => h.tripId == focusTripId), ...list.where((h) => h.tripId != focusTripId)];
    }
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(ctx).height * 0.7),
          child: ListView(shrinkWrap: true, padding: const EdgeInsets.fromLTRB(12, 0, 12, 12), children: [
            Text('${l.nearbyTitle} · ${list.length}', style: Theme.of(ctx).textTheme.titleLarge),
            const SizedBox(height: 4),
            Text(l.tripShareNearbyBody, style: Theme.of(ctx).textTheme.bodySmall),
            if (c.needsAccount) InfoBanner(text: l.nearbyNeedsAccount, color: StkColors.warning, icon: Icons.person_outline),
            if (list.isEmpty && !c.needsAccount) Padding(padding: const EdgeInsets.all(16), child: Text(l.nearbyEmpty)),
            for (final h in list)
              Card(
                color: h.needsHelp ? StkColors.emergency.withValues(alpha: 0.1) : null,
                child: ListTile(
                  leading: CircleAvatar(
                    backgroundColor: h.needsHelp ? StkColors.emergency : const Color(0xFF7C3AED),
                    child: const Text('🥾'),
                  ),
                  title: Text('${h.name} · 👥${h.groupSize}', style: const TextStyle(fontWeight: FontWeight.w800)),
                  subtitle: Text([
                    l.nearbyDistance(h.distanceKm.toStringAsFixed(1)),
                    if (h.routeName.isNotEmpty) h.routeName,
                    if (h.needsHelp) l.nearbyNeedsHelp,
                  ].join(' · ')),
                  onTap: () {
                    Navigator.pop(ctx);
                    _bridge.flyTo(h.lon, h.lat, 15);
                  },
                  trailing: h.telegramUri == null
                      ? null
                      : FilledButton.tonalIcon(
                          onPressed: () => launchUrl(h.telegramUri!, mode: LaunchMode.externalApplication),
                          icon: const Icon(Icons.telegram),
                          label: Text(l.nearbyWriteTelegram),
                        ),
                ),
              ),
          ]),
        ),
      ),
    );
  }

  Future<void> _pickRoute() async {
    final routes = ref.read(routesProvider).value?.routes ?? const [];
    final lang = context.contentLang;
    final id = await showModalBottomSheet<int>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: ListView(shrinkWrap: true, children: [
          for (final r in routes)
            ListTile(
              leading: DifficultyChip(r.difficulty),
              title: Text(r.name(lang)),
              subtitle: Text('${r.maxAltitudeM} m · ${r.distanceKm} km'),
              onTap: () => Navigator.pop(ctx, r.id),
            ),
        ]),
      ),
    );
    if (id != null) ref.read(settingsProvider.notifier).selectRoute(id);
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final route = ref.watch(focusRouteProvider);
    final fullscreen = ref.watch(mapFullscreenProvider);
    final prefer2D = ref.watch(settingsProvider.select((s) => s.prefer2D));
    final unsupported = ref.watch(webglUnsupportedProvider);
    final use2D = prefer2D || unsupported;
    final fix = ref.watch(locationProvider.select((s) => s.fix));
    final monitor = ref.watch(tripMonitorProvider);
    final online = ref.watch(isOnlineProvider);
    final nearby = ref.watch(nearbyProvider);

    ref.listen(nearbyProvider.select((c) => c.hikers), (_, hikers) => _pushNearby(hikers));
    ref.listen(locationProvider.select((s) => s.fix), (_, f) {
      if (f != null) _pushFix(f);
    });
    ref.listen(isOnlineProvider, (_, on) => _bridge.setOffline(!on));

    if (route != null && (_routeIdOnMap != route.id || _data == null)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(() => _pushRoute(route));
      });
    }

    final offRoute = monitor.offRouteM;
    final walked = (monitor.line != null && monitor.alongM != null && offRoute == null &&
            (ref.watch(tripProvider)?.isActive == true || ref.watch(settingsProvider).demoGps))
        ? monitor.line!.splitAt(monitor.alongM!).$1
        : null;

    final map = use2D
        ? Map2D(data: _data, fix: fix, walked: walked, cursor: _cursor)
        : MapWebView(
            bridge: _bridge,
            start3D: _is3D,
            onReady: () {},
            onUnsupported: () {
              ref.read(webglUnsupportedProvider.notifier).state = true;
              if (mounted) showSnack(context, l.mapWebglUnsupported);
            },
            onUserPan: () => setState(() => _follow = false),
            onCamera: (b) {
              if ((b - _bearing).abs() > 2 && mounted) setState(() => _bearing = b);
            },
            onNearbyTap: (id) => _showNearby(focusTripId: id),
          );

    return Scaffold(
      appBar: fullscreen
          ? null
          : AppBar(
              title: Text(route?.name(context.contentLang) ?? l.navMap, overflow: TextOverflow.ellipsis),
              actions: [
                IconButton(tooltip: l.mapSelectRoute, icon: const Icon(Icons.alt_route), onPressed: _pickRoute),
                IconButton(
                  tooltip: use2D ? l.mapUse3D : l.mapUse2D,
                  icon: Icon(use2D ? Icons.terrain : Icons.map_outlined),
                  onPressed: () {
                    if (unsupported && use2D) {
                      showSnack(context, l.mapWebglUnsupported);
                      return;
                    }
                    _data = null;
                    _routeIdOnMap = null;
                    ref.read(settingsProvider.notifier).setPrefer2D(!prefer2D);
                  },
                ),
                IconButton(
                  tooltip: l.homeOfflineMaps,
                  icon: const Icon(Icons.download_for_offline_outlined),
                  onPressed: () => context.push('/offline'),
                ),
              ],
            ),
      body: Column(children: [
        if (offRoute != null)
          InfoBanner(
            color: StkColors.emergency,
            icon: Icons.wrong_location,
            text: '${l.mapOffRouteTitle} ${l.mapOffRouteBody(offRoute.round())}',
          ),
        Expanded(
          child: Stack(children: [
            Positioned.fill(child: route == null ? const Center(child: CircularProgressIndicator()) : map),
            // Legend + GPS status (top-left)
            Positioned(
              left: 8,
              top: 8,
              child: _Glass(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  _legend(StkColors.accent, l.mapLegendPlanned),
                  _legend(StkColors.success, l.mapLegendDone),
                  _legend(StkColors.emergency, l.mapLegendDanger),
                  const SizedBox(height: 4),
                  Row(mainAxisSize: MainAxisSize.min, children: [
                    Icon(fix == null ? Icons.gps_off : Icons.gps_fixed,
                        size: 14, color: fix == null ? StkColors.warning : StkColors.success),
                    const SizedBox(width: 4),
                    Text(fix?.accuracy != null ? l.mapGpsAccuracy(fix!.accuracy!.round()) : l.mapNoGps,
                        style: const TextStyle(color: Colors.white, fontSize: 11)),
                  ]),
                  if (!online)
                    Text('${l.commonOffline} · ${l.mapOfflineTiles}',
                        style: const TextStyle(color: StkColors.warning, fontSize: 11, fontWeight: FontWeight.w700)),
                ]),
              ),
            ),
            // Nearby hikers (top-right)
            Positioned(
              right: 8,
              top: 8,
              child: Material(
                color: nearby.hikers.any((h) => h.needsHelp) ? StkColors.emergency : const Color(0xFF7C3AED),
                borderRadius: BorderRadius.circular(20),
                elevation: 3,
                child: InkWell(
                  key: const Key('map_nearby'),
                  borderRadius: BorderRadius.circular(20),
                  onTap: _showNearby,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                      const Icon(Icons.groups, color: Colors.white, size: 20),
                      const SizedBox(width: 6),
                      Text('${l.nearbyTitle}: ${nearby.hikers.length}',
                          style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800)),
                    ]),
                  ),
                ),
              ),
            ),
            // Controls (right, reachable with one thumb)
            Positioned(
              right: 8,
              bottom: 12,
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                _MapButton(
                  tooltip: fullscreen ? l.mapExitFullscreen : l.mapFullscreen,
                  icon: fullscreen ? Icons.fullscreen_exit : Icons.fullscreen,
                  onTap: () {
                    ref.read(mapFullscreenProvider.notifier).state = !fullscreen;
                    Future.delayed(const Duration(milliseconds: 300), _bridge.resize);
                  },
                ),
                if (!use2D) ...[
                  _MapButton(
                    tooltip: l.mapResetNorth,
                    onTap: _bridge.resetNorth,
                    child: Transform.rotate(
                      angle: -_bearing * 3.14159265 / 180,
                      child: const Icon(Icons.navigation, color: StkColors.emergency),
                    ),
                  ),
                  _MapButton(
                    tooltip: _is3D ? l.map2D : l.map3D,
                    onTap: () {
                      setState(() => _is3D = !_is3D);
                      _bridge.set3D(_is3D);
                    },
                    child: Text(_is3D ? l.map2D : l.map3D, style: const TextStyle(fontWeight: FontWeight.w900)),
                  ),
                  _MapButton(
                    tooltip: l.mapFollowMe,
                    icon: _follow ? Icons.navigation : Icons.navigation_outlined,
                    active: _follow,
                    onTap: () {
                      setState(() => _follow = !_follow);
                      _bridge.setFollow(_follow);
                    },
                  ),
                ],
                _MapButton(tooltip: l.mapMyLocation, icon: Icons.my_location, onTap: _myLocation, large: true),
              ]),
            ),
          ]),
        ),
        if (!fullscreen && route != null) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 6, 16, 0),
            child: Row(children: [
              Expanded(child: Text(l.mapElevationProfile, style: Theme.of(context).textTheme.labelMedium)),
              if (monitor.remainingM != null)
                Text('${l.tripRemaining}: ${formatDistance(context, monitor.remainingM!)}',
                    style: const TextStyle(fontWeight: FontWeight.w700)),
            ]),
          ),
          ElevationChart(
            profile: route.elevationProfile,
            height: 120,
            markerKm: _cursorKm ?? (monitor.alongM == null ? null : monitor.alongM! / 1000),
            onSelect: (km) => _onChartSelect(route, km),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 4),
            child: Text(l.mapAttribution, style: const TextStyle(fontSize: 9), textAlign: TextAlign.center),
          ),
        ],
      ]),
    );
  }

  Widget _legend(Color c, String text) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 1),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Container(width: 18, height: 4, color: c),
          const SizedBox(width: 6),
          Text(text, style: const TextStyle(color: Colors.white, fontSize: 11)),
        ]),
      );
}

class _Glass extends StatelessWidget {
  const _Glass({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(8),
        decoration: BoxDecoration(color: StkColors.dark.withValues(alpha: 0.72), borderRadius: BorderRadius.circular(12)),
        child: child,
      );
}

class _MapButton extends StatelessWidget {
  const _MapButton({required this.tooltip, required this.onTap, this.icon, this.child, this.active = false, this.large = false});
  final String tooltip;
  final VoidCallback onTap;
  final IconData? icon;
  final Widget? child;
  final bool active;
  final bool large;

  @override
  Widget build(BuildContext context) {
    final size = large ? 60.0 : 48.0;
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Tooltip(
        message: tooltip,
        child: Material(
          color: active ? StkColors.accent : Colors.white,
          shape: const CircleBorder(),
          elevation: 3,
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: onTap,
            child: SizedBox(
              width: size,
              height: size,
              child: Center(
                child: child ?? Icon(icon, color: StkColors.primary, size: large ? 30 : 24, semanticLabel: tooltip),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
