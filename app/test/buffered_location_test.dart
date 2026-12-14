import 'package:daily_run/platform/location_device.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('Android 先启动原生采集，补传点排序后可关闭并收齐尾批', () async {
    const bridge = MethodChannel('daily_run/location');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final calls = <String>[];
    final fixes = <Map<String, Object?>>[];
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() {
      debugDefaultTargetPlatformOverride = null;
      messenger.setMockMethodCallHandler(bridge, null);
    });
    messenger.setMockMethodCallHandler(bridge, (call) async {
      calls.add(call.method);
      if (call.method == 'drainWorkoutFixes') {
        final batch = List.of(fixes);
        fixes.clear();
        return batch;
      }
      return null;
    });

    Map<String, Object?> fix(int timestamp, {double? speed}) => {
          'lat': 30.0,
          'lng': 120.0,
          'ts': timestamp,
          'accuracy': 4.0,
          'speed': speed,
          'speedAccuracy': speed == null ? null : .3,
        };

    final source = DeviceLocationSource();
    expect(source.bufferedFixes, isNotNull);
    await source.activate();
    fixes.addAll([fix(4000, speed: 3.2), fix(2000)]);
    final resumed = await source.drain();
    expect(
        resumed.map((point) => point.ts.millisecondsSinceEpoch), [2000, 4000]);
    expect(resumed.first.speedMps, isNull);
    expect(resumed.last.speedAccuracyMps, .3);

    fixes
      ..clear()
      ..add(fix(6000));
    await source.stop();
    final finalBatch = await source.drain();
    expect(finalBatch.single.ts.millisecondsSinceEpoch, 6000);
    expect(calls, [
      'startWorkout',
      'drainWorkoutFixes',
      'stopWorkout',
      'drainWorkoutFixes'
    ]);
  });
}
