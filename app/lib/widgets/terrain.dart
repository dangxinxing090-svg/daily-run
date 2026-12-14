import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../domain/models.dart';
import '../theme.dart';
import 'runner_glyph.dart';
import 'track_path.dart';

Color _c(int v) => Color(v);

typedef _TerrainColors = ({
  Color land,
  Color park,
  Color water,
  Color road,
  Color route,
  Color outline,
});

const _lakeColors = (
  land: Color(AppPalette.sage3),
  park: Color(AppPalette.sage5),
  water: Color(0xFFD5E7F1),
  road: Color(0xFFFFFEFA),
  route: Color(AppPalette.accent),
  outline: Color(AppPalette.sand1),
);

const _shareColors = (
  land: Color(0xFFEAF0DC),
  park: Color(0xFFD9E8C5),
  water: Color(0xFFD1E9E6),
  road: Color(0xFFFFFEF2),
  route: Color(0xFF1876B5),
  outline: Color(0xFFFFF8EC),
);

/// 跑中图与保存图共用地形几何，保存图使用暖色版的地形色。
void _paintTerrain(Canvas canvas, Size size, _TerrainColors colors) {
  final w = size.width;
  final h = size.height;
  canvas.drawRect(Offset.zero & size, Paint()..color = colors.land);

  final green = Paint()..color = colors.park;
  final park = Path()
    ..moveTo(0, 0)
    ..cubicTo(w * .35, h * .10, w * .28, h * .48, w * .12, h * .52)
    ..lineTo(0, h * .61)
    ..close();
  canvas.drawPath(park, green);
  canvas.save();
  canvas.translate(w * .86, h * .90);
  canvas.rotate(-.31);
  canvas.drawOval(
    Rect.fromCenter(center: Offset.zero, width: w * .58, height: h * .52),
    green,
  );
  canvas.restore();

  final river = Path()
    ..moveTo(w * .18, h * 1.1)
    ..cubicTo(w * .28, h * .82, w * .63, h * .72, w * 1.05, h * .85);
  canvas.drawPath(
    river,
    Paint()
      ..color = colors.water
      ..style = PaintingStyle.stroke
      ..strokeWidth = h * .19,
  );

  final roads = Path()
    ..moveTo(0, h * .61)
    ..cubicTo(w * .19, h * .69, w * .35, h * .54, w * .39, h * .35)
    ..cubicTo(w * .51, h * .2, w * .68, h * .5, w, h * .09)
    ..moveTo(w * .18, 0)
    ..cubicTo(w * .27, h * .4, w * .24, h * .46, w * .40, h * .59)
    ..cubicTo(w * .54, h * .74, w * .54, h * .82, w * .48, h)
    ..moveTo(w * .83, 0)
    ..cubicTo(w * .65, h * .33, w * .73, h * .8, w * .98, h);
  canvas.drawPath(
    roads,
    Paint()
      ..color = colors.road
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2,
  );
}

class TerrainPainter extends CustomPainter {
  final List<TrackPoint> points;
  final bool track;
  final bool live;
  final bool _shareCard;

  /// 整条轨迹画入进度，0 到 1。结果页用它做「一笔画出来」的入场。
  final double progress;

  /// 最后一段的生长比例，0 到 1。跑中每收到一个点就从 0 长到 1，
  /// 轨迹是一段段接着长出来的，而不是每秒跳一下。
  final double tail;

  const TerrainPainter({
    required this.points,
    required this.track,
    this.live = false,
    this.progress = 1,
    this.tail = 1,
  }) : _shareCard = false;

  const TerrainPainter.shareCard({required this.points})
      : track = true,
        live = false,
        progress = 1,
        tail = 1,
        _shareCard = true;

  _TerrainColors get _colors => _shareCard ? _shareColors : _lakeColors;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    _paintTerrain(canvas, size, _colors);
    if (!track) {
      canvas.restore();
      return;
    }

    final scale = (size.shortestSide / 220).clamp(.65, 2.5);
    final runnerSize = (31 * scale).clamp(24.0, 34.0);
    final pad = live ? math.max(16 * scale, runnerSize / 2 + 3) : 16 * scale;
    final projection = projectTrack(points, size,
        pad: math.min(pad, size.shortestSide / 3),
        preserveAspectRatio: _shareCard);
    final routeColor = _colors.route;
    Offset? currentPosition =
        live && points.length == 1 ? size.center(Offset.zero) : null;
    if (projection.isValid) {
      final pts = projection.points;
      // 折线按段累加长度，画到预算长度为止：整条画入与最后一段生长用同一套算法。
      final segs = <double>[];
      final breaks = <bool>[];
      double total = 0;
      for (int i = 1; i < pts.length; i++) {
        final disconnected = points[i].startsSegment ||
            points[i].isPauseBoundary ||
            points[i - 1].isPauseBoundary;
        final d = disconnected ? 0.0 : (pts[i] - pts[i - 1]).distance;
        breaks.add(disconnected);
        segs.add(d);
        total += d;
      }
      double budget = total * progress.clamp(0.0, 1.0);
      if (tail < 1 && progress >= 1 && segs.isNotEmpty) {
        budget = total - segs.last * (1 - tail.clamp(0.0, 1.0));
      }
      final drawn = Path()..moveTo(pts.first.dx, pts.first.dy);
      var tip = pts.first;
      double walked = 0;
      for (int i = 1; i < pts.length; i++) {
        final seg = segs[i - 1];
        if (walked + seg <= budget) {
          tip = pts[i];
          if (breaks[i - 1]) {
            drawn.moveTo(tip.dx, tip.dy);
          } else {
            drawn.lineTo(tip.dx, tip.dy);
          }
          walked += seg;
        } else {
          final rest = (budget - walked) / (seg <= 0 ? 1 : seg);
          if (rest > 0) {
            tip = Offset.lerp(pts[i - 1], pts[i], rest)!;
            drawn.lineTo(tip.dx, tip.dy);
          }
          break;
        }
      }
      if (live) currentPosition = tip;
      final stroke = 5 * scale;
      final cap = StrokeCap.round;
      canvas.drawPath(
        drawn,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = stroke * 1.8
          ..strokeCap = cap
          ..strokeJoin = StrokeJoin.round
          ..color = _colors.outline.withValues(alpha: 0.95),
      );
      canvas.drawPath(
        drawn,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = stroke
          ..strokeCap = cap
          ..strokeJoin = StrokeJoin.round
          ..color = routeColor,
      );
    }

