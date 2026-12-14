import 'package:flutter/material.dart';

import 'runner_mark.dart';

Path _contoursPath(List<List<double>> contours) {
  final path = Path()..fillType = PathFillType.evenOdd;
  for (final contour in contours) {
    path.moveTo(contour[0], contour[1]);
    for (var i = 2; i + 1 < contour.length; i += 2) {
      path.lineTo(contour[i], contour[i + 1]);
    }
    path.close();
  }
  return path;
}

final _runner = _contoursPath(runnerContours);
final _dashes = _contoursPath(runnerDashes);

/// 开跑按钮、启动页、空状态和跑中位置共用母版轮廓。
class RunnerPainter extends CustomPainter {
  final int color;
  final int? outlineColor;

  const RunnerPainter({required this.color, this.outlineColor});

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 48);
    final outline = outlineColor;
    if (outline != null) {
      final paint = Paint()
        ..color = Color(outline)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 5.6
        ..strokeJoin = StrokeJoin.round;
      canvas.drawPath(_dashes, paint);
      canvas.drawPath(_runner, paint);
    }
    final ink = Paint()..color = Color(color);
    canvas.drawPath(_dashes, ink);
    canvas.drawPath(_runner, ink);
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant RunnerPainter old) =>
      old.color != color || old.outlineColor != outlineColor;
}
