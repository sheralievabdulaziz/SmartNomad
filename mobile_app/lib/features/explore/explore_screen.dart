import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/l10n.dart';
import '../../core/theme.dart';
import '../../data/repositories.dart';
import '../../services/offline_map_manager.dart';
import '../../state/providers.dart';
import '../../widgets/common.dart';

class ExploreScreen extends ConsumerStatefulWidget {
  const ExploreScreen({super.key});

  @override
  ConsumerState<ExploreScreen> createState() => _ExploreScreenState();
}

class _ExploreScreenState extends ConsumerState<ExploreScreen> {
  String? _difficulty;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final lang = context.contentLang;
    final routes = ref.watch(routesProvider);
    final packs = ref.watch(offlineManagerProvider);
    return Scaffold(
      appBar: AppBar(title: Text(l.exploreTitle)),
      body: RefreshIndicator(
        onRefresh: () => ref.refresh(routesProvider.future),
        child: routes.when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (e, _) => ListView(children: [
            Padding(padding: const EdgeInsets.all(24), child: Text(l.commonError('$e'))),
            Center(child: FilledButton(onPressed: () => ref.invalidate(routesProvider), child: Text(l.commonRetry))),
          ]),
          data: (res) {
            final list = res.routes.where((r) => _difficulty == null || r.difficulty == _difficulty).toList();
            return ListView(padding: const EdgeInsets.only(bottom: 24), children: [
              if (res.source != DataSource.online)
                InfoBanner(text: l.routesOfflineCopy, color: StkColors.secondary, icon: Icons.offline_pin),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
                child: Row(children: [
                  for (final (v, label) in [
                    (null, l.filterAll),
                    ('easy', l.diffEasy),
                    ('medium', l.diffMedium),
                    ('hard', l.diffHard),
                  ])
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      child: ChoiceChip(
                        label: Text(label),
                        selected: _difficulty == v,
                        onSelected: (_) => setState(() => _difficulty = v),
                      ),
                    ),
                ]),
              ),
              const DisclaimerText(),
              for (final r in list)
                Card(
                  child: InkWell(
                    borderRadius: BorderRadius.circular(16),
                    onTap: () => context.push('/explore/route/${r.id}'),
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Row(children: [
                          Expanded(
                            child: Text(r.name(lang),
                                style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800)),
                          ),
                          DifficultyChip(r.difficulty),
                        ]),
                        const SizedBox(height: 2),
                        Text(r.region(lang), style: Theme.of(context).textTheme.bodySmall),
                        const SizedBox(height: 10),
                        Wrap(spacing: 14, runSpacing: 6, children: [
                          _Meta(Icons.landscape, l.valueMeters('${r.maxAltitudeM}')),
                          _Meta(Icons.straighten, l.valueKm(r.distanceKm.toStringAsFixed(1))),
                          _Meta(Icons.schedule, r.durationText(lang)),
                          if (r.requiresOvernight) _Meta(Icons.nightlight_round, l.routeOvernight),
                          if (packs.stateFor(r.id).status == PackStatus.ready)
                            _Meta(Icons.offline_pin, l.offlineStatusReady, color: StkColors.success),
                        ]),
                      ]),
                    ),
                  ),
                ),
            ]);
          },
        ),
      ),
    );
  }
}

class _Meta extends StatelessWidget {
  const _Meta(this.icon, this.text, {this.color});
  final IconData icon;
  final String text;
  final Color? color;

  @override
  Widget build(BuildContext context) => Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(icon, size: 16, color: color ?? StkColors.secondary),
        const SizedBox(width: 4),
        Text(text, style: TextStyle(fontWeight: FontWeight.w600, color: color)),
      ]);
}
