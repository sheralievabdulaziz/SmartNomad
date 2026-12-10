import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:safe_trek_kg/app.dart';
import 'package:safe_trek_kg/data/models/queued_action.dart';
import 'package:safe_trek_kg/data/models/user_profile.dart';
import 'package:safe_trek_kg/router.dart';
import 'package:safe_trek_kg/services/connectivity_service.dart';
import 'package:safe_trek_kg/state/profile.dart';
import 'package:safe_trek_kg/state/providers.dart';
import 'package:safe_trek_kg/state/settings.dart';
import 'package:safe_trek_kg/state/trip.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<ProviderContainer> makeContainer(Map<String, Object> prefs) async {
  SharedPreferences.setMockInitialValues(prefs);
  final p = await SharedPreferences.getInstance();
  final tmp = Directory.systemTemp.createTempSync('stk_tiles');
  return ProviderContainer(overrides: [
    sharedPrefsProvider.overrideWithValue(p),
    bootstrapProvider.overrideWithValue(BootstrapData(tileRoot: tmp)),
    // Airplane mode: everything must work without a server.
    connectivityProvider.overrideWith((ref) => ConnectivityService(initialOnline: false)),
  ]);
}

Future<void> pumpApp(WidgetTester tester, ProviderContainer c) async {
  tester.view.physicalSize = const Size(1080, 2340);
  tester.view.devicePixelRatio = 2.6;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(UncontrolledProviderScope(container: c, child: const SafeTrekApp()));
  await tester.pump();
}

/// Unmount so that providers/timers are disposed before the test ends.
Future<void> unmount(WidgetTester tester, ProviderContainer c) async {
  await tester.pumpWidget(const SizedBox());
  c.dispose();
}

void main() {
  // rootBundle caches asset futures; a future created in a previous test's fake-async zone never
  // completes in the next test, so start every test with an empty cache.
  setUp(rootBundle.clear);

  testWidgets('onboarding in Russian → pledge → badge → home (offline)', (tester) async {
    final c = await makeContainer({});
    await pumpApp(tester, c);

    // Language picker with the three languages
    expect(find.text('Кыргызча'), findsOneWidget);
    expect(find.text('Русский'), findsOneWidget);
    expect(find.text('English'), findsOneWidget);
    await tester.tap(find.byKey(const Key('lang_ru')));
    await tester.pumpAndSettle();
    expect(find.text('Выберите язык'), findsOneWidget);

    await tester.tap(find.byKey(const Key('onb_next')));
    await tester.pumpAndSettle();
    expect(find.text('О вас'), findsOneWidget);

    // Validation
    await tester.tap(find.byKey(const Key('onb_next')));
    await tester.pumpAndSettle();
    expect(find.text('Обязательное поле'), findsNWidgets(2));

    await tester.enterText(find.byKey(const Key('onb_name')), 'Aida Sydykova');
    await tester.enterText(find.byKey(const Key('onb_phone')), '+996 555 000 111');
    await tester.tap(find.byKey(const Key('onb_next')));
    await tester.pumpAndSettle();
    expect(find.text('Опыт в горах'), findsOneWidget);
    await tester.tap(find.text('Опытный'));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('onb_next'))); // → contact
    await tester.pumpAndSettle();
    expect(find.text('Контакт близкого'), findsOneWidget);
    await tester.tap(find.byKey(const Key('onb_next'))); // → medical
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('onb_next'))); // finish → pledge
    await tester.pumpAndSettle();

    expect(find.text('Клятва ответственного туриста'), findsOneWidget);
    final accept = find.byKey(const Key('pledge_accept'));
    await tester.scrollUntilVisible(accept, 100, scrollable: find.byType(Scrollable).first);
    expect(tester.widget<ButtonStyleButton>(accept).onPressed, isNull);
    for (var i = 0; i < 6; i++) {
      await tester.scrollUntilVisible(find.byKey(Key('pledge_$i')), 100, scrollable: find.byType(Scrollable).first);
      await tester.tap(find.byKey(Key('pledge_$i')));
      await tester.pump();
    }
    await tester.scrollUntilVisible(accept, 100, scrollable: find.byType(Scrollable).first);
    await tester.tap(accept);
    await tester.pumpAndSettle();
    expect(find.text('Бейдж получен!'), findsOneWidget);
    expect(find.text('Responsible Traveler — Kyrgyzstan'), findsWidgets);
    await tester.tap(find.descendant(of: find.byType(AlertDialog), matching: find.text('Далее')));
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump(const Duration(milliseconds: 500));

    expect(find.text('Здравствуйте, Aida!'), findsOneWidget);
    expect(find.text('Маршруты'), findsWidgets); // bottom navigation
    final profile = c.read(profileProvider);
    expect(profile?.experience, 'experienced');
    expect(profile?.pledgeAccepted, isTrue);
    expect(c.read(settingsProvider).onboardingDone, isTrue);
    await unmount(tester, c);
  });

  testWidgets('SOS in airplane mode is saved offline and offers the SMS fallback', (tester) async {
    final c = await makeContainer({
      'language': 'en',
      'onboardingDone': true,
      'profile': UserProfile(name: 'Tester', phone: '+996555000222', contactPhone: '+996700000001', pledgeAcceptedAt: DateTime.utc(2026))
          .encode(),
    });
    await pumpApp(tester, c);
    await tester.pump(const Duration(milliseconds: 300));
    final routes = await c.read(routesProvider.future);
    expect(routes.routes, hasLength(4)); // bundled seed, no server

    await c.read(tripProvider.notifier).create(
          route: routes.routes.first,
          expectedReturn: DateTime.now().add(const Duration(hours: 5)),
          startNow: true,
        );
    c.read(routerProvider).push('/trip');
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump(const Duration(milliseconds: 500));

    expect(find.byKey(const Key('trip_countdown')), findsOneWidget);
    expect(find.text('Not yet registered on the server'), findsOneWidget);

    await tester.scrollUntilVisible(find.byKey(const Key('trip_sos')), 200, scrollable: find.byType(Scrollable).first);
    await tester.tap(find.byKey(const Key('trip_sos')));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Send SOS?'), findsOneWidget);
    await tester.tap(find.text('SEND SOS'));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.textContaining('SAFETREK SOS'), findsOneWidget);
    expect(find.text('Send SOS by SMS'), findsOneWidget);
    expect(find.text('Saved Offline'), findsWidgets);

    final items = await c.read(queueStoreProvider).all();
    expect(items.map((a) => a.type), containsAll([QueueActionType.createTrip, QueueActionType.sos]));
    expect(items.every((a) => a.status == QueueStatus.savedOffline), isTrue);
    await unmount(tester, c);
  });

  testWidgets('explore lists bundled routes offline with the DEMO disclaimer', (tester) async {
    final c = await makeContainer({'language': 'ky', 'onboardingDone': true, 'profile': const UserProfile(name: 'Bek', phone: '+996555').encode()});
    await pumpApp(tester, c);
    c.read(routerProvider).go('/explore');
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('ДЕМО МАРШРУТ — ЧЫНЫГЫ НАВИГАЦИЯ ҮЧҮН ЭМЕС'), findsOneWidget);
    expect(find.text('Ала-Арча: Ак-Сай шаркыратмасы'), findsOneWidget);
    expect(find.text('Түзмөктө сакталган маршруттар көрсөтүлүүдө (офлайн).'), findsOneWidget);
    await unmount(tester, c);
  });
}
