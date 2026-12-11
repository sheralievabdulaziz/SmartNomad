import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:safe_trek_kg/app.dart';
import 'package:safe_trek_kg/data/api_client.dart';
import 'package:safe_trek_kg/data/models/route.dart';
import 'package:safe_trek_kg/data/models/user_profile.dart';
import 'package:safe_trek_kg/features/map/map_2d.dart';
import 'package:safe_trek_kg/features/map/map_data.dart';
import 'package:safe_trek_kg/router.dart';
import 'package:safe_trek_kg/services/connectivity_service.dart';
import 'package:safe_trek_kg/state/providers.dart';
import 'package:safe_trek_kg/state/route_hikers.dart';
import 'package:safe_trek_kg/state/settings.dart';
import 'package:safe_trek_kg/state/trip.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _NoNetwork implements HttpClientAdapter {
  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<List<int>>? requestStream, Future<void>? cancelFuture) =>
      Future.error(DioException.connectionError(requestOptions: options, reason: 'test: no network'));

  @override
  void close({bool force = false}) {}
}

/// Server stand-in: other hikers on the route; their positions change between polls.
class HikersApi extends ApiClient {
  HikersApi() : super(baseUrl: 'http://test.invalid', tokenGetter: () => 'jwt', dio: Dio()..httpClientAdapter = _NoNetwork());

  final calls = <(int, int?)>[];
  List<Map<String, dynamic>> hikers = [
    {'trip_id': 21, 'name': 'Айбек', 'lat': 42.556, 'lon': 74.49, 'status': 'active', 'seconds_since_ping': 4, 'group_size': 2},
  ];

  @override
  Future<List<dynamic>> routes() async => throw ApiException('test: bundled routes');

  @override
  Future<Map<String, dynamic>> register(Map<String, dynamic> body) async =>
      {'access_token': 'jwt', 'user': {'id': 1}};

  @override
  Future<Map<String, dynamic>> routeHikers(int routeId, {int? excludeTripId}) async {
    calls.add((routeId, excludeTripId));
    return {'route_id': routeId, 'hikers': hikers};
  }

  @override
  Future<Map<String, dynamic>> nearbyHikers(double lat, double lon, {double radiusKm = 10}) async => {'hikers': []};
}

Future<ProviderContainer> makeContainer(HikersApi api, {bool prefer2D = true}) async {
  SharedPreferences.setMockInitialValues({
    'language': 'ru',
    'onboardingDone': true,
    'prefer2D': prefer2D,
    'selectedRouteId': 1,
    'profile': UserProfile(name: 'Тест', phone: '+996555000333', pledgeAcceptedAt: DateTime.utc(2026)).encode(),
  });
  final p = await SharedPreferences.getInstance();
  final tmp = Directory.systemTemp.createTempSync('stk_tiles');
  return ProviderContainer(overrides: [
    sharedPrefsProvider.overrideWithValue(p),
    bootstrapProvider.overrideWithValue(BootstrapData(tileRoot: tmp)),
    connectivityProvider.overrideWith((ref) => ConnectivityService(initialOnline: true)),
    apiClientProvider.overrideWithValue(api),
  ]);
}

