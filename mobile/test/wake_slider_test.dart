import 'dart:ui' as ui;

import 'package:cc_remote/signal_console_theme.dart';
import 'package:cc_remote/wake_slider.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final rtl in [false, true]) {
    testWidgets(
      'tap, drag, keyboard and semantics preserve values (rtl=$rtl)',
      (tester) async {
        final semantics = tester.ensureSemantics();
        var value = 0.5;
        await tester.pumpWidget(
          _host(
            rtl: rtl,
            child: StatefulBuilder(
              builder: (context, setState) => MergeSemantics(
                child: Semantics(
                  label: '模糊',
                  child: WakeSlider(
                    value: value,
                    onChanged: (next) => setState(() => value = next),
                    semanticFormatterCallback: (v) => '${(v * 100).round()}%',
                  ),
                ),
              ),
            ),
          ),
        );
        final slider = find.byType(Slider);
        expect(tester.getSize(slider).height, greaterThanOrEqualTo(48));
        final rect = tester.getRect(slider);
        await tester.tapAt(Offset(rect.left + 12, rect.center.dy));
        await tester.pumpAndSettle();
        expect(value, rtl ? 1 : 0);
        await tester.tapAt(Offset(rect.right - 12, rect.center.dy));
        await tester.pumpAndSettle();
        expect(value, rtl ? 0 : 1);
        await tester.tapAt(rect.center);
        await tester.pumpAndSettle();
        expect(value, 0.5);
        final node = tester.getSemantics(find.byType(MergeSemantics));
        expect(node.getSemanticsData().label, '模糊');
        expect(node.getSemanticsData().value, '50%');
        tester.binding.performSemanticsAction(
          ui.SemanticsActionEvent(
            nodeId: node.id,
            type: ui.SemanticsAction.increase,
            viewId: tester.view.viewId,
          ),
        );
        await tester.pumpAndSettle();
        expect(value, closeTo(0.51, 0.001));
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(
          rtl ? LogicalKeyboardKey.arrowLeft : LogicalKeyboardKey.arrowRight,
        );
        await tester.pumpAndSettle();
        expect(value, closeTo(0.52, 0.001));
        await tester.drag(slider, const Offset(500, 0));
        await tester.pumpAndSettle();
        expect(value, rtl ? 0 : 1);
        expect(tester.takeException(), isNull);
        semantics.dispose();
      },
    );
  }

  for (final reduced in [false, true]) {
    testWidgets('wake settles and respects reduced motion ($reduced)', (
      tester,
    ) async {
      var value = 0.2;
      await tester.pumpWidget(
        _host(
          reduced: reduced,
          child: StatefulBuilder(
            builder: (context, setState) => WakeSlider(
              value: value,
              onChanged: (next) => setState(() => value = next),
              semanticFormatterCallback: (v) => '${(v * 100).round()}%',
            ),
          ),
        ),
      );
      final rect = tester.getRect(find.byType(Slider));
      Offset at(double v) =>
          Offset(rect.left + 12 + (rect.width - 24) * v, rect.center.dy);
      final gesture = await tester.startGesture(at(0.2));
      await tester.pump(const Duration(milliseconds: 16));
      await gesture.moveTo(at(0.45));
      await tester.pump(const Duration(milliseconds: 16));
      await gesture.moveTo(at(0.8));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 64));
      expect(value, closeTo(0.8, 0.01));
      // Inspect a passed bar, away from the native pointer/focus overlay.
      final moving = await _barHeight(tester, 20);
      await gesture.moveTo(at(0.3));
      await tester.pump(const Duration(milliseconds: 16));
      expect(value, closeTo(0.3, 0.01));
      await gesture.cancel();
      await tester.pumpAndSettle();
      await tester.tapAt(at(0.8));
      await tester.pumpAndSettle();
      final resting = await _barHeight(tester, 20);
      expect(resting, lessThanOrEqualTo(16));
      expect(moving, reduced ? resting : greaterThan(resting + 2));
      await tester.pumpAndSettle();
      expect(tester.binding.hasScheduledFrame, isFalse);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('faster dragging leaves a taller wake', (tester) async {
    final heights = <int>[];
    for (final milliseconds in [16, 240]) {
      await tester.pumpWidget(const SizedBox());
      var value = 0.2;
      await tester.pumpWidget(
        _host(
          child: StatefulBuilder(
            builder: (context, setState) => WakeSlider(
              value: value,
              onChanged: (v) => setState(() => value = v),
              semanticFormatterCallback: (v) => '$v',
            ),
          ),
        ),
      );
      final rect = tester.getRect(find.byType(Slider));
      Offset at(double v) =>
          Offset(rect.left + 12 + (rect.width - 24) * v, rect.center.dy);
      final gesture = await tester.startGesture(at(0.2));
      await gesture.moveTo(
        at(0.45),
        timeStamp: const Duration(milliseconds: 16),
      );
      await tester.pump();
      await gesture.moveTo(
        at(0.8),
        timeStamp: Duration(milliseconds: 16 + milliseconds),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 64));
      heights.add(await _barHeight(tester, 20));
      await gesture.up();
      await tester.pumpAndSettle();
    }
    expect(heights.first, greaterThan(heights.last + 2));
  });

  testWidgets('disabled, hidden and reduced motion stop an active wake', (
    tester,
  ) async {
    var value = 0.2;
    var enabled = true;
    var visible = true;
    var reduced = false;
    late StateSetter rebuild;
    await tester.pumpWidget(
      StatefulBuilder(
        builder: (context, setState) {
          rebuild = setState;
          return _host(
            reduced: reduced,
            child: TickerMode(
              enabled: visible,
              child: WakeSlider(
                value: value,
                onChanged: enabled ? (v) => setState(() => value = v) : null,
                semanticFormatterCallback: (v) => '${(v * 100).round()}%',
              ),
            ),
          );
        },
      ),
    );
    for (final stop in ['disabled', 'hidden', 'reduced']) {
      rebuild(() {
        enabled = true;
        visible = true;
        reduced = false;
      });
      await tester.pumpAndSettle();
      final gesture = await tester.startGesture(
        tester.getCenter(find.byType(Slider)),
      );
      await tester.pump(const Duration(milliseconds: 16));
      await gesture.moveBy(const Offset(90, 0));
      await tester.pump(const Duration(milliseconds: 64));
      rebuild(() {
        enabled = stop != 'disabled';
        visible = stop != 'hidden';
        reduced = stop == 'reduced';
      });
      await tester.pump();
      await gesture.up();
      await tester.pumpAndSettle();
      final before = value;
      if (!enabled) {
        await tester.tapAt(
          tester.getTopLeft(find.byType(Slider)) + const Offset(20, 24),
        );
        await tester.pumpAndSettle();
        expect(value, before);
      }
      expect(tester.binding.hasScheduledFrame, isFalse);
      expect(tester.takeException(), isNull);
    }
    await tester.pumpWidget(const SizedBox());
  });
}

