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
import '../../data/models/trip.dart';
import '../../services/location_service.dart';
import '../../core/geo.dart';
import '../../features/map/map_people.dart';
import '../../state/profile.dart';
import '../../state/providers.dart';
import '../../state/route_hikers.dart';
import '../../state/settings.dart';
import '../../state/trip.dart';
import '../../widgets/common.dart';
import '../../widgets/weather_card.dart';

/// What the automatic SMS fallback is doing (shown in the SOS sheet).
enum SosSmsState { waitingServer, sending, sent, openedApp, failed, noNumber, notNeeded }

SosSmsState sosSmsStateOf(SmsSendResult r) => switch (r) {
      SmsSendResult.sent => SosSmsState.sent,
      SmsSendResult.openedApp => SosSmsState.openedApp,
      SmsSendResult.failed => SosSmsState.failed,
      SmsSendResult.noNumber => SosSmsState.noNumber,
    };

String smsResultText(BuildContext context, SmsSendResult r, String phone) => switch (r) {
      SmsSendResult.sent => context.l10n.smsSent(phone),
      SmsSendResult.openedApp => context.l10n.smsOpenedApp,
      SmsSendResult.failed => context.l10n.smsFailed,
      SmsSendResult.noNumber => context.l10n.smsNoNumber,
    };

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
    // Did a relative open the Telegram invite? (status, alert level, bot name)
    WidgetsBinding.instance.addPostFrameCallback((_) => ref.read(tripProvider.notifier).refreshFromServer());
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
    final notifier = ref.read(tripProvider.notifier);
    final fix = ref.read(locationProvider).fix;
    final action = await notifier.sos(fix);
    if (!mounted || action == null) return;
    final sms = await notifier.sosSmsText(fix);
    if (!mounted) return;
    final smsState = ValueNotifier(SosSmsState.waitingServer);
    // Automatic fallback: no internet, or the server does not confirm the SOS => SMS via the SIM card.
    unawaited(_autoSmsFallback(action, fix, smsState));
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => _SosSheet(idempotencyKey: action.idempotencyKey, smsText: sms, fix: fix, smsState: smsState),
    );
  }

  Future<void> _autoSmsFallback(QueuedAction action, LocationFix? fix, ValueNotifier<SosSmsState> state) async {
    final notifier = ref.read(tripProvider.notifier);
    // Ask for SEND_SMS right away (gracefully: never re-asks after "don't ask again").
    unawaited(ref.read(smsServiceProvider).ensurePermission());
    if (await notifier.waitDelivered(action.idempotencyKey)) {
      state.value = SosSmsState.notNeeded;
      return;
    }
    state.value = SosSmsState.sending;
    state.value = sosSmsStateOf(await notifier.sendSosSms(fix));
  }

  Future<void> _editSmsPhone() async {
    final l = context.l10n;
    final current = effectiveSmsPhone(ref.read(settingsProvider), ref.read(profileProvider)?.contactPhone);
    final v = await editTextDialog(context,
        title: l.settingsEmergencySms, initial: current, hint: '+996…', keyboard: TextInputType.phone,
        validate: (v) => cleanPhone(v).length < 3 ? l.smsNoNumber : null);
    if (v != null) ref.read(settingsProvider.notifier).setEmergencySmsPhone(v);
  }

  Future<void> _editContactChatId(LocalTrip trip) async {
    final l = context.l10n;
    final v = await editTextDialog(context,
        title: l.tripContactTelegramId, initial: trip.emergencyTelegramChatId, hint: l.tripContactTelegramIdHint,
        keyboard: const TextInputType.numberWithOptions(signed: true),
        validate: (v) => v.isEmpty || telegramChatIdPattern.hasMatch(v) ? null : l.invalidTelegramId);
    if (v != null) await ref.read(tripProvider.notifier).updateContacts(chatId: v);
  }

  Future<void> _editUsername(LocalTrip trip) async {
    final l = context.l10n;
    final v = await editTextDialog(context,
        title: l.tripTelegramUsername, initial: trip.telegramUsername, hint: '@username',
        validate: (v) {
          final u = normalizeTelegramUsername(v) ?? '';
          return u.isEmpty || telegramUsernamePattern.hasMatch(u) ? null : l.invalidTelegramUsername;
        });
    if (v != null) await ref.read(tripProvider.notifier).updateContacts(username: v);
  }

  void _inviteTelegram(LocalTrip trip) {
    final l = context.l10n;
    final link = telegramWatchLink(ref.read(settingsProvider).telegramBotUsername, trip.token);
    SharePlus.instance.share(ShareParams(text: l.tripInviteMessage(link), subject: l.tripInviteTelegram));
  }

  /// Opens Telegram's share sheet with the "watch my trip" deep link (works offline: the link only
  /// needs the trip token), falling back to the system share sheet.
  Future<void> _shareTelegram(LocalTrip trip) async {
    final l = context.l10n;
    final link = telegramWatchLink(ref.read(settingsProvider).telegramBotUsername, trip.token);
    final text = trip.shareUrl == null ? l.tripInviteMessage(link) : '${l.tripInviteMessage(link)}\n${trip.shareUrl}';
    final tg = Uri.parse('https://t.me/share/url?url=${Uri.encodeComponent(link)}&text=${Uri.encodeComponent(text)}');
    var opened = false;
    try {
      opened = await launchUrl(tg, mode: LaunchMode.externalApplication);
    } catch (_) {}
    if (!opened) await SharePlus.instance.share(ShareParams(text: text, subject: l.tripInviteTelegram));
  }

  Future<void> _checkIn() async {
    final l = context.l10n;
    await ref.read(tripProvider.notifier).checkIn(ref.read(locationProvider).fix);
    if (mounted) showSnack(context, l.tripCheckInSaved, color: StkColors.success);
  }

  void _sharePublic(LocalTrip trip) {
    final l = context.l10n;
    final url = trip.shareUrl;
    if (url == null) {
      showSnack(context, l.tripShareUnavailable);
      return;
    }
    SharePlus.instance.share(ShareParams(text: l.tripShareMessage(url), subject: l.appTitle));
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

    final statusText = overdue ? l.tripOverdue : (trip.isPlanned ? l.tripStatusPlanned : l.tripStatusOnTrack);
    final timeFmt = MaterialLocalizations.of(context);

    return Scaffold(
      appBar: AppBar(
        title: Text(localized(trip.routeName, lang), overflow: TextOverflow.ellipsis),
        actions: [
          IconButton(tooltip: l.tripSharePublic, onPressed: () => _sharePublic(trip), icon: const Icon(Icons.share)),
          IconButton(tooltip: l.navMap, onPressed: () => context.go('/map'), icon: const Icon(Icons.terrain)),
        ],
      ),
      // SOS — large, red, always at the bottom where the thumb reaches.
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: SizedBox(
            height: 84,
            child: FilledButton(
              key: const Key('trip_sos'),
              style: FilledButton.styleFrom(
                backgroundColor: StkColors.emergency,
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(42)),
                textStyle: const TextStyle(fontSize: 32, fontWeight: FontWeight.w900, letterSpacing: 4),
              ),
              onPressed: _sos,
              child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                const Icon(Icons.sos, size: 38),
                const SizedBox(width: 12),
                Text(l.tripSos),
              ]),
            ),
          ),
        ),
      ),
      body: ListView(padding: const EdgeInsets.only(bottom: 16), children: [
        if (monitor.offRouteM != null)
          InfoBanner(
            color: StkColors.emergency,
            icon: Icons.wrong_location,
            text: '${l.mapOffRouteTitle} ${l.mapOffRouteBody(monitor.offRouteM!.round())}',
          ),
        // ---------------------------------------------------------------- 1. status + timer
        Container(
          key: const Key('trip_status_card'),
          margin: const EdgeInsets.fromLTRB(16, 16, 16, 8),
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: timerColor.withValues(alpha: 0.10),
            border: Border.all(color: timerColor, width: 2.5),
            borderRadius: BorderRadius.circular(24),
          ),
          child: Column(children: [
            Row(children: [
              Icon(overdue ? Icons.warning_amber_rounded : Icons.hiking, color: timerColor),
              const SizedBox(width: 8),
              Expanded(child: Text(statusText, style: TextStyle(fontWeight: FontWeight.w900, color: timerColor, fontSize: 16))),
              Flexible(
                child: Text(
                  trip.isRegistered ? l.tripServerId(trip.serverId!) : l.tripLocalOnly,
                  textAlign: TextAlign.end,
                  style: Theme.of(context).textTheme.labelMedium,
                ),
              ),
            ]),
            const SizedBox(height: 8),
            Text(overdue ? l.tripOverdue : l.tripTimeLeft, style: const TextStyle(fontWeight: FontWeight.w700)),
            FittedBox(
              child: Text(
                formatDuration(left),
                key: const Key('trip_countdown'),
                style: TextStyle(fontSize: 60, fontWeight: FontWeight.w900, color: timerColor, fontFeatures: const [FontFeature.tabularFigures()]),
              ),
            ),
            Text(
              '${timeFmt.formatMediumDate(trip.expectedReturn)} '
              '${timeFmt.formatTimeOfDay(TimeOfDay.fromDateTime(trip.expectedReturn), alwaysUse24HourFormat: true)}',
            ),
            const SizedBox(height: 12),
            GridView(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              // Fixed height (not an aspect ratio) so large system fonts never overflow.
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 2,
                mainAxisExtent: 84,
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
          ]),
        ),
        WeatherCard(routeId: trip.routeId, margin: const EdgeInsets.fromLTRB(16, 0, 16, 8)),
        if (trip.isActive) const _RoutePeopleCard(),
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
        // ---------------------------------------------------------------- 2. main actions
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
          child: Row(children: [
            Expanded(
              child: FilledButton.icon(
                key: const Key('trip_checkin'),
                style: FilledButton.styleFrom(minimumSize: const Size(64, 64)),
                onPressed: _checkIn,
                icon: const Icon(Icons.where_to_vote),
                label: Text(l.tripCheckInPoint, textAlign: TextAlign.center),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: FilledButton.icon(
                key: const Key('trip_share_telegram'),
                style: FilledButton.styleFrom(backgroundColor: const Color(0xFF229ED9), minimumSize: const Size(64, 64)),
                onPressed: () => _shareTelegram(trip),
                icon: const Icon(Icons.telegram),
                label: Text(l.tripShareTelegram, textAlign: TextAlign.center),
              ),
            ),
          ]),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
          child: Row(children: [
            Expanded(
              child: OutlinedButton.icon(
                key: const Key('trip_returned'),
                style: OutlinedButton.styleFrom(
                  foregroundColor: StkColors.success,
                  side: const BorderSide(color: StkColors.success, width: 1.5),
                  minimumSize: const Size(64, 52),
                ),
                onPressed: () async {
                  if (!await _confirm(l.tripReturnedConfirm)) return;
                  await ref.read(tripProvider.notifier).returned();
                  if (!context.mounted) return;
                  showSnack(context, l.tripCompleted, color: StkColors.success);
                  context.go('/home');
                },
                icon: const Icon(Icons.home),
                label: Text(l.tripReturned, textAlign: TextAlign.center),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: OutlinedButton.icon(
                style: OutlinedButton.styleFrom(minimumSize: const Size(64, 52)),
                onPressed: _extend,
                icon: const Icon(Icons.more_time),
                label: Text(l.tripExtend, textAlign: TextAlign.center),
              ),
            ),
          ]),
        ),
        ListTile(
          contentPadding: const EdgeInsets.symmetric(horizontal: 16),
          leading: Icon(tripQueue == 0 ? Icons.cloud_done : Icons.cloud_upload, color: tripQueue == 0 ? StkColors.success : StkColors.warning),
          title: Text(l.homePendingActions(tripQueue)),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => context.push('/queue'),
        ),
        _EmergencyContactsCard(
          trip: trip,
          smsPhone: effectiveSmsPhone(ref.watch(settingsProvider), ref.watch(profileProvider)?.contactPhone),
          onInvite: () => _inviteTelegram(trip),
          onEditChatId: () => _editContactChatId(trip),
          onEditSmsPhone: _editSmsPhone,
          onEditUsername: () => _editUsername(trip),
          onShareNearby: (v) => ref.read(tripProvider.notifier).updateContacts(shareNearby: v),
        ),
        Padding(
          padding: const EdgeInsets.all(16),
          child: Text(l.notOfficialService, textAlign: TextAlign.center, style: Theme.of(context).textTheme.bodySmall),
        ),
      ]),
    );
  }
}

