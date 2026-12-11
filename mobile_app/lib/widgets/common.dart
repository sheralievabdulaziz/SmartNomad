import 'package:material_ui/material_ui.dart';

import '../core/l10n.dart';
import '../core/theme.dart';
import '../data/models/queued_action.dart';

String riskLabel(BuildContext context, String? level) => switch (level) {
      'low' => context.l10n.riskLow,
      'moderate' => context.l10n.riskModerate,
      'high' => context.l10n.riskHigh,
      'not_recommended' => context.l10n.riskNotRecommended,
      _ => '—',
    };

String difficultyLabel(BuildContext context, String d) => switch (d) {
      'easy' => context.l10n.diffEasy,
      'hard' => context.l10n.diffHard,
      _ => context.l10n.diffMedium,
    };

/// Coloured risk indicator (green / yellow / orange / red) with icon so it is not colour-only.
class RiskBadge extends StatelessWidget {
  const RiskBadge({super.key, required this.level, this.label, this.large = false});
  final String? level;
  final String? label;
  final bool large;

  @override
  Widget build(BuildContext context) {
    final c = StkColors.risk(level);
    final icon = switch (level) {
      'low' => Icons.check_circle,
      'moderate' => Icons.info,
      'high' => Icons.warning_amber_rounded,
      'not_recommended' => Icons.dangerous,
      _ => Icons.help_outline,
    };
    return Semantics(
      label: label ?? riskLabel(context, level),
      child: Container(
        padding: EdgeInsets.symmetric(horizontal: large ? 14 : 10, vertical: large ? 8 : 4),
        decoration: BoxDecoration(
          color: c.withValues(alpha: 0.15),
          border: Border.all(color: c, width: 1.5),
          borderRadius: BorderRadius.circular(999),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(icon, color: c, size: large ? 22 : 16),
          const SizedBox(width: 6),
          Text(label ?? riskLabel(context, level),
              style: TextStyle(fontWeight: FontWeight.w700, fontSize: large ? 16 : 13)),
        ]),
      ),
    );
  }
}

class DifficultyChip extends StatelessWidget {
  const DifficultyChip(this.difficulty, {super.key});
  final String difficulty;

  @override
  Widget build(BuildContext context) {
    final c = StkColors.difficulty(difficulty);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
      decoration: BoxDecoration(color: c, borderRadius: BorderRadius.circular(999)),
      child: Text(difficultyLabel(context, difficulty),
          style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 12)),
    );
  }
}

/// Small label/value tile used on route and trip screens.
class StatTile extends StatelessWidget {
  const StatTile({super.key, required this.icon, required this.label, required this.value, this.color});
  final IconData icon;
  final String label;
  final String value;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.6),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisAlignment: MainAxisAlignment.center, children: [
        Row(children: [
          Icon(icon, size: 18, color: color ?? theme.colorScheme.primary),
          const SizedBox(width: 6),
          Flexible(child: Text(label, style: theme.textTheme.labelMedium, overflow: TextOverflow.ellipsis)),
        ]),
        const SizedBox(height: 4),
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: AlignmentDirectional.centerStart,
          child: Text(value, maxLines: 1, style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800)),
        ),
      ]),
    );
  }
}

class SectionTitle extends StatelessWidget {
  const SectionTitle(this.text, {super.key, this.trailing});
  final String text;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 18, 16, 6),
        child: Row(children: [
          Expanded(
            child: Text(text, style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800)),
          ),
          ?trailing,
        ]),
      );
}

/// Full-width coloured banner (offline, demo, warnings).
class InfoBanner extends StatelessWidget {
  const InfoBanner({super.key, required this.text, required this.color, this.icon = Icons.info_outline, this.action});
  final String text;
  final Color color;
  final IconData icon;
  final Widget? action;

  @override
  Widget build(BuildContext context) => Material(
        color: color,
        child: SafeArea(
          bottom: false,
          top: false,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            child: Row(children: [
              Icon(icon, color: Colors.white, size: 18),
              const SizedBox(width: 8),
              Expanded(
                child: Text(text, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 13)),
              ),
              ?action,
            ]),
          ),
        ),
      );
}

