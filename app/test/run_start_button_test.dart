import 'package:daily_run/ui/motion.dart';
import 'package:daily_run/widgets/run_start_button.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late int taps;
  setUp(() => taps = 0);
  tearDown(() => AppMotion.reduce = false);

  Widget button({bool enabled = true, double diameter = 248}) {
    return MaterialApp(
      home: Scaffold(
        body: Center(
          child: RunStartButton(
            onTap: enabled ? () => taps++ : null,
            hitDiameter: diameter,
            faceDiameter: diameter == 248 ? 184 : 136,
          ),
        ),
      ),
    );
  }

  final dial = find.descendant(
    of: find.byType(RunStartButton),
    matching: find.byWidgetPredicate(
        (widget) => widget is CustomPaint && widget.size.width == 248),
  );

  testWidgets('静止时只有湖蓝圆面和原跑者，确认后只扩散一次', (tester) async {
    await tester.pumpWidget(button());
    expect(dial, paintsExactlyCountTimes(#drawCircle, 1));
    expect(dial, paintsExactlyCountTimes(#drawOval, 0));
    expect(dial, paintsExactlyCountTimes(#drawPath, 2));
    expect(dial, paints..circle(radius: 92, color: const Color(0xFF0D74CE)));
    final gesture = await tester.startGesture(tester.getCenter(dial));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 90));
    expect(
        dial, paints..circle(radius: 92 * .94, color: const Color(0xFF106BBB)));
    expect(taps, 0);
    await gesture.up();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 70));
    expect(taps, 1);
    expect(dial, paintsExactlyCountTimes(#drawCircle, 2));
    await tester.pump(AppMotion.startFeedback);
    expect(dial, paintsExactlyCountTimes(#drawCircle, 1));
    expect(dial, paints..circle(radius: 92, color: const Color(0xFF0D74CE)));
  });

  testWidgets('轻点原外圈留白有按压时间，连续点击只触发一次', (tester) async {
    await tester.pumpWidget(button());
    final bounds = tester.getRect(find.byType(RunStartButton));
    final edge = bounds.topCenter + const Offset(0, 15);
    await tester.tapAt(edge);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 38));
    expect(taps, 0);
    await tester.tapAt(edge);
    await tester.pump(const Duration(milliseconds: 55));
    expect(taps, 1);
    await tester.pumpAndSettle();
    expect(tester.getRect(find.byType(RunStartButton)), bounds);
    expect(taps, 1);
  });

  testWidgets('文字可点，等待定位时不重复开跑', (tester) async {
    await tester.pumpWidget(button(diameter: 180));
    expect(find.bySemanticsLabel('开始跑步'), findsOneWidget);
    await tester.tap(find.text('开始跑步'));
    await tester.pumpAndSettle();
    expect(taps, 1);
    await tester.pumpWidget(button(enabled: false, diameter: 180));
    await tester.pump(const Duration(milliseconds: 390));
    expect(find.text('开始跑步'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 10));
    await tester.tap(find.text('正在启动'));
    await tester.pumpAndSettle();
    expect(taps, 1);
    await tester.pumpWidget(button(diameter: 180));
    expect(find.text('开始跑步'), findsOneWidget);
    expect(find.text('正在启动'), findsNothing);
  });

  testWidgets('手指滑出、手势取消或按压中离开页面不会开跑', (tester) async {
    await tester.pumpWidget(button());
    final center = tester.getCenter(find.byType(RunStartButton));
    final drag = await tester.startGesture(center);
    await tester.pump(const Duration(milliseconds: 120));
    await drag.moveBy(const Offset(200, 0));
    await drag.up();
    await tester.pumpAndSettle();
    final canceled = await tester.startGesture(center);
    await canceled.cancel();
    await tester.pumpAndSettle();
    await tester.tapAt(center);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    expect(taps, 0);
  });

  testWidgets('减少动态效果时直接响应点击', (tester) async {
    AppMotion.reduce = true;
    await tester.pumpWidget(button());
    await tester.tap(find.byType(RunStartButton));
    expect(taps, 1);
    expect(dial, paintsExactlyCountTimes(#drawCircle, 1));
    expect(dial, paints..circle(radius: 92));
  });
}
