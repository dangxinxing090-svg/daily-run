import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../domain/models.dart';
import 'daily_icon.dart';
import 'terrain.dart';

const _cardSize = Size(750, 1440);
const _ink = Color(0xFF562D2D);
const _mutedInk = Color(0xFF714B42);
const _distanceInk = Color(0xFFBA3F31);
const _coral = Color(0xFFE36E59);
const _red = Color(0xFFD75344);
const _gold = Color(0xFFECAA43);
const _jade = Color(0xFF429F92);

typedef RunShareSummary = ({
  bool goalReached,
  String monthLabel,
  int monthRuns,
  double monthMeters,
});

/// 结束时固定统计值，保存到相册时沿用同一份数据。
typedef RunShareData = ({
  WorkoutSession session,
  String dateLabel,
  RunShareSummary summary,
});

String _clockText(Duration d) {
  final h = d.inHours;
  final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
  final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
  return h > 0 ? '$h:$m:$s' : '$m:$s';
}

String _paceText(double secPerKm) {
  if (!secPerKm.isFinite || secPerKm <= 0) return '—';
  final s = secPerKm.round();
  return '${s ~/ 60}\'${(s % 60).toString().padLeft(2, '0')}"';
}

/// 屏上展示与导出 PNG 共用画布比例和画笔。
class RunShareCard extends StatelessWidget {
  static double get aspectRatio => _cardSize.aspectRatio;

  final WorkoutSession session;
  final String dateLabel;
  final RunShareSummary summary;

  const RunShareCard({
    super.key,
    required this.session,
    required this.dateLabel,
    required this.summary,
  });

  @override
  Widget build(BuildContext context) {
    final pace = _paceText(session.averagePaceSecPerKm);
    return Semantics(
      image: true,
      label:
          '每日跑步，$dateLabel，本次距离 ${(session.distanceMeters / 1000).toStringAsFixed(2)} 公里，'
          '${summary.goalReached ? '今日目标已达成，' : ''}'
          '跑步轨迹，用时 ${_clockText(session.elapsed)}，'
          '${pace == '—' ? '暂无平均配速' : '平均配速 $pace 每公里'}，'
          '${summary.monthLabel}运动 ${summary.monthRuns} 次，'
          '跑步 ${(summary.monthMeters / 1000).toStringAsFixed(2)} 公里',
      child: FittedBox(
        child: SizedBox.fromSize(
          size: _cardSize,
          child: CustomPaint(
            painter: _CardPainter(
                session: session, dateLabel: dateLabel, summary: summary),
          ),
        ),
      ),
    );
  }
}

class RunCompletionPage extends StatelessWidget {
  static const background = Color(0xFFFFF9F1);

  const RunCompletionPage({
    super.key,
    required this.data,
    required this.savingImage,
    required this.onSave,
    required this.onSplits,
    required this.onDone,
  });

  final RunShareData data;
  final bool savingImage;
  final VoidCallback? onSave;
  final VoidCallback onSplits;
  final VoidCallback onDone;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(children: [
              const DailyIcon(DailyGlyph.check, color: _distanceInk, size: 24),
              const SizedBox(width: 6),
              const Expanded(
                child: Text('运动完成',
                    style: TextStyle(
                        fontSize: 21,
                        fontWeight: FontWeight.w700,
                        color: _ink)),
              ),
              TextButton(
                style: TextButton.styleFrom(foregroundColor: _mutedInk),
                onPressed: savingImage ? null : onDone,
                child: const Text('返回记录'),
              ),
            ]),
            const SizedBox(height: 4),
            Expanded(child: LayoutBuilder(builder: (context, box) {
              // 矮屏允许纵向滑动图片，保存按钮始终可见。
              final width = math.min(box.maxWidth,
                  math.max(268.0, box.maxHeight * RunShareCard.aspectRatio));
              return SingleChildScrollView(
                child: ConstrainedBox(
                  constraints: BoxConstraints(minHeight: box.maxHeight),
                  child: Center(
                      child: SizedBox(
                    width: width,
                    child: AspectRatio(
                      aspectRatio: RunShareCard.aspectRatio,
                      child: RunShareCard(
                        session: data.session,
                        dateLabel: data.dateLabel,
                        summary: data.summary,
                      ),
                    ),
                  )),
                ),
              );
            })),
            const SizedBox(height: 12),
            LayoutBuilder(builder: (context, box) {
              // 同排时主按钮占可用宽度的 2/3，预留图标、间距和内边距。
              final saveWidth = (box.maxWidth - 10) * 2 / 3;
              final labelWidth = MediaQuery.textScalerOf(context).scale(16) * 7;
              final splits = OutlinedButton(
                style: OutlinedButton.styleFrom(
                  foregroundColor: _ink,
                  side: const BorderSide(color: Color(0xFFE7BDA6)),
                  minimumSize: const Size(0, 52),
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                ),
                onPressed: savingImage ? null : onSplits,
                child: const Text('查看分段'),
              );
              final save = FilledButton.icon(
                style: FilledButton.styleFrom(
                  backgroundColor: _distanceInk,
                  foregroundColor: Colors.white,
                  minimumSize: const Size(0, 52),
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  textStyle: Theme.of(context)
                      .textTheme
                      .labelLarge
                      ?.copyWith(fontSize: 16, fontWeight: FontWeight.w600),
                ),
                icon: const DailyIcon(DailyGlyph.download),
                label: Text(savingImage ? '正在生成图片' : '保存图片到手机'),
                onPressed: savingImage ? null : onSave,
              );
              if (saveWidth < labelWidth + 52) {
                return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [save, const SizedBox(height: 8), splits]);
              }
              return Row(children: [
                Expanded(flex: 2, child: splits),
                const SizedBox(width: 10),
                Expanded(flex: 4, child: save),
              ]);
            }),
          ],
        ),
      );
}

