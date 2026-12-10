import 'package:flutter_test/flutter_test.dart';
import 'package:safe_trek_kg/data/models/trip.dart';
import 'package:safe_trek_kg/data/models/user_profile.dart';
import 'package:safe_trek_kg/services/location_service.dart';
import 'package:safe_trek_kg/state/trip.dart';

void main() {
  final fix = LocationFix(lat: 42.545123, lon: 74.501987, altitude: 2687.4, accuracy: 7.6, time: DateTime.utc(2026, 12, 10, 9, 30));

  test('SOS SMS contains everything rescuers need', () {
    final sms = buildSosSms(tripId: '42', fix: fix, time: DateTime.utc(2026, 12, 10, 9, 31, 5), routeName: 'Ala-Archa');
    expect(sms, startsWith('SAFETREK SOS'));
    expect(sms, contains('Trip ID: 42'));
    expect(sms, contains('LAT: 42.545123'));
    expect(sms, contains('LON: 74.501987'));
    expect(sms, contains('Altitude: 2687 m'));
    expect(sms, contains('Accuracy: ±8 m'));
    expect(sms, contains('Time: 2026-12-10T09:31:05Z'));
  });

  test('SOS SMS without GPS fix says so', () {
    expect(buildSosSms(tripId: 'x', fix: null, time: DateTime.utc(2026)), contains('no GPS fix'));
  });

  test('sms: URI keeps the body intact', () {
    final uri = smsUri('+996 (555) 12-34', 'SAFETREK SOS\nLAT: 1');
    expect(uri.scheme, 'sms');
    expect(uri.path, '+9965551234');
    expect(Uri.decodeComponent(uri.query.substring(5)), 'SAFETREK SOS\nLAT: 1');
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
