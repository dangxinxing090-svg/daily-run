import 'dart:math' as math;

import 'models.dart';

double haversineMeters(double lat1, double lon1, double lat2, double lon2) {
  const r = 6371008.8;
  final p1 = lat1 * math.pi / 180;
  final p2 = lat2 * math.pi / 180;
  final dp = p2 - p1;
  final dl = (lon2 - lon1) * math.pi / 180;
  final a = (math.pow(math.sin(dp / 2), 2) +
          math.cos(p1) * math.cos(p2) * math.pow(math.sin(dl / 2), 2))
      .clamp(0.0, 1.0);
  return r * 2 * math.atan2(math.sqrt(a), math.sqrt(1 - a));
}

double _distance(TrackPoint a, TrackPoint b) =>
    haversineMeters(a.lat, a.lng, b.lat, b.lng);

double _seconds(DateTime start, DateTime end) =>
    end.difference(start).inMicroseconds / Duration.microsecondsPerSecond;

class _MeasuredLeg {
  final DateTime start;
  final DateTime end;
  final double meters;

  const _MeasuredLeg(this.start, this.end, this.meters);

  double get seconds => _seconds(start, end);
}

/// 运动状态机。每段距离由收到后续定位点后确认的轨迹计算。
class TrackingManager {
  static const double maxAccuracyMeters = 80.0;
  static const double maxPlausibleSpeedMps = 12.0;
  static const int paceWindowMeters = 500;
  static const fixGap = Duration(seconds: 10);

  final String sessionId;
  final String? planId;
  final Duration maxFixGap;

  SessionStatus status = SessionStatus.idle;
  DateTime? _firstStart;
  DateTime? _startedAt;
  DateTime? _pausedAt;
  DateTime? _lastFixAt;
  Duration _banked = Duration.zero;
  final List<TrackPoint> _points = [];
  final List<_MeasuredLeg> _legs = [];
  final List<Duration> _pausedIntervals = [];
  TrackPoint? _pending;
  TrackPoint? _previousRawPoint;
  TrackPoint? _rawAnchor;
  bool _moving = false;
  bool _startsSegment = true;
  int _segmentFirstLeg = 0;
  double _distanceMeters = 0;

  TrackingManager({
    required this.sessionId,
    this.planId,
    this.maxFixGap = fixGap,
  });

  List<TrackPoint> get points => List.unmodifiable(_points);
  double get distanceMeters => _distanceMeters;

  double? get confirmedSpeedMps {
    if (!_moving) return _pending == null ? null : 0;
    final leg = _legs.last;
    return leg.meters / leg.seconds;
  }

  void start(DateTime now) {
    if (status != SessionStatus.idle) {
      throw StateError('本次运动已经开始了');
    }
    _firstStart = now;
    _startedAt = now;
    status = SessionStatus.recording;
  }

  /// 返回 true 表示收到可用于判断运动的定位，距离可能等下一个点才确认。
  bool addPoint({
    required double lat,
    required double lng,
    required DateTime ts,
    double accuracyMeters = 5.0,
    double? speedMps,
    double? speedAccuracyMps,
    int? heartRateBpm,
  }) {
    if (status != SessionStatus.recording || ts.isBefore(_startedAt!)) {
      return false;
    }
    if (!lat.isFinite ||
        lat.abs() > 90 ||
        !lng.isFinite ||
        lng.abs() > 180 ||
        !accuracyMeters.isFinite ||
        accuracyMeters < 0 ||
        accuracyMeters > maxAccuracyMeters) {
      return false;
    }
    final lastFixAt = _lastFixAt;
    if (lastFixAt != null) {
      final gap = ts.difference(lastFixAt);
      if (gap <= Duration.zero) return false;
      if (gap > maxFixGap) _endSegment();
    }

    final incoming = TrackPoint(
      seq: _points.length,
      lat: lat,
      lng: lng,
      ts: ts,
      accuracyMeters: accuracyMeters,
      speedMps: speedMps != null &&
              speedMps.isFinite &&
              speedMps >= 0 &&
              speedMps <= maxPlausibleSpeedMps
          ? speedMps
          : null,
      speedAccuracyMps: speedAccuracyMps != null &&
              speedAccuracyMps.isFinite &&
              speedAccuracyMps >= 0
          ? speedAccuracyMps
          : null,
      heartRateBpm: heartRateBpm,
      startsSegment: _startsSegment,
    );

    if (_startsSegment) {
      _commit(incoming);
      _startsSegment = false;
      _lastFixAt = ts;
      return true;
    }

    final anchor = _points.last;
    final net = _distance(anchor, incoming);
    if (net / _seconds(anchor.ts, ts) > maxPlausibleSpeedMps) return false;

    final candidate = _pending;
    _pending = incoming;
    _lastFixAt = ts;
    if (candidate != null) _confirm(anchor, candidate, incoming, net);
    return true;
  }

