import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:safe_trek_kg/services/phrasebook.dart';

void main() {
  final book = Phrasebook.parse(File('assets/data/phrasebook.json').readAsStringSync());

  test('offline phrasebook has at least 20 emergency & everyday phrases in ky/ru/en', () {
    expect(book.phrases.length, greaterThanOrEqualTo(20));
    expect(book.phrases.where((p) => p.category == 'emergency').length, greaterThanOrEqualTo(10));
    expect(book.phrases.where((p) => p.category != 'emergency').length, greaterThanOrEqualTo(10));
    for (final p in book.phrases) {
      expect(p.ky.trim(), isNotEmpty, reason: p.id);
      expect(p.ru.trim(), isNotEmpty, reason: p.id);
      expect(p.en.trim(), isNotEmpty, reason: p.id);
    }
    expect(book.phrases.map((p) => p.id).toSet().length, book.phrases.length);
  });

  test('exact match in any language (case and punctuation insensitive)', () {
    final m = book.match('where is WATER')!;
    expect(m.phrase.id, 'where_water');
    expect(m.score, 1.0);
    expect(book.match('Помогите')!.phrase.ky, 'Жардам бериңиздер!');
  });

  test('fuzzy match and no false positives', () {
    expect(book.match('I am lost here')?.phrase.id, 'lost');
    expect(book.match('quantum chromodynamics'), isNull);
    expect(book.match(''), isNull);
  });

  test('search filters across languages', () {
    expect(book.search('врач').map((p) => p.id), contains('need_doctor'));
    expect(book.search('').length, book.phrases.length);
  });
}
