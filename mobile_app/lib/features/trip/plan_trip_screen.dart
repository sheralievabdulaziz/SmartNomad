import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/l10n.dart';
import '../../core/theme.dart';
import '../../services/offline_map_manager.dart';
import '../../state/profile.dart';
import '../../state/providers.dart';
import '../../state/trip.dart';
import '../../widgets/common.dart';
import '../assistant/weather_summary.dart';

class PlanTripScreen extends ConsumerStatefulWidget {
  const PlanTripScreen({super.key, required this.routeId});
  final int routeId;

  @override
  ConsumerState<PlanTripScreen> createState() => _PlanTripScreenState();
}

class _PlanTripScreenState extends ConsumerState<PlanTripScreen> {
  int _group = 1;
  DateTime? _return;
  bool _startNow = true;
  bool _busy = false;
  final _notes = TextEditingController();

  @override
  void dispose() {
    _notes.dispose();
    super.dispose();
  }

  Future<void> _pickReturn(DateTime initial) async {
    final now = DateTime.now();
    final d = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime(now.year, now.month, now.day),
      lastDate: now.add(const Duration(days: 30)),
    );
    if (d == null || !mounted) return;
    final t = await showTimePicker(context: context, initialTime: TimeOfDay.fromDateTime(initial));
    if (t == null) return;
    setState(() => _return = DateTime(d.year, d.month, d.day, t.hour, t.minute));
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final lang = context.contentLang;
    final route = ref.watch(routeProvider(widget.routeId)).value;
    final profile = ref.watch(profileProvider);
    final existing = ref.watch(tripProvider);
    final pack = ref.watch(offlineManagerProvider).stateFor(widget.routeId);
    final weather = ref.watch(weatherProvider(widget.routeId)).value;
    if (route == null) return Scaffold(appBar: AppBar(), body: const Center(child: CircularProgressIndicator()));

    final suggestedH = route.durationHoursMax.ceil() + 1;
    final ret = _return ?? DateTime.now().add(Duration(hours: suggestedH));
    final sunset = sunsetFrom(weather);
    String? sunsetWarning;
    if (sunset != null && !route.requiresOvernight) {
      final parts = sunset.split(':');
      final s = DateTime(ret.year, ret.month, ret.day, int.parse(parts[0]), int.parse(parts[1]));
      if (ret.isAfter(s)) sunsetWarning = l.planSunsetWarning(sunset);
    }
    final loc = MaterialLocalizations.of(context);

    return Scaffold(
      appBar: AppBar(title: Text(l.planTitle)),
      body: ListView(padding: const EdgeInsets.only(bottom: 24), children: [
        ListTile(
          leading: const Icon(Icons.hiking, color: StkColors.secondary),
          title: Text(route.name(lang), style: const TextStyle(fontWeight: FontWeight.w800)),
          subtitle: Text('${route.maxAltitudeM} m · ${route.durationText(lang)}'),
          trailing: DifficultyChip(route.difficulty),
        ),
        const DisclaimerText(),
        if (existing != null && existing.isOpen)
          InfoBanner(text: l.planActiveExists, color: StkColors.warning, icon: Icons.info),
        if (profile?.pledgeAccepted != true)
          Card(
            color: StkColors.warning.withValues(alpha: 0.2),
            child: ListTile(
              leading: const Icon(Icons.verified_outlined),
              title: Text(l.pledgeRequired),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => context.push('/pledge?next=/plan/${widget.routeId}'),
            ),
          ),
        SectionTitle(l.planReturnTime),
        Card(
          child: ListTile(
            leading: const Icon(Icons.event_available, size: 32),
            title: Text('${loc.formatMediumDate(ret)} · ${loc.formatTimeOfDay(TimeOfDay.fromDateTime(ret), alwaysUse24HourFormat: true)}',
                style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
            subtitle: Text(l.planSuggestedReturn(suggestedH)),
            trailing: const Icon(Icons.edit_calendar),
            onTap: () => _pickReturn(ret),
          ),
        ),
        if (sunsetWarning != null)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(children: [
              const Icon(Icons.wb_twilight, color: StkColors.warning),
              const SizedBox(width: 8),
              Expanded(child: Text(sunsetWarning, style: const TextStyle(fontWeight: FontWeight.w600))),
            ]),
          ),
        SectionTitle(l.planGroupSize(_group)),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Row(children: [
            IconButton.filledTonal(
              onPressed: _group > 1 ? () => setState(() => _group--) : null,
              icon: const Icon(Icons.remove),
            ),
            Expanded(child: Text('$_group', textAlign: TextAlign.center, style: const TextStyle(fontSize: 28, fontWeight: FontWeight.w900))),
            IconButton.filledTonal(
              onPressed: _group < 50 ? () => setState(() => _group++) : null,
              icon: const Icon(Icons.add),
            ),
          ]),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
          child: TextField(
            controller: _notes,
            maxLines: 3,
            decoration: InputDecoration(labelText: '${l.planNotes} (${l.commonOptional})'),
          ),
        ),
        SwitchListTile(value: _startNow, onChanged: (v) => setState(() => _startNow = v), title: Text(l.planStartNow)),
        if (pack.status != PackStatus.ready)
          Card(
            child: ListTile(
              leading: const Icon(Icons.download_for_offline, color: StkColors.accent),
              title: Text(l.planOfflinePackHint),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => context.push('/offline?route=${widget.routeId}'),
            ),
          ),
        Padding(
          padding: const EdgeInsets.all(16),
          child: FilledButton.icon(
            key: const Key('plan_create'),
            onPressed: _busy || (existing != null && existing.isOpen)
                ? null
                : () async {
                    if (profile?.pledgeAccepted != true) {
                      context.push('/pledge?next=/plan/${widget.routeId}');
                      return;
                    }
                    if (!ret.isAfter(DateTime.now())) {
                      showSnack(context, l.planReturnTooEarly, color: StkColors.emergency);
                      return;
                    }
                    setState(() => _busy = true);
                    await ref.read(tripProvider.notifier).create(
                          route: route,
                          expectedReturn: ret,
                          groupSize: _group,
                          notes: _notes.text,
                          startNow: _startNow,
                        );
                    if (!context.mounted) return;
                    if (!ref.read(isOnlineProvider)) showSnack(context, l.planSavedOffline);
                    context.pushReplacement('/trip');
                  },
            icon: const Icon(Icons.how_to_reg),
            label: Text(l.planCreate),
          ),
        ),
      ]),
    );
  }
}
