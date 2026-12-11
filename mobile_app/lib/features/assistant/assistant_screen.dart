import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/l10n.dart';
import '../../core/theme.dart';
import '../../data/api_client.dart';
import '../../services/emergency_phrases.dart';
import '../../services/offline_knowledge.dart';
import '../../services/phrasebook.dart';
import '../../state/providers.dart';
import '../../state/settings.dart';
import '../../state/trip.dart';
import '../../widgets/common.dart';
import '../../widgets/mic_button.dart';
import '../../widgets/voice_record_button.dart';
import 'chat_controller.dart';
import 'recommendation_card.dart';

/// AI Assistant: chat (+ recommended-route card), AI Translator with TTS, offline Phrasebook.
class AssistantScreen extends StatelessWidget {
  const AssistantScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    return DefaultTabController(
      length: 3,
      child: Scaffold(
        appBar: AppBar(
          title: Text(l.navAssistant),
          bottom: TabBar(
            labelColor: Colors.white,
            unselectedLabelColor: Colors.white70,
            indicatorColor: StkColors.accent,
            tabs: [
              Tab(icon: const Icon(Icons.chat_bubble_outline), text: l.assistantTabChat),
              Tab(icon: const Icon(Icons.translate), text: l.assistantTabTranslator),
              Tab(icon: const Icon(Icons.menu_book), text: l.assistantTabPhrasebook),
            ],
          ),
        ),
        body: const TabBarView(children: [ChatTab(), TranslatorTab(), PhrasebookTab()]),
      ),
    );
  }
}

// -----------------------------------------------------------------------------------------------
class ChatTab extends ConsumerStatefulWidget {
  const ChatTab({super.key});

  @override
  ConsumerState<ChatTab> createState() => _ChatTabState();
}

class _ChatTabState extends ConsumerState<ChatTab> {
  final _input = TextEditingController();
  final _scroll = ScrollController();

  @override
  void dispose() {
    _input.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _send(String text) async {
    _input.clear();
    final f = ref.read(chatProvider.notifier).send(text, context.contentLang);
    setState(() {});
    await f;
    if (!mounted) return;
    setState(() {});
    await Future<void>.delayed(const Duration(milliseconds: 50));
    if (_scroll.hasClients) {
      _scroll.animateTo(_scroll.position.maxScrollExtent, duration: const Duration(milliseconds: 300), curve: Curves.easeOut);
    }
  }

  String _sourceLabel(ChatEntry e) {
    final l = context.l10n;
    return e.source == ChatSource.gemini ? l.chatSourceGemini : l.chatSourceOffline;
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final entries = ref.watch(chatProvider);
    final busy = ref.read(chatProvider.notifier).busy;
    final online = ref.watch(isOnlineProvider);
    final routes = ref.watch(routesProvider).value;
    final routeId = ref.watch(tripProvider)?.routeId ?? ref.watch(settingsProvider.select((s) => s.selectedRouteId));
    final routeName = routeId == null ? null : routes?.byId(routeId)?.name(context.contentLang);
    return Column(children: [
      if (!online) InfoBanner(text: l.assistantOffline, color: StkColors.warning, icon: Icons.wifi_off),
      Expanded(
        child: ListView(controller: _scroll, padding: const EdgeInsets.symmetric(vertical: 8), children: [
          _Bubble(fromUser: false, text: l.assistantWelcome),
          for (final e in entries) ...[
            _Bubble(
              fromUser: e.fromUser,
              text: e.offline ? offlineTopicById(e.text).text(context.contentLang) : e.text,
              footer: e.fromUser ? null : _sourceLabel(e),
              footerColor: e.source == ChatSource.gemini ? StkColors.secondary : StkColors.warning,
            ),
            if (e.response != null) RecommendationCard(response: e.response!),
          ],
          if (busy) const Padding(padding: EdgeInsets.all(12), child: Center(child: CircularProgressIndicator())),
        ]),
      ),
      if (routeName != null)
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 2, 16, 2),
          child: Row(children: [
            const Icon(Icons.place_outlined, size: 16),
            const SizedBox(width: 4),
            Expanded(
              child: Text(l.chatRouteContext(routeName),
                  key: const Key('chat_route_context'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.labelMedium),
            ),
          ]),
        ),
      // Quick-action starter chips stay available above the free-text / voice input.
      SizedBox(
        height: 44,
        child: SingleChildScrollView(
          key: const Key('chat_chips'),
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: Row(children: [
            for (final s in [l.assistantSuggest1, l.assistantSuggest2, l.assistantSuggest3, l.assistantSuggest4])
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: ActionChip(label: Text(s), onPressed: busy ? null : () => _send(s)),
              ),
          ]),
        ),
      ),
      SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(8, 4, 8, 8),
          child: Row(children: [
            MicButton(
              lang: () => context.contentLang,
              onText: (t) => setState(() => _input.text = t),
              onDone: (t) {
                if (t.trim().isNotEmpty && !ref.read(chatProvider.notifier).busy) _send(t);
              },
            ),
            const SizedBox(width: 6),
            Expanded(
              child: TextField(
                key: const Key('chat_input'),
                controller: _input,
                minLines: 1,
                maxLines: 4,
                textInputAction: TextInputAction.send,
                onSubmitted: _send,
                decoration: InputDecoration(hintText: l.assistantHint, isDense: true),
              ),
            ),
            const SizedBox(width: 8),
            IconButton.filled(
              tooltip: l.assistantSend,
              onPressed: busy ? null : () => _send(_input.text),
              icon: const Icon(Icons.send),
              iconSize: 26,
            ),
          ]),
        ),
      ),
    ]);
  }
}

