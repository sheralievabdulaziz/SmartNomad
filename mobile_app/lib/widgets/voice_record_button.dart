import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:permission_handler/permission_handler.dart';

import '../core/l10n.dart';
import '../core/theme.dart';
import '../services/voice_recorder.dart';
import '../state/providers.dart';
import 'common.dart';

/// Push-to-talk microphone: press and hold to record, release to send. A short tap switches to
/// "tap again to stop" mode. While recording, a ring and level bars follow the input volume so the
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

  @override
  ConsumerState<VoiceRecordButton> createState() => _VoiceRecordButtonState();
}

class _VoiceRecordButtonState extends ConsumerState<VoiceRecordButton> {
  static const _holdThreshold = Duration(milliseconds: 350);
  bool _recording = false;
  bool _starting = false;
  bool _toggleMode = false;
  DateTime? _downAt;
  DateTime? _startedAt;
  Timer? _limit;
  Timer? _tick;
  final _level = ValueNotifier<double>(0);
  final _history = <double>[];

  @override
  void dispose() {
    _limit?.cancel();
    _tick?.cancel();
    if (_recording) ref.read(voiceRecorderProvider).cancel();
    _level.dispose();
    super.dispose();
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
    final ok = await rec.start(onLevel: (v) {
      _level.value = v;
      _history.add(v);
      if (_history.length > 24) _history.removeAt(0);
    });
    _starting = false;
    if (!mounted) return;
    if (!ok) {
      showSnack(context, l.voiceUnavailable, color: StkColors.warning);
      return;
    }
    setState(() {
      _recording = true;
      _startedAt = DateTime.now();
      _history.clear();
    });
    _limit = Timer(widget.maxDuration, _stop);
    _tick = Timer.periodic(const Duration(milliseconds: 250), (_) {
      if (mounted) setState(() {});
    });
  }

  Future<void> _stop() async {
    if (!_recording) return;
    _limit?.cancel();
    _tick?.cancel();
    final l = context.l10n;
    final file = await ref.read(voiceRecorderProvider).stop();
    if (!mounted) return;
    setState(() {
      _recording = false;
      _toggleMode = false;
      _level.value = 0;
    });
    if (file == null) {
      showSnack(context, l.voiceTooShort, color: StkColors.warning);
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

  void _onDown(PointerDownEvent _) {
    _downAt = DateTime.now();
    if (_recording && _toggleMode) return; // the up event stops it
    _start();
  }

  void _onUp(PointerUpEvent _) {
    final held = _downAt == null ? Duration.zero : DateTime.now().difference(_downAt!);
    if (_recording && _toggleMode) {
      _stop();
      return;
    }
    if (held < _holdThreshold) {
      // Quick tap: keep recording until the next tap.
      _toggleMode = true;
      return;
    }
    if (_recording || _starting) {
      if (_starting) {
        // Released before the recorder was ready: stop as soon as it is.
        Future.doWhile(() async {
          await Future<void>.delayed(const Duration(milliseconds: 50));
          return _starting;
        }).then((_) => _stop());
      } else {
        _stop();
      }
    }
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
