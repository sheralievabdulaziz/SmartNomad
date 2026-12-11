import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/l10n.dart';
import '../../core/theme.dart';
import '../../data/api_client.dart';
import '../../state/profile.dart';
import '../../state/providers.dart';
import '../../state/settings.dart';
import '../../state/trip.dart';
import '../../widgets/common.dart';
import '../onboarding/pledge_screen.dart';

class ProfileScreen extends ConsumerStatefulWidget {
  const ProfileScreen({super.key});

  @override
  ConsumerState<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends ConsumerState<ProfileScreen> with WidgetsBindingObserver {
  bool _busy = false;
  bool _tgRefreshing = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // The tab was opened: show the links as the server knows them now.
    WidgetsBinding.instance.addPostFrameCallback((_) => _refreshTelegram());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Back from Telegram (the user or a relative pressed Start in the bot): re-read the status.
    if (state == AppLifecycleState.resumed) _refreshTelegram();
  }

  Future<void> _refreshTelegram({bool manual = false}) async {
    if (!mounted || _tgRefreshing) return;
    setState(() => _tgRefreshing = true);
    final ok = await ref.read(profileProvider.notifier).refreshFromServer();
    if (!mounted) return;
    setState(() => _tgRefreshing = false);
    if (manual) {
      final l = context.l10n;
      showSnack(context, ok ? l.profileTgUpdated : l.profileTgNoServer, color: ok ? StkColors.success : StkColors.warning);
    }
  }

  String _tgStatus(bool linked, String username) {
    final l = context.l10n;
    if (!linked) return l.telegramNotLinked;
    return username.isEmpty ? l.telegramLinked : '${l.telegramLinked} · @$username';
  }

