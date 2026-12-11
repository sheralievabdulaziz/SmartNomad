import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:permission_handler/permission_handler.dart';

import '../core/l10n.dart';
import '../core/theme.dart';
import '../data/api_client.dart';
import '../services/voice_recorder.dart';
import '../state/providers.dart';
import 'common.dart';

/// Push-to-talk microphone: press and hold to record, release to send. A press shorter than
/// [minHold] sends nothing and shows "hold the button while you speak". While recording, a ring and level bars follow the input volume so the
/// user can see that the microphone really hears them. Recording stops by itself after [maxDuration].
class VoiceRecordButton extends ConsumerStatefulWidget {
  const VoiceRecordButton({
    super.key,
    required this.onRecorded,
    this.size = 96,
    this.busy = false,
    this.compact = false,
    this.maxDuration = const Duration(seconds: 30),
  });

  /// Called with the recorded WAV file (deleted afterwards).
  final Future<void> Function(File file) onRecorded;
  final double size;
  final bool busy;

  /// Icon-sized variant for the chat input row (no labels under it).
  final bool compact;
  final Duration maxDuration;

  /// Shorter presses are not sent to the server (an empty recording made Gemini fail).
  static const minHold = Duration(milliseconds: 600);

  @override
  ConsumerState<VoiceRecordButton> createState() => _VoiceRecordButtonState();
}

class _VoiceRecordButtonState extends ConsumerState<VoiceRecordButton> {
  bool _recording = false;
  bool _starting = false;
  bool _pressed = false;
  Duration? _downStamp;
  DateTime? _downAt;
  DateTime? _startedAt;
  Timer? _limit;
  Timer? _tick;
  final _level = ValueNotifier<double>(0);

  @override
  void dispose() {
    _limit?.cancel();
    _tick?.cancel();
    if (_recording) ref.read(voiceRecorderProvider).cancel();
    _level.dispose();
    super.dispose();
  }

  void _holdHint() {
    if (mounted) showSnack(context, context.l10n.voiceHoldHint, color: StkColors.warning);
  }

  Future<void> _start() async {
    if (_recording || _starting || widget.busy) return;
    _starting = true;
    final l = context.l10n;
    final rec = ref.read(voiceRecorderProvider);
    final perm = await rec.ensurePermission();
    if (!mounted) return;
    if (perm != MicPermission.granted) {
      _starting = false;
      final messenger = ScaffoldMessenger.of(context);
      messenger.hideCurrentSnackBar();
      messenger.showSnackBar(SnackBar(
        content: Text(perm == MicPermission.permanentlyDenied ? l.permMicSettings : l.permMicDenied),
        backgroundColor: StkColors.warning,
        action: perm == MicPermission.permanentlyDenied
            ? SnackBarAction(label: l.permOpenSettings, textColor: Colors.white, onPressed: openAppSettings)
            : null,
      ));
      return;
    }
    final ok = await rec.start(onLevel: (v) => _level.value = v);
    _starting = false;
    if (!mounted) return;
    if (!ok) {
      showSnack(context, l.voiceUnavailable, color: StkColors.warning);
      return;
    }
    if (!_pressed) {
      // Released while the recorder was starting (or the permission dialog took the touch).
      await rec.cancel();
      _holdHint();
      return;
    }
    setState(() {
      _recording = true;
      _startedAt = DateTime.now();
    });
    _limit = Timer(widget.maxDuration, _stop);
    _tick = Timer.periodic(const Duration(milliseconds: 250), (_) {
      if (mounted) setState(() {});
    });
  }

  void _reset() {
    _limit?.cancel();
    _tick?.cancel();
    setState(() {
      _recording = false;
      _level.value = 0;
    });
  }

  /// Released too early: nothing useful was said, so nothing is sent to the server.
  Future<void> _discard({bool hint = true}) async {
    if (!_recording) return;
    _reset();
    await ref.read(voiceRecorderProvider).cancel();
    if (hint) _holdHint();
  }

  Future<void> _stop() async {
    if (!_recording) return;
    _reset();
    final file = await ref.read(voiceRecorderProvider).stop();
    if (!mounted) return;
    if (file == null) {
      _holdHint();
      return;
    }
    try {
      await widget.onRecorded(file);
    } finally {
      try {
        await file.delete();
      } catch (_) {}
    }
  }

  void _onDown(PointerDownEvent e) {
    if (_recording || _starting || widget.busy) return;
    _pressed = true;
    _downStamp = e.timeStamp;
    _downAt = DateTime.now();
    _start();
  }

