import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:safe_trek_kg/app.dart';
import 'package:safe_trek_kg/data/api_client.dart';
import 'package:safe_trek_kg/data/models/user_profile.dart';
import 'package:safe_trek_kg/router.dart';
import 'package:safe_trek_kg/services/connectivity_service.dart';
import 'package:safe_trek_kg/services/tts_service.dart';
import 'package:safe_trek_kg/services/voice_recorder.dart';
import 'package:safe_trek_kg/state/profile.dart';
import 'package:safe_trek_kg/state/providers.dart';
import 'package:safe_trek_kg/state/settings.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Every HTTP request fails at once as "no connection" — no real sockets or pending timers in tests.
class _OfflineAdapter implements HttpClientAdapter {
  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<List<int>>? requestStream, Future<void>? cancelFuture) =>
      Future.error(DioException.connectionError(requestOptions: options, reason: 'test: no network'));

  @override
  void close({bool force = false}) {}
}

/// Backend stand-in: passwordless register + Gemini speech translation.
class FakeApi extends ApiClient {
  FakeApi() : super(baseUrl: 'http://test.invalid', tokenGetter: () => null, dio: Dio()..httpClientAdapter = _OfflineAdapter());

  final registered = <Map<String, dynamic>>[];
  final audioCalls = <(String, String, String?)>[];
  final chatCalls = <Map<String, dynamic>>[];
  final textCalls = <(String, String)>[];
  Map<String, dynamic> meUser = {'id': 7};
  bool chatFails = false;

  @override
  Future<Map<String, dynamic>> me() async => meUser;

  // Routes come from the bundled seed (no Dio timers in fake time).
  @override
  Future<List<dynamic>> routes() async => throw ApiException('test: no routes server');

  @override
  Future<Map<String, dynamic>> assistantChat({
    required String message,
    required String lang,
    String? routeContext,
    int? routeId,
    Map<String, dynamic>? profile,
    List<Map<String, String>> history = const [],
  }) async {
    chatCalls.add({'message': message, 'lang': lang, 'route_context': routeContext, 'route_id': routeId});
    if (chatFails) throw ApiException('connection reset');
    return {'reply': '1. Спуститесь ниже. 2. Пейте воду.', 'engine': 'gemini', 'source': 'Gemini AI'};
  }

  @override
  Future<Map<String, dynamic>> translate(String text, String target, {String? source}) async {
    textCalls.add((text, target));
    return {'translated_text': 'Жардам керек', 'translation': 'Жардам керек', 'source_lang': 'ru'};
  }

  @override
  Future<Map<String, dynamic>> register(Map<String, dynamic> body) async {
    registered.add(body);
    return {
      'access_token': 'jwt-${registered.length}',
      'user': {'id': 7, 'emergency_contact_telegram_linked': false, 'telegram_linked': false},
    };
  }

  @override
  Future<Map<String, dynamic>> translateAudio(String path, {required String target, String? source}) async {
    audioCalls.add((path, target, source));
    return {
      'recognized_text': 'суу',
      'translated_text': 'water',
      'detected_lang': 'ky',
      'source_lang': 'ky',
      'target_lang': target,
      'engine': 'gemini',
      'no_speech': false,
      'important': false,
    };
  }
}

class FakeRecorder implements VoiceRecorder {
  FakeRecorder({this.permission = MicPermission.granted});
  final MicPermission permission;
  bool _rec = false;
  int starts = 0;

  @override
  Future<MicPermission> ensurePermission() async => permission;

  @override
  Future<bool> start({required void Function(double level) onLevel}) async {
    starts++;
    _rec = true;
    onLevel(0.7);
    return true;
  }

  @override
  Future<File?> stop() async {
    _rec = false;
    return File('${Directory.systemTemp.path}/stk_fake_voice.wav');
  }

  @override
  Future<void> cancel() async => _rec = false;

  @override
  bool get isRecording => _rec;
}

class FakeTts extends TtsService {
  final spoken = <(String, String)>[];

  @override
  Future<bool> speak(String text, String lang) async {
    spoken.add((text, lang));
    return false;
  }
}

