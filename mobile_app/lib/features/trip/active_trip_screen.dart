import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/config.dart';
import '../../core/l10n.dart';
import '../../core/theme.dart';
import '../../data/models/queued_action.dart';
import '../../state/profile.dart';
import '../../state/providers.dart';
import '../../state/trip.dart';
import '../../widgets/common.dart';

/// Active trip: big countdown, altitude, remaining distance, GPS & network status,
/// I Returned / Extend / Check-in / SOS / Share Live Trip.
class ActiveTripScreen extends ConsumerStatefulWidget {
  const ActiveTripScreen({super.key});

  @override
  ConsumerState<ActiveTripScreen> createState() => _ActiveTripScreenState();
}

class _ActiveTripScreenState extends ConsumerState<ActiveTripScreen> {
  Timer? _ticker;

  @override
  void initState() {
    super.initState();
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _ticker?.cancel();
    super.dispose();
  }

  Future<bool> _confirm(String title, {String? body, String? ok, Color? color}) async =>
      await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(title),
          content: body == null ? null : Text(body),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(context.l10n.commonCancel)),
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: color),
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(ok ?? context.l10n.commonConfirm),
            ),
          ],
        ),
      ) ??
      false;

  Future<void> _sos() async {
    final l = context.l10n;
    final ok = await _confirm(l.tripSosConfirmTitle, body: l.tripSosConfirmBody, ok: l.tripSosSend, color: StkColors.emergency);
    if (!ok || !mounted) return;
    final fix = ref.read(locationProvider).fix;
    final trip = ref.read(tripProvider);
    final action = await ref.read(tripProvider.notifier).sos(fix);
    if (!mounted || action == null || trip == null) return;
    final sms = buildSosSms(
      tripId: trip.serverId?.toString() ?? trip.localId.substring(0, 8),
      fix: fix,
      time: DateTime.now(),
      routeName: localized(trip.routeName, 'en'),
    );
    final contact = ref.read(profileProvider)?.contactPhone ?? '';
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => _SosSheet(idempotencyKey: action.idempotencyKey, smsText: sms, contactPhone: contact),
    );
  }

  Future<void> _extend() async {
    final l = context.l10n;
    final hours = await showModalBottomSheet<int>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Text(l.tripExtendTitle, style: Theme.of(ctx).textTheme.titleLarge),
            const SizedBox(height: 12),
            Wrap(spacing: 10, runSpacing: 10, children: [
              for (final h in [1, 2, 4, 12])
                FilledButton.tonal(onPressed: () => Navigator.pop(ctx, h), child: Text(l.tripExtendHours(h))),
            ]),
          ]),
        ),
      ),
    );
    if (hours != null) await ref.read(tripProvider.notifier).extend(Duration(hours: hours));
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final lang = context.contentLang;
    final trip = ref.watch(tripProvider);
    final fix = ref.watch(locationProvider.select((s) => s.fix));
    final monitor = ref.watch(tripMonitorProvider);
    final online = ref.watch(isOnlineProvider);
    final queue = ref.watch(actionQueueProvider);

    if (trip == null) {
      return Scaffold(
        appBar: AppBar(title: Text(l.tripTitle)),
        body: Center(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const Icon(Icons.check_circle, color: StkColors.success, size: 64),
            const SizedBox(height: 8),
            Text(l.tripNoActive),
            const SizedBox(height: 12),
            FilledButton(onPressed: () => context.go('/explore'), child: Text(l.homePlanTrip)),
          ]),
        ),
      );
    }

    final left = trip.timeLeft(DateTime.now());
    final overdue = left.isNegative;
    final timerColor = overdue
        ? StkColors.emergency
        : left < const Duration(minutes: 30)
            ? StkColors.warning
            : StkColors.success;
    final tripQueue = queue.items.where((a) => a.tripLocalId == trip.localId && a.status.isOpen).length;

    return Scaffold(
      appBar: AppBar(
        title: Text(localized(trip.routeName, lang), overflow: TextOverflow.ellipsis),
        actions: [
          IconButton(tooltip: l.navMap, onPressed: () => context.go('/map'), icon: const Icon(Icons.terrain)),
        ],
      ),
      body: ListView(padding: const EdgeInsets.only(bottom: 24), children: [
        if (monitor.offRouteM != null)
          InfoBanner(
            color: StkColors.emergency,
            icon: Icons.wrong_location,
            text: '${l.mapOffRouteTitle} ${l.mapOffRouteBody(monitor.offRouteM!.round())}',
          ),
        // Countdown
        Container(
          margin: const EdgeInsets.all(16),
          padding: const EdgeInsets.symmetric(vertical: 20, horizontal: 16),
          decoration: BoxDecoration(
            color: timerColor.withValues(alpha: 0.12),
            border: Border.all(color: timerColor, width: 3),
            borderRadius: BorderRadius.circular(24),
          ),
          child: Column(children: [
            Text(overdue ? l.tripOverdue : l.tripTimeLeft, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
            FittedBox(
              child: Text(
                formatDuration(left),
                key: const Key('trip_countdown'),
                style: TextStyle(fontSize: 64, fontWeight: FontWeight.w900, color: timerColor, fontFeatures: const [FontFeature.tabularFigures()]),
              ),
            ),
            Text(
              '${MaterialLocalizations.of(context).formatMediumDate(trip.expectedReturn)} '
              '${MaterialLocalizations.of(context).formatTimeOfDay(TimeOfDay.fromDateTime(trip.expectedReturn), alwaysUse24HourFormat: true)}',
            ),
            const SizedBox(height: 6),
            Text(
              trip.isRegistered ? l.tripServerId(trip.serverId!) : l.tripLocalOnly,
              style: Theme.of(context).textTheme.labelMedium,
            ),
          ]),
        ),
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
              StatTile(
                icon: Icons.landscape,
                label: l.tripAltitude,
                value: fix?.altitude == null ? '—' : l.valueMeters('${fix!.altitude!.round()}'),
              ),
              StatTile(
                icon: Icons.flag,
                label: l.tripRemaining,
                value: monitor.remainingM == null ? '—' : formatDistance(context, monitor.remainingM!),
              ),
              StatTile(
                icon: fix == null ? Icons.gps_off : Icons.gps_fixed,
                color: fix == null ? StkColors.warning : StkColors.success,
                label: l.tripGps,
                value: fix?.accuracy == null ? l.mapNoGps : '±${fix!.accuracy!.round()} m',
              ),
              StatTile(
                icon: online ? Icons.signal_cellular_alt : Icons.signal_cellular_off,
                color: online ? StkColors.success : StkColors.warning,
                label: l.tripNetwork,
                value: online ? l.commonOnline : l.commonOffline,
              ),
            ],
          ),
        ),
        ListTile(
          leading: Icon(tripQueue == 0 ? Icons.cloud_done : Icons.cloud_upload, color: tripQueue == 0 ? StkColors.success : StkColors.warning),
          title: Text(l.homePendingActions(tripQueue)),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => context.push('/queue'),
        ),
        if (trip.isPlanned)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
            child: Column(children: [
              Text(l.tripNotStarted),
              const SizedBox(height: 8),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: () => ref.read(tripProvider.notifier).start(),
                  icon: const Icon(Icons.play_arrow),
                  label: Text(l.tripStart),
                ),
              ),
            ]),
          ),
        // Main actions
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
          child: Row(children: [
            Expanded(
              child: FilledButton.icon(
                key: const Key('trip_returned'),
                style: FilledButton.styleFrom(backgroundColor: StkColors.success, minimumSize: const Size(64, 64)),
                onPressed: () async {
                  if (!await _confirm(l.tripReturnedConfirm)) return;
                  await ref.read(tripProvider.notifier).returned();
                  if (!context.mounted) return;
                  showSnack(context, l.tripCompleted, color: StkColors.success);
                  context.go('/home');
                },
                icon: const Icon(Icons.home),
                label: Text(l.tripReturned),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: OutlinedButton.icon(
                style: OutlinedButton.styleFrom(minimumSize: const Size(64, 64)),
                onPressed: _extend,
                icon: const Icon(Icons.more_time),
                label: Text(l.tripExtend),
              ),
            ),
          ]),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
          child: Row(children: [
            Expanded(
              child: OutlinedButton.icon(
                onPressed: () async {
                  await ref.read(tripProvider.notifier).checkIn(ref.read(locationProvider).fix);
                  if (context.mounted) showSnack(context, l.tripCheckInSaved);
                },
                icon: const Icon(Icons.thumb_up_alt_outlined),
                label: Text(l.tripCheckIn),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: OutlinedButton.icon(
                onPressed: () {
                  final url = trip.shareUrl;
                  if (url == null) {
                    showSnack(context, l.tripShareUnavailable);
                    return;
                  }
                  SharePlus.instance.share(ShareParams(text: l.tripShareMessage(url), subject: l.appTitle));
                },
                icon: const Icon(Icons.share),
                label: Text(l.tripShare),
              ),
            ),
          ]),
        ),
        // SOS — large, red, at the bottom where the thumb reaches.
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 20, 16, 0),
          child: SizedBox(
            height: 96,
            child: FilledButton(
              key: const Key('trip_sos'),
              style: FilledButton.styleFrom(
                backgroundColor: StkColors.emergency,
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(48)),
                textStyle: const TextStyle(fontSize: 34, fontWeight: FontWeight.w900, letterSpacing: 4),
              ),
              onPressed: _sos,
              child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                const Icon(Icons.sos, size: 40),
                const SizedBox(width: 12),
                Text(l.tripSos),
              ]),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.all(16),
          child: Text(l.notOfficialService, textAlign: TextAlign.center, style: Theme.of(context).textTheme.bodySmall),
        ),
      ]),
    );
  }
}

