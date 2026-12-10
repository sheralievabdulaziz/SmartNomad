import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/l10n.dart';
import '../../core/theme.dart';
import '../../state/profile.dart';

/// Digital "Responsible Tourist Pledge" — required before the first trip; grants the
/// *Responsible Traveler — Kyrgyzstan* badge.
class PledgeScreen extends ConsumerStatefulWidget {
  const PledgeScreen({super.key, this.next});
  final String? next;

  @override
  ConsumerState<PledgeScreen> createState() => _PledgeScreenState();
}

class _PledgeScreenState extends ConsumerState<PledgeScreen> {
  final _checked = List<bool>.filled(6, false);

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final profile = ref.watch(profileProvider);
    final items = [l.pledgeItem1, l.pledgeItem2, l.pledgeItem3, l.pledgeItem4, l.pledgeItem5, l.pledgeItem6];
    final accepted = profile?.pledgeAccepted ?? false;
    return Scaffold(
      appBar: AppBar(title: Text(l.pledgeTitle)),
      body: SafeArea(
        child: ListView(padding: const EdgeInsets.all(16), children: [
          if (accepted) ...[
            const BadgeCard(),
            const SizedBox(height: 8),
            Text(
              l.pledgeAcceptedOn(MaterialLocalizations.of(context).formatMediumDate(profile!.pledgeAcceptedAt!.toLocal())),
              textAlign: TextAlign.center,
            ),
          ] else ...[
            Text(l.pledgeIntro, style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 8),
            for (var i = 0; i < items.length; i++)
              CheckboxListTile(
                key: Key('pledge_$i'),
                value: _checked[i],
                controlAffinity: ListTileControlAffinity.leading,
                title: Text(items[i]),
                onChanged: (v) => setState(() => _checked[i] = v ?? false),
              ),
            const SizedBox(height: 12),
            FilledButton.icon(
              key: const Key('pledge_accept'),
              onPressed: _checked.every((c) => c)
                  ? () async {
                      await ref.read(profileProvider.notifier).acceptPledge();
                      if (!context.mounted) return;
                      await showDialog<void>(
                        context: context,
                        builder: (ctx) => AlertDialog(
                          title: Text(l.badgeEarned, textAlign: TextAlign.center),
                          content: const BadgeCard(),
                          actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: Text(l.commonContinue))],
                        ),
                      );
                      if (context.mounted) context.go(widget.next ?? '/home');
                    }
                  : null,
              icon: const Icon(Icons.verified),
              label: Text(l.pledgeAccept),
            ),
          ],
          if (accepted)
            Padding(
              padding: const EdgeInsets.only(top: 16),
              child: FilledButton(onPressed: () => context.go(widget.next ?? '/home'), child: Text(l.commonContinue)),
            ),
        ]),
      ),
    );
  }
}

/// The *Responsible Traveler — Kyrgyzstan* badge.
class BadgeCard extends StatelessWidget {
  const BadgeCard({super.key});

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
          gradient: const LinearGradient(colors: [StkColors.primary, StkColors.secondary]),
          borderRadius: BorderRadius.circular(20),
        ),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Container(
            width: 84,
            height: 84,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: StkColors.accent,
              border: Border.all(color: Colors.white, width: 4),
            ),
            child: const Icon(Icons.landscape, color: Colors.white, size: 46),
          ),
          const SizedBox(height: 12),
          Text(
            context.l10n.badgeName,
            textAlign: TextAlign.center,
            style: const TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w900),
          ),
        ]),
      );
}
