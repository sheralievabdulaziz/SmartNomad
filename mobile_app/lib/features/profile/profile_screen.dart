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

class _ProfileScreenState extends ConsumerState<ProfileScreen> {
  bool _busy = false;

  Future<void> _syncAccount({String? password}) async {
    final l = context.l10n;
    setState(() => _busy = true);
    final r = await ref.read(profileProvider.notifier).syncAccount(password: password);
    if (!mounted) return;
    setState(() => _busy = false);
    switch (r) {
      case AccountSyncResult.synced:
        showSnack(context, l.profileAccountSynced, color: StkColors.success);
        ref.read(actionQueueProvider).flush(force: true);
      case AccountSyncResult.offline:
        showSnack(context, l.offlineNeedsNetwork);
      case AccountSyncResult.phoneTaken:
        final pw = await _askPassword();
        if (pw != null && pw.isNotEmpty) await _syncAccount(password: pw);
      case AccountSyncResult.failed:
        showSnack(context, l.commonError('account'), color: StkColors.emergency);
    }
  }

  Future<String?> _askPassword() {
    final l = context.l10n;
    final c = TextEditingController();
    return showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(l.profileSignIn),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(l.profileLoginExisting),
          const SizedBox(height: 12),
          TextField(controller: c, obscureText: true, decoration: InputDecoration(labelText: l.profilePassword)),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(l.commonCancel)),
          FilledButton(onPressed: () => Navigator.pop(ctx, c.text), child: Text(l.profileSignIn)),
        ],
      ),
    );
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

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final p = ref.watch(profileProvider);
    final s = ref.watch(settingsProvider);
    final auth = ref.watch(authStoreProvider);
    final online = ref.watch(isOnlineProvider);
    final exp = switch (p?.experience) {
      'experienced' => l.expExperienced,
      'intermediate' => l.expIntermediate,
      _ => l.expBeginner,
    };

    return Scaffold(
      appBar: AppBar(title: Text(l.profileTitle)),
      body: AbsorbPointer(
        absorbing: _busy,
        child: ListView(padding: const EdgeInsets.only(bottom: 32), children: [
          if (_busy) const LinearProgressIndicator(),
          ListTile(
            leading: CircleAvatar(
              radius: 28,
              backgroundColor: StkColors.secondary,
              child: Text((p?.name.isNotEmpty ?? false) ? p!.name[0].toUpperCase() : '?',
                  style: const TextStyle(color: Colors.white, fontSize: 24, fontWeight: FontWeight.w900)),
            ),
            title: Text(p?.name ?? '', style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
            subtitle: Text('${p?.phone ?? ''}\n$exp'),
            isThreeLine: true,
            trailing: IconButton(icon: const Icon(Icons.edit), tooltip: l.profileEdit, onPressed: () => context.push('/profile/edit')),
          ),
          SectionTitle(l.profileBadges),
          if (p?.pledgeAccepted == true)
            const Padding(padding: EdgeInsets.symmetric(horizontal: 16), child: BadgeCard())
          else
            ListTile(
              leading: const Icon(Icons.verified_outlined),
              title: Text(l.pledgeRequired),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => context.push('/pledge?next=/profile'),
            ),
          SectionTitle(l.profileAccount),
          ListTile(
            leading: Icon(auth.hasToken ? Icons.cloud_done : Icons.phone_android,
                color: auth.hasToken ? StkColors.success : StkColors.warning),
            title: Text(auth.hasToken ? l.profileAccountSynced : l.profileAccountLocal),
            trailing: TextButton(onPressed: online ? _syncAccount : null, child: Text(l.profileSyncAccount)),
          ),
          ListTile(
            leading: const Icon(Icons.telegram, color: StkColors.accent),
            title: Text(l.profileTelegram),
            subtitle: Text('${l.onbContactTitle}: ${p?.telegramContactLinked == true ? l.telegramLinked : l.telegramNotLinked}'
                ' · ${l.navProfile}: ${p?.telegramSelfLinked == true ? l.telegramLinked : l.telegramNotLinked}'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => context.push('/profile/edit'),
          ),
          ListTile(
            key: const Key('profile_sms_phone'),
            leading: const Icon(Icons.sms_outlined, color: StkColors.emergency),
            title: Text(l.settingsEmergencySms),
            subtitle: Text(
              '${effectiveSmsPhone(s, p?.contactPhone).isEmpty ? l.smsNoNumber : effectiveSmsPhone(s, p?.contactPhone)}\n'
              '${l.settingsEmergencySmsHint}',
            ),
            isThreeLine: true,
            trailing: const Icon(Icons.edit),
            onTap: () async {
              final v = await editTextDialog(context,
                  title: l.settingsEmergencySms,
                  initial: effectiveSmsPhone(s, p?.contactPhone),
                  hint: '+996…',
                  keyboard: TextInputType.phone,
                  validate: (v) => cleanPhone(v).length < 3 ? l.smsNoNumber : null);
              if (v != null) ref.read(settingsProvider.notifier).setEmergencySmsPhone(v);
              if (v != null) await ref.read(smsServiceProvider).ensurePermission();
            },
          ),
          ListTile(
            leading: const Icon(Icons.dns_outlined),
            title: Text(l.profileServer),
            subtitle: Text(s.apiBaseUrl),
            onTap: _editServer,
          ),
          SectionTitle(l.profileLanguage),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Wrap(spacing: 8, children: [
              for (final code in kSupportedLanguageCodes)
                ChoiceChip(
                  label: Text(kLanguageNativeNames[code] ?? code),
                  selected: (s.languageCode ?? Localizations.localeOf(context).languageCode) == code,
                  onSelected: (_) => ref.read(settingsProvider.notifier).setLanguage(code),
                ),
            ]),
          ),
          SectionTitle(l.profileTheme),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: SegmentedButton<ThemeMode>(
              segments: [
                ButtonSegment(value: ThemeMode.system, label: Text(l.themeSystem), icon: const Icon(Icons.brightness_auto)),
                ButtonSegment(value: ThemeMode.light, label: Text(l.themeLight), icon: const Icon(Icons.light_mode)),
                ButtonSegment(value: ThemeMode.dark, label: Text(l.themeDark), icon: const Icon(Icons.dark_mode)),
              ],
              selected: {s.themeMode},
              onSelectionChanged: (v) => ref.read(settingsProvider.notifier).setThemeMode(v.first),
            ),
          ),
          SwitchListTile(
            value: s.highContrast,
            onChanged: ref.read(settingsProvider.notifier).setHighContrast,
            title: Text(l.profileHighContrast),
            secondary: const Icon(Icons.wb_sunny_outlined),
          ),
          // ------------------------------------------------------------------ Demo mode
          SectionTitle(l.profileDemoTitle),
          Card(
            color: StkColors.warning.withValues(alpha: 0.12),
            child: Column(children: [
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
            ]),
          ),
          SectionTitle(l.profileAbout),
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
            leading: const Icon(Icons.history),
            title: Text(l.queueTitle),
            onTap: () => context.push('/queue'),
          ),
          ListTile(
            leading: const Icon(Icons.delete_forever, color: StkColors.emergency),
            title: Text(l.profileResetApp),
            onTap: ref.watch(tripProvider)?.isActive == true ? null : _reset,
          ),
        ]),
      ),
    );
  }
}