class _Bubble extends StatelessWidget {
  const _Bubble({required this.fromUser, required this.text, this.footer, this.footerColor});
  final bool fromUser;
  final String text;
  final String? footer;
  final Color? footerColor;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Align(
      alignment: fromUser ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.86),
        margin: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: fromUser ? StkColors.secondary : scheme.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(16),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SelectableText(text, style: TextStyle(color: fromUser ? Colors.white : scheme.onSurface, fontSize: 15)),
          if (footer != null)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(footer!,
                  key: const Key('chat_source'),
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(color: footerColor, fontWeight: FontWeight.w700)),
            ),
        ]),
      ),
    );
  }
}

// -----------------------------------------------------------------------------------------------
const _langs = ['ky', 'ru', 'en'];
const _flags = {'ky': '🇰🇬', 'ru': '🇷🇺', 'en': '🇬🇧'};

class TranslatorTab extends ConsumerStatefulWidget {
  const TranslatorTab({super.key});

  @override
  ConsumerState<TranslatorTab> createState() => _TranslatorTabState();
}

class _TranslatorTabState extends ConsumerState<TranslatorTab> {
  final _input = TextEditingController();
  String? _source; // null = auto
  String _target = 'ky';
  bool _busy = false;
  bool _voiceBusy = false;
  Map<String, String> _out = const {};
  String? _note;
  bool _important = false;
  // Last voice result: what was heard (original) and in which language.
  String? _heard;
  String? _heardLang;

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  /// Voice: the WAV goes to the server → Gemini recognises the speech (ky / ru / en, even one word)
  /// and translates it → we show both and read the translation aloud.
  Future<void> _translateVoice(File file) async {
    final l = context.l10n;
    if (!ref.read(isOnlineProvider)) {
      showSnack(context, l.voiceNeedsInternet, color: StkColors.warning);
      return;
    }
    setState(() => _voiceBusy = true);
    try {
      final r = await ref.read(apiClientProvider).translateAudio(file.path, target: _target, source: _source);
      if (!mounted) return;
      final heard = '${r['recognized_text'] ?? ''}'.trim();
      final translated = '${r['translated_text'] ?? ''}'.trim();
      if (heard.isEmpty || r['no_speech'] == true) {
        setState(() => _voiceBusy = false);
        showSnack(context, voiceNoSpeechText(l, r), color: StkColors.warning);
        return;
      }
      final important = r['important'] == true;
      final book = (r['phrasebook'] as Map?)?.cast<String, dynamic>();
      setState(() {
        _voiceBusy = false;
        _heard = heard;
        _heardLang = '${r['detected_lang'] ?? ''}';
        _important = important;
        _out = {
          if (book != null)
            for (final k in _langs)
              if (book[k] is String) k: book[k] as String,
          _target: translated,
        };
        _note = important ? l.translatorBothLocal : null;
        _input.text = heard;
      });
      if (translated.isNotEmpty) await _speak(translated, _target);
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() => _voiceBusy = false);
      showSnack(context, voiceErrorText(l, e), color: StkColors.warning);
    }
  }

  Future<void> _translate() async {
    final l = context.l10n;
    final text = _input.text.trim();
    if (text.isEmpty) return;
    FocusScope.of(context).unfocus();
    setState(() => _busy = true);
    Map<String, String> out = {};
    String? note;
    var important = false;
    try {
      if (!ref.read(connectivityProvider).isOnline) throw Exception('offline');
      final r = await ref.read(apiClientProvider).translate(text, _target, source: _source);
      important = r['important'] == true;
      out[_target] = '${r['translated_text'] ?? r['translation'] ?? ''}';
      for (final k in _langs) {
        if (r[k] is String) out[k] = r[k] as String;
      }
      if (r['both_local'] != null || important) note = l.translatorBothLocal;
    } catch (_) {
      final book = await ref.read(phrasebookProvider.future);
      final m = book.match(text);
      if (m != null) {
        out = {for (final k in _langs) k: m.phrase.text(k)};
        important = m.phrase.important;
        note = important ? '${l.translatorOfflineMatch} · ${l.translatorBothLocal}' : l.translatorOfflineMatch;
      } else {
        note = l.translatorNoMatch;
      }
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _out = out;
      _note = note;
      _important = important;
      _heard = null;
      _heardLang = null;
    });
  }

  void _clear() {
    _input.clear();
    setState(() {
      _out = const {};
      _note = null;
      _important = false;
      _heard = null;
      _heardLang = null;
    });
  }

  Future<void> _speak(String text, String lang) async {
    final fallback = await ref.read(ttsProvider).speak(text, lang);
    if (fallback && mounted) showSnack(context, context.l10n.ttsVoiceFallback);
  }

  /// Offline phrase: shown huge at once (to show a local) and read aloud in the target language.
  Future<void> _showPhrase(EmergencyPhrase p) async {
    final speakLang = _target;
    unawaited(_speak(p.text(speakLang), speakLang));
    await showDialog<void>(
      context: context,
      builder: (ctx) => Dialog(
        insetPadding: const EdgeInsets.all(16),
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text('🇰🇬 ${p.ky}', key: const Key('phrase_big_ky'), style: const TextStyle(fontSize: 34, fontWeight: FontWeight.w900, height: 1.15)),
            const SizedBox(height: 16),
            Text('🇷🇺 ${p.ru}', style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w700)),
            const SizedBox(height: 8),
            Text('🇬🇧 ${p.en}', style: TextStyle(fontSize: 18, color: Theme.of(ctx).colorScheme.onSurfaceVariant)),
            const SizedBox(height: 20),
            Row(children: [
              Expanded(
                child: FilledButton.icon(
                  onPressed: () => _speak(p.text(speakLang), speakLang),
                  icon: const Icon(Icons.volume_up),
                  label: Text(context.l10n.translatorSpeak),
                ),
              ),
              const SizedBox(width: 8),
              TextButton(onPressed: () => Navigator.pop(ctx), child: Text(context.l10n.commonClose)),
            ]),
          ]),
        ),
      ),
    );
  }

  static const _phraseIcons = {
    'help': Icons.sos,
    'village': Icons.holiday_village_outlined,
    'injured': Icons.medical_services_outlined,
    'water_food': Icons.water_drop_outlined,
    'lost': Icons.wrong_location_outlined,
    'rescue': Icons.health_and_safety_outlined,
  };

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final uiLang = context.contentLang;
    final shown = <String>[
      _target,
      if (_important) ...['ky', 'ru'].where((k) => k != _target),
    ].where((k) => (_out[k] ?? '').isNotEmpty).toList();
    return ListView(padding: const EdgeInsets.all(16), children: [
      Row(children: [
        Expanded(
          child: DropdownButtonFormField<String?>(
            initialValue: _source,
            isExpanded: true,
            decoration: InputDecoration(labelText: l.translatorFrom),
            items: [
              DropdownMenuItem(value: null, child: Text(l.translatorAuto)),
              for (final k in _langs)
                DropdownMenuItem(value: k, child: Text('${_flags[k]} ${kLanguageNativeNames[k]}', overflow: TextOverflow.ellipsis)),
            ],
            onChanged: (v) => setState(() => _source = v),
          ),
        ),
        const Padding(padding: EdgeInsets.symmetric(horizontal: 8), child: Icon(Icons.arrow_forward)),
        Expanded(
          child: DropdownButtonFormField<String>(
            initialValue: _target,
            isExpanded: true,
            decoration: InputDecoration(labelText: l.translatorTo),
            items: [
              for (final k in _langs)
                DropdownMenuItem(value: k, child: Text('${_flags[k]} ${kLanguageNativeNames[k]}', overflow: TextOverflow.ellipsis)),
            ],
            onChanged: (v) => setState(() => _target = v ?? 'ky'),
          ),
        ),
      ]),
      // ---------------------------------------------------------------- text translation (top)
      const SizedBox(height: 12),
      ValueListenableBuilder<TextEditingValue>(
        valueListenable: _input,
        builder: (context, value, _) => TextField(
          key: const Key('translator_input'),
          controller: _input,
          minLines: 1,
          maxLines: 4,
          textInputAction: TextInputAction.done,
          onSubmitted: (_) => _translate(),
          decoration: InputDecoration(
            hintText: l.translatorInputHint,
            border: const OutlineInputBorder(),
            suffixIcon: value.text.isEmpty
                ? null
                : IconButton(
                    key: const Key('translator_clear'),
                    tooltip: l.translatorClear,
                    icon: const Icon(Icons.clear),
                    onPressed: _clear,
                  ),
          ),
        ),
      ),
      const SizedBox(height: 8),
      FilledButton.icon(
        key: const Key('translator_translate'),
        style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
        onPressed: _busy ? null : _translate,
        icon: _busy
            ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
            : const Icon(Icons.translate),
        label: Text(l.translatorTranslate),
      ),
      if (_heard != null)
        Card(
          key: const Key('voice_result'),
          margin: const EdgeInsets.only(top: 12),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('${l.voiceYouSaid}${_flags[_heardLang] != null ? ' ${_flags[_heardLang]}' : ''}',
                  style: Theme.of(context).textTheme.labelLarge),
              const SizedBox(height: 4),
              Text(_heard!, key: const Key('voice_heard'), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
            ]),
          ),
        ),
      if (_note != null)
        Padding(
          padding: const EdgeInsets.only(top: 12),
          child: Text(_note!, style: TextStyle(color: _important ? StkColors.emergency : StkColors.secondary, fontWeight: FontWeight.w700)),
        ),
      for (final k in shown)
        Card(
          margin: const EdgeInsets.only(top: 8),
          color: k == _target ? StkColors.primary.withValues(alpha: 0.08) : null,
          child: ListTile(
            leading: Text(_flags[k]!, style: const TextStyle(fontSize: 26)),
            title: Text(_out[k]!, key: Key('translation_$k'), style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w800)),
            subtitle: k == _target ? Text(l.voiceTranslation) : null,
            trailing: IconButton(
              tooltip: l.translatorSpeak,
              icon: const Icon(Icons.volume_up, size: 30),
              onPressed: () => _speak(_out[k]!, k),
            ),
          ),
        ),
      const SizedBox(height: 16),
      Center(
        child: VoiceRecordButton(
          key: const Key('translator_mic'),
          size: 88,
          busy: _voiceBusy,
          onRecorded: _translateVoice,
        ),
      ),
      // ---------------------------------------------------------------- offline emergency phrases
      Padding(
        padding: const EdgeInsets.only(top: 20, bottom: 8),
        child: Text(l.emergencyPhrasebookTitle,
            key: const Key('emergency_phrasebook_title'),
            style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800)),
      ),
      GridView.builder(
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        itemCount: kEmergencyPhrases.length,
        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: 2,
          mainAxisExtent: 104,
          mainAxisSpacing: 8,
          crossAxisSpacing: 8,
        ),
        itemBuilder: (context, i) {
          final p = kEmergencyPhrases[i];
          final first = uiLang == 'ky' ? p.ky : (uiLang == 'en' ? p.en : p.ru);
          final second = uiLang == 'ky' ? p.ru : p.ky;
          return FilledButton.tonal(
            key: Key('emergency_phrase_${p.id}'),
            style: FilledButton.styleFrom(
              padding: const EdgeInsets.all(10),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
              backgroundColor: p.id == 'help' || p.id == 'rescue' ? StkColors.emergency.withValues(alpha: 0.14) : null,
            ),
            onPressed: () => _showPhrase(p),
            child: Row(children: [
              Icon(_phraseIcons[p.id] ?? Icons.chat, size: 28),
              const SizedBox(width: 8),
              Expanded(
                child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(first, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
                  Text(second, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13)),
                ]),
              ),
            ]),
          );
        },
      ),
    ]);
  }
}

