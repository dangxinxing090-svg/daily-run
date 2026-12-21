import 'package:daily_run/domain/models.dart';
import 'package:daily_run/widgets/run_share_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final session = WorkoutSession(
    id: 'finish',
    startTime: DateTime(2026, 12, 11),
    elapsed: const Duration(minutes: 31, seconds: 26),
    distanceMeters: 5240,
  );
  final actions = <String>[];
  setUp(actions.clear);

  Widget completion(
      {bool saving = false, bool reached = true, double scale = 1}) {
    return MaterialApp(
      home: Scaffold(
        body: MediaQuery(
          data: MediaQueryData(textScaler: TextScaler.linear(scale)),
          child: RunCompletionPage(
            data: (
              session: session,
              dateLabel: '12月11日 周五',
              summary: (
                goalReached: reached,
                monthLabel: '本月累计',
                monthRuns: 6,
                monthMeters: 27680.0
              ),
            ),
            savingImage: saving,
            onSave: () => actions.add('save'),
            onSplits: () => actions.add('splits'),
            onDone: () => actions.add('done'),
          ),
        ),
      ),
    );
  }

  testWidgets('结束后直接展示完整的分享图，保存和导航均为独立操作', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(completion());
    expect(find.text('运动完成'), findsOneWidget);
    final poster = find.byType(RunShareCard);
    final card = tester.widget<RunShareCard>(poster);
    expect(card.session, same(session));
    expect(card.summary.monthRuns, 6);
    expect(card.summary.monthMeters, 27680);
    expect(card.summary.goalReached, isTrue);
    expect(find.bySemanticsLabel(RegExp('5.24 公里，今日目标已达成.*6 次.*27.68 公里')),
        findsOneWidget);
    expect(tester.getSize(poster).aspectRatio, closeTo(750 / 1440, 0.001));
    expect(tester.getBottomLeft(poster).dy,
        lessThan(tester.getTopLeft(find.text('保存图片到手机')).dy));
    expect(find.text('估算消耗'), findsNothing);
    await tester.tap(find.text('保存图片到手机'));
    await tester.tap(find.text('查看分段'));
    await tester.tap(find.text('返回记录'));
    expect(actions, ['save', 'splits', 'done']);
  });

  testWidgets('未达标时保留轨迹卡，保存中禁止重复触发和离开', (tester) async {
    await tester.pumpWidget(completion(reached: false, saving: true));
    expect(
        tester
            .widget<RunShareCard>(find.byType(RunShareCard))
            .summary
            .goalReached,
        isFalse);
    expect(find.bySemanticsLabel(RegExp('今日目标已达成')), findsNothing);
    await tester.tap(find.text('正在生成图片'));
    await tester.tap(find.text('查看分段'));
    await tester.tap(find.text('返回记录'));
    expect(actions, isEmpty);
  });

  testWidgets('小屏与大字模式可滚动图片，保存按钮固定在下方', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 568);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(completion(scale: 1.6));
    final save = find.text('保存图片到手机');
    final button = tester.getCenter(save);
    final poster = find.byType(RunShareCard);
    final top = tester.getTopLeft(poster);
    await tester.drag(
        find.byType(SingleChildScrollView), const Offset(0, -250));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(poster).dy, lessThan(top.dy));
    expect(tester.getCenter(save), button);
    await tester.tap(save);
    expect(actions, ['save']);
    expect(tester.takeException(), isNull);
  });
}
