import 'dart:async';
import 'dart:ui' show Tristate;

import 'package:cc_remote/data/remote_models.dart';
import 'package:cc_remote/main.dart';
import 'package:cc_remote/morph_icon.dart';
import 'package:cc_remote/segmented_pill_control.dart';
import 'package:cc_remote/signal_console_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const _options = [
  SegmentedPillOption(value: 0, label: '跟随系统', key: ValueKey(0)),
  SegmentedPillOption(value: 1, label: '浅色', key: ValueKey(1)),
  SegmentedPillOption(value: 2, label: '深色', key: ValueKey(2)),
];

Widget _host(
  Widget child, {
  Brightness brightness = Brightness.light,
  bool reduced = false,
  bool ticking = true,
  bool highContrast = false,
  double scale = 1,
}) => MaterialApp(
  theme: buildSignalConsoleTheme(brightness),
  home: MediaQuery(
    data: MediaQueryData(
      disableAnimations: reduced,
      highContrast: highContrast,
      textScaler: TextScaler.linear(scale),
    ),
    child: Scaffold(
      body: TickerMode(
        enabled: ticking,
        child: Align(
          alignment: Alignment.topCenter,
          child: SizedBox(width: 258, child: child),
        ),
      ),
    ),
  ),
);

final _control = find.byType(SegmentedPillControl<int>);
final _clip = find.descendant(of: _control, matching: find.byType(ClipRRect));

RRect _thumb(WidgetTester tester) =>
    tester.widget<ClipRRect>(_clip).clipper!.getClip(tester.getSize(_clip));

List<Path> _paths(WidgetTester tester, Finder icon) {
  final paint = find.descendant(of: icon, matching: find.byType(CustomPaint));
  final canvas = _PathCanvas();
  tester
      .widget<CustomPaint>(paint)
      .painter!
      .paint(canvas, tester.getSize(paint));
  return canvas.paths;
}

class _PathCanvas implements Canvas {
  final paths = <Path>[];

  @override
  void drawPath(Path path, Paint paint) => paths.add(path);

  @override
  dynamic noSuchMethod(Invocation invocation) {}
}

