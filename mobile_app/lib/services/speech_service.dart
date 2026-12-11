import 'package:flutter/foundation.dart';
import 'package:speech_to_text/speech_to_text.dart';

/// Result of [SpeechService.listen]: the locale actually used (Kyrgyz often falls back to Russian).
class ListenStart {
  const ListenStart({required this.started, this.localeId, this.fellBack = false});
  final bool started;
  final String? localeId;
  final bool fellBack;
}

/// Microphone → text (ky / ru / en) via the platform recognizer (`speech_to_text`). Few Android
/// recognizers support Kyrgyz; then Russian is used and the UI says so.
class SpeechService {
  SpeechService([SpeechToText? stt]) : _stt = stt ?? SpeechToText();
  final SpeechToText _stt;
  bool? _available;
  List<String> _locales = const [];

  static const preferred = {
    'ky': ['ky_KG', 'ky-KG', 'ky'],
    'ru': ['ru_RU', 'ru-RU', 'ru'],
    'en': ['en_US', 'en-US', 'en_GB', 'en-GB', 'en'],
  };

  bool get isListening => _stt.isListening;

  Future<bool> init() async {
    if (_available != null) return _available!;
    try {
      _available = await _stt.initialize(onError: (e) => debugPrint('speech error: ${e.errorMsg}'));
      if (_available!) _locales = (await _stt.locales()).map((l) => l.localeId).toList();
    } catch (e) {
      debugPrint('speech unavailable: $e');
      _available = false;
    }
    return _available!;
  }

  /// Pick the recognizer locale for [lang] from what the device offers.
  static (String?, bool) chooseLocale(String lang, List<String> available) {
    String? find(List<String> wanted) {
      for (final w in wanted) {
        for (final a in available) {
          if (a.toLowerCase().replaceAll('-', '_') == w.toLowerCase().replaceAll('-', '_')) return a;
        }
      }
      for (final w in wanted) {
        final prefix = w.split(RegExp('[-_]')).first.toLowerCase();
        for (final a in available) {
          if (a.toLowerCase().startsWith(prefix)) return a;
        }
      }
      return null;
    }

    final direct = find(preferred[lang] ?? [lang]);
    if (direct != null) return (direct, false);
    if (lang == 'ky') return (find(preferred['ru']!) ?? 'ru_RU', true);
    // Unknown list (some devices return none): let the recognizer try the canonical id.
    return ((preferred[lang] ?? ['en_US']).first, false);
  }

  /// Start listening; [onText] receives partial and final text, [onDone] the final text.
  Future<ListenStart> listen(String lang,
      {required void Function(String text) onText, required void Function(String text) onDone}) async {
    if (!await init()) return const ListenStart(started: false);
    final (locale, fellBack) = chooseLocale(lang, _locales);
    try {
      await _stt.listen(
        onResult: (r) {
          onText(r.recognizedWords);
          if (r.finalResult) onDone(r.recognizedWords);
        },
        listenOptions: SpeechListenOptions(
          localeId: locale,
          partialResults: true,
          cancelOnError: true,
          listenFor: const Duration(seconds: 30),
          pauseFor: const Duration(seconds: 4),
        ),
      );
      return ListenStart(started: true, localeId: locale, fellBack: fellBack);
    } catch (e) {
      debugPrint('speech listen failed: $e');
      return const ListenStart(started: false);
    }
  }

  Future<void> stop() async {
    try {
      await _stt.stop();
    } catch (_) {}
  }
}
