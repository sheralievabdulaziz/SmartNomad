import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/l10n.dart';
import '../../core/theme.dart';
import '../../state/profile.dart';
import '../../state/providers.dart';
import '../../state/settings.dart';
import '../../state/trip.dart';
import '../../widgets/common.dart';
import 'active_trip_screen.dart' show smsResultText;

/// Manual "send SOS by SMS" (works anytime, e.g. while the queue is stuck offline).
Future<void> sendSosSmsManually(BuildContext context, WidgetRef ref) async {
  final l = context.l10n;
  final phone = effectiveSmsPhone(ref.read(settingsProvider), ref.read(profileProvider)?.contactPhone);
  if (phone.isEmpty) {
    showSnack(context, l.smsNoNumber, color: StkColors.emergency);
    return;
  }
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      icon: const Icon(Icons.sms, color: StkColors.emergency, size: 36),
      title: Text(l.smsConfirmTitle(phone)),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(l.commonCancel)),
        FilledButton(
          style: FilledButton.styleFrom(backgroundColor: StkColors.emergency),
          onPressed: () => Navigator.pop(ctx, true),
          child: Text(l.smsSendManual),
        ),
      ],
    ),
  );
  if (ok != true) return;
  final r = await ref.read(tripProvider.notifier).sendSosSms(ref.read(locationProvider).fix);
  if (context.mounted) {
    showSnack(context, smsResultText(context, r, phone), color: r == SmsSendResult.sent ? StkColors.success : null);
  }
}

/// Offline Action Queue with per-item status: Saved Offline / Pending Sync / Delivered / Rejected.
class QueueScreen extends ConsumerWidget {
  const QueueScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final q = ref.watch(actionQueueProvider);
    final online = ref.watch(isOnlineProvider);
    final loc = MaterialLocalizations.of(context);
    final hasTrip = ref.watch(tripProvider)?.isOpen == true;
    return Scaffold(
      appBar: AppBar(
        title: Text(l.queueTitle),
        actions: [
          IconButton(
            tooltip: l.qClearDelivered,
            icon: const Icon(Icons.cleaning_services_outlined),
            onPressed: q.clearFinished,
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: online && !q.isFlushing ? () => q.flush(force: true) : null,
        icon: q.isFlushing
            ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
            : const Icon(Icons.sync),
        label: Text(online ? l.qSyncNow : l.commonOffline),
      ),
      body: Column(
        children: [
          if (hasTrip)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
              child: SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  key: const Key('queue_send_sms'),
                  style: FilledButton.styleFrom(backgroundColor: StkColors.emergency, minimumSize: const Size(64, 52)),
                  onPressed: () => sendSosSmsManually(context, ref),
                  icon: const Icon(Icons.sms),
                  label: Text('SOS · ${l.smsSendManual}'),
                ),
              ),
            ),
          Expanded(
            child: q.items.isEmpty
                ? Center(child: Text(l.qEmpty))
                : ListView.separated(
                    padding: const EdgeInsets.only(bottom: 96),
                    itemCount: q.items.length,
                    separatorBuilder: (_, _) => const Divider(height: 1),
                    itemBuilder: (_, i) {
                      final a = q.items[i];
                      final t = a.createdAt.toLocal();
                      return ListTile(
                        title: Text(
                          queueActionLabel(context, a.type),
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                        subtitle: Text(
                          [
                            '${loc.formatShortDate(t)} ${loc.formatTimeOfDay(TimeOfDay.fromDateTime(t), alwaysUse24HourFormat: true)}',
                            if (a.attempts > 0) l.qAttempts(a.attempts),
                            if (a.lastError != null && !a.status.name.startsWith('deliv')) a.lastError!,
                          ].join(' · '),
                        ),
                        trailing: QueueStatusChip(a.status),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}
