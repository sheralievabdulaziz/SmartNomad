import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/l10n.dart';
import '../core/theme.dart';
import '../state/providers.dart';
import 'common.dart';

/// Microphone button: tap to dictate (ky / ru / en), tap again to stop.
class MicButton extends ConsumerStatefulWidget {
  const MicButton({super.key, required this.lang, required this.onText, required this.onDone, this.size = 26});

  /// Recognition language at the moment of the tap ('ky' | 'ru' | 'en').
  final String Function() lang;
  final void Function(String text) onText;
  final void Function(String text) onDone;
  final double size;

  @override
  ConsumerState<MicButton> createState() => _MicButtonState();
}

class _MicButtonState extends ConsumerState<MicButton> {
  bool _listening = false;
  Timer? _watch;

  @override
  void dispose() {
    _watch?.cancel();
    if (_listening) ref.read(speechProvider).stop();
    super.dispose();
  }

  void _setListening(bool v) {
    if (!mounted) return;
    setState(() => _listening = v);
    _watch?.cancel();
    if (v) {
      // The recognizer stops by itself after a pause; reflect that in the button.
      _watch = Timer.periodic(const Duration(milliseconds: 600), (_) {
        if (!ref.read(speechProvider).isListening) _setListening(false);
      });
    }
  }

  Future<void> _toggle() async {
    final l = context.l10n;
    final speech = ref.read(speechProvider);
    if (_listening) {
      await speech.stop();
      _setListening(false);
      return;
    }
    final res = await speech.listen(
      widget.lang(),
      onText: widget.onText,
      onDone: (t) {
        _setListening(false);
        widget.onDone(t);
      },
    );
    if (!mounted) return;
    if (!res.started) {
      showSnack(context, l.voiceUnavailable, color: StkColors.warning);
      return;
    }
    if (res.fellBack) showSnack(context, l.voiceLangFallback);
    _setListening(true);
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    return IconButton.filledTonal(
      tooltip: _listening ? l.voiceListening : l.voiceInput,
      style: _listening ? IconButton.styleFrom(backgroundColor: StkColors.emergency, foregroundColor: Colors.white) : null,
      iconSize: widget.size,
      onPressed: _toggle,
      icon: Icon(_listening ? Icons.mic : Icons.mic_none),
    );
  }
}
