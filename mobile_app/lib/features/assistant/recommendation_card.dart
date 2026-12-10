import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/l10n.dart';
import '../../core/theme.dart';
import '../../data/models/route.dart';
import '../../data/models/user_profile.dart';
import '../../state/profile.dart';
import '../../state/providers.dart';
import '../../state/settings.dart';
import '../../widgets/common.dart';
import '../../widgets/elevation_chart.dart';
import 'weather_summary.dart';

/// Gear checklist for a route: (label, already packed according to the profile).
List<(String, bool)> gearChecklist(BuildContext context, TrekRoute route, UserProfile? p) {
  final l = context.l10n;
  return [
    (l.gearFirstAid, p?.hasFirstAid ?? false),
    (l.gearWarmClothes, p?.hasWarmClothes ?? false),
    (l.gearPowerBank, p?.hasPowerBank ?? false),
    if (route.requiresOvernight) (l.gearTent, p?.hasTent ?? false),
    (l.offlineDownload, false),
  ];
}

/// Recommended-route card shown under an AI answer: risk indicator, weather, sunset, elevation
/// profile, gear checklist and "Confirm route".
class RecommendationCard extends ConsumerWidget {
  const RecommendationCard({super.key, required this.response});
  final Map<String, dynamic> response;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final lang = context.contentLang;
    final recs = (response['recommendations'] as List?)?.cast<Map>() ?? const [];
    final risk = (response['risk'] as Map?)?.cast<String, dynamic>();
    int? routeId;
    String? level;
    List<String> reasons = const [];
    if (recs.isNotEmpty) {
      final top = recs.firstWhere((r) => r['recommended'] == true, orElse: () => recs.first);
      routeId = (top['route_id'] as num?)?.toInt();
      level = top['risk_level'] as String?;
      reasons = ((top['why'] as List?) ?? const []).map((e) => '$e').toList();
    } else if (risk != null) {
      routeId = (response['route_id'] as num?)?.toInt();
      level = risk['level'] as String?;
      reasons = ((risk['reasons'] as List?) ?? const []).map((e) => '${(e as Map)['message']}').toList();
    }
    if (routeId == null) return const SizedBox.shrink();
    final route = ref.watch(routeProvider(routeId)).value;
    if (route == null) return const SizedBox.shrink();
    final profile = ref.watch(profileProvider);

    return Card(
      margin: const EdgeInsets.fromLTRB(8, 4, 8, 8),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: StkColors.risk(level), width: 2),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(l.recCardTitle, style: Theme.of(context).textTheme.labelMedium),
              Text(route.name(lang), style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w900)),
              const SizedBox(height: 6),
              Wrap(spacing: 8, runSpacing: 6, children: [
                RiskBadge(level: level, large: true),
                DifficultyChip(route.difficulty),
                Chip(label: Text('${route.maxAltitudeM} m · ${route.durationText(lang)}'), visualDensity: VisualDensity.compact),
              ]),
              for (final r in reasons.take(4))
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    const Text('• '),
                    Expanded(child: Text(r)),
                  ]),
                ),
            ]),
          ),
          const SizedBox(height: 8),
          WeatherSummary(routeId: route.id, compact: true),
          ElevationChart(profile: route.elevationProfile, height: 110, compact: true),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: Text(l.recChecklist, style: const TextStyle(fontWeight: FontWeight.w800)),
          ),
          for (final (label, ok) in gearChecklist(context, route, profile))
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 2),
              child: Row(children: [
                Icon(ok ? Icons.check_box : Icons.check_box_outline_blank,
                    size: 20, color: ok ? StkColors.success : StkColors.warning),
                const SizedBox(width: 8),
                Expanded(child: Text(label)),
              ]),
            ),
          const DisclaimerText(),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                style: FilledButton.styleFrom(
                  backgroundColor: level == 'not_recommended' ? StkColors.emergency : null,
                ),
                onPressed: () {
                  ref.read(settingsProvider.notifier).selectRoute(route.id);
                  context.push('/plan/${route.id}');
                },
                icon: const Icon(Icons.check),
                label: Text(l.recConfirm),
              ),
            ),
          ),
          if (recs.length > 1) ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
              child: Text(l.recOther, style: const TextStyle(fontWeight: FontWeight.w800)),
            ),
            for (final r in recs.where((r) => r['route_id'] != routeId))
              ListTile(
                dense: true,
                title: Text('${r['name']}'),
                trailing: RiskBadge(level: r['risk_level'] as String?),
                onTap: () => context.push('/explore/route/${r['route_id']}'),
              ),
          ],
        ]),
      ),
    );
  }
}
