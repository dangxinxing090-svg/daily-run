import 'dart:math' as math;

import 'package:daily_run/data/session_codec.dart';
import 'package:daily_run/domain/tracking.dart';
import 'package:flutter_test/flutter_test.dart';

final _start = DateTime.utc(2026, 12, 2);
const _metersPerDegree = 111195.0802;

DateTime _at(int seconds) => _start.add(Duration(seconds: seconds));

bool _fix(
  TrackingManager run,
  double east,
  double north,
  int time, {
  double accuracy = 5,
  double? speed,
  double? speedAccuracy,
}) =>
    run.addPoint(
      lat: north / _metersPerDegree,
      lng: east / _metersPerDegree,
      ts: _at(time),
      accuracyMeters: accuracy,
      speedMps: speed,
      speedAccuracyMps: speedAccuracy,
    );

TrackingManager _run() => TrackingManager(sessionId: 'replay')..start(_start);

void main() {
  test('原版、恢复版和没有分段字段的旧记录都能读回', () {
    final point = <String, dynamic>{
      'seq': 1,
      'lat': 30.0,
      'lng': 120.0,
      'ts': 1000,
      'acc': 4.0,
    };
    expect(TrackPointCodec.fromMap(point).startsSegment, isFalse);
    for (final key in ['segment_start', 'seg']) {
      final saved = TrackPointCodec.fromMap({...point, key: 1});
      expect(saved.startsSegment, isTrue);
      expect(TrackPointCodec.toMap(saved)['segment_start'], 1);
      expect(
          TrackPointCodec.fromMap({...point, key: 0}).startsSegment, isFalse);
    }
  });

  test('两分钟静止交替漂移不增加距离', () {
    final run = _run();
    for (var i = 0; i <= 60; i++) {
      _fix(run, i.isEven ? -3 : 3, 0, i * 2);
    }
    expect(run.finish(_at(120)).distanceMeters, 0);
  });

  test('已开始计距后停在路口，带精度的零速度可抑制漂移', () {
    final run = _run();
    for (var i = 0; i <= 20; i++) {
      _fix(run, 0, i * 6.0, i * 2, speed: 3, speedAccuracy: .2);
    }
    for (var i = 1; i <= 60; i++) {
      _fix(run, i.isEven ? -3 : 3, 120, 40 + i * 2,
          speed: 0, speedAccuracy: .2);
    }
    expect(run.finish(_at(160)).distanceMeters, closeTo(120, 1.5));
  });

  test('信号缺失时的零速度不影响慢速直线运动', () {
    final run = _run();
    for (var i = 0; i <= 50; i++) {
      _fix(run, 0, i * 1.5, i * 2, speed: 0);
    }
    expect(run.finish(_at(100)).distanceMeters, closeTo(75, 1));
  });

  test('直路两侧交替偏移时，滤波比直接累加更接近标定距离', () {
    final run = _run();
    const steps = 72;
    const step = 5.6;
    for (var i = 0; i <= steps; i++) {
      _fix(run, i.isEven ? -2 : 2, i * step, i * 2);
    }
    final measured = run.finish(_at(steps * 2)).distanceMeters;
    final raw = steps * math.sqrt(step * step + 16);
    final actual = steps * step;
    expect(measured, closeTo(actual, 16),
        reason:
            '实测 ${measured.toStringAsFixed(1)} m，原始累加 ${raw.toStringAsFixed(1)} m');
    expect((measured - actual).abs(), lessThan((raw - actual).abs()));
  });

  test('90 度弯和跑道弧线保留真实距离', () {
    final turn = _run();
    for (var i = 0; i <= 10; i++) {
      _fix(turn, 0, i * 6, i * 2);
    }
    for (var i = 1; i <= 10; i++) {
      _fix(turn, i * 6, 60, (10 + i) * 2);
    }
    expect(turn.finish(_at(40)).distanceMeters, closeTo(120, 1));

    final loop = _run();
    const circumference = 400.0;
    const radius = circumference / (2 * math.pi);
    const samples = 72;
    for (var i = 0; i <= samples * 5; i++) {
      final angle = i * 2 * math.pi / samples;
      _fix(loop, radius * math.cos(angle), radius * math.sin(angle), i * 2);
    }
    expect(loop.finish(_at(samples * 10)).distanceMeters, closeTo(2000, 4));
  });

  test('孤立异常点和掉线后的跨段连线都不计入', () {
    final run = _run();
    for (var i = 0; i <= 5; i++) {
      _fix(run, 0, i * 6, i * 2);
    }
    _fix(run, 15, 30, 12); // 速度上限以内的侧向跳点
    _fix(run, 0, 42, 14);
    _fix(run, 0, 48, 16);
    expect(_fix(run, 500, 500, 17), isFalse);
    expect(_fix(run, 0, 51, 17, accuracy: 100), isFalse);
    _fix(run, 0, 400, 30);
    expect(run.currentPaceSecPerKm(), 0);
    _fix(run, 0, 406, 32);
    _fix(run, 0, 412, 34);
    final saved = run.finish(_at(34));
    expect(saved.distanceMeters, closeTo(60, 1));
    final restored =
        WorkoutSessionCodec.fromMap(WorkoutSessionCodec.toMap(saved));
    expect(restored.points.where((point) => point.startsSegment).length, 2);
    expect(restored.distanceMeters, saved.distanceMeters);
  });

  test('500 米配速与公里分段排除暂停和失锁的时间与距离', () {
    final run = _run();
    for (var i = 0; i <= 30; i++) {
      _fix(run, 0, i * 20, i * 6);
    }
    run.pause(_at(180));
    run.resume(_at(300));
    expect(_fix(run, 0, 900, 299), isFalse);
    for (var i = 0; i <= 30; i++) {
      _fix(run, 0, 1000 + i * 20, 300 + i * 6);
    }
    expect(run.currentPaceSecPerKm(), closeTo(300, .01));
    expect(run.paceBuckets, everyElement(closeTo(300, .01)));
    expect(run.completedKilometers.single.seconds, closeTo(300, .01));
    final saved = run.finish(_at(480));
    expect(saved.distanceMeters, closeTo(1200, .01));
    expect(saved.splits.single.seconds, closeTo(300, .01));
    expect(saved.elapsed.inSeconds, 360);
  });
}
