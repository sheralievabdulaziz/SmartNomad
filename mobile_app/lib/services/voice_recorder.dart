import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:record/record.dart';

enum MicPermission { granted, denied, permanentlyDenied }

/// Records speech to a small WAV file (16 kHz, mono) that the server sends to Gemini for
/// recognition + translation. This replaces the on-device speech recogniser, which often hears
/// nothing at all (and has no Kyrgyz model on most phones).
abstract class VoiceRecorder {
  /// Asks for the microphone explicitly (permission_handler) so the user sees why it is needed.
  Future<MicPermission> ensurePermission();

  /// Starts recording; [onLevel] receives the input loudness 0..1 about 10 times a second.
  Future<bool> start({required void Function(double level) onLevel});

  /// Stops and returns the recorded file (null if nothing was recorded).
  Future<File?> stop();

  Future<void> cancel();

  bool get isRecording;
}

/// Maps dBFS (-60 … 0) to 0 … 1 for the level meter.
/// 16 kHz × 2 bytes × 0.3 s + header.
const minWavBytes = 44 + 9600;

double levelFromDb(double db) {
  if (db.isNaN || db.isInfinite) return 0;
  return ((db + 60) / 60).clamp(0.0, 1.0);
}

class RecordVoiceRecorder implements VoiceRecorder {
  RecordVoiceRecorder([AudioRecorder? recorder]) : _rec = recorder;
  AudioRecorder? _rec;
  StreamSubscription<Amplitude>? _amp;
  bool _recording = false;
  String? _path;

  AudioRecorder get _r => _rec ??= AudioRecorder();

  static const config = RecordConfig(
    encoder: AudioEncoder.wav,
    sampleRate: 16000,
    numChannels: 1,
    autoGain: true,
    noiseSuppress: true,
  );

  @override
  bool get isRecording => _recording;

  @override
  Future<MicPermission> ensurePermission() async {
    try {
      var st = await Permission.microphone.status;
      if (st.isGranted) return MicPermission.granted;
      if (st.isPermanentlyDenied || st.isRestricted) return MicPermission.permanentlyDenied;
      st = await Permission.microphone.request();
      if (st.isGranted) return MicPermission.granted;
      return st.isPermanentlyDenied ? MicPermission.permanentlyDenied : MicPermission.denied;
    } catch (e) {
      debugPrint('mic permission: $e');
      return MicPermission.denied;
    }
  }

  @override
  Future<bool> start({required void Function(double level) onLevel}) async {
    if (_recording) return true;
    try {
      final dir = await getTemporaryDirectory();
      _path = '${dir.path}/stk_voice_${DateTime.now().millisecondsSinceEpoch}.wav';
      await _r.start(config, path: _path!);
      _recording = true;
      _amp = _r.onAmplitudeChanged(const Duration(milliseconds: 100)).listen((a) => onLevel(levelFromDb(a.current)));
      return true;
    } catch (e) {
      debugPrint('record start failed: $e');
      _recording = false;
      return false;
    }
  }

  @override
  Future<File?> stop() async {
    await _amp?.cancel();
    _amp = null;
    if (!_recording) return null;
    _recording = false;
    try {
      final p = await _r.stop() ?? _path;
      if (p == null) return null;
      final f = File(p);
      // 44-byte WAV header + at least ~0.3 s of 16 kHz mono 16-bit audio; less is not worth sending.
      return await f.exists() && await f.length() > minWavBytes ? f : null;
    } catch (e) {
      debugPrint('record stop failed: $e');
      return null;
    }
  }

  @override
  Future<void> cancel() async {
    await _amp?.cancel();
    _amp = null;
    _recording = false;
    try {
      await _r.cancel();
    } catch (_) {}
  }
}
