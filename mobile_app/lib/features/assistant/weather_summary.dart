import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/l10n.dart';
import '../../core/theme.dart';
import '../../state/providers.dart';

/// Sunset (local time) from a backend weather payload.
String? sunsetFrom(Map<String, dynamic>? w) {
  final daily = w?['daily'];
  if (daily is List && daily.isNotEmpty) return (daily.first as Map)['sunset_local'] as String?;
  return null;
}

/// Open-Meteo weather (via the backend, cached for offline use) + sunset time.
class WeatherSummary extends ConsumerWidget {
  const WeatherSummary({super.key, required this.routeId, this.compact = false});
  final int routeId;
  final bool compact;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final lang = context.contentLang;
    final async = ref.watch(weatherProvider(routeId));
    return async.when(
      loading: () => const Padding(padding: EdgeInsets.all(12), child: LinearProgressIndicator()),
      error: (_, _) => const SizedBox.shrink(),
      data: (w) {
        if (w == null) {
          return Padding(padding: const EdgeInsets.symmetric(horizontal: 16), child: Text(l.weatherEstimate));
        }
        final cur = (w['current'] as Map?) ?? const {};
        final temp = (cur['temperature_c'] as num?)?.round();
        final wind = (cur['wind_speed_kmh'] as num?)?.round();
        final desc = localized(cur['description'], lang);
        final sunset = sunsetFrom(w);
        final estimate = w['source'] == 'offline_estimate';
        final daily = (w['daily'] as List?) ?? const [];
        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Wrap(spacing: 12, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
              const Icon(Icons.thermostat, color: StkColors.secondary),
              if (temp != null) Text(l.weatherNow('$temp'), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
              if (wind != null) Text(l.weatherWind('$wind')),
              if (desc.isNotEmpty && desc != 'Unknown' && desc != 'Неизвестно' && desc != 'Белгисиз') Text(desc),
              if (sunset != null)
                Row(mainAxisSize: MainAxisSize.min, children: [
                  const Icon(Icons.wb_twilight, color: StkColors.warning, size: 18),
                  const SizedBox(width: 4),
                  Text(l.recSunset(sunset), style: const TextStyle(fontWeight: FontWeight.w700)),
                ]),
            ]),
            if (!compact && daily.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Row(children: [
                  for (final d in daily.take(3).cast<Map>())
                    Expanded(
                      child: Column(children: [
                        Text((d['date'] as String? ?? '').substring(5), style: Theme.of(context).textTheme.labelSmall),
                        Text(l.weatherRange('${(d['temp_min_c'] as num?)?.round() ?? '?'}', '${(d['temp_max_c'] as num?)?.round() ?? '?'}'),
                            style: const TextStyle(fontWeight: FontWeight.w700)),
                      ]),
                    ),
                ]),
              ),
            if (estimate)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(l.weatherEstimate, style: const TextStyle(color: StkColors.warning, fontSize: 12)),
              ),
            Text(l.weatherSource, style: Theme.of(context).textTheme.labelSmall),
          ]),
        );
      },
    );
  }
}