  Future<void> _editServer() async {
    final l = context.l10n;
    final c = TextEditingController(text: ref.read(settingsProvider).apiBaseUrl);
    final v = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(l.profileServer),
        content: TextField(controller: c, keyboardType: TextInputType.url, decoration: const InputDecoration(hintText: 'https://…')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(l.commonCancel)),
          FilledButton(onPressed: () => Navigator.pop(ctx, c.text), child: Text(l.commonSave)),
        ],
      ),
    );
    if (v != null && Uri.tryParse(v.trim())?.hasScheme == true) {
      ref.read(settingsProvider.notifier).setApiBaseUrl(v);
    }
  }

  Future<void> _demoEscalation() async {
    final l = context.l10n;
    setState(() => _busy = true);
    try {
      final res = await ref.read(apiClientProvider).demoSimulateOverdue(
            routeId: ref.read(settingsProvider).selectedRouteId,
            touristName: ref.read(profileProvider)?.name.isNotEmpty == true ? 'DEMO ${ref.read(profileProvider)!.name}' : null,
          );
      if (!mounted) return;
      final id = ((res['trip'] as Map?)?['id'] as num?)?.toInt() ?? 0;
      final base = ref.read(settingsProvider).apiBaseUrl;
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          icon: const Icon(Icons.campaign, color: StkColors.emergency, size: 40),
          title: Text(l.demoEscalationStarted(id)),
          content: Text('${res['warning'] ?? ''}\n\n${l.demoEscalationBody}'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: Text(l.commonClose)),
            FilledButton(
              onPressed: () => launchUrl(Uri.parse('$base/rescue'), mode: LaunchMode.externalApplication),
              child: Text(l.demoOpenRescue),
            ),
          ],
        ),
      );
    } on ApiException catch (e) {
      if (mounted) showSnack(context, l.commonError('$e'), color: StkColors.emergency);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _reset() async {
    final l = context.l10n;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(l.profileResetApp),
        content: Text(l.profileResetConfirm),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(l.commonCancel)),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: StkColors.emergency),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(l.commonDelete),
          ),
        ],
      ),
    );
    if (ok != true) return;
    final routes = ref.read(routesProvider).value?.routes ?? const [];
    for (final r in routes) {
      await ref.read(offlineManagerProvider).delete(r.id);
    }
    await ref.read(queueStoreProvider).clear();
    await ref.read(authStoreProvider).clear();
    await ref.read(sharedPrefsProvider).clear();
    ref.invalidate(settingsProvider);
    ref.invalidate(profileProvider);
    ref.invalidate(tripProvider);
    await ref.read(actionQueueProvider).refresh();
    if (mounted) context.go('/onboarding');
  }

  Future<void> _editSmsPhone() async {
    final l = context.l10n;
    final s = ref.read(settingsProvider);
    final p = ref.read(profileProvider);
    final v = await editTextDialog(context,
        title: l.settingsEmergencySms,
        initial: effectiveSmsPhone(s, p?.contactPhone),
        hint: '+996…',
        keyboard: TextInputType.phone,
        validate: (v) => cleanPhone(v).length < 3 ? l.smsNoNumber : null);
    if (v == null) return;
    ref.read(settingsProvider.notifier).setEmergencySmsPhone(v);
    await ref.read(smsServiceProvider).ensurePermission();
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final p = ref.watch(profileProvider);
    final s = ref.watch(settingsProvider);
    final auth = ref.watch(authStoreProvider);
    final online = ref.watch(isOnlineProvider);
    final smsPhone = effectiveSmsPhone(s, p?.contactPhone);
    final exp = switch (p?.experience) {
      'experienced' => l.expExperienced,
      'intermediate' => l.expIntermediate,
      _ => l.expBeginner,
    };

    return Scaffold(
      appBar: AppBar(title: Text(l.profileTitle)),
      body: AbsorbPointer(
        absorbing: _busy,
        child: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 32), children: [
          if (_busy) const LinearProgressIndicator(),
          // ---------------------------------------------------------- 1. personal + SMS number
          _ProfileCard(
            key: const Key('profile_card_personal'),
            title: l.profileCardPersonal,
            icon: Icons.person_outline,
            children: [
              Row(children: [
                CircleAvatar(
                  radius: 26,
                  backgroundColor: StkColors.secondary,
                  child: Text((p?.name.isNotEmpty ?? false) ? p!.name[0].toUpperCase() : '?',
                      style: const TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.w900)),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(p?.name ?? '', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800), overflow: TextOverflow.ellipsis),
                    if ((p?.phone ?? '').isNotEmpty) Text(p!.phone),
                    Text(exp, style: Theme.of(context).textTheme.bodySmall),
                  ]),
                ),
                IconButton(icon: const Icon(Icons.edit), tooltip: l.profileEdit, onPressed: () => context.push('/profile/edit')),
              ]),
              const SizedBox(height: 12),
              _StatusRow(
                key: const Key('profile_account_status'),
                icon: auth.hasToken ? Icons.cloud_done : Icons.cloud_sync_outlined,
                color: auth.hasToken ? StkColors.success : StkColors.warning,
                title: auth.hasToken ? l.profileAccountSynced : (online ? l.profileAccountLocal : l.commonOffline),
                subtitle: l.profileAutoSync,
              ),
              const Divider(height: 24),
              InkWell(
                key: const Key('profile_sms_phone'),
                borderRadius: BorderRadius.circular(8),
                onTap: _editSmsPhone,
                child: Row(children: [
                  const Icon(Icons.sms_outlined, color: StkColors.emergency),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(l.settingsEmergencySms, style: const TextStyle(fontWeight: FontWeight.w700)),
                      Text(smsPhone.isEmpty ? l.smsNoNumber : smsPhone,
                          style: TextStyle(color: smsPhone.isEmpty ? StkColors.emergency : null, fontSize: 16)),
                      Text(l.settingsEmergencySmsHint, style: Theme.of(context).textTheme.bodySmall),
                    ]),
                  ),
                  const Icon(Icons.edit),
                ]),
              ),
              const Divider(height: 24),
              if (p?.pledgeAccepted == true)
                const BadgeCard()
              else
                InkWell(
                  onTap: () => context.push('/pledge?next=/profile'),
                  child: Row(children: [
                    const Icon(Icons.verified_outlined),
                    const SizedBox(width: 12),
                    Expanded(child: Text(l.pledgeRequired)),
                    const Icon(Icons.chevron_right),
                  ]),
                ),
            ],
          ),
          // ---------------------------------------------------------- 2. Telegram for close ones
          _ProfileCard(
            key: const Key('profile_card_telegram'),
            title: l.profileCardTelegram,
            icon: Icons.telegram,
            action: _tgRefreshing
                ? const SizedBox(width: 40, height: 40, child: Padding(padding: EdgeInsets.all(10), child: CircularProgressIndicator(strokeWidth: 2)))
                : IconButton(
                    key: const Key('profile_tg_refresh'),
                    tooltip: l.profileTgRefresh,
                    icon: const Icon(Icons.refresh),
                    onPressed: () => _refreshTelegram(manual: true),
                  ),
            children: [
              _StatusRow(
                key: const Key('profile_tg_contact'),
                icon: p?.telegramContactLinked == true ? Icons.check_circle : Icons.link_off,
                color: p?.telegramContactLinked == true ? StkColors.success : StkColors.warning,
                title: l.profileTgContact,
                trailing: _tgStatus(p?.telegramContactLinked == true, p?.telegramContactUsername ?? ''),
              ),
              const SizedBox(height: 8),
              _StatusRow(
                key: const Key('profile_tg_self'),
                icon: p?.telegramSelfLinked == true ? Icons.check_circle : Icons.link_off,
                color: p?.telegramSelfLinked == true ? StkColors.success : StkColors.warning,
                title: l.profileTgSelf,
                trailing: _tgStatus(p?.telegramSelfLinked == true, p?.telegramSelfUsername ?? ''),
              ),
              const SizedBox(height: 12),
              SizedBox(
                width: double.infinity,
                child: FilledButton.tonalIcon(
                  onPressed: () async {
                    await context.push('/profile/edit');
                    _refreshTelegram();
                  },
                  icon: const Icon(Icons.telegram),
                  label: Text(l.profileTgManage),
                ),
              ),
            ],
          ),
          // ---------------------------------------------------------- 3. language & theme
          _ProfileCard(
            key: const Key('profile_card_language'),
            title: l.profileCardLanguage,
            icon: Icons.translate,
            children: [
              Wrap(spacing: 8, runSpacing: 8, children: [
                for (final code in kSupportedLanguageCodes)
                  ChoiceChip(
                    label: Text(kLanguageNativeNames[code] ?? code),
                    selected: (s.languageCode ?? Localizations.localeOf(context).languageCode) == code,
                    onSelected: (_) => ref.read(settingsProvider.notifier).setLanguage(code),
                  ),
              ]),
              const SizedBox(height: 16),
              SizedBox(
                width: double.infinity,
                child: SegmentedButton<ThemeMode>(
                  key: const Key('profile_theme'),
                  showSelectedIcon: false,
                  segments: [
                    for (final (mode, label, icon) in [
                      (ThemeMode.system, l.themeSystem, Icons.brightness_auto),
                      (ThemeMode.light, l.themeLight, Icons.light_mode),
                      (ThemeMode.dark, l.themeDark, Icons.dark_mode),
                    ])
                      ButtonSegment(
                        value: mode,
                        // Never break a word ("Систем-ная"): scale the label down instead.
                        label: FittedBox(fit: BoxFit.scaleDown, child: Text(label, maxLines: 1, softWrap: false)),
                        icon: Icon(icon, size: 18),
                      ),
                  ],
                  selected: {s.themeMode},
                  onSelectionChanged: (v) => ref.read(settingsProvider.notifier).setThemeMode(v.first),
                ),
              ),
              const SizedBox(height: 8),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                value: s.highContrast,
                onChanged: ref.read(settingsProvider.notifier).setHighContrast,
                title: Text(l.profileHighContrast),
                secondary: const Icon(Icons.wb_sunny_outlined),
              ),
            ],
          ),
          // ---------------------------------------------------------- spoiler: demo & server
          Card(
            margin: const EdgeInsets.only(top: 16),
            clipBehavior: Clip.antiAlias,
            child: ExpansionTile(
              key: const Key('profile_advanced'),
              leading: const Icon(Icons.tune),
              title: Text(l.profileAdvanced, style: const TextStyle(fontWeight: FontWeight.w800)),
              childrenPadding: const EdgeInsets.only(bottom: 8),
              children: [
                ListTile(
                  key: const Key('profile_server'),
                  leading: const Icon(Icons.dns_outlined),
                  title: Text(l.profileServer),
                  subtitle: Text(s.apiBaseUrl),
                  onTap: _editServer,
                ),
                SwitchListTile(
                  key: const Key('demo_gps'),
                  value: s.demoGps,
                  onChanged: ref.read(settingsProvider.notifier).setDemoGps,
                  title: Text(l.demoGpsToggle, style: const TextStyle(fontWeight: FontWeight.w900)),
                  subtitle: Text(l.demoGpsBody),
                  secondary: const Icon(Icons.smart_toy_outlined),
                ),
                if (s.demoGps) ...[
                  SwitchListTile(
                    value: s.demoDeviation,
                    onChanged: ref.read(settingsProvider.notifier).setDemoDeviation,
                    title: Text(l.demoDeviationToggle),
                    secondary: const Icon(Icons.wrong_location_outlined),
                  ),
                  ListTile(
                    title: Text(l.demoSpeed(s.demoSpeed.round().toString())),
                    subtitle: Slider(
                      value: s.demoSpeed,
                      min: 1,
                      max: 100,
                      divisions: 99,
                      onChanged: ref.read(settingsProvider.notifier).setDemoSpeed,
                    ),
                  ),
                ],
                ListTile(
                  leading: const Icon(Icons.campaign, color: StkColors.emergency),
                  title: Text(l.demoEscalation, style: const TextStyle(fontWeight: FontWeight.w700)),
                  subtitle: Text(l.demoEscalationBody),
                  onTap: online ? _demoEscalation : () => showSnack(context, l.offlineNeedsNetwork),
                ),
                const Divider(),
                ListTile(
                  leading: const Icon(Icons.history),
                  title: Text(l.queueTitle),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => context.push('/queue'),
                ),
                ListTile(leading: const Icon(Icons.info_outline), title: Text(l.aboutText)),
                ListTile(
                  leading: const Icon(Icons.map_outlined),
                  title: Text(l.mapAttribution, style: const TextStyle(fontSize: 12)),
                  subtitle: Text('${l.weatherSource} · © OpenStreetMap contributors © CARTO · MapLibre GL JS (BSD-3)'),
                ),
                ListTile(
                  leading: const Icon(Icons.gavel_outlined),
                  title: Text(l.profileLicenses),
                  onTap: () => showLicensePage(context: context, applicationName: l.appTitle),
                ),
                ListTile(
                  leading: const Icon(Icons.delete_forever, color: StkColors.emergency),
                  title: Text(l.profileResetApp),
                  onTap: ref.watch(tripProvider)?.isActive == true ? null : _reset,
                ),
              ],
            ),
          ),
        ]),
      ),
    );
  }
}

