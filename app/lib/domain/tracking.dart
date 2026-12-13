import 'dart:math' as math;

import 'models.dart';

double haversineMeters(double lat1, double lon1, double lat2, double lon2) {
  const r = 6371008.8;
  final p1 = lat1 * math.pi / 180;
  final p2 = lat2 * math.pi / 180;
  final dp = p2 - p1;
  final dl = (lon2 - lon1) * math.pi / 180;
  final a = math.sin(dp / 2) * math.sin(dp / 2) +
      math.cos(p1) *
          math.cos(p2) *
          math.sin(dl / 2) *
          math.sin(dl / 2);
  return r * 2 * math.atan2(math.sqrt(a), math.sqrt(1 - a));
}

/// 运动状态机。页面不直接订阅定位流，只每秒读取 elapsed 与 distanceMeters。
class TrackingManager {
  static const double maxAccuracyMeters = 80.0;
  static const double maxPlausibleSpeedMps = 12.0;
  static const int paceWindowMeters = 500;

  /// 两个定位点之间超过这个间隔，就认为中间没有可用数据：
  /// 速度不再用位移推算，界面按「定位信号弱」处理。
  static const Duration fixGap = Duration(seconds: 10);

  final String sessionId;
  final String? planId;

  /// 真机按 [fixGap] 判定断点；预览用模拟点时放宽，避免演示被切碎。
  final Duration maxFixGap;

  SessionStatus status = SessionStatus.idle;
  DateTime? _firstStart;
  DateTime? _startedAt;
  DateTime? _pausedAt;
  Duration _banked = Duration.zero;
  final List<TrackPoint> _points = <TrackPoint>[];
  final List<Duration> _pausedIntervals = <Duration>[];
  double distanceMeters = 0;
  int _seq = 0;

  TrackingManager({
    required this.sessionId,
    this.planId,
    this.maxFixGap = fixGap,
  });

  List<TrackPoint> get points => List.unmodifiable(_points);

  void start(DateTime now) {
    if (status != SessionStatus.idle) {
      throw StateError('本次运动已经开始了');
    }
    _firstStart = now;
    _startedAt = now;
    status = SessionStatus.recording;
  }

  /// 返回 true 表示点被接受。精度超限、时间倒流、速度突变都直接丢弃。
  bool addPoint({
    required double lat,
    required double lng,
    required DateTime ts,
    double accuracyMeters = 5.0,
    double? speedMps,
    double? speedAccuracyMps,
    int? heartRateBpm,
  }) {
    if (status != SessionStatus.recording) return false;
    if (accuracyMeters > maxAccuracyMeters) return false;

    var startsSegment = false;
    if (_points.isNotEmpty) {
      final prev = _points.last;
      final gap = ts.difference(prev.ts);
      if (gap <= Duration.zero) return false;
      final d = haversineMeters(prev.lat, prev.lng, lat, lng);
      final dt = gap.inMilliseconds / 1000.0;
      if (d / dt > maxPlausibleSpeedMps) return false;
      // 暂停之后继续时另起一段：画线上断开，但位移照常计入总距离，
      // 否则暂停期间走过的路会被整段吞掉，里程会明显偏少。
      startsSegment = prev.isPauseBoundary;
      distanceMeters += d;
    }

    _points.add(TrackPoint(
      seq: _seq++,
      lat: lat,
      lng: lng,
      ts: ts,
      accuracyMeters: accuracyMeters,
      speedMps: speedMps,
      speedAccuracyMps: speedAccuracyMps,
      heartRateBpm: heartRateBpm,
      startsSegment: startsSegment,
    ));
    return true;
  }

  void pause(DateTime now) {
    if (status != SessionStatus.recording) return;
    _banked += now.difference(_startedAt!);
    _pausedAt = now;
    status = SessionStatus.paused;
    if (_points.isNotEmpty) {
      final p = _points.last;
      _points.add(TrackPoint(
        seq: _seq++,
        lat: p.lat,
        lng: p.lng,
        ts: now,
        accuracyMeters: p.accuracyMeters,
        isPauseBoundary: true,
      ));
    }
  }

  void resume(DateTime now) {
    if (status != SessionStatus.paused) return;
    _pausedIntervals.add(now.difference(_pausedAt!));
    _startedAt = now;
    _pausedAt = null;
    status = SessionStatus.recording;
  }

  Duration elapsed(DateTime now) => _banked +
      (status == SessionStatus.recording
          ? now.difference(_startedAt!)
          : Duration.zero);