  void _confirm(TrackPoint a, TrackPoint b, TrackPoint c, double net) {
    final first = _distance(a, b);
    final second = _distance(b, c);
    final uncertainty = (math.max(a.accuracyMeters,
                math.max(b.accuracyMeters, c.accuracyMeters)) *
            .8)
        .clamp(2.0, 32.0);
    final speedBefore = _trustedSpeed(b);
    final speedAfter = _trustedSpeed(c);
    final reportedStop = speedBefore != null &&
        speedAfter != null &&
        speedBefore <= .4 &&
        speedAfter <= .4;
    final reportedMovement = speedBefore != null &&
        speedAfter != null &&
        speedBefore > .7 &&
        speedAfter > .7;

    // 折回原处的短折线多由漂移造成。持续移动的速度读数可以保留真实折返。
    final largestLeg = math.max(first, second);
    final reversal = net < .7 * largestLeg;
    final previousSpeed = confirmedSpeedMps;
    final plausibleTurn = _moving &&
        previousSpeed != null &&
        math.min(first, second) > uncertainty &&
        first / _seconds(a.ts, b.ts) <= previousSpeed * 1.5 + .4 &&
        second / _seconds(b.ts, c.ts) <= previousSpeed * 1.5 + .4;
    if ((reportedStop && net < 2 * uncertainty) ||
        (reversal && !reportedMovement && !plausibleTurn)) {
      _moving = false;
      return;
    }
    if (first < .4 ||
        (!_moving &&
            !reportedMovement &&
            (net < uncertainty || net < .67 * (first + second)))) {
      return;
    }

    final previousRaw = _previousRawPoint;
    final rawAnchor = _rawAnchor!;
    // 两个中间点交替偏向长基线两侧时才收敛横向误差，避免切短弧线。
    final smooth = previousRaw != null &&
        net > largestLeg &&
        _alternatesAcrossLine(previousRaw, rawAnchor, b, c, uncertainty);
    final confirmed = smooth ? _smoothStraightPoint(previousRaw, b, c) : b;
    _commit(confirmed, rawPoint: b);
    _moving = true;
  }

  double? _trustedSpeed(TrackPoint point) {
    final accuracy = point.speedAccuracyMps;
    return accuracy != null && accuracy <= .5 ? point.speedMps : null;
  }

  bool _alternatesAcrossLine(TrackPoint start, TrackPoint a, TrackPoint b,
      TrackPoint end, double uncertainty) {
    // 相邻点分别落在长基线的两侧，且横向偏差在定位误差量级内。
    final baseline = _distance(start, end);
    if (baseline <= uncertainty) return false;
    final eastScale = math.cos(start.lat * math.pi / 180);
    final east = ((end.lng - start.lng + 540) % 360 - 180) * eastScale;
    final north = end.lat - start.lat;
    final length = math.sqrt(east * east + north * north);
    if (length == 0) return false;
    double offset(TrackPoint p) {
      final x = ((p.lng - start.lng + 540) % 360 - 180) * eastScale;
      return (east * (p.lat - start.lat) - north * x) / length * 111195;
    }

    final left = offset(a);
    final right = offset(b);
    return left * right < 0 &&
        left.abs() <= uncertainty &&
        right.abs() <= uncertainty;
  }

  TrackPoint _smoothStraightPoint(TrackPoint a, TrackPoint b, TrackPoint c) {
    final first = _distance(a, b);
    final second = _distance(b, c);
    final net = _distance(a, c);
    final fraction =
        ((first * first + net * net - second * second) / (2 * net * net))
            .clamp(0.0, 1.0);
    final latOnLine = a.lat + (c.lat - a.lat) * fraction;
    final longitudeSpan = (c.lng - a.lng + 540) % 360 - 180;
    final lngOnLine = a.lng + longitudeSpan * fraction;
    final lngCorrection = (lngOnLine - b.lng + 540) % 360 - 180;
    return TrackPoint(
      seq: b.seq,
      lat: b.lat + (latOnLine - b.lat) * .75,
      lng: (b.lng + lngCorrection * .75 + 540) % 360 - 180,
      ts: b.ts,
      accuracyMeters: b.accuracyMeters,
      speedMps: b.speedMps,
      speedAccuracyMps: b.speedAccuracyMps,
      heartRateBpm: b.heartRateBpm,
    );
  }

