import 'package:material_ui/material_ui.dart';

import '../l10n/gen/app_localizations.dart';

export '../l10n/gen/app_localizations.dart';

/// Languages offered on the first screen. Add 'zh', 'ar', 'tr', 'de' here after adding
/// `lib/l10n/app_<code>.arb` (see docs/ARCHITECTURE.md → Localization).
const Map<String, String> kLanguageNativeNames = {
  'ky': 'Кыргызча',
  'ru': 'Русский',
  'en': 'English',
  'zh': '中文',
  'ar': 'العربية',
  'tr': 'Türkçe',
  'de': 'Deutsch',
};

/// Languages that actually have ARB translations (generated list).
List<String> get kSupportedLanguageCodes =>
    AppLocalizations.supportedLocales.map((l) => l.languageCode).toList(growable: false);

extension L10nX on BuildContext {
  AppLocalizations get l10n => AppLocalizations.of(this);

  /// Backend content language: the API speaks ky / ru / en; anything else falls back to English.
  String get contentLang {
    final code = Localizations.localeOf(this).languageCode;
    return const {'ky', 'ru', 'en'}.contains(code) ? code : 'en';
  }
}

/// Pick a translation from a backend `{"ky": ..., "ru": ..., "en": ...}` map.
String localized(Object? value, String lang) {
  if (value == null) return '';
  if (value is String) return value;
  if (value is Map) {
    final v = value[lang] ?? value['en'] ?? value['ru'] ?? (value.isNotEmpty ? value.values.first : '');
    return v?.toString() ?? '';
  }
  return value.toString();
}

/// List variant (e.g. hazards: {"en": ["Rockfall", ...]}).
List<String> localizedList(Object? value, String lang) {
  if (value is Map) {
    final v = value[lang] ?? value['en'];
    if (v is List) return v.map((e) => e.toString()).toList();
  }
  if (value is List) return value.map((e) => e.toString()).toList();
  return const [];
}