/// After SOS: live delivery status + SMS / 112 fallbacks.
class _SosSheet extends ConsumerWidget {
  const _SosSheet({required this.idempotencyKey, required this.smsText, required this.contactPhone});
  final String idempotencyKey;
  final String smsText;
  final String contactPhone;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final queue = ref.watch(actionQueueProvider);
    QueuedAction? action;
    for (final a in queue.items) {
      if (a.idempotencyKey == idempotencyKey) action = a;
    }
    final delivered = action?.status == QueueStatus.delivered;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            const Icon(Icons.sos, color: StkColors.emergency, size: 36),
            const SizedBox(width: 8),
            Expanded(child: Text(l.tripSos, style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w900))),
            if (action != null) QueueStatusChip(action.status),
          ]),
          const SizedBox(height: 8),
          Text(delivered ? l.tripSosSent : l.tripSosQueued, style: const TextStyle(fontWeight: FontWeight.w600)),
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(color: Colors.black.withValues(alpha: 0.06), borderRadius: BorderRadius.circular(10)),
            child: SelectableText(smsText, style: const TextStyle(fontFamily: 'monospace')),
          ),
          const SizedBox(height: 12),
          FilledButton.icon(
            style: FilledButton.styleFrom(backgroundColor: StkColors.emergency),
            onPressed: () => launchUrl(smsUri(contactPhone, smsText)),
            icon: const Icon(Icons.sms),
            label: Text(l.tripSosSms),
          ),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: () => launchUrl(Uri.parse('tel:${AppConfig.emergencyNumber}')),
            icon: const Icon(Icons.phone),
            label: Text(l.call112),
          ),
        ]),
      ),
    );
  }
}