    final dot = 4.4 * scale;
    final origin = projection.start ?? (live ? currentPosition : null);
    final end = !live && projection.isValid && progress >= 1 && tail >= 1
        ? projection.points.last
        : null;
    if (origin != null && origin != currentPosition) {
      _paintMarker(canvas, origin, dot, routeColor, solid: false);
    }
    if (end != null && (end != origin)) {
      _paintMarker(canvas, end, dot, routeColor, solid: true);
    }
    if (live && origin != null) {
      _paintStartLabel(canvas, size, origin, dot, currentPosition, runnerSize);
    }
    if (currentPosition != null) {
      canvas.save();
      canvas.translate(currentPosition.dx - runnerSize / 2,
          currentPosition.dy - runnerSize * 21 / 48);
      const RunnerPainter(
        color: AppPalette.accent,
        outlineColor: AppPalette.sand1,
      ).paint(canvas, Size.square(runnerSize));
      canvas.restore();
    }
    canvas.restore();
  }

  void _paintMarker(
    Canvas canvas,
    Offset center,
    double radius,
    Color routeColor, {
    required bool solid,
  }) {
    final white = _colors.outline;
    canvas.drawCircle(
        center, radius, Paint()..color = solid ? routeColor : white);
    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..color = solid ? white : routeColor
        ..strokeWidth = solid ? 1.6 : 2
        ..style = PaintingStyle.stroke,
    );
  }

  void _paintStartLabel(Canvas canvas, Size size, Offset origin, double dot,
      Offset? currentPosition, double runnerSize) {
    final text = TextPainter(
      text: const TextSpan(
        text: '起点',
        style: TextStyle(
          color: Color(0xFF21435D),
          fontSize: 12,
          fontFamily: 'sans-serif',
          fontWeight: FontWeight.w700,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    final width = text.width + 14;
    final height = text.height + 4;
    if (size.width < width + 8 || size.height < height + 8) {
      text.dispose();
      return;
    }
    final gap = (origin == currentPosition ? runnerSize / 2 : dot) + 5;
    final y = (origin.dy - height / 2).clamp(4.0, size.height - height - 4);
    final right = Rect.fromLTWH(origin.dx + gap, y, width, height);
    final left = Rect.fromLTWH(origin.dx - gap - width, y, width, height);
    final runnerBounds = currentPosition == null
        ? Rect.zero
        : Rect.fromCenter(
            center: currentPosition, width: runnerSize, height: runnerSize);
    final fitsRight = right.right <= size.width - 4;
    final prefersLeft = left.left >= 4 &&
        (!fitsRight ||
            (right.overlaps(runnerBounds) && !left.overlaps(runnerBounds)));
    final x = (prefersLeft ? left.left : right.left)
        .clamp(4.0, size.width - width - 4);
    final badge = RRect.fromRectAndRadius(
        Rect.fromLTWH(x, y, width, height), const Radius.circular(7));
    canvas.drawRRect(badge, Paint()..color = const Color(0xFFFEFFFC));
    canvas.drawRRect(
      badge,
      Paint()
        ..color = const Color(0xFFC4D8DE)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1,
    );
    text.paint(canvas, Offset(x + 7, y + 2));
    text.dispose();
  }

  @override
  bool shouldRepaint(covariant TerrainPainter old) =>
      old.points.length != points.length ||
      old.track != track ||
      old.live != live ||
      old._shareCard != _shareCard ||
      (old.progress - progress).abs() > 0.001 ||
      (old.tail - tail).abs() > 0.001 ||
      (points.isNotEmpty &&
          old.points.isNotEmpty &&
          old.points.last.ts != points.last.ts);
}

/// 带圆角与细边的地形图容器。主图、缩略图共用。
class TerrainMap extends StatelessWidget {
  final List<TrackPoint> points;
  final bool track;
  final bool live;
  final double radius;
  final double progress;
  final double tail;

  const TerrainMap({
    super.key,
    this.points = const <TrackPoint>[],
    this.track = true,
    this.live = false,
    this.radius = 20,
    this.progress = 1,
    this.tail = 1,
  });

  @override
  Widget build(BuildContext context) => DecoratedBox(
        position: DecorationPosition.foreground,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(radius),
          border: Border.all(color: _c(AppPalette.sand6)),
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(radius),
          child: CustomPaint(
            painter: TerrainPainter(
              points: points,
              track: track,
              live: live,
              progress: progress,
              tail: tail,
            ),
            child: const SizedBox.expand(),
          ),
        ),
      );
}
