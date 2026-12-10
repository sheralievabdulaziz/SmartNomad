import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/l10n.dart';
import '../../state/providers.dart';
import '../../widgets/common.dart';

/// Offline Action Queue with per-item status: Saved Offline / Pending Sync / Delivered / Rejected.
class QueueScreen extends ConsumerWidget {
  const QueueScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final q = ref.watch(actionQueueProvider);
    final online = ref.watch(isOnlineProvider);
    final loc = MaterialLocalizations.of(context);
    return Scaffold(
      appBar: AppBar(
        title: Text(l.queueTitle),
        actions: [
          IconButton(tooltip: l.qClearDelivered, icon: const Icon(Icons.cleaning_services_outlined), onPressed: q.clearFinished),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: online && !q.isFlushing ? () => q.flush(force: true) : null,
        icon: q.isFlushing
            ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
            : const Icon(Icons.sync),
        label: Text(online ? l.qSyncNow : l.commonOffline),
      ),
      body: q.items.isEmpty
          ? Center(child: Text(l.qEmpty))
          : ListView.separated(
              padding: const EdgeInsets.only(bottom: 96),
              itemCount: q.items.length,
              separatorBuilder: (_, _) => const Divider(height: 1),
              itemBuilder: (_, i) {
                final a = q.items[i];
                final t = a.createdAt.toLocal();
                return ListTile(
                  title: Text(queueActionLabel(context, a.type), style: const TextStyle(fontWeight: FontWeight.w700)),
                  subtitle: Text([
                    '${loc.formatShortDate(t)} ${loc.formatTimeOfDay(TimeOfDay.fromDateTime(t), alwaysUse24HourFormat: true)}',
                    if (a.attempts > 0) l.qAttempts(a.attempts),
                    if (a.lastError != null && !a.status.name.startsWith('deliv')) a.lastError!,
                  ].join(' · ')),
                  trailing: QueueStatusChip(a.status),
                );
              },
            ),
    );
  }
}