Future<ProviderContainer> makeContainer(
  Map<String, Object> prefs, {
  bool online = false,
  FakeApi? api,
  VoiceRecorder? recorder,
  TtsService? tts,
}) async {
  SharedPreferences.setMockInitialValues(prefs);
  final p = await SharedPreferences.getInstance();
  final tmp = Directory.systemTemp.createTempSync('stk_tiles');
  return ProviderContainer(overrides: [
    sharedPrefsProvider.overrideWithValue(p),
    bootstrapProvider.overrideWithValue(BootstrapData(tileRoot: tmp)),
    connectivityProvider.overrideWith((ref) => ConnectivityService(initialOnline: online)),
    apiClientProvider.overrideWithValue(api ?? FakeApi()),
    voiceRecorderProvider.overrideWithValue(recorder ?? FakeRecorder()),
    ttsProvider.overrideWithValue(tts ?? FakeTts()),
  ]);
}

Future<void> pumpApp(WidgetTester tester, ProviderContainer c) async {
  tester.view.physicalSize = const Size(1080, 2340);
  tester.view.devicePixelRatio = 2.6;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(UncontrolledProviderScope(container: c, child: const SafeTrekApp()));
  await tester.pump();
}

Future<void> unmount(WidgetTester tester, ProviderContainer c) async {
  await tester.pumpWidget(const SizedBox());
  c.dispose();
}

Future<void> openTranslator(WidgetTester tester, ProviderContainer c) async {
  c.read(routerProvider).go('/assistant');
  await tester.pump(const Duration(milliseconds: 500));
  await tester.tap(find.byIcon(Icons.translate));
  await tester.pump(const Duration(milliseconds: 400));
  await tester.pump(const Duration(milliseconds: 400));
}