/// Telegram relative (deep-link invite or typed chat id), SMS number, nearby-hikers opt-in.
class _EmergencyContactsCard extends StatelessWidget {
  const _EmergencyContactsCard({
    required this.trip,
    required this.smsPhone,
    required this.onInvite,
    required this.onEditChatId,
    required this.onEditSmsPhone,
    required this.onEditUsername,
    required this.onShareNearby,
  });

  final LocalTrip trip;
  final String smsPhone;
  final VoidCallback onInvite;
  final VoidCallback onEditChatId;
  final VoidCallback onEditSmsPhone;
  final VoidCallback onEditUsername;
  final ValueChanged<bool> onShareNearby;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    return Card(
      margin: const EdgeInsets.fromLTRB(16, 16, 16, 0),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
          child: Text(l.tripEmergencyTitle, style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800)),
        ),
        ListTile(
          key: const Key('trip_contact_status'),
          leading: Icon(Icons.telegram, color: trip.contactLinked ? StkColors.success : StkColors.warning),
          title: Text(trip.contactLinked ? l.tripContactLinked : l.tripContactNotLinked),
          subtitle: Text('${l.tripContactTelegramId}: ${trip.emergencyTelegramChatId ?? '—'}'),
          trailing: IconButton(tooltip: l.tripContactTelegramId, icon: const Icon(Icons.edit), onPressed: onEditChatId),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: FilledButton.tonalIcon(
            key: const Key('trip_invite_telegram'),
            onPressed: onInvite,
            icon: const Icon(Icons.person_add_alt_1),
            label: Text(l.tripInviteTelegram),
          ),
        ),
        ListTile(
          leading: const Icon(Icons.sms_outlined, color: StkColors.emergency),
          title: Text(l.settingsEmergencySms),
          subtitle: Text(smsPhone.isEmpty ? l.smsNoNumber : '$smsPhone · ${l.settingsEmergencySmsHint}'),
          trailing: IconButton(tooltip: l.settingsEmergencySms, icon: const Icon(Icons.edit), onPressed: onEditSmsPhone),
        ),
        SwitchListTile(
          value: trip.shareNearby,
          onChanged: onShareNearby,
          secondary: const Icon(Icons.groups_outlined),
          title: Text(l.tripShareNearby),
          subtitle: Text(l.tripShareNearbyBody),
        ),
        ListTile(
          leading: const Icon(Icons.alternate_email),
          title: Text(l.tripTelegramUsername),
          subtitle: Text(trip.telegramUsername == null ? '—' : '@${trip.telegramUsername}'),
          trailing: IconButton(tooltip: l.tripTelegramUsername, icon: const Icon(Icons.edit), onPressed: onEditUsername),
        ),
      ]),
    );
  }
}