class _CardPainter extends CustomPainter {
  final WorkoutSession session;
  final String dateLabel;
  final RunShareSummary summary;

  const _CardPainter({
    required this.session,
    required this.dateLabel,
    required this.summary,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final bounds = Offset.zero & size;
    final frame = RRect.fromRectAndRadius(bounds, const Radius.circular(36));
    canvas.drawRRect(
      frame,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFFFFF4DF), Color(0xFFFFFAF0), Color(0xFFFFF0E3)],
          stops: [0, .62, 1],
        ).createShader(bounds),
    );
    _outline(canvas, frame, const Color(0xFFEAD2B6));

    _text(canvas, '每日跑步', const Offset(45, 43), 39, _ink,
        weight: FontWeight.w800);
    _text(canvas, dateLabel, const Offset(300, 48), 31, _mutedInk,
        width: 405, align: TextAlign.right);
    canvas.drawLine(const Offset(45, 111), const Offset(705, 111),
        Paint()..color = const Color(0xFFEACBB2));

    _text(canvas, '本次距离', const Offset(47, 142), 36, _mutedInk,
        weight: FontWeight.w700);
    _text(canvas, (session.distanceMeters / 1000).toStringAsFixed(2),
        const Offset(44, 181), 187, _distanceInk,
        weight: FontWeight.w700,
        width: 455,
        letterSpacing: -8,
        unit: 'km',
        unitSize: 46,
        unitColor: const Color(0xFF9F392E));

    final map = Rect.fromLTWH(41, 488, size.width - 82, 522);
    final roundedMap = RRect.fromRectAndRadius(map, const Radius.circular(34));
    canvas.save();
    canvas.clipRRect(roundedMap);
    canvas.translate(map.left, map.top);
    TerrainPainter.shareCard(points: session.points).paint(canvas, map.size);
    canvas.restore();
    _outline(canvas, roundedMap, const Color(0xFFDEDFC3));
    if (summary.goalReached) {
      _goal(canvas);
      _fireworks(canvas);
    }

    const splitInk = Color(0xFF80372F);
    _metric(canvas, '用时', _clockText(session.elapsed), const Offset(65, 1047),
        width: 280, ink: splitInk);
    _metric(canvas, '平均配速', _paceText(session.averagePaceSecPerKm),
        const Offset(390, 1047),
        width: 295,
        unit: session.averagePaceSecPerKm > 0 ? '/km' : null,
        ink: splitInk);

    final month = RRect.fromRectAndRadius(
        Rect.fromLTWH(41, 1196, size.width - 82, 202),
        const Radius.circular(31));
    canvas.drawRRect(month, Paint()..color = const Color(0xFFFFEEDC));
    _outline(canvas, month, const Color(0xFFE7BDA6));
    _text(canvas, summary.monthLabel, const Offset(71, 1218), 36, _ink,
        weight: FontWeight.w800);
    canvas.drawLine(const Offset(389, 1280), const Offset(389, 1372),
        Paint()..color = const Color(0xFFE0B99D));
    _metric(canvas, '运动次数', '${summary.monthRuns}', const Offset(71, 1280),
        width: 280, unit: '次');
    _metric(canvas, '跑步里程', (summary.monthMeters / 1000).toStringAsFixed(2),
        const Offset(420, 1280),
        width: 255, unit: 'km');
  }

  void _outline(Canvas canvas, RRect shape, Color color) {
    canvas.drawRRect(
      shape.deflate(1),
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2,
    );
  }

  void _metric(Canvas canvas, String label, String value, Offset origin,
      {required double width, String? unit, Color ink = _ink}) {
    _text(canvas, label, origin, 32, _mutedInk, weight: FontWeight.w600);
    _text(canvas, value, origin.translate(0, 37), 51, ink,
        weight: FontWeight.w700, width: width, letterSpacing: -2, unit: unit);
  }

  void _goal(Canvas canvas) {
    const badge = Rect.fromLTWH(-138, -29, 276, 58);
    canvas.save();
    canvas.translate(185, 441);
    canvas.rotate(-math.pi / 60);
    canvas.drawRRect(
      RRect.fromRectAndRadius(badge, const Radius.circular(15)),
      Paint()..color = const Color(0xFFFFE5B7),
    );
    _text(
        canvas, '今日目标已达成', const Offset(-120, -22), 34, const Color(0xFF983629),
        weight: FontWeight.w800, width: 240);
    canvas.restore();
  }

  void _fireworks(Canvas canvas) {
    _rays(canvas, const Offset(616, 384), 69, _red, 12, .08);
    _rays(canvas, const Offset(687, 465), 41, _gold, 9, .38);
    for (final (center, size, color) in const [
      (Offset(616, 384), 13.0, _gold),
      (Offset(687, 465), 8.0, _coral),
      (Offset(685, 318), 18.0, _gold),
      (Offset(532, 433), 12.0, _coral),
      (Offset(731, 409), 12.0, _coral),
      (Offset(639, 502), 10.0, _jade),
    ]) {
      _twinkle(canvas, center, size, color);
    }
    final confetti = Paint();
    for (final (center, radius, color) in const [
      (Offset(553, 333), 5.0, _gold),
      (Offset(589, 302), 4.5, _coral),
      (Offset(663, 356), 5.0, _gold),
      (Offset(700, 374), 4.0, _jade),
      (Offset(702, 429), 5.4, _coral),
      (Offset(587, 453), 4.5, _jade),
      (Offset(640, 463), 4.0, _gold),
      (Offset(718, 495), 6.0, _coral),
      (Offset(675, 517), 4.6, _gold),
      (Offset(554, 478), 4.6, _gold),
    ]) {
      canvas.drawCircle(center, radius, confetti..color = color);
    }
  }

  void _rays(Canvas canvas, Offset center, double radius, Color color,
      int count, double rotation) {
    final ray = Paint()
      ..color = color
      ..strokeCap = StrokeCap.round;
    for (var i = 0; i < count; i++) {
      final angle = rotation + i * 2 * math.pi / count;
      final direction = Offset(math.cos(angle), math.sin(angle));
      final inner = radius * (i.isOdd ? .39 : .27);
      final outer = radius * (i.isOdd ? .78 : 1);
      canvas.drawLine(center + direction * inner, center + direction * outer,
          ray..strokeWidth = i.isOdd ? 4 : 5.6);
    }
  }

  void _twinkle(Canvas canvas, Offset center, double size, Color color) {
    final star = Path()
      ..moveTo(0, -1)
      ..quadraticBezierTo(.18, -.20, 1, 0)
      ..quadraticBezierTo(.18, .18, 0, 1)
      ..quadraticBezierTo(-.18, .18, -1, 0)
      ..quadraticBezierTo(-.18, -.18, 0, -1)
      ..close();
    canvas.save();
    canvas.translate(center.dx, center.dy);
    canvas.scale(size);
    canvas.drawPath(star, Paint()..color = color);
    canvas.restore();
  }

  void _text(
    Canvas canvas,
    String text,
    Offset offset,
    double size,
    Color color, {
    FontWeight weight = FontWeight.w400,
    TextAlign align = TextAlign.left,
    double? width,
    double? letterSpacing,
    String? unit,
    double unitSize = 30,
    Color unitColor = _mutedInk,
  }) {
    final tp = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(
          fontSize: size,
          fontWeight: weight,
          color: color,
          fontFamily: 'sans-serif',
          letterSpacing: letterSpacing,
          fontFeatures: const [ui.FontFeature.tabularFigures()],
        ),
        children: [
          if (unit != null)
            TextSpan(
              text: ' $unit',
              style: TextStyle(
                fontSize: unitSize,
                fontWeight: FontWeight.w600,
                letterSpacing: 0,
                color: unitColor,
              ),
            ),
        ],
      ),
      textDirection: TextDirection.ltr,
      maxLines: 1,
    )..layout();
    final scale = width == null || tp.width <= width ? 1.0 : width / tp.width;
    final freeSpace = (width ?? tp.width) - tp.width * scale;
    final horizontalInset = align == TextAlign.right ? freeSpace : 0.0;
    canvas.save();
    canvas.translate(offset.dx + horizontalInset, offset.dy);
    canvas.scale(scale);
    tp.paint(canvas, Offset.zero);
    canvas.restore();
    tp.dispose();
  }

  @override
  bool shouldRepaint(covariant _CardPainter oldDelegate) =>
      oldDelegate.session != session ||
      oldDelegate.dateLabel != dateLabel ||
      oldDelegate.summary != summary;
}

/// 把记录卡按 2 倍渲染为 1500×2880 的 PNG。
Future<Uint8List> renderShareCardPng(
  WorkoutSession session, {
  required String dateLabel,
  required RunShareSummary summary,
}) async {
  const double scale = 2;
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  canvas.scale(scale);
  _CardPainter(session: session, dateLabel: dateLabel, summary: summary)
      .paint(canvas, _cardSize);
  final picture = recorder.endRecording();
  final image = await picture.toImage(
      (_cardSize.width * scale).toInt(), (_cardSize.height * scale).toInt());
  picture.dispose();
  try {
    final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
    if (byteData == null) throw StateError('记录图渲染失败');
    return byteData.buffer.asUint8List();
  } finally {
    image.dispose();
  }
}
