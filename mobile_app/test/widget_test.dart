import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:safe_trek_kg/app.dart';
import 'package:safe_trek_kg/data/models/queued_action.dart';
import 'package:safe_trek_kg/data/models/user_profile.dart';
import 'package:safe_trek_kg/router.dart';
import 'package:safe_trek_kg/services/sms_service.dart';
import 'package:safe_trek_kg/services/connectivity_service.dart';
import 'package:safe_trek_kg/state/profile.dart';
import 'package:safe_trek_kg/state/providers.dart';
import 'package:safe_trek_kg/state/settings.dart';
import 'package:safe_trek_kg/state/trip.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Records SMS instead of touching the SIM card / SMS app.
class FakeSmsService extends SmsService {
  FakeSmsService() : super(directSupported: true);
  final sent = <(String, String)>[];
  int permissionRequests = 0;

  @override
  Future<bool> ensurePermission() async {
    permissionRequests++;
    return true;
  }

  @override
  Future<int?> batteryLevel() async => 64;

  @override
  Future<SmsSendResult> send(String phone, String body) async {
    sent.add((phone, body));
    return SmsSendResult.sent;
  }
}

Future<ProviderContainer> makeContainer(Map<String, Object> prefs, {SmsService? sms}) async {
  SharedPreferences.setMockInitialValues(prefs);
  final p = await SharedPreferences.getInstance();
  final tmp = Directory.systemTemp.createTempSync('stk_tiles');
  return ProviderContainer(overrides: [
    sharedPrefsProvider.overrideWithValue(p),
    bootstrapProvider.overrideWithValue(BootstrapData(tileRoot: tmp)),
    // Airplane mode: everything must work without a server.
    connectivityProvider.overrideWith((ref) => ConnectivityService(initialOnline: false)),
    smsServiceProvider.overrideWithValue(sms ?? FakeSmsService()),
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

  testWidgets('SOS in airplane mode is saved offline and sent automatically by SMS', (tester) async {
    final sms = FakeSmsService();
    final c = await makeContainer(sms: sms, {
      'language': 'en',
      'onboardingDone': true,
      'profile': UserProfile(name: 'Tester', phone: '+996555000222', contactPhone: '+996700000001', pledgeAcceptedAt: DateTime.utc(2026))
          .encode(),
    });
    await pumpApp(tester, c);
    await tester.pump(const Duration(milliseconds: 300));
    final routes = await c.read(routesProvider.future);
    expect(routes.routes, hasLength(12)); // bundled seed, no server

    await c.read(tripProvider.notifier).create(
          route: routes.routes.first,
          expectedReturn: DateTime.now().add(const Duration(hours: 5)),
          startNow: true,
          emergencyTelegramChatId: '123456789',
          telegramUsername: '@tester_trek',
          shareNearby: true,
        );
    final token = c.read(tripProvider)!.token;
    expect(token, hasLength(16));
    final create = (await c.read(queueStoreProvider).all()).firstWhere((a) => a.type == QueueActionType.createTrip);
    expect(create.payload['client_share_token'], token);
    expect(create.payload['emergency_telegram_chat_id'], '123456789');
    expect(create.payload['telegram_username'], 'tester_trek');
    expect(create.payload['share_location_nearby'], isTrue);
    c.read(routerProvider).push('/trip');
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump(const Duration(milliseconds: 500));

    expect(find.byKey(const Key('trip_countdown')), findsOneWidget);
    expect(find.text('Not yet registered on the server'), findsOneWidget);

    // Layout: status + timer card on top, check-in / Telegram share in the middle, SOS pinned at the bottom.
    expect(find.byKey(const Key('trip_status_card')), findsOneWidget);
    expect(find.byKey(const Key('trip_sos')), findsOneWidget);
    expect(find.byKey(const Key('trip_checkin')), findsOneWidget);
    expect(find.byKey(const Key('trip_share_telegram')), findsOneWidget);
    await tester.scrollUntilVisible(find.byKey(const Key('trip_invite_telegram')), 200, scrollable: find.byType(Scrollable).first);
    await tester.pump(const Duration(milliseconds: 300));
    // The trip screen shows the emergency contacts card with the Telegram invite.
    expect(find.byKey(const Key('trip_invite_telegram')), findsOneWidget);
    expect(find.text('Close person linked in Telegram ✅'), findsOneWidget);
    await tester.tap(find.byKey(const Key('trip_sos')));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Send SOS?'), findsOneWidget);
    await tester.tap(find.text('SEND SOS'));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 400));

    // Offline => the SMS went out automatically through the SIM card to the profile contact.
    await tester.pump(const Duration(milliseconds: 400));
    expect(sms.sent, hasLength(1));
    expect(sms.sent.single.$1, '+996700000001');
    expect(sms.sent.single.$2, startsWith('SOS! Tester ('));
    expect(sms.sent.single.$2, contains('Батарея: 64%. Trip: $token'));
    expect(find.textContaining('SOS! Tester'), findsOneWidget);
    expect(find.byKey(const Key('sos_sms_status')), findsOneWidget);
    expect(find.text('SOS SMS sent via the SIM card to +996700000001'), findsOneWidget);
    expect(find.textContaining('Send by SMS'), findsOneWidget);
    expect(find.text('Saved Offline'), findsWidgets);

    // Manual "Send by SMS" works anytime.
    await tester.tap(find.byKey(const Key('sos_send_sms')));
    await tester.pump(const Duration(milliseconds: 400));
    expect(sms.sent, hasLength(2));

    final items = await c.read(queueStoreProvider).all();
    expect(items.map((a) => a.type), containsAll([QueueActionType.createTrip, QueueActionType.sos]));
    expect(items.every((a) => a.status == QueueStatus.savedOffline), isTrue);
    await unmount(tester, c);
  });

  testWidgets('Offline Queue: manual "Send by SMS" asks, then sends via the SIM card', (tester) async {
    final sms = FakeSmsService();
    final c = await makeContainer(sms: sms, {
      'language': 'ru',
      'onboardingDone': true,
      'emergencySmsPhone': '+996700112112',
      'profile': UserProfile(name: 'Айбек', phone: '+996555000222', contactPhone: '+996700000001', pledgeAcceptedAt: DateTime.utc(2026))
          .encode(),
    });
    await pumpApp(tester, c);
    final routes = await c.read(routesProvider.future);
    await c.read(tripProvider.notifier).create(
          route: routes.routes.first,
          expectedReturn: DateTime.now().add(const Duration(hours: 5)),
          startNow: true,
        );
    c.read(routerProvider).push('/queue');
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('SOS · Отправить по SMS'), findsOneWidget);
    await tester.tap(find.byKey(const Key('queue_send_sms')));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Отправить SOS по SMS на +996700112112?'), findsOneWidget);
    await tester.tap(find.text('Отправить по SMS').last);
    await tester.pump(const Duration(milliseconds: 400));
    expect(sms.sent.single.$1, '+996700112112'); // the configured number wins over the profile contact
    expect(sms.sent.single.$2, contains('Координаты: нет GPS'));
    expect(find.text('SOS-SMS отправлено через SIM-карту на +996700112112'), findsOneWidget);
    await unmount(tester, c);
  });

  testWidgets('AI chat keeps 4 starter chips plus free-text and voice input', (tester) async {
    final c = await makeContainer({'language': 'en', 'onboardingDone': true, 'profile': const UserProfile(name: 'Bek', phone: '+996555').encode()});
    await pumpApp(tester, c);
    c.read(routerProvider).go('/assistant');
    await tester.pump(const Duration(milliseconds: 500));
    final chips = find.descendant(of: find.byKey(const Key('chat_chips')), matching: find.byType(ActionChip));
    expect(chips, findsNWidgets(4));
    expect(find.byKey(const Key('chat_input')), findsOneWidget);
    expect(find.byIcon(Icons.mic_none), findsOneWidget);
    // a free-form question works offline too (local safety answer)
    await tester.enterText(find.byKey(const Key('chat_input')), 'Can I cross the river after rain?');
    await tester.tap(find.byIcon(Icons.send));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Can I cross the river after rain?'), findsOneWidget);
    expect(find.byType(ActionChip), findsNWidgets(4)); // chips remain after the first message
    await unmount(tester, c);
  });

  testWidgets('Plan trip: emergency SMS number, Telegram ID validation and nearby opt-in', (tester) async {
    final c = await makeContainer({
      'language': 'ru',
      'onboardingDone': true,
      'profile': UserProfile(name: 'Айбек', phone: '+996555000222', contactPhone: '+996700000001', pledgeAcceptedAt: DateTime.utc(2026))
          .encode(),
    });
    await pumpApp(tester, c);
    final routes = await c.read(routesProvider.future);
    c.read(routerProvider).push('/plan/${routes.routes.first.id}');
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.text('Экстренный номер для SMS'), findsWidgets);
    expect(find.text('Telegram ID близкого'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('Показывать меня туристам рядом'), 200, scrollable: find.byType(Scrollable).first);
    expect(find.text('Показывать меня туристам рядом'), findsOneWidget);
    // defaults to the profile contact when no number is configured
    expect(tester.widget<TextField>(find.descendant(of: find.byKey(const Key('plan_sms_phone')), matching: find.byType(TextField))).controller!.text,
        '+996700000001');
    await tester.enterText(find.byKey(const Key('plan_contact_chat_id')), '@mom');
    await tester.scrollUntilVisible(find.byKey(const Key('plan_create')), 200, scrollable: find.byType(Scrollable).first);
    await tester.ensureVisible(find.byKey(const Key('plan_create')));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.byKey(const Key('plan_create')));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Введите числовой ID чата Telegram (напр. 123456789)'), findsOneWidget);
    expect(c.read(tripProvider), isNull); // nothing was created with an invalid id
    await unmount(tester, c);
  });

  testWidgets('explore lists bundled routes offline with the DEMO disclaimer', (tester) async {
    final c = await makeContainer({'language': 'ky', 'onboardingDone': true, 'profile': const UserProfile(name: 'Bek', phone: '+996555').encode()});
    await pumpApp(tester, c);
    c.read(routerProvider).go('/explore');
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('ДЕМО МАРШРУТ — ЧЫНЫГЫ НАВИГАЦИЯ ҮЧҮН ЭМЕС'), findsOneWidget);
    expect(find.text('Ала-Арча: Ак-Сай шаркыратмасы жана Рацек алачыгы'), findsOneWidget);
    expect(find.text('Түзмөктө сакталган маршруттар көрсөтүлүүдө (офлайн).'), findsOneWidget);
    await unmount(tester, c);
  });
}
