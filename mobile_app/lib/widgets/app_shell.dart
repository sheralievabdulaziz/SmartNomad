import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../core/l10n.dart';
import '../core/theme.dart';
import '../state/profile.dart';
import '../state/providers.dart';
import '../state/route_hikers.dart';
import '../state/settings.dart';
import '../state/trip.dart';
import '../state/ui.dart';
import 'common.dart';

/// Bottom navigation (Home · Explore · Map · AI Assistant · Profile) + global status banners.
/// Also keeps the trip monitor, GPS source and queue sync running app-wide.
class AppShell extends ConsumerStatefulWidget {
  const AppShell({super.key, required this.shell});
  final StatefulNavigationShell shell;

  @override
  ConsumerState<AppShell> createState() => _AppShellState();
}

class _AppShellState extends ConsumerState<AppShell> {
  Timer? _syncTimer;

  @override
  void initState() {
    super.initState();
    // Periodic retry (backoff decides what is actually due).
    _syncTimer = Timer.periodic(const Duration(seconds: 30), (_) => ref.read(actionQueueProvider).flush());
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final n = ref.read(notificationsProvider);
      await n.requestPermission();
      if (!mounted) return;
      // Passwordless upsert: signs in (or pushes profile changes) in the background on every start.
      if (ref.read(isOnlineProvider)) await ref.read(profileProvider.notifier).syncAccount();
      ref.read(actionQueueProvider).flush(force: true);
      _syncLocation();
    });
  }

  @override
  void dispose() {
    _syncTimer?.cancel();
    super.dispose();
  }

  void _syncLocation() {
    final s = ref.read(settingsProvider);
    final trip = ref.read(tripProvider);
    ref.read(tripMonitorProvider).syncSource(
          demo: s.demoGps,
          speed: s.demoSpeed,
          deviation: s.demoDeviation,
          tripActive: trip?.isActive == true,
        );
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    // Live positions of the route's other hikers: polled every 5 s while the map is shown or a trip runs.
    ref.read(routeHikersProvider);
    final monitor = ref.watch(tripMonitorProvider);
    monitor.setStrings(
      () => (l.mapOffRouteTitle, l.mapOffRouteBody(0).replaceFirst('0', '{m}')),
      () => (l.notifReturnSoonTitle, l.notifReturnSoonBody, l.notifOverdueTitle),
    );
    final route = ref.watch(focusRouteProvider);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      monitor.setRoute(route);
      if (ref.read(settingsProvider).demoGps) _syncLocation();
    });
    ref.listen(settingsProvider.select((s) => (s.demoGps, s.demoDeviation, s.demoSpeed)), (_, _) => _syncLocation());
    ref.listen(tripProvider.select((t) => t?.isActive), (_, _) => _syncLocation());
    ref.listen(isOnlineProvider, (prev, online) {
      if (online && prev == false && !ref.read(authStoreProvider).hasToken) {
        ref.read(profileProvider.notifier).syncAccount().then((_) => ref.read(actionQueueProvider).flush(force: true));
      }
    });

    final demo = ref.watch(settingsProvider.select((s) => s.demoGps));
    final trip = ref.watch(tripProvider);
    final fullscreen = ref.watch(mapFullscreenProvider);
    final index = widget.shell.currentIndex;

    return Scaffold(
      body: Column(children: [
        if (demo)
          SafeArea(
            bottom: false,
            child: InfoBanner(text: l.demoGpsToggle, color: StkColors.warning, icon: Icons.smart_toy),
          ),
        Expanded(
          child: MediaQuery.removePadding(context: context, removeTop: demo, child: widget.shell),
        ),
        if (trip != null && trip.isOpen && index != 0 && !fullscreen)
          Material(
            color: StkColors.primary,
            child: InkWell(
              onTap: () => context.push('/trip'),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                child: Row(children: [
                  const Icon(Icons.timer, color: Colors.white),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '${l.homeActiveTrip}: ${formatDuration(trip.timeLeft(DateTime.now()))}',
                      style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700),
                    ),
                  ),
                  const Icon(Icons.chevron_right, color: Colors.white),
                ]),
              ),
            ),
          ),
      ]),
      bottomNavigationBar: fullscreen
          ? null
          : NavigationBar(
              selectedIndex: index,
              onDestinationSelected: (i) {
                // Opening the Profile tab re-reads the Telegram links (the screen stays alive between tabs).
                if (i == 4 && i != index) unawaited(ref.read(profileProvider.notifier).refreshFromServer());
                widget.shell.goBranch(i, initialLocation: i == index);
              },
              destinations: [
                NavigationDestination(icon: const Icon(Icons.home_outlined), selectedIcon: const Icon(Icons.home), label: l.navHome),
                NavigationDestination(icon: const Icon(Icons.explore_outlined), selectedIcon: const Icon(Icons.explore), label: l.navExplore),
                NavigationDestination(icon: const Icon(Icons.terrain_outlined), selectedIcon: const Icon(Icons.terrain), label: l.navMap),
                NavigationDestination(
                    icon: const Icon(Icons.smart_toy_outlined), selectedIcon: const Icon(Icons.smart_toy), label: l.navAssistant),
                NavigationDestination(icon: const Icon(Icons.person_outline), selectedIcon: const Icon(Icons.person), label: l.navProfile),
              ],
            ),
    );
  }
}
