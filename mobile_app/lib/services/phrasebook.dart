import 'dart:convert';

/// One offline phrase in Kyrgyz / Russian / English (same data as backend/app/ai/phrasebook.py).
class Phrase {
  const Phrase({
    required this.id,
    required this.category,
    required this.important,
    required this.ky,
    required this.ru,
    required this.en,
  });

  final String id;
  final String category;
  final bool important;
  final String ky;
  final String ru;
  final String en;

  String text(String lang) => switch (lang) {
        'ky' => ky,
        'ru' => ru,
        _ => en,
      };

  factory Phrase.fromJson(Map<String, dynamic> j) => Phrase(
        id: j['id'] as String,
        category: j['category'] as String? ?? 'basic',
        important: j['important'] == true,
        ky: j['ky'] as String,
        ru: j['ru'] as String,
        en: j['en'] as String,
      );
}

class PhraseMatch {
  const PhraseMatch(this.phrase, this.score, this.sourceLang);
  final Phrase phrase;
  final double score;
  final String sourceLang;
}

/// Offline phrasebook with fuzzy lookup (used by the translator when there is no connection).
class Phrasebook {
  Phrasebook(this.phrases);

  final List<Phrase> phrases;

  static Phrasebook parse(String jsonText) {
    final data = jsonDecode(jsonText) as Map<String, dynamic>;
    return Phrasebook([for (final p in data['phrases'] as List) Phrase.fromJson((p as Map).cast<String, dynamic>())]);
  }

  static String normalize(String s) => s
      .toLowerCase()
      .replaceAll(RegExp(r'[!?.,;:«»"“”()\-—–]'), ' ')
      .replaceAll('ё', 'е')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();

  static Set<String> _tokens(String s) => normalize(s).split(' ').where((t) => t.length > 1).toSet();

  List<String> get categories {
    final out = <String>[];
    for (final p in phrases) {
      if (!out.contains(p.category)) out.add(p.category);
    }
    return out;
  }

  /// Best matching phrase in any language (exact match → 1.0, otherwise token Jaccard similarity).
  PhraseMatch? match(String text, {double minScore = 0.5}) {
    final q = normalize(text);
    if (q.isEmpty) return null;
    final qt = _tokens(text);
    PhraseMatch? best;
    for (final p in phrases) {
      for (final lang in const ['en', 'ru', 'ky']) {
        final candidate = p.text(lang);
        double score;
        if (normalize(candidate) == q) {
          score = 1.0;
        } else {
          final ct = _tokens(candidate);
          if (ct.isEmpty || qt.isEmpty) continue;
          score = ct.intersection(qt).length / ct.union(qt).length;
        }
        if (best == null || score > best.score) best = PhraseMatch(p, score, lang);
      }
    }
    return best != null && best.score >= minScore ? best : null;
  }

  List<Phrase> search(String query) {
    final q = normalize(query);
    if (q.isEmpty) return phrases;
    return phrases
        .where((p) => normalize(p.en).contains(q) || normalize(p.ru).contains(q) || normalize(p.ky).contains(q))
        .toList();
  }
}