void main() {
  setUp(rootBundle.clear);

  final profile = UserProfile(name: 'Айбек', phone: '+996555000222', contactPhone: '+996700000001', pledgeAcceptedAt: DateTime.utc(2026));

  testWidgets('translator: emergency phrasebook works offline — big text + speech', (tester) async {
    final tts = FakeTts();
    final c = await makeContainer({'language': 'ru', 'onboardingDone': true, 'profile': profile.encode()}, tts: tts);
    await pumpApp(tester, c);
    await openTranslator(tester, c);

    expect(find.byKey(const Key('translator_mic')), findsOneWidget);
    final title = find.byKey(const Key('emergency_phrasebook_title'));
    await tester.scrollUntilVisible(title, 200, scrollable: find.byType(Scrollable).last);
    expect(find.text('Экстренный разговорник (работает без интернета)'), findsOneWidget);
    for (final id in ['help', 'village', 'injured', 'water_food', 'lost', 'rescue']) {
      await tester.scrollUntilVisible(find.byKey(Key('emergency_phrase_$id')), 200, scrollable: find.byType(Scrollable).last);
      expect(find.byKey(Key('emergency_phrase_$id')), findsOneWidget);
    }
    await tester.scrollUntilVisible(find.byKey(const Key('emergency_phrase_help')), -200, scrollable: find.byType(Scrollable).last);
    await tester.tap(find.byKey(const Key('emergency_phrase_help')));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('🇰🇬 Жардам керек'), findsOneWidget);
    expect(find.text('🇷🇺 Мне нужна помощь'), findsOneWidget);
    // Read aloud in the target language (Kyrgyz by default) without any network.
    expect(tts.spoken.single, ('Жардам керек', 'ky'));
    await unmount(tester, c);
  });

  testWidgets('translator: tap mic → record → Gemini result shown and spoken', (tester) async {
    final api = FakeApi();
    final tts = FakeTts();
    final rec = FakeRecorder();
    final c = await makeContainer(
      {'language': 'ru', 'onboardingDone': true, 'profile': const UserProfile(name: 'Bek', phone: '').encode()},
      online: true,
      api: api,
      recorder: rec,
      tts: tts,
    );
    await pumpApp(tester, c);
    await openTranslator(tester, c);

    final mic = find.byKey(const Key('translator_mic'));
    await tester.scrollUntilVisible(mic, 200, scrollable: find.byType(Scrollable).last);
    final g = await tester.createGesture();
    await g.down(tester.getCenter(mic), timeStamp: const Duration(seconds: 10));
    await tester.pump(const Duration(milliseconds: 300));
    expect(rec.starts, 1);
    expect(find.byKey(const Key('voice_level')), findsOneWidget);
    await g.up(timeStamp: const Duration(seconds: 12)); // held 2 s
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 300));

    expect(api.audioCalls, hasLength(1));
    expect(api.audioCalls.single.$2, 'ky');
    expect(find.byKey(const Key('voice_result')), findsOneWidget);
    expect(find.text('суу'), findsWidgets);
    expect(find.byKey(const Key('translation_ky')), findsOneWidget);
    expect(tts.spoken.last, ('water', 'ky'));
    await unmount(tester, c);
  });

  testWidgets('translator: microphone denied explains why instead of failing silently', (tester) async {
    final rec = FakeRecorder(permission: MicPermission.permanentlyDenied);
    final c = await makeContainer({'language': 'en', 'onboardingDone': true, 'profile': profile.encode()}, recorder: rec);
    await pumpApp(tester, c);
    await openTranslator(tester, c);
    await tester.scrollUntilVisible(find.byKey(const Key('translator_mic')), 200, scrollable: find.byType(Scrollable).last);
    await tester.tap(find.byKey(const Key('translator_mic')));
    await tester.pump(const Duration(milliseconds: 300));
    expect(rec.starts, 0);
    expect(find.byType(SnackBar), findsOneWidget);
    await unmount(tester, c);
  });

  testWidgets('translator: a press shorter than 0.6 s sends nothing and explains how to hold', (tester) async {
    final api = FakeApi();
    final rec = FakeRecorder();
    final c = await makeContainer({'language': 'ru', 'onboardingDone': true, 'profile': const UserProfile(name: 'Bek', phone: '').encode()},
        online: true, api: api, recorder: rec);
    await pumpApp(tester, c);
    await openTranslator(tester, c);
    final mic = find.byKey(const Key('translator_mic'));
    await tester.scrollUntilVisible(mic, 200, scrollable: find.byType(Scrollable).last);
    final g = await tester.createGesture();
    await g.down(tester.getCenter(mic), timeStamp: const Duration(seconds: 5));
    await tester.pump(const Duration(milliseconds: 100));
    await g.up(timeStamp: const Duration(seconds: 5, milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 300));
    expect(rec.starts, 1);
    expect(rec.isRecording, isFalse); // cancelled
    expect(api.audioCalls, isEmpty);
    expect(find.text('Удерживайте кнопку во время речи'), findsOneWidget);
    await unmount(tester, c);
  });

  testWidgets('translator: text field at the top translates via /api/translate/text, clear resets it', (tester) async {
    final api = FakeApi();
    final c = await makeContainer({'language': 'ru', 'onboardingDone': true, 'profile': const UserProfile(name: 'Bek', phone: '').encode()},
        online: true, api: api);
    await pumpApp(tester, c);
    await openTranslator(tester, c);
    final input = find.byKey(const Key('translator_input'));
    expect(find.text('Введите текст для перевода...'), findsOneWidget);
    // The text field is above the microphone and the emergency phrasebook.
    expect(tester.getTopLeft(input).dy, lessThan(tester.getTopLeft(find.byKey(const Key('translator_mic'))).dy));
    await tester.enterText(input, 'Мне нужна помощь');
    await tester.tap(find.byKey(const Key('translator_translate')));
    await tester.pump(const Duration(milliseconds: 300));
    expect(api.textCalls.single, ('Мне нужна помощь', 'ky'));
    expect(find.byKey(const Key('translation_ky')), findsOneWidget);
    await tester.tap(find.byKey(const Key('translator_clear')));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byKey(const Key('translation_ky')), findsNothing);
    expect(tester.widget<TextField>(input).controller!.text, isEmpty);
    await unmount(tester, c);
  });

  testWidgets('AI chat: online answer from Gemini with route context, offline answer from the MChS base', (tester) async {
    final api = FakeApi();
    final c = await makeContainer({
      'language': 'ru', 'onboardingDone': true, 'selectedRouteId': 1,
      'profile': const UserProfile(name: 'Bek', phone: '').encode(),
    }, online: true, api: api);
    await pumpApp(tester, c);
    await c.read(routesProvider.future);
    c.read(routerProvider).go('/assistant');
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byKey(const Key('chat_route_context')), findsOneWidget);

    await tester.enterText(find.byKey(const Key('chat_input')), 'Что делать при горной болезни?');
    await tester.tap(find.byIcon(Icons.send));
    await tester.pump(const Duration(milliseconds: 400));
    expect(api.chatCalls.single['lang'], 'ru');
    expect(api.chatCalls.single['route_id'], 1);
    expect('${api.chatCalls.single['route_context']}', startsWith('Ала-Арча'));
    expect(find.text('1. Спуститесь ниже. 2. Пейте воду.'), findsOneWidget);
    expect(find.text('Gemini AI'), findsOneWidget);

    // Server unreachable -> built-in offline MChS base, labelled as such.
    api.chatFails = true;
    await tester.enterText(find.byKey(const Key('chat_input')), 'Сильное кровотечение');
    await tester.tap(find.byIcon(Icons.send));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.textContaining('Сильно прижмите рану'), findsOneWidget);
    expect(find.text('Офлайн-база МЧС'), findsOneWidget);
    await unmount(tester, c);
  });

  testWidgets('profile: three cards, demo/server settings folded away', (tester) async {
    final c = await makeContainer({'language': 'ru', 'onboardingDone': true, 'profile': profile.encode()});
    await pumpApp(tester, c);
    c.read(routerProvider).go('/profile');
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump(const Duration(milliseconds: 500));

    expect(find.text('Личные данные и экстренный номер SMS'), findsOneWidget);
    expect(find.byKey(const Key('profile_account_status')), findsOneWidget);
    final scroll = find.byType(Scrollable).first;
    await tester.scrollUntilVisible(find.byKey(const Key('profile_card_telegram')), 200, scrollable: scroll);
    expect(find.text('Telegram для близких'), findsOneWidget);
    await tester.scrollUntilVisible(find.byKey(const Key('profile_theme')), 200, scrollable: scroll);
    expect(find.text('Язык и тема'), findsOneWidget);
    expect(find.text('Системная'), findsOneWidget);

    // Server URL and DEMO GPS are hidden until the advanced tile is opened.
    expect(find.byKey(const Key('profile_server')), findsNothing);
    await tester.scrollUntilVisible(find.byKey(const Key('profile_advanced')), 200, scrollable: scroll);
    expect(find.text('Настройки демо и сервера'), findsOneWidget);
    await tester.tap(find.text('Настройки демо и сервера'));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.scrollUntilVisible(find.byKey(const Key('profile_server')), 200, scrollable: scroll);
    expect(find.byKey(const Key('profile_server')), findsOneWidget);
    expect(tester.takeException(), isNull); // no overflow from long Russian labels
    await unmount(tester, c);
  });

  testWidgets('profile: Telegram status is re-read from the server and shows @username', (tester) async {
    final api = FakeApi()
      ..meUser = {
        'id': 7,
        'user_telegram_connected': true,
        'telegram_username': 'aibek_trek',
        'contact_telegram_connected': true,
        'emergency_telegram_username': 'mama_aibek',
      };
    final c = await makeContainer({'language': 'ru', 'onboardingDone': true, 'profile': profile.encode()}, online: true, api: api);
    await pumpApp(tester, c);
    c.read(routerProvider).go('/profile');
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump(const Duration(milliseconds: 500));
    final scroll = find.byType(Scrollable).first;
    await tester.scrollUntilVisible(find.byKey(const Key('profile_tg_self')), 200, scrollable: scroll);
    expect(find.text('Подключён · @mama_aibek'), findsOneWidget);
    expect(find.text('Подключён · @aibek_trek'), findsOneWidget);
    expect(c.read(profileProvider)?.telegramContactLinked, isTrue);

    // The relative unlinks; the refresh button in the card header picks it up.
    api.meUser = {'id': 7, 'user_telegram_connected': true, 'telegram_username': 'aibek_trek', 'contact_telegram_connected': false};
    await tester.tap(find.byKey(const Key('profile_tg_refresh')));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Не подключён'), findsOneWidget);
    expect(find.text('Статус Telegram обновлён'), findsOneWidget);

    // Coming back from Telegram (app resumed) re-reads it again.
    api.meUser = {...api.meUser, 'contact_telegram_connected': true, 'emergency_telegram_username': 'papa'};
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Подключён · @papa'), findsOneWidget);
    await unmount(tester, c);
  });

  testWidgets('account sync is passwordless and idempotent (upsert by device id)', (tester) async {
    final api = FakeApi();
    final c = await makeContainer({'language': 'ru', 'onboardingDone': true, 'profile': profile.encode()}, online: true, api: api);
    await pumpApp(tester, c);
    await tester.pump(const Duration(milliseconds: 300));
    final n = c.read(profileProvider.notifier);
    expect(await n.syncAccount(), AccountSyncResult.synced);
    expect(await n.syncAccount(), AccountSyncResult.synced);
    expect(api.registered.length, greaterThanOrEqualTo(2));
    final body = api.registered.last;
    expect(body.containsKey('password'), isFalse);
    expect(body['phone'], '+996555000222');
    expect(body['device_id'], startsWith('dev-'));
    expect(api.registered.map((b) => b['device_id']).toSet(), hasLength(1)); // same device every time
    expect(c.read(authStoreProvider).token, startsWith('jwt-'));
    expect(c.read(profileProvider)?.serverUserId, 7);
    await unmount(tester, c);
  });
}