  /// 最近一个可信速度（米/秒）。
  /// 系统给的速度带误差，误差大的时候改用最后几个点的位移推算，
  /// 都没有就返回 null，界面据此不显示速度。
  double? get confirmedSpeedMps {
    final from = math.max(0, _points.length - 3);
    for (int i = _points.length - 1; i >= from; i--) {
      final p = _points[i];
      final v = p.speedMps;
      final acc = p.speedAccuracyMps;
      if (v != null &&
          v >= 0 &&
          v <= maxPlausibleSpeedMps &&
          (acc == null || acc <= 1.5)) {
        return v;
      }
      if (i == 0) break;
      final a = _points[i - 1];
      if (p.startsSegment || p.isPauseBoundary || a.isPauseBoundary) continue;
      final dt = p.ts.difference(a.ts).inMilliseconds / 1000.0;
      if (dt <= 0 || p.ts.difference(a.ts) > maxFixGap) continue;
      final derived = haversineMeters(a.lat, a.lng, p.lat, p.lng) / dt;
      if (derived <= maxPlausibleSpeedMps) return derived;
    }
    return null;
  }

  /// 每 [paceWindowMeters] 一段的配速，单位秒/公里，按时间先后排列。
  /// 跑中页拿它画那一排配速柱；段还没跑满就不出一段。
  List<double> get paceBuckets {
    final out = <double>[];
    if (_points.length < 2) return out;
    var acc = 0.0;
    DateTime? segStart;
    for (int i = 1; i < _points.length; i++) {
      final a = _points[i - 1];
      final b = _points[i];
      if (b.startsSegment) {
        acc = 0;
        segStart = null;
        continue;
      }
      if (a.isPauseBoundary || b.isPauseBoundary) continue;
      segStart ??= a.ts;
      final d = haversineMeters(a.lat, a.lng, b.lat, b.lng);
      if (d <= 0) continue;
      acc += d;
      if (acc >= paceWindowMeters) {
        final secs = b.ts.difference(segStart).inSeconds;
        if (secs > 0) out.add(secs / (acc / 1000));
        acc = 0;
        segStart = b.ts;
      }
    }
    return out;
  }

  /// 最近约 500 米的滑动窗口配速，避免 GPS 抖动让数字乱跳。
  double currentPaceSecPerKm() {
    if (_points.length < 2) return 0;
    double acc = 0;
    DateTime? windowStart;
    for (int i = _points.length - 1; i > 0; i--) {
      final a = _points[i - 1];
      final b = _points[i];
      if (a.isPauseBoundary || b.isPauseBoundary) continue;
      acc += haversineMeters(a.lat, a.lng, b.lat, b.lng);
      windowStart = a.ts;
      if (acc >= paceWindowMeters) break;
    }
    if (windowStart == null || acc <= 0) return 0;
    final secs = _points.last.ts.difference(windowStart).inSeconds;
    if (secs <= 0) return 0;
    return secs / (acc / 1000);
  }

  List<Split> _buildSplits() {
    final out = <Split>[];
    if (_points.length < 2) return out;
    double acc = 0;
    double boundary = 1000;
    DateTime segStart = _points.first.ts;
    for (int i = 1; i < _points.length; i++) {
      final a = _points[i - 1];
      final b = _points[i];
      if (a.isPauseBoundary || b.isPauseBoundary) continue;
      final d = haversineMeters(a.lat, a.lng, b.lat, b.lng);
      if (d <= 0) continue;
      while (acc + d >= boundary) {
        final need = boundary - acc;
        final ratio = need / d;
        final crossTs = a.ts.add(Duration(
            milliseconds:
                (b.ts.difference(a.ts).inMilliseconds * ratio).round()));
        out.add(Split(
          kmIndex: out.length + 1,
          seconds: crossTs.difference(segStart).inSeconds.toDouble(),
          startTs: segStart,
          endTs: crossTs,
        ));
        segStart = crossTs;
        boundary += 1000;
      }
      acc += d;
    }
    return out;
  }

  WorkoutSession finish(DateTime now) {
    if (status == SessionStatus.paused) {
      _pausedIntervals.add(now.difference(_pausedAt!));
      _pausedAt = null;
    } else if (status == SessionStatus.recording) {
      _banked += now.difference(_startedAt!);
    } else {
      throw StateError('没有进行中的运动');
    }
    status = SessionStatus.finished;
    return WorkoutSession(
      id: sessionId,
      planId: planId,
      startTime: _firstStart!,
      endTime: now,
      elapsed: _banked,
      distanceMeters: distanceMeters,
      calories: (distanceMeters / 1000 * 65).round(),
      points: List<TrackPoint>.from(_points),
      splits: _buildSplits(),
      pausedIntervals: List<Duration>.from(_pausedIntervals),
    );
  }
}
