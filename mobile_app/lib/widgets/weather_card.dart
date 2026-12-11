import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/l10n.dart';
import '../core/theme.dart';
import '../state/providers.dart';

/// Numbers for the compact weather card, from the backend's `card` (route weather endpoint) or,
/// for older cached / offline-package payloads, from `current` + `daily`.
class WeatherView {
  const WeatherView({
    this.temperature,
    this.feelsLike,
    this.windMs,
    this.gustsMs,
    this.sunset,
    this.description,
    this.alert = false,
    this.alertReasons = const [],
    this.estimate = false,
    this.fromCache = false,
    this.savedAt,
    this.elevation,
  });

  final double? temperature;
  final double? feelsLike;
  final double? windMs;
  final double? gustsMs;
  final String? sunset;
  final Object? description;
  final bool alert;
  final List<Map<String, dynamic>> alertReasons;
  final bool estimate;
  final bool fromCache;
  final DateTime? savedAt;
  final num? elevation;

  static double? _ms(Object? ms, Object? kmh) =>
      (ms as num?)?.toDouble() ?? ((kmh as num?) == null ? null : ((kmh as num) / 3.6 * 10).round() / 10);

  factory WeatherView.from(Map<String, dynamic> w) {
    final card = (w['card'] as Map?)?.cast<String, dynamic>();
    final cur = (w['current'] as Map?)?.cast<String, dynamic>() ?? const {};
    final daily = (w['daily'] as List?) ?? const [];
    final today = daily.isEmpty ? const <String, dynamic>{} : (daily.first as Map).cast<String, dynamic>();
    final reasons = ((card?['weather_alert_reasons'] ?? w['weather_alert_reasons']) as List?) ?? const [];
    return WeatherView(
      temperature: ((card?['temperature_c'] ?? cur['temperature_c']) as num?)?.toDouble(),
      feelsLike: ((card?['apparent_temperature_c'] ?? cur['apparent_temperature_c']) as num?)?.toDouble(),
      windMs: _ms(card?['wind_speed_ms'] ?? cur['wind_speed_ms'], cur['wind_speed_kmh']),
      gustsMs: _ms(card?['wind_gusts_ms'] ?? cur['wind_gusts_ms'], cur['wind_gusts_kmh']),
      sunset: (card?['sunset_local'] ?? today['sunset_local']) as String?,
      description: (card?['weather_code'] ?? cur['weather_code']) == null ? null : (card?['description'] ?? cur['description']),
      alert: (card?['weather_alert'] ?? w['weather_alert']) == true,
      alertReasons: [for (final r in reasons) (r as Map).cast<String, dynamic>()],
      estimate: w['source'] == 'offline_estimate',
      fromCache: w['from_cache'] == true,
      savedAt: DateTime.tryParse('${w['saved_at'] ?? w['fetched_at'] ?? ''}')?.toLocal(),
      elevation: (w['point'] as Map?)?['elevation_m'] as num? ?? (w['location'] as Map?)?['elevation_m'] as num?,
    );
  }
}

/// Compact mountain-weather card: temperature, wind (m/s), sunset and the weather alert.
/// Shown on the route screen and the active-trip screen; works offline from the saved copy.
class WeatherCard extends ConsumerWidget {
  const WeatherCard({super.key, required this.routeId, this.margin = const EdgeInsets.symmetric(horizontal: 16)});
  final int routeId;
  final EdgeInsets margin;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(weatherProvider(routeId));
    return async.when(
      loading: () => Padding(padding: margin, child: const LinearProgressIndicator()),
      error: (_, _) => const SizedBox.shrink(),
      data: (w) => w == null ? const SizedBox.shrink() : WeatherCardView(view: WeatherView.from(w), margin: margin),
    );
  }
}

class WeatherCardView extends StatelessWidget {
  const WeatherCardView({super.key, required this.view, this.margin = EdgeInsets.zero});
  final WeatherView view;
  final EdgeInsets margin;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final lang = context.contentLang;
    final v = view;
    final desc = v.description == null ? '' : localized(v.description, lang);
    final t = Theme.of(context).textTheme;
    String fmt(double x) => x.toStringAsFixed(x.abs() < 10 ? 1 : 0);
    final time = v.savedAt == null
        ? ''
        : '${MaterialLocalizations.of(context).formatShortMonthDay(v.savedAt!)} '
            '${MaterialLocalizations.of(context).formatTimeOfDay(TimeOfDay.fromDateTime(v.savedAt!), alwaysUse24HourFormat: true)}';
    return Card(
      key: const Key('weather_card'),
      margin: margin,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            const Icon(Icons.cloud_outlined, color: StkColors.secondary),
            const SizedBox(width: 8),
            Expanded(child: Text(l.weatherCardTitle, style: t.titleSmall?.copyWith(fontWeight: FontWeight.w800))),
            if (v.elevation != null) Text(l.weatherAtAltitude('${v.elevation!.round()}'), style: t.labelMedium),
          ]),
          const SizedBox(height: 8),
          Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
            Text(v.temperature == null ? '—' : '${v.temperature!.round()}°C',
                key: const Key('weather_temp'), style: const TextStyle(fontSize: 34, fontWeight: FontWeight.w900, height: 1)),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                if (desc.isNotEmpty) Text(desc, maxLines: 1, overflow: TextOverflow.ellipsis),
                if (v.feelsLike != null) Text(l.weatherFeels('${v.feelsLike!.round()}'), style: t.bodySmall),
              ]),
            ),
          ]),
          const SizedBox(height: 10),
          Wrap(spacing: 16, runSpacing: 6, children: [
            if (v.windMs != null)
              _Fact(icon: Icons.air, text: v.gustsMs == null ? l.weatherWindMs(fmt(v.windMs!)) : '${l.weatherWindMs(fmt(v.windMs!))} · ${l.weatherGustsMs(fmt(v.gustsMs!))}'),
            if (v.sunset != null) _Fact(icon: Icons.wb_twilight, text: l.recSunset(v.sunset!), color: StkColors.warning),
          ]),
          if (v.alert) ...[
            const SizedBox(height: 10),
            Container(
              key: const Key('weather_alert'),
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: StkColors.warning.withValues(alpha: 0.15),
                border: Border.all(color: StkColors.warning),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const Icon(Icons.warning_amber_rounded, color: StkColors.warning),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    [l.weatherAlert, for (final r in v.alertReasons) localized(r, lang)].join('\n'),
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
              ]),
            ),
          ],
          if (v.fromCache && time.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(l.weatherCached(time), key: const Key('weather_cached'), style: t.bodySmall?.copyWith(color: StkColors.warning)),
            ),
          if (v.estimate)
            Padding(padding: const EdgeInsets.only(top: 4), child: Text(l.weatherEstimate, style: t.bodySmall?.copyWith(color: StkColors.warning))),
          Padding(padding: const EdgeInsets.only(top: 4), child: Text(l.weatherSource, style: t.labelSmall)),
        ]),
      ),
    );
  }
}

class _Fact extends StatelessWidget {
  const _Fact({required this.icon, required this.text, this.color});
  final IconData icon;
  final String text;
  final Color? color;

  @override
  Widget build(BuildContext context) => Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(icon, size: 18, color: color ?? StkColors.secondary),
        const SizedBox(width: 4),
        Flexible(child: Text(text, style: const TextStyle(fontWeight: FontWeight.w600))),
      ]);
}
