import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../theme.dart';
import '../ui/motion.dart';
import 'runner_glyph.dart';

/// 圆面、文字和周围的留白共用一个固定的点击区域。
class RunStartButton extends StatefulWidget {
  const RunStartButton({
    super.key,
    required this.onTap,
    required this.hitDiameter,
    required this.faceDiameter,
    this.compact = false,
  }) : assert(hitDiameter >= faceDiameter);

  final VoidCallback? onTap;
  final double hitDiameter;
  final double faceDiameter;
  final bool compact;

  @override
  State<RunStartButton> createState() => _RunStartButtonState();
}

class _RunStartButtonState extends State<RunStartButton>
    with TickerProviderStateMixin {
  late final _press = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 85),
    reverseDuration: const Duration(milliseconds: 160),
  );
  late final _wave = AnimationController(vsync: this);
  bool _activating = false;
  Timer? _statusTimer;
  bool _showStarting = false;

  @override
  void initState() {
    super.initState();
    _updateStatus();
  }

  @override
  void didUpdateWidget(RunStartButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if ((oldWidget.onTap == null) != (widget.onTap == null)) {
      _updateStatus();
    }
  }

  void _updateStatus() {
    _statusTimer?.cancel();
    _showStarting = false;
    if (widget.onTap == null) {
      // 启动很快时，避免文字只闪现一帧。
      _statusTimer = Timer(const Duration(milliseconds: 400), () {
        setState(() => _showStarting = true);
      });
    }
  }

  void _hold() {
    if (widget.onTap == null || _activating) return;
    _wave.reset();
    if (AppMotion.reduce) {
      _press.value = 1;
    } else {
      _press.forward();
    }
  }

  void _cancel() {
    if (_activating) return;
    if (AppMotion.reduce) {
      _press.reset();
    } else {
      _press.reverse();
    }
  }

  Future<void> _activate() async {
    if (widget.onTap == null || _activating) return;
    _activating = true;
    try {
      if (!AppMotion.reduce) {
        // 快点和键盘触发时也让按压反馈完整出现。
        await _press.forward().orCancel;
        if (!mounted) return;
        _press.reverse();
        if (widget.onTap == null) return;
        _wave.duration = AppMotion.startFeedback;
        _wave.forward(from: 0);
      } else {
        _press.reset();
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
    _statusTimer?.cancel();
    _press.dispose();
    _wave.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onTap != null;
    final label = _showStarting ? '正在启动' : '开始跑步';
    final diameter = widget.faceDiameter;
    final inset = (widget.hitDiameter - diameter) / 2;
    final gap = widget.compact ? 14.0 : 18.0;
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
            child: Padding(
              padding: EdgeInsets.fromLTRB(6, 6, 6, 10 + inset),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  CustomPaint(
                    size: Size(widget.hitDiameter, inset + diameter + gap),
                    painter:
                        _RunDial(diameter, _press, _wave, AppMotion.reduce),
                  ),
                  Text(
                    label,
                    style: TextStyle(
                      color: const Color(AppPalette.sand12),
                      fontWeight: FontWeight.w600,
                      fontSize: widget.compact ? 17 : 19,
                      height: 1.4,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _RunDial extends CustomPainter {
  _RunDial(this.diameter, this.press, this.wave, this.reduce)
      : super(repaint: Listenable.merge([press, wave]));

  final double diameter;
  final Animation<double> press;
  final Animation<double> wave;
  final bool reduce;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.width / 2);
    final down = press.status == AnimationStatus.reverse
        ? 1 - AppMotion.emphasized.transform(1 - press.value)
        : AppMotion.standard.transform(press.value);
    final radius = diameter / 2;
    if (!reduce && wave.value > 0 && wave.value < 1) {
      final progress = AppMotion.standard.transform(wave.value);
      final travel = math.min(radius * .175, size.width / 2 - radius);
      canvas.drawCircle(
        center,
        radius + travel * progress,
        Paint()
          ..color = const Color(AppPalette.accent)
              .withValues(alpha: .22 * (1 - wave.value))
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2,
      );
    }

    final face = radius * (reduce ? 1 : 1 - .06 * down);
    canvas.drawCircle(
      center,
      face,
      Paint()
        ..color = Color.lerp(const Color(AppPalette.accent),
            const Color(AppPalette.accentText), down)!,
    );

    final glyph = Size.square(2 * face * .66);
    canvas.save();
    canvas.translate(center.dx - glyph.width / 2, center.dy - glyph.height / 2);
    const RunnerPainter(color: 0xFFFFFFFF).paint(canvas, glyph);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_RunDial old) =>
      diameter != old.diameter ||
      press != old.press ||
      wave != old.wave ||
      reduce != old.reduce;
}
