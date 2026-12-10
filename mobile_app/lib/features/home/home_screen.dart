import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/config.dart';
import '../../core/l10n.dart';
import '../../core/theme.dart';
import '../../state/profile.dart';
import '../../state/providers.dart';
import '../../state/trip.dart';
import '../../widgets/common.dart';

class HomeScreen extends ConsumerWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final profile = ref.watch(profileProvider);
    final trip = ref.watch(tripProvider);
    final queue = ref.watch(actionQueueProvider);
    final online = ref.watch(isOnlineProvider);
    final lang = context.contentLang;
    final name = (profile?.name.isNotEmpty ?? false) ? profile!.name.split(' ').first : '👋';

    return Scaffold(
      appBar: AppBar(
        title: Text(l.appTitle, style: const TextStyle(fontWeight: FontWeight.w900)),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: Chip(
              avatar: Icon(online ? Icons.wifi : Icons.wifi_off, size: 16, color: online ? StkColors.success : StkColors.warning),
              label: Text(online ? l.commonOnline : l.commonOffline),
            ),
          ),
        ],
      ),
      body: ListView(padding: const EdgeInsets.only(bottom: 24), children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
          child: Text(l.homeGreeting(name), style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w900)),
        ),
        Padding(padding: const EdgeInsets.symmetric(horizontal: 16), child: Text(l.tagline)),
        const SizedBox(height: 8),
        // Active trip card
        Card(
          color: trip == null ? null : (trip.isActive ? StkColors.primary : StkColors.secondary),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: trip == null
                ? Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(l.homeNoActiveTrip, style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800)),
                    const SizedBox(height: 4),
                    Text(l.homeNoActiveTripBody),
                    const SizedBox(height: 12),
                    FilledButton.icon(
                      onPressed: () => context.go('/explore'),
                      icon: const Icon(Icons.hiking),
                      label: Text(l.homePlanTrip),
                    ),
                  ])
                : DefaultTextStyle.merge(
                    style: const TextStyle(color: Colors.white),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(l.homeActiveTrip, style: const TextStyle(color: Colors.white70)),
                      Text(localized(trip.routeName, lang),
                          style: const TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.w900)),
                      const SizedBox(height: 6),
                      Text('${l.tripTimeLeft}: ${formatDuration(trip.timeLeft(DateTime.now()))}'),
                      const SizedBox(height: 12),
                      FilledButton.icon(
                        style: FilledButton.styleFrom(backgroundColor: StkColors.accent, foregroundColor: StkColors.dark),
                        onPressed: () => context.push('/trip'),
                        icon: const Icon(Icons.timer),
                        label: Text(l.homeOpenTrip),
                      ),
                    ]),
                  ),
          ),
        ),
        // Quick actions grid
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
          child: GridView(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: 2, mainAxisExtent: 80),
            children: [
              _Quick(icon: Icons.smart_toy_outlined, label: l.homeAskAssistant, onTap: () => context.go('/assistant')),
              _Quick(icon: Icons.download_for_offline_outlined, label: l.homeOfflineMaps, onTap: () => context.push('/offline')),
              _Quick(
                icon: Icons.sync,
                label: l.homeSyncQueue,
                badge: queue.openCount,
                onTap: () => context.push('/queue'),
              ),
              _Quick(
                icon: Icons.phone_in_talk,
                label: l.call112,
                color: StkColors.emergency,
                onTap: () => launchUrl(Uri.parse('tel:${AppConfig.emergencyNumber}')),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Row(children: [
            Icon(queue.openCount == 0 ? Icons.cloud_done : Icons.cloud_upload_outlined,
                size: 18, color: queue.openCount == 0 ? StkColors.success : StkColors.warning),
            const SizedBox(width: 6),
            Expanded(child: Text(l.homePendingActions(queue.openCount))),
          ]),
        ),
        SectionTitle(l.homeSafetyTips),
        for (final (icon, tip) in [
          (Icons.share_location, l.homeTip1),
          (Icons.wb_twilight, l.homeTip2),
          (Icons.water_drop_outlined, l.homeTip3),
        ])
          ListTile(leading: Icon(icon, color: StkColors.secondary), title: Text(tip)),
        if (profile?.pledgeAccepted != true)
          Card(
            color: StkColors.warning.withValues(alpha: 0.18),
            child: ListTile(
              leading: const Icon(Icons.verified_outlined),
              title: Text(l.pledgeRequired),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => context.push('/pledge'),
            ),
          ),
        Padding(
          padding: const EdgeInsets.all(16),
          child: Text(l.notOfficialService, style: Theme.of(context).textTheme.bodySmall, textAlign: TextAlign.center),
        ),
      ]),
    );
  }
}

class _Quick extends StatelessWidget {
  const _Quick({required this.icon, required this.label, required this.onTap, this.color, this.badge = 0});
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final Color? color;
  final int badge;

  @override
  Widget build(BuildContext context) => Card(
        margin: const EdgeInsets.all(4),
        color: color,
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Row(children: [
              Badge(
                isLabelVisible: badge > 0,
                label: Text('$badge'),
                child: Icon(icon, color: color == null ? StkColors.secondary : Colors.white, size: 28),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(label,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontWeight: FontWeight.w700, color: color == null ? null : Colors.white)),
              ),
            ]),
          ),
        ),
      );
}
