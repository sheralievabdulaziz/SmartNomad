import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> _arb(String lang) =>
    jsonDecode(File('lib/l10n/app_$lang.arb').readAsStringSync()) as Map<String, dynamic>;

Set<String> _messageKeys(Map<String, dynamic> arb) => arb.keys.where((k) => !k.startsWith('@')).toSet();

Set<String> _placeholders(String s) =>
    RegExp(r'\{(\w+)(?=[,}])').allMatches(s).map((m) => m.group(1)!).where((p) => p != 'count' || s.contains('{count')).toSet();

void main() {
  final en = _arb('en');
  final langs = ['ru', 'ky'];

  test('ky, ru and en ARB files define exactly the same messages', () {
    for (final l in langs) {
      final other = _arb(l);
      expect(_messageKeys(other), _messageKeys(en), reason: 'app_$l.arb');
      expect(other['@@locale'], l);
    }
  });

  test('no empty translations and placeholders are consistent', () {
    for (final l in ['en', ...langs]) {
      final arb = _arb(l);
      for (final k in _messageKeys(arb)) {
        final v = arb[k] as String;
        expect(v.trim(), isNotEmpty, reason: '$l.$k');
        if (!v.contains('plural')) {
          expect(_placeholders(v), _placeholders(en[k] as String), reason: '$l.$k');
        }
      }
    }
  });

  test('Kyrgyz and Russian are really translated (not copies of English)', () {
    const allowedSame = {'appTitle', 'badgeName', 'demoGpsToggle', 'mapAttribution', 'map2D', 'map3D', 'tripSos', 'tripGps', 'qActionSos', 'profileTelegram', 'weatherRange', 'chatSourceGemini'};
    for (final l in langs) {
      final arb = _arb(l);
      final same = _messageKeys(en).where((k) => arb[k] == en[k] && !allowedSame.contains(k)).toList();
      expect(same, isEmpty, reason: 'untranslated in $l: $same');
    }
  });

  test('UI code has no hard-coded user-facing Text literals', () {
    // Text('...') with letters is a hard-coded string; brand/units/emoji/symbol strings are allowed.
    final allowed = RegExp(r'^(Safe Trek KG|N|•|▶|⚑|💧|⛺|⚠|★|\s|[0-9 .:·+%/–-]|km|m|1 km|500 m)*$');
    final offenders = <String>[];
    for (final f in Directory('lib/features').listSync(recursive: true).whereType<File>()) {
      final src = f.readAsStringSync();
      for (final m in RegExp(r"""Text\(\s*'([^'$]*)'""").allMatches(src)) {
        final s = m.group(1)!;
        if (RegExp(r'[A-Za-zА-Яа-яЁёӨөҮүҢң]').hasMatch(s) && !allowed.hasMatch(s)) offenders.add('${f.path}: $s');
      }
    }
    expect(offenders, isEmpty);
  });
}
