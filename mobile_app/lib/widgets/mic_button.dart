import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/l10n.dart';
import '../core/theme.dart';
import '../data/api_client.dart';
import '../state/providers.dart';
import 'common.dart';
import 'voice_record_button.dart';

/// Compact microphone for the AI chat: records speech (press and hold, or tap / tap again) and
/// turns it into text on the server (Gemini speech recognition), in the chat language.
class MicButton extends ConsumerStatefulWidget {
  const MicButton({super.key, required this.lang, required this.onText, required this.onDone, this.size = 26});

  /// Chat language at the moment of recording ('ky' | 'ru' | 'en').
  final String Function() lang;
  final void Function(String text) onText;
  final void Function(String text) onDone;
  final double size;

  @override
  ConsumerState<MicButton> createState() => _MicButtonState();
}

class _MicButtonState extends ConsumerState<MicButton> {
  bool _busy = false;

  Future<void> _recorded(File f) async {
    final l = context.l10n;
    if (!ref.read(isOnlineProvider)) {
      showSnack(context, l.voiceNeedsInternet, color: StkColors.warning);
      return;
    }
    setState(() => _busy = true);
    try {
      final lang = widget.lang();
      final r = await ref.read(apiClientProvider).translateAudio(f.path, target: lang, source: lang);
      final text = '${r['recognized_text'] ?? ''}'.trim();
      if (!mounted) return;
      if (text.isEmpty) {
        showSnack(context, l.voiceNoSpeech, color: StkColors.warning);
        return;
      }
      widget.onText(text);
      widget.onDone(text);
    } on ApiException catch (e) {
      if (mounted) {
        showSnack(context, e.statusCode == 503 ? l.voiceServerUnavailable : (e.isNetwork ? l.voiceNeedsInternet : l.commonError('$e')),
            color: StkColors.warning);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Tooltip(
        message: context.l10n.voiceHoldToTalk,
        child: VoiceRecordButton(compact: true, size: widget.size + 14, busy: _busy, onRecorded: _recorded),
      );
}
