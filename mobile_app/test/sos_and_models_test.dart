import 'package:flutter_test/flutter_test.dart';
import 'package:safe_trek_kg/data/models/trip.dart';
import 'package:safe_trek_kg/data/models/user_profile.dart';
import 'package:safe_trek_kg/services/location_service.dart';
import 'package:safe_trek_kg/services/emergency_phrases.dart';
import 'package:safe_trek_kg/services/offline_knowledge.dart';
import 'package:safe_trek_kg/services/voice_recorder.dart';
import 'package:safe_trek_kg/state/nearby.dart';
import 'package:safe_trek_kg/state/settings.dart';
import 'package:safe_trek_kg/state/trip.dart';

void main() {
  final fix = LocationFix(lat: 42.545123, lon: 74.501987, altitude: 2687.4, accuracy: 7.6, time: DateTime.utc(2026, 12, 10, 9, 30));

  test('SOS SMS has the exact format the backend webhook parses', () {
    final sms = buildSosSms(name: 'Aibek', route: 'Ала-Арча', token: 'AbC_def-123456', fix: fix, batteryPct: 37);
    expect(
      sms,
      'SOS! Aibek (Ала-Арча). Координаты: 42.545123, 74.501987 '
      '(https://maps.google.com/?q=42.545123,74.501987). Батарея: 37%. Trip: AbC_def-123456',
    );
  });

  test('SOS SMS without GPS fix or battery says so', () {
    final sms = buildSosSms(name: '', route: '', token: 'tok', fix: null);
    expect(sms, 'SOS! Safe Trek KG (?). Координаты: нет GPS. Батарея: ?%. Trip: tok');
  });

  test('sms: URI keeps the body intact', () {
    final uri = smsUri('+996 (555) 12-34', 'SOS! A (B). Trip: x');
    expect(uri.scheme, 'sms');
    expect(uri.path, '+9965551234');
    expect(Uri.decodeComponent(uri.query.substring(5)), 'SOS! A (B). Trip: x');
  });

  test('Telegram invite link, chat id and username rules', () {
    expect(telegramWatchLink('@SafeTrekKGBot', 'Tok_123-abc'), 'https://t.me/SafeTrekKGBot?start=watch_Tok_123-abc');
    expect(telegramChatIdPattern.hasMatch('123456789'), isTrue);
    expect(telegramChatIdPattern.hasMatch('-1001234567'), isTrue);
    expect(telegramChatIdPattern.hasMatch('@mom'), isFalse);
    expect(normalizeTelegramUsername(' https://t.me/trek_buddy'), 'trek_buddy');
    expect(normalizeTelegramUsername('@trek_buddy'), 'trek_buddy');
    expect(telegramUsernamePattern.hasMatch('ab'), isFalse);
    final t = newClientToken();
    expect(t, hasLength(16));
    expect(RegExp(r'^[A-Za-z0-9]+$').hasMatch(t), isTrue);
  });

  test('emergency SMS number: setting > build-time demo number > profile contact', () {
    expect(effectiveSmsPhone(const AppSettings(emergencySmsPhone: '+996700112112'), '+996555'), '+996700112112');
    expect(effectiveSmsPhone(const AppSettings(), '+996555000111'), '+996555000111');
    expect(effectiveSmsPhone(const AppSettings(emergencySmsPhone: '  '), null), '');
  });

  test('LocalTrip keeps Telegram / nearby settings and the client token', () {
    final t = LocalTrip(
      localId: '0123456789abcdef',
      routeId: 1,
      routeName: const {'en': 'Ala-Archa'},
      groupSize: 2,
      startTime: DateTime.utc(2026),
      expectedReturn: DateTime.utc(2026, 1, 2),
      clientToken: 'ClientTok1234567',
      emergencyTelegramChatId: '123456',
      shareNearby: true,
    );
    final back = LocalTrip.fromJson(t.toJson());
    expect(back.clientToken, 'ClientTok1234567');
    expect(back.token, 'ClientTok1234567');
    expect(back.emergencyTelegramChatId, '123456');
    expect(back.shareNearby, isTrue);
    expect(back.copyWith(shareToken: 'srv').token, 'srv');
    final cleared = back.withContacts(chatId: '', username: '@hiker_one');
    expect(cleared.emergencyTelegramChatId, isNull);
    expect(cleared.contactLinked, isFalse);
    expect(cleared.telegramUsername, '@hiker_one');
    expect(cleared.clientToken, 'ClientTok1234567');
  });

  test('voice level meter maps dBFS to 0..1', () {
    expect(levelFromDb(-60), 0);
    expect(levelFromDb(-90), 0);
    expect(levelFromDb(0), 1);
    expect(levelFromDb(-30), closeTo(0.5, 1e-9));
    expect(levelFromDb(double.nan), 0);
  });

  test('emergency phrasebook: 6 offline phrases in ky / ru / en', () {
    expect(kEmergencyPhrases, hasLength(6));
    expect(kEmergencyPhrases.first.ru, 'Мне нужна помощь');
    expect(kEmergencyPhrases.first.ky, 'Жардам керек');
    expect(kEmergencyPhrases.map((p) => p.ky), containsAll(['Жакынкы айыл кайда?', 'Адам жаракат алды',
        'Суу жана тамак керек', 'Жолдон адашып калдым', 'Куткаруучуларды чакыргыла']));
    for (final p in kEmergencyPhrases) {
      expect([p.text('ky'), p.text('ru'), p.text('en')].every((t) => t.isNotEmpty), isTrue);
    }
  });

  test('nearby hiker JSON', () {
    final h = NearbyHiker.fromJson({
      'trip_id': 7, 'name': 'Bakyt', 'lat': 42.56, 'lon': 74.48, 'distance_km': 1.24,
      'telegram_username': 'bakyt_trek', 'route_name': 'Ala-Archa', 'group_size': 3, 'needs_help': false,
    });
    expect(h.telegramUri.toString(), 'https://t.me/bakyt_trek');
    expect(h.groupSize, 3);
  });

  test('offline MChS base picks the topic in ky / ru / en and answers in every language', () {
    expect(offlineTopic('Сильное кровотечение из ноги').id, 'bleeding');
    expect(offlineTopic('I think my ankle is broken').id, 'fracture');
    expect(offlineTopic('Башым ооруйт, тоо оорусу го').id, 'altitude');
    expect(offlineTopic('Мы заблудились, помогите').id, 'emergency');
    expect(offlineTopic('Как перейти реку вброд?').id, 'river');
    expect(offlineTopic('Голова болит').id, isNot('animals')); // "болит " must not look like "ит"
    expect(offlineTopic('Чабандын ити кууп жатат, ит').id, 'animals');
    expect(offlineTopic('Что посмотреть в Бишкеке?').id, 'default');
    for (final t in [...kOfflineTopics, kOfflineDefault]) {
      expect([t.text('ky'), t.text('ru'), t.text('en')].every((x) => x.trim().isNotEmpty), isTrue, reason: t.id);
    }
    expect(offlineTopicById('nope').id, 'default');
  });

  test('location payload matches backend LocationIn', () {
    final j = fix.toApi(batteryPct: 80);
    expect(j['lat'], 42.545123);
    expect(j['altitude_m'], 2687.4);
    expect(j['accuracy_m'], 7.6);
    expect(j['battery_pct'], 80);
    expect(j['recorded_at'], '2026-12-10T09:30:00.000Z');
  });

  test('UserProfile → register body and JSON round trip', () {
    final p = const UserProfile(
      name: 'Aida',
      phone: '+996555000111',
      experience: 'experienced',
      fitness: 'high',
      daysInKg: 4,
      hasTent: true,
      age: 29,
      bloodType: 'O+',
      contactName: 'Bakyt',
      contactPhone: '+996700000000',
    ).copyWith(pledgeAcceptedAt: DateTime.utc(2026, 12, 1));
    final body = p.toRegisterJson('ky');
    expect(body['language'], 'ky');
    expect(body['experience_level'], 'experienced');
    expect(body['previous_altitude_experience'], true);
    expect(body['has_camping_gear'], true);
    expect(body['pledge_accepted'], true);
    expect(body['medical_info'], 'Age: 29; Blood type: O+');
    final back = UserProfile.fromJson(p.toJson(), p.medicalJson());
    expect(back.name, 'Aida');
    expect(back.bloodType, 'O+');
    expect(back.pledgeAccepted, isTrue);
    expect(const UserProfile().medicalInfo, isNull);
  });

  test('LocalTrip JSON round trip', () {
    final t = LocalTrip(
      localId: 'abc',
      routeId: 1,
      routeName: const {'en': 'Ala-Archa'},
      groupSize: 2,
      startTime: DateTime.utc(2026, 12, 10, 8),
      expectedReturn: DateTime.utc(2026, 12, 10, 14),
      status: 'active',
      serverId: 9,
      shareToken: 'tok',
    );
    final back = LocalTrip.fromJson(t.toJson());
    expect(back.serverId, 9);
    expect(back.isActive, isTrue);
    expect(back.timeLeft(DateTime.utc(2026, 12, 10, 13)), const Duration(hours: 1));
  });
}
