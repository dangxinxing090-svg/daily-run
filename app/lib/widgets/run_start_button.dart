import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../theme.dart';
import '../ui/motion.dart';
import 'runner_glyph.dart';

/// 触控范围固定，外圈、浅蓝衬底、白边和蓝色按钮分别响应按压。
class RunStartButton extends StatefulWidget {
  const RunStartButton({
    super.key,
    required this.onTap,
    required this.diameter,
    this.compact = false,
  });

  final VoidCallback? onTap;
  final double diameter;
  final bool compact;

  @override
  State<RunStartButton> createState() => _RunStartButtonState();
}

class _RunStartButtonState extends State<RunStartButton>
    with TickerProviderStateMixin {
  late final _press = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 85),
    reverseDuration: const Duration(milliseconds: 235),
  );
  late final _rebound = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 360),
  );
  bool _activating = false;

  void _hold() {
    if (widget.onTap == null || _activating || AppMotion.reduce) return;
    _rebound.reset();
    _press.forward();
  }

  void _cancel() {
    if (!_activating) _press.reverse();
  }

  Future<void> _activate() async {
    if (widget.onTap == null || _activating) return;
    _activating = true;
    try {
      if (!AppMotion.reduce) {
        // 快点和键盘触发也要让按下的画面出现一次。
        await _press.forward().orCancel;
        if (!mounted) return;
        _press.reverse();
        _rebound.forward(from: 0);
      }
      widget.onTap?.call();
    } on TickerCanceled {
      // 用户已离开运动页。
    } finally {
      _activating = false;
    }
  }

  @override
  void dispose() {
    _press.dispose();
    _rebound.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onTap != null;
    final label = enabled ? '开始跑步' : '准备开跑';
    return Semantics(
      button: true,
      enabled: enabled,
      liveRegion: !enabled,
      label: label,
      onTap: enabled ? _activate : null,
      excludeSemantics: true,
      child: Material(
        type: MaterialType.transparency,
        shape: const StadiumBorder(),
        clipBehavior: Clip.antiAlias,
        child: Listener(
          onPointerDown: (event) {
            if (event.buttons == 1) _hold();
          },
          onPointerUp: (_) => _cancel(),
          onPointerCancel: (_) => _cancel(),
          child: InkWell(
            enableFeedback: false,
            highlightColor: Colors.transparent,
            splashFactory: NoSplash.splashFactory,
            onTap: enabled ? _activate : null,
            onTapCancel: _cancel,
            child: AnimatedBuilder(
              animation: Listenable.merge([_press, _rebound]),
              builder: (context, _) {
                final down = _press.status == AnimationStatus.reverse
                    ? 1 -
                        const Cubic(.17, .78, .22, 1)
                            .transform(1 - _press.value)
                    : const Cubic(.2, .72, .24, 1).transform(_press.value);
                final bounce = math.sin(_rebound.value * math.pi);
                return Padding(
                  padding: const EdgeInsets.fromLTRB(6, 6, 6, 10),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      CustomPaint(
                        size: Size.square(widget.diameter),
                        painter: _RunDial(down, bounce),
                      ),
                      SizedBox(height: widget.compact ? 12 : 18),
                      Transform.translate(
                        offset: Offset(0, down),
                        child: Text(
                          label,
                          style: TextStyle(
                            color: Color.lerp(const Color(AppPalette.sand12),
                                const Color(AppPalette.accentText), down),
                            fontWeight: FontWeight.w600,
                            fontSize: widget.compact ? 17 : 19,
                            height: 1.4,
                            letterSpacing: .475,
                          ),
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

class _RunDial extends CustomPainter {
  const _RunDial(this.down, this.bounce);
  final double down;
  final double bounce;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    Rect disk(double ratio, [double y = 0]) => Rect.fromCircle(
        center: center.translate(0, y), radius: size.width * ratio / 2);

    void gradient(Rect bounds, Alignment end, List<Color> colors,
        [List<double>? stops]) {
      final fill = LinearGradient(
        begin: -end,
        end: end,
        colors: colors,
        stops: stops,
      );
      canvas.drawOval(bounds, Paint()..shader = fill.createShader(bounds));
    }

    void edge(Rect bounds, Color color, double width) {
      canvas.drawOval(
          bounds.deflate(width / 2),
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = width
            ..color = color);
    }

    void shadow(Rect bounds, Color color, double y, double blur) {
      canvas.drawOval(
          bounds.shift(Offset(0, y)),
          Paint()
            ..color = color
            ..maskFilter = MaskFilter.blur(BlurStyle.normal, blur / 2));
    }

    // 内阴影只投到当前圆面上。
    void inset(Rect bounds, Color color, double y, double blur) {
      final mask = Path()
        ..fillType = PathFillType.evenOdd
        ..addRect(bounds.inflate(24))
        ..addOval(bounds.shift(Offset(0, y)));
      canvas.save();
      canvas.clipPath(Path()..addOval(bounds));
      canvas.drawPath(
          mask,
          Paint()
            ..color = color
            ..maskFilter = MaskFilter.blur(BlurStyle.normal, blur / 2));
      canvas.restore();
    }

    final orbit = disk(1 - .013 * down + .026 * bounce);
    gradient(orbit, const Alignment(.68, 1.18),
        const [Color(0xFFF7FCFF), Color(0xFFEAF5FE)]);
    edge(orbit.deflate(1), const Color(0xA1FFFFFF), 2);
    edge(
        orbit,
        Color.lerp(const Color(0xFFBEDCF2), const Color(0xFF80C1F3),
            down + (1 - down) * bounce * .7)!,
        1);

    final wash = disk(.93 * (1 - .042 * down));
    gradient(wash, const Alignment(.317, 1.183),
        const [Color(0xFFDBF0FF), Color(0xFFC7E5FF)]);
    inset(
        wash,
        Color.lerp(const Color(0x16387BB2), const Color(0x272076B6), down)!,
        1 + down,
        3 + 5 * down);

    final lip = disk(.76 * (1 - .037 * down), down);
    shadow(lip, const Color(0x14346FAA), 2, 3);
    gradient(
        lip,
        const Alignment(.438, 1.205),
        const [Colors.white, Color(0xFFF6FCFF), Color(0xFFE2F2FF)],
        const [.1, .65, 1]);

    final face = disk(.70 * (1 - .055 * down), 2 * down);
    shadow(
        face.deflate(6 - 4 * down),
        Color.lerp(const Color(0x5507559C), const Color(0x40074A88), down)!,
        10 - 7 * down,
        17 - 11 * down);
    shadow(face, const Color(0x320957A1).withValues(alpha: .196 * (1 - down)),
        2, 4);
    gradient(face, const Alignment(.611, 1.198), const [
      Color(0xFF289AEE),
      Color(0xFF0D7BD9),
      Color(0xFF0869C2),
      Color(0xFF0B61AD)
    ], const [
      0,
      .42,
      .76,
      1
    ]);
    inset(
        face,
        Color.lerp(const Color(0x73FFFFFF), const Color(0x55053F80), down)!,
        1.5 + .5 * down,
        1.5 + 6.5 * down);
    inset(face, const Color(0x44085093), -2, 3);
    if (down > 0) {
      canvas.drawOval(
          face,
          Paint()
            ..color = const Color(0xFF043E82).withValues(alpha: .22 * down));
    }

    final glyphSize = Size.square(face.width * .57);
    final origin = face.center - glyphSize.center(Offset.zero);
    canvas.save();
    canvas.translate(origin.dx, origin.dy);
    const RunnerPainter(color: 0xFFFFFFFF).paint(canvas, glyphSize);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_RunDial old) => down != old.down || bounce != old.bounce;
}