void main() {
  setUp(rootBundle.clear);

  testWidgets('map polls the route every 5 s and shows the other hikers who joined later', (tester) async {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 2.6;
    addTearDown(tester.view.reset);
    final api = HikersApi();
    final c = await makeContainer(api);
    await tester.pumpWidget(UncontrolledProviderScope(container: c, child: const SafeTrekApp()));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1)); // bundled routes
    expect(api.calls, isEmpty); // map not shown, no trip: no polling

    c.read(routerProvider).go('/map');
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 300));
    expect(api.calls, isNotEmpty); // polled at once when the map appeared
    expect(api.calls.last.$1, 1);
    expect(find.byKey(const Key('map_legend')), findsOneWidget);
    for (final t in ['Вы', 'Другой турист', 'Тревога SOS', 'Контрольная точка']) {
      expect(find.text(t), findsOneWidget, reason: t);
    }
    expect(find.text('Участники: 1'), findsOneWidget);

    // A second hiker joins the route and the first one presses SOS: visible after the next 5 s poll.
    final before = api.calls.length;
    api.hikers = [
      {'trip_id': 21, 'name': 'Айбек', 'lat': 42.557, 'lon': 74.491, 'status': 'sos', 'seconds_since_ping': 1},
      {'trip_id': 22, 'name': 'Аида', 'lat': 42.55, 'lon': 74.5, 'status': 'active', 'seconds_since_ping': 2},
    ];
    await tester.pump(const Duration(seconds: 5));
    await tester.pump(const Duration(milliseconds: 100));
    expect(api.calls.length, before + 1);
    expect(find.text('Участники: 2'), findsOneWidget);
    final ctl = c.read(routeHikersProvider);
    expect(ctl.hikers.map((h) => h.name), ['Айбек', 'Аида']);
    expect(ctl.hikers.first.isSos, isTrue);

    // Leaving the map (no trip in progress) stops the polling.
    c.read(routerProvider).go('/home');
    await tester.pump(const Duration(milliseconds: 300));
    final afterLeave = api.calls.length;
    await tester.pump(const Duration(seconds: 11));
    expect(api.calls.length, afterLeave);

    await tester.pumpWidget(const SizedBox());
    c.dispose();
  });

  testWidgets('active trip lists the people on the route and polls while the trip runs', (tester) async {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 2.6;
    addTearDown(tester.view.reset);
    final api = HikersApi();
    final c = await makeContainer(api);
    await tester.pumpWidget(UncontrolledProviderScope(container: c, child: const SafeTrekApp()));
    await tester.pump(const Duration(milliseconds: 300));
    final routes = await c.read(routesProvider.future);
    await c.read(tripProvider.notifier).create(
          route: routes.routes.firstWhere((r) => r.id == 1),
          expectedReturn: DateTime.now().add(const Duration(hours: 5)),
          startNow: true,
        );
    c.read(routerProvider).push('/trip');
    await tester.pump(const Duration(milliseconds: 500));
    final before = api.calls.length;
    await tester.pump(const Duration(seconds: 5)); // trip in progress: polled even without the map
    await tester.pump(const Duration(milliseconds: 100));
    expect(api.calls.length, greaterThan(before));

    await tester.scrollUntilVisible(find.byKey(const Key('trip_route_people')), 200, scrollable: find.byType(Scrollable).first);
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byKey(const Key('route_hiker_21')), findsOneWidget);
    expect(find.text('Айбек'), findsOneWidget);
    await tester.tap(find.byKey(const Key('route_hiker_21')));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 300));
    // Opens the map, which flies to that hiker and consumes the focus request.
    expect(c.read(routerProvider).routeInformationProvider.value.uri.path, '/map');
    expect(c.read(routeHikersProvider).focusTripId, isNull);

    await tester.pumpWidget(const SizedBox());
    c.dispose();
  });

  test('2D map: hikers glide to each new ping instead of jumping', () {
    final g = MarkerGlide();
    expect(g.retarget({21: (42.50, 74.50)}, 1), isFalse); // first appearance: drawn in place
    expect(g.at(21, 0), (42.50, 74.50));

    expect(g.retarget({21: (42.51, 74.52), MarkerGlide.me: (42.4, 74.4)}, 1), isTrue);
    expect(g.at(21, 0), (42.50, 74.50)); // starts where it was drawn
    final mid = g.at(21, 0.5)!;
    expect(mid.$1, inExclusiveRange(42.50, 42.51));
    expect(mid.$2, inExclusiveRange(74.50, 74.52));
    expect(g.at(21, 1), (42.51, 74.52));
    expect(g.at(MarkerGlide.me, 0), (42.4, 74.4)); // new marker: no glide from nowhere

    // Same positions again (5 s poll without movement): the running glide is not restarted.
    expect(g.retarget({21: (42.51, 74.52), MarkerGlide.me: (42.4, 74.4)}, 0.3), isFalse);

    // A new ping mid-glide continues from the current on-screen position — no snap back.
    final now = g.at(21, 0.4)!;
    expect(g.retarget({21: (42.52, 74.53), MarkerGlide.me: (42.4, 74.4)}, 0.4), isTrue);
    expect(g.at(21, 0), now);
    expect(g.at(21, 1), (42.52, 74.53));

    // A jump to another area (> 0.5°) teleports.
    g.retarget({21: (41.0, 75.5)}, 1);
    expect(g.at(21, 0), (41.0, 75.5));
    expect(g.at(MarkerGlide.me, 0), isNull);
  });

  test('checkpoints go to the map as small numbered stages, hikers parse status', () {
    final seed = File('assets/data/routes_seed.json').readAsStringSync();
    final routes = (jsonDecodeMap(seed)['routes'] as List).cast<Map>();
    final r = TrekRoute(routes.first.cast<String, dynamic>());
    final data = buildMapData(r, 'ru', markerLabels: const {});
    final cps = (data['checkpoints'] as List).cast<Map>();
    expect(cps, hasLength(r.checkpoints.length));
    expect(cps.map((c) => c['n']), [for (var i = 1; i <= cps.length; i++) i]);
    expect(cps.first['label'], startsWith('1. '));

    final h = RouteHiker.fromJson({'trip_id': 5, 'name': 'Bek', 'lat': 42.5, 'lon': 74.5, 'status': 'weird', 'seconds_since_ping': 7});
    expect(h.status, 'active');
    expect(RouteHiker.fromJson({'trip_id': 6, 'name': 'S', 'lat': 1, 'lon': 2, 'status': 'sos'}).isSos, isTrue);
  });
}

Map<String, dynamic> jsonDecodeMap(String s) => (const JsonDecoder().convert(s) as Map).cast<String, dynamic>();
