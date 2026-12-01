import 'package:cc_remote/rolling_number.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Widget readout(
  int value, {
  bool reduced = false,
  bool ticking = true,
  String? text,
  String reserve = '888%',
  AlignmentGeometry alignment = AlignmentDirectional.centerEnd,
}) => MaterialApp(
  home: Scaffold(
    body: MediaQuery(
      data: MediaQueryData(
        disableAnimations: reduced,
        textScaler: const TextScaler.linear(2),
      ),
      child: TickerMode(
        enabled: ticking,
        child: RollingNumber(
          value: value,
          text: text ?? '$value%',
          reserve: reserve,
          alignment: alignment,
        ),
      ),
    ),
  ),
);

void main() {
  testWidgets('switches to new elapsed-time formats without rolling', (
    tester,
  ) async {
    const reserve = '本轮已运行 88.8 分钟';
    Future<void> show(int elapsed, String text) =>
        tester.pumpWidget(readout(elapsed, text: text, reserve: reserve));

    await show(0, '本轮刚开始');
    await show(1, '本轮已运行 1 秒');
    expect(find.byType(ShaderMask), findsNothing);
    expect(find.text('本轮已运行 1 秒'), findsOneWidget);
    await show(89, '本轮已运行 89 秒');
    expect(find.byType(ShaderMask), findsWidgets);
    await show(90, '本轮已运行 1.5 分钟');
    expect(find.byType(ShaderMask), findsNothing);
    expect(find.text('本轮已运行 1.5 分钟'), findsOneWidget);
  });

  testWidgets('centerStart keeps the text at the leading edge during a roll', (
    tester,
  ) async {
    Future<void> show(int elapsed, String text) => tester.pumpWidget(
      readout(
        elapsed,
        text: text,
        reserve: '本轮已运行 88 秒',
        alignment: AlignmentDirectional.centerStart,
      ),
    );

    await show(0, '本轮刚开始');
    final component = find.byType(RollingNumber);
    final left = tester.getTopLeft(component).dx;
    expect(tester.getTopLeft(find.text('本轮刚开始')).dx, left);
    await show(1, '本轮已运行 1 秒');
    await show(2, '本轮已运行 2 秒');
    await tester.pump(const Duration(milliseconds: 25));
    final rollingText = find.descendant(
      of: component,
      matching: find.byWidgetPredicate(
        (widget) => widget is Text && widget.textSpan != null,
      ),
    );
    expect(tester.getTopLeft(rollingText).dx, left);
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(find.text('本轮已运行 2 秒')).dx, left);
  });

  testWidgets('carry rolls changed digits up and decrement rolls down', (
    tester,
  ) async {
    await tester.pumpWidget(readout(99));
    final component = find.byType(RollingNumber);
    final size = tester.getSize(component);
    final baseline = tester.getTopLeft(find.text('99%')).dy;
    await tester.pumpWidget(readout(100));
    await tester.pump(const Duration(milliseconds: 25));
    final digits = find.descendant(
      of: component,
      matching: find.byType(ShaderMask),
    );
    expect(digits, findsNWidgets(3));
    expect(tester.getTopLeft(find.text('1')).dy, greaterThan(baseline));
    expect(tester.getTopLeft(find.text('9').first).dy, lessThan(baseline));
    expect(tester.getSize(component), size);
    await tester.pumpAndSettle();
    expect(tester.getSize(component), size);

    await tester.pumpWidget(readout(99));
    await tester.pump(const Duration(milliseconds: 25));
    expect(tester.getTopLeft(find.text('9').first).dy, lessThan(baseline));
    expect(tester.getTopLeft(find.text('1').last).dy, greaterThan(baseline));
    await tester.pumpAndSettle();
    expect(find.text('99%'), findsOneWidget);
  });

  testWidgets('exposes the full value during motion and settles when muted', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await tester.pumpWidget(readout(19));
    await tester.pumpWidget(readout(20));
    await tester.pump(const Duration(milliseconds: 25));
    expect(find.bySemanticsLabel('20%'), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp(r'^(?:0|1|2|9|%)$')), findsNothing);

    await tester.pumpWidget(readout(20, reduced: true));
    expect(find.text('20%'), findsOneWidget);
    expect(find.byType(ShaderMask), findsNothing);
    await tester.pumpWidget(readout(21, reduced: true));
    expect(find.text('21%'), findsOneWidget);

    await tester.pumpWidget(readout(22, ticking: false));
    expect(find.text('22%'), findsOneWidget);
    expect(find.byType(ShaderMask), findsNothing);
    await tester.pumpWidget(readout(22));
    expect(find.text('22%'), findsOneWidget);
    expect(tester.takeException(), isNull);
    semantics.dispose();
  });
}