void main() {
  testWidgets(
    'pill stretches along the spring and clips matching text layers',
    (tester) async {
      var value = 0;
      await tester.pumpWidget(
        _host(
          StatefulBuilder(
            builder: (context, setState) {
              return SegmentedPillControl(
                options: _options,
                value: value,
                onChanged: (next) => setState(() => value = next),
              );
            },
          ),
        ),
      );
      final start = _thumb(tester);
      final base = find.descendant(
        of: find.byKey(const ValueKey(0)),
        matching: find.text('跟随系统'),
      );
      final overlay = find.descendant(of: _clip, matching: find.text('跟随系统'));
      final label = tester.getRect(base).shift(-tester.getTopLeft(_clip));
      expect(tester.getRect(base), tester.getRect(overlay));
      expect(tester.widget<Text>(base).style!.color, AppPalette.light.muted);
      expect(tester.widget<Text>(overlay).style!.color, AppPalette.light.onCta);
      expect(
        tester
            .widget<ColoredBox>(
              find
                  .descendant(of: _clip, matching: find.byType(ColoredBox))
                  .first,
            )
            .color,
        AppPalette.light.cta,
      );

      await tester.tap(find.byKey(const ValueKey(1)));
      await tester.pump();
      expect(_thumb(tester), start);
      await tester.pump(const Duration(milliseconds: 32));
      final moving = _thumb(tester);
      expect(moving.left, inExclusiveRange(label.left, label.right));
      expect(moving.contains(label.centerRight - const Offset(1, 0)), isTrue);
      expect(moving.contains(label.centerLeft + const Offset(1, 0)), isFalse);
      expect(moving.width, inExclusiveRange(start.width, start.width + 8.01));
      expect(moving.height, lessThan(start.height));
      await tester.pumpAndSettle();
      final settled = _thumb(tester);
      expect(settled.left, closeTo(start.width, 0.001));
      expect(settled.width, closeTo(start.width, 0.001));
      expect(settled.height, start.height);
    },
  );

  for (final brightness in Brightness.values) {
    testWidgets(
      'pill supports contrast, 3x text and keyboard semantics ($brightness)',
      (tester) async {
        final semantics = tester.ensureSemantics();
        var value = 0;
        await tester.pumpWidget(
          _host(
            StatefulBuilder(
              builder: (context, setState) => SegmentedPillControl(
                options: _options,
                value: value,
                onChanged: (next) => setState(() => value = next),
              ),
            ),
            brightness: brightness,
            highContrast: true,
            scale: 3,
          ),
        );
        final palette = brightness == Brightness.dark
            ? AppPalette.dark
            : AppPalette.light;
        final track = tester.widget<Ink>(
          find.descendant(of: _control, matching: find.byType(Ink)),
        );
        expect(
          (track.decoration! as BoxDecoration).border,
          Border.all(color: palette.ink),
        );
        final first = find.bySemanticsLabel('跟随系统');
        final second = find.bySemanticsLabel('浅色');
        expect(first, findsOneWidget);
        expect(
          tester.getSemantics(first).flagsCollection.isSelected,
          Tristate.isTrue,
        );
        expect(
          tester.getSemantics(second).flagsCollection.isSelected,
          Tristate.isFalse,
        );
        expect(
          tester.getSize(find.byKey(const ValueKey(0))).height,
          greaterThan(48),
        );
        expect(
          tester
              .widget<Text>(
                find.descendant(
                  of: find.byKey(const ValueKey(1)),
                  matching: find.text('浅色'),
                ),
              )
              .style!
              .color,
          palette.ink,
        );
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
        expect(
          tester.getSemantics(second).flagsCollection.isFocused,
          Tristate.isTrue,
        );
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        expect(value, 1);
        expect(
          tester.getSemantics(second).flagsCollection.isSelected,
          Tristate.isTrue,
        );
        expect(tester.takeException(), isNull);
        semantics.dispose();
      },
    );
  }

  for (final tickerOff in [false, true]) {
    testWidgets(
      'pill and icon snap when motion is disabled (TickerMode=$tickerOff)',
      (tester) async {
        final icon = find.byKey(const ValueKey('copy'));
        final send = find.byKey(const ValueKey('send'));
        Future<void> show(int value, {bool disable = false}) =>
            tester.pumpWidget(
              _host(
                Column(
                  children: [
                    SegmentedPillControl(
                      options: _options,
                      value: value,
                      onChanged: (_) {},
                    ),
                    MorphIcon.copyCheck(
                      key: const ValueKey('copy'),
                      copied: value != 0,
                      size: 24,
                    ),
                    MorphIcon.sendStop(
                      key: const ValueKey('send'),
                      stopping: value != 0,
                      size: 24,
                    ),
                  ],
                ),
                ticking: !(disable && tickerOff),
                reduced: disable && !tickerOff,
              ),
            );
        await show(0);
        final arrow = _paths(tester, send).single.getBounds();
        await show(1);
        await tester.pump(const Duration(milliseconds: 32));
        expect(_thumb(tester).left, greaterThan(0));
        expect(_paths(tester, icon), hasLength(3));
        await show(2, disable: true);
        final thumb = _thumb(tester);
        expect(thumb.left, closeTo(thumb.width * 2, 0.001));
        expect(_paths(tester, icon), hasLength(1));
        expect(
          _paths(tester, send).single.getBounds(),
          const Rect.fromLTRB(4, 4, 20, 20),
        );
        await show(0, disable: true);
        expect(_thumb(tester).left, 0);
        expect(_paths(tester, icon), hasLength(3));
        expect(_paths(tester, send).single.getBounds(), arrow);
        await show(0);
        await tester.pump(const Duration(milliseconds: 32));
        expect(_thumb(tester).left, 0);
        expect(_paths(tester, icon), hasLength(3));
      },
    );
  }

  testWidgets('arrow outline morphs to the stop square and reverses in place', (
    tester,
  ) async {
    final icon = find.byType(MorphIcon);
    Future<void> show(bool stopping) => tester.pumpWidget(
      _host(MorphIcon.sendStop(stopping: stopping, size: 24)),
    );
    await show(false);
    final slot = tester.getRect(icon);
    final arrow = _paths(tester, icon).single;
    expect(arrow.contains(const Offset(6, 17)), isFalse);
    await show(true);
    await tester.pump(const Duration(milliseconds: 48));
    final moving = _paths(tester, icon).single;
    expect(moving.getBounds().top, inExclusiveRange(arrow.getBounds().top, 4));
    await tester.pumpAndSettle();
    final square = _paths(tester, icon).single;
    expect(square.getBounds(), const Rect.fromLTRB(4, 4, 20, 20));
    expect(square.contains(const Offset(6, 17)), isTrue);
    expect(square.contains(const Offset(4.2, 4.2)), isFalse);
    await show(false);
    await tester.pump(const Duration(milliseconds: 48));
    expect(
      _paths(tester, icon).single.getBounds().top,
      inExclusiveRange(arrow.getBounds().top, 4),
    );
    expect(tester.getRect(icon), slot);
    await tester.pumpAndSettle();
    expect(_paths(tester, icon).single.getBounds(), arrow.getBounds());
  });

  for (final buttonKey in ['assistant-copy', 'code-copy-button']) {
    testWidgets(
      '$buttonKey morphs after clipboard success and snaps to copy on error',
      (tester) async {
        final pending = Completer<void>();
        var writes = 0;
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          (call) async {
            if (call.method != 'Clipboard.setData') return null;
            if (++writes == 1) await pending.future;
            if (writes == 3) {
              throw PlatformException(code: 'clipboard_unavailable');
            }
            return null;
          },
        );
        addTearDown(
          () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
            SystemChannels.platform,
            null,
          ),
        );
        await tester.pumpWidget(
          _host(
            MessageBlock(
              message: TranscriptMessage.assistant('```dart\nprint(1);\n```'),
            ),
          ),
        );
        final button = find.byKey(ValueKey(buttonKey));
        final icon = find.descendant(
          of: button,
          matching: find.byType(MorphIcon),
        );
        final slot = tester.getRect(icon);
        final copy = _paths(tester, icon);
        await tester.tap(button);
        await tester.pump(const Duration(milliseconds: 100));
        expect(_paths(tester, icon).last.getBounds(), copy.last.getBounds());
        expect(find.byTooltip('已复制'), findsNothing);
        pending.complete();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 48));
        final moving = _paths(tester, icon);
        expect(moving, hasLength(3));
        expect(moving.last.getBounds(), isNot(copy.last.getBounds()));
        await tester.pumpAndSettle();
        final check = _paths(tester, icon).single;
        expect(tester.getRect(icon), slot);
        await tester.pump(const Duration(seconds: 2));
        await tester.pump(const Duration(milliseconds: 48));
        final returning = _paths(tester, icon).last.getBounds();
        expect(returning, isNot(check.getBounds()));
        expect(returning, isNot(copy.last.getBounds()));
        await tester.pumpAndSettle();
        expect(_paths(tester, icon).last.getBounds(), copy.last.getBounds());
        await tester.tap(button);
        await tester.pumpAndSettle();
        expect(_paths(tester, icon), hasLength(1));
        await tester.tap(button);
        await tester.pump();
        expect(_paths(tester, icon).last.getBounds(), copy.last.getBounds());
        expect(find.text('复制失败，请重试'), findsOneWidget);
        expect(tester.getRect(icon), slot);
      },
    );
  }
}
