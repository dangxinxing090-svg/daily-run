import 'package:daily_run/domain/kilometer_progress.dart';
import 'package:daily_run/platform/workout_feedback.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();

  test('按已确认里程提醒整公里，暂停、补传和重复读数不重复报', () {
    final progress = KilometerProgress();
    expect(progress.advance(999.9), isEmpty);
    expect(progress.advance(1000), [1]);
    expect(progress.advance(1000), isEmpty);
    expect(progress.advance(1004), isEmpty);
    expect(progress.advance(999), isEmpty);
    expect(progress.advance(3100), [2, 3]);
    expect(progress.advance(3100), isEmpty);
    expect(KilometerProgress().advance(1000), [1]);
  });

  test('公里提醒偏好根据存储值恢复并兼容旧版本', () {
    for (final mode in WorkoutReminder.values) {
      expect(WorkoutReminder.fromPreference(mode.name), mode);
    }
    expect(WorkoutReminder.fromPreference(null), WorkoutReminder.bell);
    expect(WorkoutReminder.fromPreference('old'), WorkoutReminder.bell);
  });

  test('超出录音取值范围时，系统语音仍报准确的公里数和分段用时', () async {
    const channel = MethodChannel('daily_run/workout_feedback');
    final messenger = binding.defaultBinaryMessenger;
    final spoken = <Object?>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'speak');
      spoken.add(call.arguments);
      return true;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    await WorkoutFeedback.play(WorkoutReminder.voice, 101, splitSeconds: 360);
    await WorkoutFeedback.play(WorkoutReminder.voice, 2, splitSeconds: 1872);

    expect(spoken, [
      '您已跑步 101 公里。最近一公里用时 6 分钟。',
      '您已跑步 2 公里。最近一公里用时 31.2 分钟。',
    ]);
  });

  test('普通话播报包含整数和小数配速，关闭提醒不播报', () async {
    const channel = MethodChannel('daily_run/workout_feedback');
    final messenger = binding.defaultBinaryMessenger;
    final spoken = <Object?>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'speak');
      spoken.add(call.arguments);
      return true;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    await WorkoutFeedback.play(WorkoutReminder.off, 1, splitSeconds: 360);
    await WorkoutFeedback.play(WorkoutReminder.voice, 1, splitSeconds: 360);
    await WorkoutFeedback.play(WorkoutReminder.voice, 12, splitSeconds: 372);
    expect(spoken, [
      '您已跑步 1 公里。最近一公里用时 6 分钟。',
      '您已跑步 12 公里。最近一公里用时 6.2 分钟。',
    ]);
  });
}