class DisclaimerText extends StatelessWidget {
  const DisclaimerText({super.key});

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
        child: Row(children: [
          const Icon(Icons.warning_amber_rounded, color: StkColors.warning, size: 16),
          const SizedBox(width: 6),
          Expanded(
            child: Text(context.l10n.demoRouteDisclaimer,
                style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: StkColors.warning)),
          ),
        ]),
      );
}

String queueStatusLabel(BuildContext context, QueueStatus s) => switch (s) {
      QueueStatus.savedOffline => context.l10n.qSavedOffline,
      QueueStatus.pendingSync => context.l10n.qPendingSync,
      QueueStatus.delivered => context.l10n.qDelivered,
      QueueStatus.rejected => context.l10n.qRejected,
    };

Color queueStatusColor(QueueStatus s) => switch (s) {
      QueueStatus.savedOffline => StkColors.warning,
      QueueStatus.pendingSync => StkColors.accent,
      QueueStatus.delivered => StkColors.success,
      QueueStatus.rejected => StkColors.emergency,
    };

IconData queueStatusIcon(QueueStatus s) => switch (s) {
      QueueStatus.savedOffline => Icons.save_alt,
      QueueStatus.pendingSync => Icons.sync,
      QueueStatus.delivered => Icons.cloud_done,
      QueueStatus.rejected => Icons.block,
    };

class QueueStatusChip extends StatelessWidget {
  const QueueStatusChip(this.status, {super.key});
  final QueueStatus status;

  @override
  Widget build(BuildContext context) {
    final c = queueStatusColor(status);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: c.withValues(alpha: 0.15),
        border: Border.all(color: c),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(queueStatusIcon(status), size: 14, color: c),
        const SizedBox(width: 4),
        Text(queueStatusLabel(context, status), style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
      ]),
    );
  }
}

String queueActionLabel(BuildContext context, QueueActionType t) => switch (t) {
      QueueActionType.createTrip => context.l10n.qActionCreate,
      QueueActionType.startTrip => context.l10n.qActionStart,
      QueueActionType.returned => context.l10n.qActionReturn,
      QueueActionType.extend => context.l10n.qActionExtend,
      QueueActionType.sos => context.l10n.qActionSos,
      QueueActionType.gps => context.l10n.qActionGps,
      QueueActionType.checkIn => context.l10n.qActionCheckIn,
      QueueActionType.cancel => context.l10n.qActionCancel,
      QueueActionType.updateTrip => context.l10n.qActionUpdate,
    };

String formatDuration(Duration d) {
  final neg = d.isNegative;
  final a = d.abs();
  final h = a.inHours;
  final m = a.inMinutes.remainder(60).toString().padLeft(2, '0');
  final s = a.inSeconds.remainder(60).toString().padLeft(2, '0');
  return '${neg ? '−' : ''}$h:$m:$s';
}

String formatDistance(BuildContext context, double meters) => meters >= 1000
    ? context.l10n.valueKm((meters / 1000).toStringAsFixed(1))
    : context.l10n.valueMeters('${meters.round()}');

void showSnack(BuildContext context, String text, {Color? color}) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text), backgroundColor: color, behavior: SnackBarBehavior.floating));
}

/// Text input dialog used for the emergency SMS number / Telegram fields.
Future<String?> editTextDialog(
  BuildContext context, {
  required String title,
  String? initial,
  String? hint,
  TextInputType? keyboard,
  String? Function(String)? validate,
}) {
  final c = TextEditingController(text: initial ?? '');
  String? error;
  return showDialog<String>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setState) => AlertDialog(
        title: Text(title),
        content: TextField(
          controller: c,
          autofocus: true,
          keyboardType: keyboard,
          decoration: InputDecoration(hintText: hint, errorText: error, errorMaxLines: 3),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(context.l10n.commonCancel)),
          FilledButton(
            onPressed: () {
              final e = validate?.call(c.text.trim());
              if (e != null) {
                setState(() => error = e);
                return;
              }
              Navigator.pop(ctx, c.text.trim());
            },
            child: Text(context.l10n.commonSave),
          ),
        ],
      ),
    ),
  );
}

/// Active trip: big countdown, altitude, remaining distance, GPS & network status,
/// I Returned / Extend / Check-in / SOS / Share Live Trip.