  void _onUp(PointerUpEvent e) {
    if (!_pressed) return;
    _pressed = false;
    var held = e.timeStamp - (_downStamp ?? e.timeStamp);
    if (held <= Duration.zero && _downAt != null) held = DateTime.now().difference(_downAt!);
    if (!_recording) return; // still starting: _start() sees the release and shows the hint
    if (held < VoiceRecordButton.minHold) {
      _discard();
    } else {
      _stop();
    }
  }

  void _onCancel(PointerCancelEvent e) {
    _pressed = false;
    _discard(hint: false);
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final color = _recording ? StkColors.emergency : StkColors.primary;
    final elapsed = _startedAt == null ? Duration.zero : DateTime.now().difference(_startedAt!);
    final button = Semantics(
      button: true,
      label: _recording ? l.voiceRecording : l.voiceHoldToTalk,
      child: Listener(
        onPointerDown: _onDown,
        onPointerUp: _onUp,
        onPointerCancel: _onCancel,
        child: ValueListenableBuilder<double>(
          valueListenable: _level,
          builder: (context, level, _) {
            final ring = widget.size * (1 + (_recording ? 0.15 + level * 0.45 : 0));
            return SizedBox(
              width: widget.size * 1.6,
              height: widget.size * 1.6,
              child: Stack(alignment: Alignment.center, children: [
                AnimatedContainer(
                  duration: const Duration(milliseconds: 90),
                  width: ring,
                  height: ring,
                  decoration: BoxDecoration(shape: BoxShape.circle, color: color.withValues(alpha: _recording ? 0.18 : 0.0)),
                ),
                Container(
                  width: widget.size,
                  height: widget.size,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: widget.busy ? Colors.grey : color,
                    boxShadow: [BoxShadow(color: color.withValues(alpha: 0.35), blurRadius: 12, offset: const Offset(0, 4))],
                  ),
                  child: widget.busy
                      ? const Padding(padding: EdgeInsets.all(14), child: CircularProgressIndicator(color: Colors.white, strokeWidth: 3))
                      : Icon(_recording ? Icons.mic : Icons.mic_none, color: Colors.white, size: widget.size * 0.5),
                ),
              ]),
            );
          },
        ),
      ),
    );
    if (widget.compact) {
      return SizedBox(width: widget.size * 1.6, height: widget.size * 1.6, child: FittedBox(child: button));
    }
    return Column(mainAxisSize: MainAxisSize.min, children: [
      button,
      const SizedBox(height: 4),
      SizedBox(
        height: 28,
        child: _recording
            ? Row(mainAxisSize: MainAxisSize.min, children: [
                LevelBars(level: _level, key: const Key('voice_level')),
                const SizedBox(width: 8),
                Text('${elapsed.inSeconds}s', style: const TextStyle(fontFeatures: [FontFeature.tabularFigures()])),
              ])
            : null,
      ),
      Text(
        widget.busy ? l.voiceRecognizing : (_recording ? l.voiceRecording : l.voiceHoldToTalk),
        key: const Key('voice_status'),
        textAlign: TextAlign.center,
        style: TextStyle(fontWeight: FontWeight.w700, color: _recording ? StkColors.emergency : null),
      ),
    ]);
  }
}

/// Five bars that follow the microphone level (0..1).
class LevelBars extends StatelessWidget {
  const LevelBars({super.key, required this.level});
  final ValueListenable<double> level;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: context.l10n.voiceMicLevel,
      child: ValueListenableBuilder<double>(
        valueListenable: level,
        builder: (context, v, _) => Row(mainAxisSize: MainAxisSize.min, children: [
          for (var i = 0; i < 5; i++)
            AnimatedContainer(
              duration: const Duration(milliseconds: 90),
              margin: const EdgeInsets.symmetric(horizontal: 2),
              width: 6,
              height: 6 + 20 * math.max(0.0, math.min(1.0, v * 1.4 - i * 0.18)),
              decoration: BoxDecoration(
                color: v * 1.4 - i * 0.18 > 0 ? StkColors.emergency : Colors.grey.withValues(alpha: 0.4),
                borderRadius: BorderRadius.circular(3),
              ),
            ),
        ]),
      ),
    );
  }
}

/// Snack text for a voice result without speech (server reason: too_short / silence / unclear / unreadable).
String voiceNoSpeechText(AppLocalizations l, Map<String, dynamic> r) =>
    r['reason'] == 'too_short' ? l.voiceHoldHint : l.voiceNoSpeech;

/// Snack text for a failed voice request.
String voiceErrorText(AppLocalizations l, ApiException e) {
  if (e.isNetwork) return l.voiceNeedsInternet;
  if (e.statusCode == 422) return l.voiceHoldHint;
  if (e.statusCode == 503) return e.message.contains('speech_busy') ? l.voiceServerBusy : l.voiceServerUnavailable;
  return l.commonError('$e');
}
