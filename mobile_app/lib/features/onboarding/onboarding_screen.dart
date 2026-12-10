import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/l10n.dart';
import '../../core/theme.dart';
import '../../data/models/user_profile.dart';
import '../../state/profile.dart';
import '../../state/settings.dart';
import '../../widgets/common.dart';

/// First-run flow (also used to edit the profile with [editing] = true, which skips the language step).
class OnboardingScreen extends ConsumerStatefulWidget {
  const OnboardingScreen({super.key, this.editing = false});
  final bool editing;

  @override
  ConsumerState<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends ConsumerState<OnboardingScreen> {
  late int _step = widget.editing ? 1 : 0;
  static const _last = 4;
  final _formKeys = List.generate(5, (_) => GlobalKey<FormState>());
  late UserProfile _p = ref.read(profileProvider) ?? const UserProfile();

  late final _name = TextEditingController(text: _p.name);
  late final _phone = TextEditingController(text: _p.phone);
  late final _country = TextEditingController(text: _p.country);
  late final _age = TextEditingController(text: _p.age?.toString() ?? '');
  late final _contactName = TextEditingController(text: _p.contactName);
  late final _contactPhone = TextEditingController(text: _p.contactPhone);
  late final _blood = TextEditingController(text: _p.bloodType);
  late final _allergies = TextEditingController(text: _p.allergies);
  late final _conditions = TextEditingController(text: _p.conditions);
  late final _meds = TextEditingController(text: _p.medications);
  bool _busy = false;

  @override
  void dispose() {
    for (final c in [_name, _phone, _country, _age, _contactName, _contactPhone, _blood, _allergies, _conditions, _meds]) {
      c.dispose();
    }
    super.dispose();
  }

  UserProfile _collect() => _p.copyWith(
        name: _name.text.trim(),
        phone: _phone.text.trim(),
        country: _country.text.trim(),
        age: int.tryParse(_age.text.trim()),
        clearAge: _age.text.trim().isEmpty,
        contactName: _contactName.text.trim(),
        contactPhone: _contactPhone.text.trim(),
        bloodType: _blood.text.trim(),
        allergies: _allergies.text.trim(),
        conditions: _conditions.text.trim(),
        medications: _meds.text.trim(),
      );

  Future<void> _next() async {
    final form = _formKeys[_step].currentState;
    if (form != null && !form.validate()) return;
    if (_step >= 1) {
      _p = _collect();
      await ref.read(profileProvider.notifier).save(_p);
    }
    if (_step < _last) {
      setState(() => _step++);
      return;
    }
    // Finish
    setState(() => _busy = true);
    ref.read(profileProvider.notifier).syncAccount(); // best effort, runs in background
    if (!mounted) return;
    if (widget.editing) {
      context.pop();
    } else {
      ref.read(settingsProvider.notifier).setOnboardingDone(true);
      context.go(_p.pledgeAccepted ? '/home' : '/pledge');
    }
  }

  void _back() {
    if (_step > (widget.editing ? 1 : 0)) {
      setState(() => _step--);
    } else if (widget.editing) {
      context.pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final first = widget.editing ? 1 : 0;
    final total = _last - first + 1;
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.editing ? l.profileEdit : l.appTitle),
        leading: _step > first || widget.editing ? BackButton(onPressed: _back) : null,
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(28),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Row(children: [
              Text(l.onbStepOf(_step - first + 1, total), style: const TextStyle(color: Colors.white70)),
              const SizedBox(width: 12),
              Expanded(
                child: LinearProgressIndicator(
                  value: (_step - first + 1) / total,
                  color: StkColors.accent,
                  backgroundColor: Colors.white24,
                ),
              ),
            ]),
          ),
        ),
      ),
      body: SafeArea(
        child: Column(children: [
          Expanded(
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 220),
              child: KeyedSubtree(key: ValueKey(_step), child: _buildStep(context)),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
            child: SizedBox(
              width: double.infinity,
              child: FilledButton(
                key: const Key('onb_next'),
                onPressed: _busy || (_step == 0 && ref.watch(settingsProvider).languageCode == null) ? null : _next,
                child: Text(_step == _last ? (widget.editing ? l.commonSave : l.onbFinish) : l.commonContinue),
              ),
            ),
          ),
        ]),
      ),
    );
  }

  Widget _buildStep(BuildContext context) => switch (_step) {
        0 => _languageStep(context),
        1 => _aboutStep(context),
        2 => _experienceStep(context),
        3 => _contactStep(context),
        _ => _medicalStep(context),
      };

  Widget _languageStep(BuildContext context) {
    final l = context.l10n;
    final current = ref.watch(settingsProvider).languageCode;
    return ListView(padding: const EdgeInsets.all(20), children: [
      const Icon(Icons.landscape_rounded, size: 72, color: StkColors.secondary),
      const SizedBox(height: 8),
      Text(l.appTitle, textAlign: TextAlign.center, style: Theme.of(context).textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.w900)),
      Text(l.tagline, textAlign: TextAlign.center),
      const SizedBox(height: 28),
      Text(l.chooseLanguageTitle, style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800)),
      Text(l.chooseLanguageSubtitle),
      const SizedBox(height: 12),
      for (final code in kSupportedLanguageCodes)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: _ChoiceTile(
            key: Key('lang_$code'),
            selected: current == code,
            title: kLanguageNativeNames[code] ?? code,
            subtitle: code.toUpperCase(),
            onTap: () => ref.read(settingsProvider.notifier).setLanguage(code),
          ),
        ),
    ]);
  }

  Widget _aboutStep(BuildContext context) {
    final l = context.l10n;
    String? required(String? v) => (v == null || v.trim().isEmpty) ? l.onbRequired : null;
    return Form(
      key: _formKeys[1],
      child: ListView(padding: const EdgeInsets.all(20), children: [
        Text(l.onbProfileTitle, style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w800)),
        const SizedBox(height: 16),
        TextFormField(
          key: const Key('onb_name'),
          controller: _name,
          textCapitalization: TextCapitalization.words,
          decoration: InputDecoration(labelText: l.onbName, prefixIcon: const Icon(Icons.person_outline)),
          validator: required,
        ),
        const SizedBox(height: 12),
        TextFormField(
          key: const Key('onb_phone'),
          controller: _phone,
          keyboardType: TextInputType.phone,
          decoration: InputDecoration(labelText: l.onbPhone, hintText: '+996 555 123 456', prefixIcon: const Icon(Icons.phone)),
          validator: (v) => required(v) ?? (RegExp(r'^\+?[0-9 ()-]{5,32}$').hasMatch(v!.trim()) ? null : l.onbInvalidPhone),
        ),
        const SizedBox(height: 12),
        TextFormField(
          controller: _country,
          textCapitalization: TextCapitalization.words,
          decoration: InputDecoration(labelText: l.onbCountry, prefixIcon: const Icon(Icons.flag_outlined)),
        ),
        const SizedBox(height: 12),
        TextFormField(
          controller: _age,
          keyboardType: TextInputType.number,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
          decoration: InputDecoration(labelText: l.onbAge, prefixIcon: const Icon(Icons.cake_outlined)),
          validator: (v) {
            if (v == null || v.isEmpty) return null;
            final a = int.tryParse(v);
            return (a == null || a < 5 || a > 100) ? l.onbInvalidAge : null;
          },
        ),
      ]),
    );
  }

  Widget _experienceStep(BuildContext context) {
    final l = context.l10n;
    final t = Theme.of(context).textTheme;
    return ListView(padding: const EdgeInsets.all(20), children: [
      Text(l.onbExperienceTitle, style: t.titleLarge?.copyWith(fontWeight: FontWeight.w800)),
      const SizedBox(height: 8),
      for (final (v, label, icon) in [
        ('beginner', l.expBeginner, Icons.directions_walk),
        ('intermediate', l.expIntermediate, Icons.hiking),
        ('experienced', l.expExperienced, Icons.terrain),
      ])
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: _ChoiceTile(
            selected: _p.experience == v,
            title: label,
            icon: icon,
            onTap: () => setState(() => _p = _p.copyWith(experience: v)),
          ),
        ),
      const SizedBox(height: 16),
      Text(l.onbFitnessTitle, style: t.titleLarge?.copyWith(fontWeight: FontWeight.w800)),
      const SizedBox(height: 8),
      SegmentedButton<String>(
        segments: [
          ButtonSegment(value: 'low', label: Text(l.fitLow)),
          ButtonSegment(value: 'medium', label: Text(l.fitMedium)),
          ButtonSegment(value: 'high', label: Text(l.fitHigh)),
        ],
        selected: {_p.fitness},
        onSelectionChanged: (s) => setState(() => _p = _p.copyWith(fitness: s.first)),
      ),
      const SizedBox(height: 20),
      Text(l.onbDaysInKg(_p.daysInKg), style: t.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
      Slider(
        value: _p.daysInKg.clamp(0, 30).toDouble(),
        max: 30,
        divisions: 30,
        label: '${_p.daysInKg}',
        onChanged: (v) => setState(() => _p = _p.copyWith(daysInKg: v.round())),
      ),
      const SizedBox(height: 8),
      Text(l.onbGearTitle, style: t.titleLarge?.copyWith(fontWeight: FontWeight.w800)),
      CheckboxListTile(
        value: _p.hasTent,
        title: Text(l.gearTent),
        secondary: const Icon(Icons.holiday_village_outlined),
        onChanged: (v) => setState(() => _p = _p.copyWith(hasTent: v)),
      ),
      CheckboxListTile(
        value: _p.hasFirstAid,
        title: Text(l.gearFirstAid),
        secondary: const Icon(Icons.medical_services_outlined),
        onChanged: (v) => setState(() => _p = _p.copyWith(hasFirstAid: v)),
      ),
      CheckboxListTile(
        value: _p.hasWarmClothes,
        title: Text(l.gearWarmClothes),
        secondary: const Icon(Icons.ac_unit),
        onChanged: (v) => setState(() => _p = _p.copyWith(hasWarmClothes: v)),
      ),
      CheckboxListTile(
        value: _p.hasPowerBank,
        title: Text(l.gearPowerBank),
        secondary: const Icon(Icons.battery_charging_full),
        onChanged: (v) => setState(() => _p = _p.copyWith(hasPowerBank: v)),
      ),
    ]);
  }

  Future<void> _telegram({required bool contact}) async {
    final l = context.l10n;
    _p = _collect();
    await ref.read(profileProvider.notifier).save(_p);
    setState(() => _busy = true);
    final links = await ref.read(profileProvider.notifier).telegramLinks();
    if (!mounted) return;
    setState(() => _busy = false);
    if (links == null) {
      showSnack(context, l.onbTelegramNeedsAccount);
      return;
    }
    if (contact) {
      await SharePlus.instance.share(ShareParams(text: l.onbTelegramShareText(links['contact_link'] as String)));
    } else {
      await launchUrl(Uri.parse(links['self_link'] as String), mode: LaunchMode.externalApplication);
    }
  }

  Widget _contactStep(BuildContext context) {
    final l = context.l10n;
    final p = ref.watch(profileProvider) ?? _p;
    return Form(
      key: _formKeys[3],
      child: ListView(padding: const EdgeInsets.all(20), children: [
        Text(l.onbContactTitle, style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w800)),
        Text(l.onbContactSubtitle),
        const SizedBox(height: 16),
        TextFormField(
          controller: _contactName,
          textCapitalization: TextCapitalization.words,
          decoration: InputDecoration(labelText: l.onbContactName, prefixIcon: const Icon(Icons.favorite_outline)),
        ),
        const SizedBox(height: 12),
        TextFormField(
          controller: _contactPhone,
          keyboardType: TextInputType.phone,
          decoration: InputDecoration(labelText: l.onbContactPhone, prefixIcon: const Icon(Icons.phone_in_talk_outlined)),
          validator: (v) => (v == null || v.trim().isEmpty || RegExp(r'^\+?[0-9 ()-]{5,32}$').hasMatch(v.trim()))
              ? null
              : l.onbInvalidPhone,
        ),
        const SizedBox(height: 24),
        Card(
          margin: EdgeInsets.zero,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                const Icon(Icons.telegram, color: StkColors.accent, size: 28),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(l.onbTelegramTitle,
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800)),
                ),
              ]),
              const SizedBox(height: 6),
              Text(l.onbTelegramBody),
              const SizedBox(height: 12),
              OutlinedButton.icon(
                onPressed: _busy ? null : () => _telegram(contact: true),
                icon: Icon(p.telegramContactLinked ? Icons.check_circle : Icons.send),
                label: Text(l.onbTelegramLinkContact),
              ),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed: _busy ? null : () => _telegram(contact: false),
                icon: Icon(p.telegramSelfLinked ? Icons.check_circle : Icons.link),
                label: Text(l.onbTelegramLinkSelf),
              ),
              const SizedBox(height: 8),
              Text(l.onbTelegramNeedsAccount, style: Theme.of(context).textTheme.bodySmall),
            ]),
          ),
        ),
      ]),
    );
  }

  Widget _medicalStep(BuildContext context) {
    final l = context.l10n;
    return ListView(padding: const EdgeInsets.all(20), children: [
      Row(children: [
        const Icon(Icons.medical_information_outlined, color: StkColors.emergency, size: 30),
        const SizedBox(width: 8),
        Expanded(
          child: Text('${l.onbMedicalTitle} (${l.commonOptional})',
              style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w800)),
        ),
      ]),
      const SizedBox(height: 4),
      Text(l.onbMedicalSubtitle),
      const SizedBox(height: 16),
      TextField(controller: _blood, decoration: InputDecoration(labelText: l.medBloodType, hintText: 'A(II) Rh+')),
      const SizedBox(height: 12),
      TextField(controller: _allergies, decoration: InputDecoration(labelText: l.medAllergies)),
      const SizedBox(height: 12),
      TextField(controller: _conditions, decoration: InputDecoration(labelText: l.medConditions)),
      const SizedBox(height: 12),
      TextField(controller: _meds, decoration: InputDecoration(labelText: l.medMedications)),
      const SizedBox(height: 16),
      Text(l.notOfficialService, style: Theme.of(context).textTheme.bodySmall),
    ]);
  }
}

class _ChoiceTile extends StatelessWidget {
  const _ChoiceTile({super.key, required this.selected, required this.title, required this.onTap, this.subtitle, this.icon});
  final bool selected;
  final String title;
  final String? subtitle;
  final IconData? icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: selected ? StkColors.accent.withValues(alpha: 0.2) : scheme.surfaceContainerHighest.withValues(alpha: 0.5),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: selected ? StkColors.accent : Colors.transparent, width: 2),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
          child: Row(children: [
            if (icon != null) ...[Icon(icon, size: 28), const SizedBox(width: 12)],
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(title, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
                if (subtitle != null) Text(subtitle!),
              ]),
            ),
            Icon(selected ? Icons.radio_button_checked : Icons.radio_button_off, color: selected ? StkColors.accent : null),
          ]),
        ),
      ),
    );
  }
}