/// One of the profile's settings groups: a card with a title and 16 px padding.
class _ProfileCard extends StatelessWidget {
  const _ProfileCard({super.key, required this.title, required this.icon, required this.children, this.action});
  final String title;
  final IconData icon;
  final List<Widget> children;

  /// Small button at the end of the header (e.g. refresh).
  final Widget? action;

  @override
  Widget build(BuildContext context) => Card(
        margin: const EdgeInsets.only(top: 16),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [
              Icon(icon, color: StkColors.secondary),
              const SizedBox(width: 8),
              Expanded(
                child: Text(title, style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800)),
              ),
              ?action,
            ]),
            const SizedBox(height: 12),
            ...children,
          ]),
        ),
      );
}

/// Icon + text that wraps by words (never squeezed by a trailing button).
class _StatusRow extends StatelessWidget {
  const _StatusRow({super.key, required this.icon, required this.color, required this.title, this.subtitle, this.trailing});
  final IconData icon;
  final Color color;
  final String title;
  final String? subtitle;
  final String? trailing;

  @override
  Widget build(BuildContext context) => Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(icon, color: color),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
            if (subtitle != null) Text(subtitle!, style: Theme.of(context).textTheme.bodySmall),
          ]),
        ),
        if (trailing != null) ...[
          const SizedBox(width: 8),
          Flexible(child: Text(trailing!, textAlign: TextAlign.end, style: TextStyle(color: color, fontWeight: FontWeight.w700))),
        ],
      ]);
}