// -----------------------------------------------------------------------------------------------
class PhrasebookTab extends ConsumerStatefulWidget {
  const PhrasebookTab({super.key});

  @override
  ConsumerState<PhrasebookTab> createState() => _PhrasebookTabState();
}

class _PhrasebookTabState extends ConsumerState<PhrasebookTab> {
  String _query = '';
  String? _category;

  String _catLabel(BuildContext context, String c) => switch (c) {
        'emergency' => context.l10n.phraseCatEmergency,
        'navigation' => context.l10n.phraseCatNavigation,
        'accommodation' => context.l10n.phraseCatAccommodation,
        _ => context.l10n.phraseCatBasic,
      };

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final lang = context.contentLang;
    final async = ref.watch(phrasebookProvider);
    return async.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (e, _) => Center(child: Text(l.commonError('$e'))),
      data: (Phrasebook book) {
        final list = book.search(_query).where((p) => _category == null || p.category == _category).toList();
        return Column(children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
            child: TextField(
              onChanged: (v) => setState(() => _query = v),
              decoration: InputDecoration(prefixIcon: const Icon(Icons.search), hintText: l.phrasebookSearch, isDense: true),
            ),
          ),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
            child: Row(children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: ChoiceChip(label: Text(l.filterAll), selected: _category == null, onSelected: (_) => setState(() => _category = null)),
              ),
              for (final c in book.categories)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: ChoiceChip(
                    label: Text(_catLabel(context, c)),
                    selected: _category == c,
                    onSelected: (_) => setState(() => _category = c),
                  ),
                ),
            ]),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Align(alignment: Alignment.centerLeft, child: Text(l.phrasebookCount(book.phrases.length))),
          ),
          Expanded(
            child: ListView.builder(
              itemCount: list.length,
              itemBuilder: (_, i) {
                final p = list[i];
                return Card(
                  color: p.important ? StkColors.emergency.withValues(alpha: 0.08) : null,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(14, 10, 4, 10),
                    child: Row(children: [
                      Expanded(
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text(p.text(lang), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
                          const SizedBox(height: 4),
                          Text('🇰🇬 ${p.ky}', style: const TextStyle(fontSize: 18)),
                          Text('🇷🇺 ${p.ru}'),
                          if (lang != 'en') Text('🇬🇧 ${p.en}', style: Theme.of(context).textTheme.bodySmall),
                        ]),
                      ),
                      Column(children: [
                        IconButton(
                          tooltip: '${l.translatorSpeak} KY',
                          icon: const Icon(Icons.volume_up),
                          onPressed: () async {
                            final fb = await ref.read(ttsProvider).speak(p.ky, 'ky');
                            if (fb && context.mounted) showSnack(context, l.ttsVoiceFallback);
                          },
                        ),
                        IconButton(
                          tooltip: '${l.translatorSpeak} RU',
                          icon: const Icon(Icons.record_voice_over_outlined),
                          onPressed: () => ref.read(ttsProvider).speak(p.ru, 'ru'),
                        ),
                      ]),
                    ]),
                  ),
                );
              },
            ),
          ),
        ]);
      },
    );
  }
}
