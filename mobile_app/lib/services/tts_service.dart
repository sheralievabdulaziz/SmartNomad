import 'package:flutter/foundation.dart';
import 'package:flutter_tts/flutter_tts.dart';

/// Text-to-speech for the translator & phrasebook. Few Android voices support Kyrgyz, so Kyrgyz
/// text falls back to a Russian voice (Cyrillic is read reasonably well); the UI tells the user.
class TtsService {
  TtsService([FlutterTts? tts]) : _tts = tts ?? FlutterTts();
  final FlutterTts _tts;

  static const _locales = {'ky': ['ky-KG', 'ky'], 'ru': ['ru-RU', 'ru'], 'en': ['en-US', 'en-GB', 'en']};

  /// Speaks [text]; returns true when a fallback voice had to be used.
  Future<bool> speak(String text, String lang) async {
    var fallback = false;
    try {
      await _tts.stop();
      String? chosen;
      for (final l in _locales[lang] ?? [lang]) {
        if (await _available(l)) {
          chosen = l;
          break;
        }
      }
      if (chosen == null && lang == 'ky') {
        chosen = 'ru-RU';
        fallback = true;
      }
      await _tts.setLanguage(chosen ?? 'en-US');
      await _tts.setSpeechRate(0.45);
      await _tts.speak(text);
    } catch (e) {
      debugPrint('TTS failed: $e');
    }
    return fallback;
  }

  Future<bool> _available(String locale) async {
    try {
      final r = await _tts.isLanguageAvailable(locale);
      return r == true || r == 1;
    } catch (_) {
      return false;
    }
  }

  Future<void> stop() async {
    try {
      await _tts.stop();
    } catch (_) {}
  }
}
