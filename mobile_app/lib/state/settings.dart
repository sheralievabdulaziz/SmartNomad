import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/config.dart';

/// Injected in main() (and in tests) via `overrideWithValue`.
final sharedPrefsProvider = Provider<SharedPreferences>((ref) => throw UnimplementedError('override in main'));

@immutable
class AppSettings {
  const AppSettings({
    this.languageCode,
    this.themeMode = ThemeMode.system,
    this.highContrast = false,
    this.apiBaseUrl = AppConfig.defaultApiBaseUrl,
    this.onboardingDone = false,
    this.demoGps = false,
    this.demoDeviation = false,
    this.demoSpeed = 20,
    this.selectedRouteId,
    this.prefer2D = false,
    this.emergencySmsPhone,
    this.telegramBotUsername = AppConfig.telegramBotUsername,
  });

  final String? languageCode;
  final ThemeMode themeMode;
  final bool highContrast;
  final String apiBaseUrl;
  final bool onboardingDone;
  final bool demoGps;
  final bool demoDeviation;
  final double demoSpeed;
  final int? selectedRouteId;
  final bool prefer2D;

  /// Number for the offline SOS SMS; null => [AppConfig.defaultRescueSmsNumber] / profile contact.
  final String? emergencySmsPhone;
  final String telegramBotUsername;

  Locale? get locale => languageCode == null ? null : Locale(languageCode!);

  AppSettings copyWith({
    String? languageCode,
    ThemeMode? themeMode,
    bool? highContrast,
    String? apiBaseUrl,
    bool? onboardingDone,
    bool? demoGps,
    bool? demoDeviation,
    double? demoSpeed,
    int? selectedRouteId,
    bool? prefer2D,
    String? emergencySmsPhone,
    String? telegramBotUsername,
  }) =>
      AppSettings(
        languageCode: languageCode ?? this.languageCode,
        themeMode: themeMode ?? this.themeMode,
        highContrast: highContrast ?? this.highContrast,
        apiBaseUrl: apiBaseUrl ?? this.apiBaseUrl,
        onboardingDone: onboardingDone ?? this.onboardingDone,
        demoGps: demoGps ?? this.demoGps,
        demoDeviation: demoDeviation ?? this.demoDeviation,
        demoSpeed: demoSpeed ?? this.demoSpeed,
        selectedRouteId: selectedRouteId ?? this.selectedRouteId,
        prefer2D: prefer2D ?? this.prefer2D,
        emergencySmsPhone: emergencySmsPhone ?? this.emergencySmsPhone,
        telegramBotUsername: telegramBotUsername ?? this.telegramBotUsername,
      );
}

class SettingsNotifier extends Notifier<AppSettings> {
  SharedPreferences get _p => ref.read(sharedPrefsProvider);

  @override
  AppSettings build() {
    final p = ref.watch(sharedPrefsProvider);
    return AppSettings(
      languageCode: p.getString('language'),
      themeMode: ThemeMode.values.byName(p.getString('themeMode') ?? 'system'),
      highContrast: p.getBool('highContrast') ?? false,
      apiBaseUrl: p.getString('apiBaseUrl') ?? AppConfig.defaultApiBaseUrl,
      onboardingDone: p.getBool('onboardingDone') ?? false,
      demoGps: p.getBool('demoGps') ?? false,
      demoDeviation: p.getBool('demoDeviation') ?? false,
      demoSpeed: p.getDouble('demoSpeed') ?? 20,
      selectedRouteId: p.getInt('selectedRouteId'),
      prefer2D: p.getBool('prefer2D') ?? false,
      emergencySmsPhone: p.getString('emergencySmsPhone'),
      telegramBotUsername: p.getString('telegramBotUsername') ?? AppConfig.telegramBotUsername,
    );
  }

  void setLanguage(String code) {
    _p.setString('language', code);
    state = state.copyWith(languageCode: code);
  }

  void setThemeMode(ThemeMode m) {
    _p.setString('themeMode', m.name);
    state = state.copyWith(themeMode: m);
  }

  void setHighContrast(bool v) {
    _p.setBool('highContrast', v);
    state = state.copyWith(highContrast: v);
  }

  void setApiBaseUrl(String url) {
    final clean = url.trim().replaceAll(RegExp(r'/+$'), '');
    _p.setString('apiBaseUrl', clean);
    state = state.copyWith(apiBaseUrl: clean);
  }

  void setOnboardingDone(bool v) {
    _p.setBool('onboardingDone', v);
    state = state.copyWith(onboardingDone: v);
  }

  void setDemoGps(bool v) {
    _p.setBool('demoGps', v);
    state = state.copyWith(demoGps: v);
  }

  void setDemoDeviation(bool v) {
    _p.setBool('demoDeviation', v);
    state = state.copyWith(demoDeviation: v);
  }

  void setDemoSpeed(double v) {
    _p.setDouble('demoSpeed', v);
    state = state.copyWith(demoSpeed: v);
  }

  void selectRoute(int id) {
    _p.setInt('selectedRouteId', id);
    state = state.copyWith(selectedRouteId: id);
  }

  void setEmergencySmsPhone(String phone) {
    final clean = phone.trim();
    _p.setString('emergencySmsPhone', clean);
    state = state.copyWith(emergencySmsPhone: clean);
  }

  void setTelegramBotUsername(String name) {
    final clean = name.trim().replaceFirst('@', '');
    if (clean.isEmpty || clean == state.telegramBotUsername) return;
    _p.setString('telegramBotUsername', clean);
    state = state.copyWith(telegramBotUsername: clean);
  }

  void setPrefer2D(bool v) {
    _p.setBool('prefer2D', v);
    state = state.copyWith(prefer2D: v);
  }
}

final settingsProvider = NotifierProvider<SettingsNotifier, AppSettings>(SettingsNotifier.new);
