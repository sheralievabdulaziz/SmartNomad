import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'features/assistant/assistant_screen.dart';
import 'features/explore/explore_screen.dart';
import 'features/explore/route_detail_screen.dart';
import 'features/home/home_screen.dart';
import 'features/map/map_screen.dart';
import 'features/offline/offline_maps_screen.dart';
import 'features/onboarding/onboarding_screen.dart';
import 'features/onboarding/pledge_screen.dart';
import 'features/profile/profile_screen.dart';
import 'features/trip/active_trip_screen.dart';
import 'features/trip/plan_trip_screen.dart';
import 'features/trip/queue_screen.dart';
import 'state/settings.dart';
import 'widgets/app_shell.dart';

final _rootKey = GlobalKey<NavigatorState>();

final routerProvider = Provider<GoRouter>((ref) {
  final refresh = ValueNotifier<int>(0);
  ref.listen(settingsProvider.select((s) => s.onboardingDone), (_, _) => refresh.value++);
  ref.onDispose(refresh.dispose);

  return GoRouter(
    navigatorKey: _rootKey,
    initialLocation: '/home',
    refreshListenable: refresh,
    redirect: (context, state) {
      final done = ref.read(settingsProvider).onboardingDone;
      final atOnboarding = state.matchedLocation == '/onboarding';
      if (!done && !atOnboarding) return '/onboarding';
      if (done && atOnboarding) return '/home';
      return null;
    },
    routes: [
      GoRoute(path: '/onboarding', builder: (_, _) => const OnboardingScreen()),
      GoRoute(
        path: '/pledge',
        parentNavigatorKey: _rootKey,
        builder: (_, s) => PledgeScreen(next: s.uri.queryParameters['next']),
      ),
      GoRoute(
        path: '/plan/:routeId',
        parentNavigatorKey: _rootKey,
        builder: (_, s) => PlanTripScreen(routeId: int.parse(s.pathParameters['routeId']!)),
      ),
      GoRoute(path: '/trip', parentNavigatorKey: _rootKey, builder: (_, _) => const ActiveTripScreen()),
      GoRoute(path: '/queue', parentNavigatorKey: _rootKey, builder: (_, _) => const QueueScreen()),
      GoRoute(
        path: '/offline',
        parentNavigatorKey: _rootKey,
        builder: (_, s) => OfflineMapsScreen(highlightRouteId: int.tryParse(s.uri.queryParameters['route'] ?? '')),
      ),
      GoRoute(
        path: '/profile/edit',
        parentNavigatorKey: _rootKey,
        builder: (_, _) => const OnboardingScreen(editing: true),
      ),
      StatefulShellRoute.indexedStack(
        builder: (_, _, shell) => AppShell(shell: shell),
        branches: [
          StatefulShellBranch(routes: [GoRoute(path: '/home', builder: (_, _) => const HomeScreen())]),
          StatefulShellBranch(routes: [
            GoRoute(
              path: '/explore',
              builder: (_, _) => const ExploreScreen(),
              routes: [
                GoRoute(
                  path: 'route/:id',
                  builder: (_, s) => RouteDetailScreen(routeId: int.parse(s.pathParameters['id']!)),
                ),
              ],
            ),
          ]),
          StatefulShellBranch(routes: [GoRoute(path: '/map', builder: (_, _) => const MapScreen())]),
          StatefulShellBranch(routes: [GoRoute(path: '/assistant', builder: (_, _) => const AssistantScreen())]),
          StatefulShellBranch(routes: [GoRoute(path: '/profile', builder: (_, _) => const ProfileScreen())]),
        ],
      ),
    ],
  );
});