/// After SOS: live delivery status, automatic SMS fallback status, manual SMS and 112.
class _SosSheet extends ConsumerWidget {
  const _SosSheet({required this.idempotencyKey, required this.smsText, required this.fix, required this.smsState});
  final String idempotencyKey;
  final String smsText;
  final LocationFix? fix;
  final ValueNotifier<SosSmsState> smsState;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final queue = ref.watch(actionQueueProvider);
    final phone = effectiveSmsPhone(ref.watch(settingsProvider), ref.watch(profileProvider)?.contactPhone);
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
          ValueListenableBuilder<SosSmsState>(
            valueListenable: smsState,
            builder: (context, st, _) {
              final (String? text, Color color) = switch (st) {
                SosSmsState.waitingServer || SosSmsState.notNeeded => (null, StkColors.success),
                SosSmsState.sending => (l.smsAutoSending, StkColors.warning),
                SosSmsState.sent => (l.smsSent(phone), StkColors.success),
                SosSmsState.openedApp => (l.smsOpenedApp, StkColors.warning),
                SosSmsState.failed => (l.smsFailed, StkColors.emergency),
                SosSmsState.noNumber => (l.smsNoNumber, StkColors.emergency),
              };
              if (text == null) return const SizedBox.shrink();
              return Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Row(children: [
                  Icon(Icons.sms, color: color),
                  const SizedBox(width: 8),
                  Expanded(child: Text(text, key: const Key('sos_sms_status'), style: TextStyle(color: color, fontWeight: FontWeight.w700))),
                ]),
              );
            },
          ),
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(color: Colors.black.withValues(alpha: 0.06), borderRadius: BorderRadius.circular(10)),
            child: SelectableText(smsText, style: const TextStyle(fontFamily: 'monospace')),
          ),
          const SizedBox(height: 12),
          FilledButton.icon(
            key: const Key('sos_send_sms'),
            style: FilledButton.styleFrom(backgroundColor: StkColors.emergency),
            onPressed: () async {
              final r = await ref.read(tripProvider.notifier).sendSosSms(fix);
              smsState.value = sosSmsStateOf(r);
              if (context.mounted) showSnack(context, smsResultText(context, r, phone));
            },
            icon: const Icon(Icons.sms),
            label: Text(phone.isEmpty ? l.smsSendManual : '${l.smsSendManual} · $phone'),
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

/// Other hikers on this route right now (refreshed every 5 s while the trip is in progress).
class _RoutePeopleCard extends ConsumerWidget {
  const _RoutePeopleCard();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final c = ref.watch(routeHikersProvider);
    final fix = ref.watch(locationProvider.select((s) => s.fix));
    final hikers = c.hikers;
    return Card(
      key: const Key('trip_route_people'),
      margin: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            const Icon(Icons.groups, color: StkColors.secondary),
            const SizedBox(width: 8),
            Expanded(
              child: Text('${l.tripRoutePeople} · ${hikers.length}',
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800)),
            ),
            IconButton(
              tooltip: l.mapShowOnMap,
              icon: const Icon(Icons.terrain),
              onPressed: () => context.go('/map'),
            ),
          ]),
          if (hikers.isEmpty)
            Padding(padding: const EdgeInsets.only(top: 4), child: Text(l.tripRoutePeopleEmpty))
          else
            for (final h in hikers)
              ListTile(
                key: Key('route_hiker_${h.tripId}'),
                contentPadding: EdgeInsets.zero,
                leading: PersonAvatar(status: h.status),
                title: Text(h.name, style: const TextStyle(fontWeight: FontWeight.w800)),
                subtitle: Text([
                  hikerStatusText(l, h.status),
                  if (fix != null) formatDistance(context, haversineM(GeoPoint(fix.lat, fix.lon), GeoPoint(h.lat, h.lon))),
                  if (h.secondsSincePing != null) pingAgoText(l, h.secondsSincePing!),
                ].join(' · ')),
                trailing: const Icon(Icons.chevron_right),
                onTap: () {
                  ref.read(routeHikersProvider).focus(h.tripId);
                  context.go('/map');
                },
              ),
        ]),
      ),
    );
  }
}