  void _commit(TrackPoint point, {TrackPoint? rawPoint}) {
    _previousRawPoint = point.startsSegment ? null : _rawAnchor;
    _rawAnchor = rawPoint ?? point;
    if (_points.isNotEmpty && !point.startsSegment) {
      final from = _points.last;
      final meters = _distance(from, point);
      _legs.add(_MeasuredLeg(from.ts, point.ts, meters));
      _distanceMeters += meters;
    }
    _points.add(TrackPoint(
      seq: _points.length,
      lat: point.lat,
      lng: point.lng,
      ts: point.ts,
      accuracyMeters: point.accuracyMeters,
      speedMps: point.speedMps,
      speedAccuracyMps: point.speedAccuracyMps,
      heartRateBpm: point.heartRateBpm,
      startsSegment: point.startsSegment,
    ));
  }

  void _endSegment() {
    final pending = _pending;
    if (_moving && pending != null) {
      final anchor = _points.last;
      final previous = _legs.last;
      final seconds = _seconds(anchor.ts, pending.ts);
      final speedLimit = math.min(maxPlausibleSpeedMps,
          math.max(1.5, previous.meters / previous.seconds * 1.8));
      if (seconds > 0 && _distance(anchor, pending) / seconds <= speedLimit) {
        _commit(pending);
      }
    }
    _pending = null;
    _previousRawPoint = null;
    _rawAnchor = null;
    _moving = false;
    _lastFixAt = null;
    _startsSegment = true;
    _segmentFirstLeg = _legs.length;
  }

  void pause(DateTime now) {
    if (status != SessionStatus.recording) return;
    _endSegment();
    _banked += now.difference(_startedAt!);
    _pausedAt = now;
    status = SessionStatus.paused;
  }

  void resume(DateTime now) {
    if (status != SessionStatus.paused) return;
    _pausedIntervals.add(now.difference(_pausedAt!));
    _startedAt = now;
    _pausedAt = null;
    status = SessionStatus.recording;
  }

  Duration elapsed(DateTime now) =>
      _banked +
      (status == SessionStatus.recording
          ? now.difference(_startedAt!)
          : Duration.zero);

  /// 最近至多 500 米的已确认路段。恢复定位或取消暂停后重建窗口。
  double currentPaceSecPerKm() {
    if (!_moving) return 0;
    double meters = 0;
    double seconds = 0;
    for (var i = _legs.length - 1; i >= _segmentFirstLeg; i--) {
      final leg = _legs[i];
      if (leg.meters <= 0) continue;
      final used = math.min(leg.meters, paceWindowMeters - meters);
      seconds += leg.seconds * used / leg.meters;
      meters += used;
      if (meters >= paceWindowMeters) break;
    }
    return meters > 0 ? seconds / (meters / 1000) : 0;
  }

  List<double> get paceBuckets =>
      [for (final split in _buildSplits(500)) split.seconds * 2];

  List<Split> get completedKilometers => _buildSplits(1000);

  List<Split> _buildSplits(double interval) {
    final out = <Split>[];
    double remaining = interval;
    double seconds = 0;
    DateTime? start;
    for (final leg in _legs) {
      if (leg.meters <= 0) continue;
      start ??= leg.start;
      double consumed = 0;
      while (leg.meters - consumed >= remaining) {
        consumed += remaining;
        seconds += leg.seconds * remaining / leg.meters;
        final end = leg.start.add(Duration(
            microseconds: (leg.end.difference(leg.start).inMicroseconds *
                    consumed /
                    leg.meters)
                .round()));
        out.add(Split(
          kmIndex: out.length + 1,
          seconds: seconds,
          startTs: start!,
          endTs: end,
        ));
        start = end;
        remaining = interval;
        seconds = 0;
      }
      final left = leg.meters - consumed;
      remaining -= left;
      seconds += leg.seconds * left / leg.meters;
    }
    return out;
  }

  WorkoutSession finish(DateTime now) {
    if (status == SessionStatus.paused) {
      _pausedIntervals.add(now.difference(_pausedAt!));
      _pausedAt = null;
    } else if (status == SessionStatus.recording) {
      _endSegment();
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
      splits: completedKilometers,
      pausedIntervals: List<Duration>.from(_pausedIntervals),
    );
  }
}
