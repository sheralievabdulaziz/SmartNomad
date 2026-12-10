import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/l10n.dart';
import '../../core/theme.dart';
import '../../state/providers.dart';
import '../../state/settings.dart';
import '../../widgets/common.dart';
import '../../widgets/elevation_chart.dart';
import '../assistant/weather_summary.dart';

class RouteDetailScreen extends ConsumerWidget {
  const RouteDetailScreen({super.key, required this.routeId});
  final int routeId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final lang = context.contentLang;
    final async = ref.watch(routeProvider(routeId));
    return Scaffold(
      appBar: AppBar(title: Text(async.value?.name(lang) ?? '')),
      body: async.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(child: Text(l.commonError('$e'))),
        data: (r) {
          if (r == null) return Center(child: Text(l.commonError('404')));
          return ListView(padding: const EdgeInsets.only(bottom: 120), children: [
            const DisclaimerText(),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: Row(children: [
                DifficultyChip(r.difficulty),
                const SizedBox(width: 8),
                Expanded(child: Text(r.region(lang), style: Theme.of(context).textTheme.bodySmall)),
              ]),
            ),
            Padding(padding: const EdgeInsets.all(16), child: Text(r.description(lang))),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: GridView(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                // Fixed height (not an aspect ratio) so large system fonts never overflow.
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 2,
                  mainAxisExtent: 92,
                  mainAxisSpacing: 8,
                  crossAxisSpacing: 8,
                ),
                children: [
                  StatTile(icon: Icons.landscape, label: l.routeMaxAltitude, value: l.valueMeters('${r.maxAltitudeM}')),
                  StatTile(icon: Icons.straighten, label: l.routeDistance, value: l.valueKm(r.distanceKm.toStringAsFixed(1))),
                  StatTile(icon: Icons.trending_up, label: l.routeElevationGain, value: l.valueMeters('${r.elevationGainM}')),
                  StatTile(icon: Icons.schedule, label: l.routeDuration, value: r.durationText(lang)),
                ],
              ),
            ),
            SectionTitle(l.mapElevationProfile),
            ElevationChart(profile: r.elevationProfile, height: 160),
            SectionTitle(l.recWeather),
            WeatherSummary(routeId: r.id),
            if (r.hazards(lang).isNotEmpty) ...[
              SectionTitle(l.routeHazards),
              for (final h in r.hazards(lang))
                ListTile(dense: true, leading: const Icon(Icons.warning_amber_rounded, color: StkColors.warning), title: Text(h)),
            ],
            if (r.noSignalZones.isNotEmpty) ...[
              SectionTitle(l.routeNoSignal),
              for (final z in r.noSignalZones)
                ListTile(dense: true, leading: const Icon(Icons.signal_cellular_off), title: Text(localized(z['name'], lang))),
            ],
            if (r.bestSeason(lang).isNotEmpty) ...[
              SectionTitle(l.routeBestSeason),
              Padding(padding: const EdgeInsets.symmetric(horizontal: 16), child: Text(r.bestSeason(lang))),
            ],
          ]);
        },
      ),
      bottomNavigationBar: async.value == null
          ? null
          : SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                child: Row(children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: () {
                        ref.read(settingsProvider.notifier).selectRoute(routeId);
                        context.go('/map');
                      },
                      icon: const Icon(Icons.terrain),
                      label: Text(l.routeViewOnMap),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: () => context.push('/plan/$routeId'),
                      icon: const Icon(Icons.hiking),
                      label: Text(l.routePlanTrip),
                    ),
                  ),
                ]),
              ),
            ),
    );
  }
}
