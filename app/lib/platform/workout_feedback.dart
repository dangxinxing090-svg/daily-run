import 'dart:convert';
import 'dart:typed_data' show BytesBuilder, Uint8List;

import 'package:flutter/services.dart';

import '../ui/motion.dart';

enum WorkoutReminder {
  bell,
  voice,
  vibration,
  off;

  static WorkoutReminder fromPreference(String? value) =>
      values.asNameMap()[value] ?? bell;

  String get label => switch (this) {
        bell => '铃声',
        voice => '语音',
        vibration => '振动',
        off => '关闭',
      };
}

class WorkoutFeedback {
  static const _channel = MethodChannel('daily_run/workout_feedback');
  static Future<({ByteData audio, Map<String, dynamic> clips})?>? _voiceBank;

  static Future<void> play(
    WorkoutReminder mode,
    int kilometer, {
    required double? splitSeconds,
  }) async {
    switch (mode) {
      case WorkoutReminder.off:
        return;
      case WorkoutReminder.bell:
        await _bell();
      case WorkoutReminder.voice:
        if (splitSeconds == null || !await _speak(kilometer, splitSeconds)) {
          await _bell();
        }
      case WorkoutReminder.vibration:
        if (!await _invoke('vibrate')) {
          await Haptics.heavy();
        }
        await Future<void>.delayed(const Duration(milliseconds: 375));
    }
  }

  static Future<bool> _speak(int kilometer, double splitSeconds) async {
    final tenths = (splitSeconds / 6).round();
    if (await _playRecording(kilometer, tenths)) return true;
    final minutes = tenths % 10 == 0
        ? (tenths ~/ 10).toString()
        : (tenths / 10).toStringAsFixed(1);
    return _invoke('speak', '您已跑步 $kilometer 公里。最近一公里用时 $minutes 分钟。');
  }

  static Future<bool> _playRecording(int kilometer, int tenths) async {
    try {
      final bank = await (_voiceBank ??= _loadVoiceBank());
      if (bank == null) return false;
      final distance = bank.clips['km-$kilometer'] as List<dynamic>?;
      final time = bank.clips['pace-$tenths'] as List<dynamic>?;
      if (distance == null || time == null) return false;

      final speech = BytesBuilder(copy: false);
      for (final clip in [distance, time]) {
        final offset = clip[0] as int;
        final length = clip[1] as int;
        speech.add(Uint8List.sublistView(bank.audio, offset, offset + length));
      }
      return await SoundService.instance.playKilometerVoice(speech.takeBytes());
    } catch (_) {
      return false;
    }
  }

  static Future<({ByteData audio, Map<String, dynamic> clips})?>
      _loadVoiceBank() async {
    const asset = 'assets/audio/kilometer_voice';
    // 个人版可离线播放原录音。公开版用手机的普通话语音引擎。
    final assets =
        (await AssetManifest.loadFromAssetBundle(rootBundle)).listAssets();
    if (!assets.contains('$asset.mp3') || !assets.contains('$asset.json')) {
      return null;
    }
    final audio = await rootBundle.load('$asset.mp3');
    final clips = jsonDecode(await rootBundle.loadString('$asset.json'))
        as Map<String, dynamic>;
    return (audio: audio, clips: clips);
  }

  static Future<void> _bell() async {
    await SoundService.instance.play(AppSound.kilometer);
    await Future<void>.delayed(const Duration(milliseconds: 1050));
  }

  static Future<bool> _invoke(String method, [String? message]) async {
    try {
      return await _channel.invokeMethod<bool>(method, message) ?? false;
    } catch (_) {
      return false;
    }
  }
}