Widget _host({required Widget child, bool reduced = false, bool rtl = false}) =>
    MaterialApp(
      theme: buildSignalConsoleTheme(),
      home: MediaQuery(
        data: MediaQueryData(disableAnimations: reduced),
        child: Directionality(
          textDirection: rtl ? TextDirection.rtl : TextDirection.ltr,
          child: Scaffold(
            body: Center(
              child: RepaintBoundary(
                key: const ValueKey('capture'),
                child: SizedBox(width: 320, child: child),
              ),
            ),
          ),
        ),
      ),
    );

Future<int> _barHeight(WidgetTester tester, int index) async {
  final boundary = tester.renderObject<RenderRepaintBoundary>(
    find.byKey(const ValueKey('capture')),
  );
  return (await tester.runAsync(() async {
    final image = await boundary.toImage();
    try {
      final bytes = (await image.toByteData(
        format: ui.ImageByteFormat.rawRgba,
      ))!.buffer.asUint8List();
      final x = (12 + (image.width - 24) * index / 35).round();
      var height = 0;
      for (var y = 0; y < image.height; y++) {
        if ([
          -1,
          0,
          1,
        ].any((dx) => bytes[(y * image.width + x + dx) * 4 + 3] > 100)) {
          height++;
        }
      }
      return height;
    } finally {
      image.dispose();
    }
  }))!;
}
