import 'package:cc_remote/codex_model_picker.dart';
import 'package:cc_remote/chat_surfaces.dart';
import 'package:cc_remote/data/permission_mode.dart';
import 'package:cc_remote/data/remote_models.dart';
import 'package:cc_remote/effort_preference.dart';
import 'package:cc_remote/main.dart';
import 'package:cc_remote/model_preference.dart';
import 'package:cc_remote/noto_icon.dart';
import 'package:cc_remote/signal_console_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:phosphor_icons/phosphor_icons.dart';

void main() {
  testWidgets('glass stays readable when scrolling or using high contrast', (
    tester,
  ) async {
    for (final brightness in Brightness.values) {
      for (final mode in ['rest', 'scrolling', 'highContrast']) {
        await tester.pumpWidget(
          MaterialApp(
            theme: buildSignalConsoleTheme(brightness),
            home: MediaQuery(
              data: MediaQueryData(highContrast: mode == 'highContrast'),
              child: SignalScrollBlurState(
                scrolling: mode == 'scrolling',
                child: Builder(
                  builder: (context) => Center(
                    child: SignalLiquidGlass(
                      decoration: AppLiquidGlass.lens(
                        context: context,
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: const SizedBox(width: 100, height: 60),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final fill = tester.widget<DecoratedBox>(
          find.descendant(
            of: find.byType(ClipRRect),
            matching: find.byType(DecoratedBox),
          ),
        );
        final decoration = fill.decoration as BoxDecoration;
        if (mode == 'rest') {
          expect(decoration.color, isNull);
          expect(decoration.gradient!.colors.every((c) => c.a < 1), isTrue);
          expect(find.byType(BackdropFilter), findsOneWidget);
        } else {
          expect(decoration.color!.a, 1);
          expect(find.byType(BackdropFilter), findsNothing);
        }
        expect(tester.takeException(), isNull);
      }
    }
  });

  for (final brightness in Brightness.values) {
    testWidgets('lens keeps the composer controls intact in $brightness', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final draft = TextEditingController(text: '保留草稿');
      addTearDown(draft.dispose);
      ClaudeEffortPreference? effort;
      await tester.pumpWidget(
        MaterialApp(
          theme: buildSignalConsoleTheme(brightness),
          home: Scaffold(
            body: Align(
              alignment: Alignment.bottomCenter,
              child: PromptBar(
                controller: draft,
                commands: const [],
                running: false,
                connected: true,
                offline: false,
                engine: SessionEngine.codex,
                permissionMode: PermissionMode.auto,
                allowBypassPermissions: false,
                selectedEffort: ClaudeEffortPreference.xhigh,
                remainingContext: 90000,
                contextWindow: 100000,
                onAddAttachment: () {},
                onModelPressed: (anchor) => showCodexModelPicker(
                  anchor,
                  selected: 'model-test',
                  loadModels: () async => const [
                    CodexModelOption(model: 'model-test', displayName: 'Test'),
                  ],
                ),
                onCodexSandboxModeSelected: (_) {},
                onEffortSelected: (value) => effort = value,
                onPermissionModeSelected: (_) {},
                onCommandSelected: (_) {},
                onReconnect: () {},
                onSend: () {},
                onStop: () {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final controls = [
        'composer-expand-button',
        'composer-model-button',
        'composer-effort-button',
        'permission-mode-chip',
        'composer-primary-action',
      ].map((key) => find.byKey(ValueKey(key))).toList();
      for (var i = 0; i < controls.length; i++) {
        final size = tester.getSize(controls[i]);
        expect(size.width, greaterThanOrEqualTo(44));
        expect(size.height, AppSizes.touchTarget);
        if (i > 0) {
          expect(
            tester.getCenter(controls[i]).dx,
            greaterThan(tester.getCenter(controls[i - 1]).dx),
          );
        }
      }
      final plus = tester.widget<SmartIcon>(
        find.descendant(of: controls.first, matching: find.byType(SmartIcon)),
      );
      expect(plus.icon, PhosphorIconsRegular.plus);
      expect(plus.size, 18);
      final effortSurface = tester.widget<SignalAnimatedSurface>(
        find.byKey(const ValueKey('composer-effort-visual')),
      );
      final palette = AppPalette.of(tester.element(controls[2]));
      expect(
        (effortSurface.decoration as BoxDecoration).color,
        palette.composerEffortActiveFill,
      );
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('composer-effort-visual')),
          matching: find.byIcon(PhosphorIconsFill.sparkle),
        ),
        findsOneWidget,
      );
      expect(
        tester.widget<ChatGlass>(find.byKey(const ValueKey('composer'))).shape,
        isA<RoundedSuperellipseBorder>(),
      );
      await tester.tap(controls[1]);
      await tester.pumpAndSettle();
      expect(find.text('选择 Codex 模型'), findsOneWidget);
      final card = tester.widget<DecoratedBox>(
        find
            .descendant(
              of: find.byKey(const ValueKey('codex-model-option-model-test')),
              matching: find.byType(DecoratedBox),
            )
            .first,
      );
      final decoration = card.decoration as ShapeDecoration;
      expect(decoration.color, palette.pickerRaised);
      expect(
        (decoration.shape as RoundedSuperellipseBorder).side,
        BorderSide.none,
      );
      expect(decoration.shadows, hasLength(2));
      await tester.tap(find.byTooltip('关闭选择器'));
      await tester.pumpAndSettle();
      await tester.tap(controls[3]);
      await tester.pumpAndSettle();
      expect(find.text('Codex 沙箱模式'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byType(AppSheetSurface), findsNothing);
      expect(draft.text, '保留草稿');
      expect(effort, isNull);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets(
    'picker grows from its trigger and returns keyboard focus on dismissal',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final focus = FocusNode();
      addTearDown(focus.dispose);
      await tester.pumpWidget(
        MaterialApp(
          theme: buildSignalConsoleTheme(),
          home: Scaffold(
            body: Align(
              alignment: Alignment.bottomLeft,
              child: Builder(
                builder: (anchor) => SizedBox.square(
                  dimension: 48,
                  child: IconButton(
                    focusNode: focus,
                    tooltip: '打开',
                    onPressed: () => showClaudeModelPicker(
                      anchor,
                      selected: ClaudeModelPreference.opus,
                    ),
                    icon: const Icon(Icons.tune),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      focus.requestFocus();
      await tester.pump();
      final source = tester.getRect(find.byTooltip('打开'));
      await tester.tap(find.byTooltip('打开'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 10));
      final surface = find.byType(AppSheetSurface);
      final early = tester.getRect(surface);
      final glass = find.descendant(
        of: surface,
        matching: find.byType(ChatGlass),
      );
      final openingGlass = tester.widget<ChatGlass>(glass);
      void expectStaticSurface() {
        expect(tester.widget<ChatGlass>(glass), same(openingGlass));
        final activeFilters = tester
            .widgetList<BackdropFilter>(
              find.descendant(of: glass, matching: find.byType(BackdropFilter)),
            )
            .where((filter) => filter.enabled);
        expect(activeFilters, isEmpty);
        final fill = tester
            .widgetList<DecoratedBox>(
              find.descendant(of: glass, matching: find.byType(DecoratedBox)),
            )
            .map((widget) => widget.decoration)
            .whereType<ShapeDecoration>()
            .first;
        expect(fill.color!.a, closeTo(AppPalette.pickerGlassOpacity, 0.001));
      }

      expectStaticSurface();
      for (var frame = 0; frame < 8; frame++) {
        await tester.pump(const Duration(milliseconds: 16));
        expect(tester.widget<ChatGlass>(glass), same(openingGlass));
      }
      expect(tester.getRect(surface).width, greaterThan(early.width));
      await tester.pumpAndSettle();
      final settled = tester.getRect(surface);
      expectStaticSurface();
      expect(early.width, lessThan(settled.width * 0.5));
      expect(
        (early.center - source.center).distance,
        lessThan((settled.center - source.center).distance),
      );
      expect(settled.left, 16);
      expect(settled.right, 374);
      expect(settled.bottom, 824);
      expect(focus.hasFocus, isFalse);
      final scrim = tester.widget<ColoredBox>(
        find.descendant(
          of: find.byType(SheetScrim),
          matching: find.byType(ColoredBox),
        ),
      );
      expect(scrim.color, AppPalette.light.scrim);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      expectStaticSurface();
      for (var frame = 0; frame < 4; frame++) {
        await tester.pump(const Duration(milliseconds: 16));
        expect(tester.widget<ChatGlass>(glass), same(openingGlass));
      }
      expect(tester.getRect(surface).width, lessThan(settled.width));
      await tester.pumpAndSettle();
      expect(surface, findsNothing);
      expect(focus.hasFocus, isTrue);
      expect(tester.takeException(), isNull);
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.iOS,
    }),
  );

  testWidgets(
    'reduced motion is immediate and high contrast removes translucency',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: buildSignalConsoleTheme(),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(disableAnimations: true, highContrast: true),
            child: child!,
          ),
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showClaudeModelPicker(
                  context,
                  selected: ClaudeModelPreference.opus,
                ),
                child: const Text('打开'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('打开'));
      await tester.pump();
      final sheet = find.byType(AppSheetSurface);
      final bounds = tester.getRect(sheet);
      await tester.pump(const Duration(milliseconds: 20));
      expect(tester.getRect(sheet), bounds);
      final glass = find.descendant(
        of: sheet,
        matching: find.byType(ChatGlass),
      );
      expect(
        tester
            .widget<BackdropFilter>(
              find.descendant(of: glass, matching: find.byType(BackdropFilter)),
            )
            .enabled,
        isFalse,
      );
      final fill = tester
          .widgetList<DecoratedBox>(
            find.descendant(of: glass, matching: find.byType(DecoratedBox)),
          )
          .map((widget) => widget.decoration)
          .whereType<ShapeDecoration>()
          .first;
      expect(fill.color!.a, 1);
      expect(
        ModalRoute.of(tester.element(sheet))!.transitionDuration,
        Duration.zero,
      );
      await tester.pumpAndSettle();
      expect(tester.hasRunningAnimations, isFalse);
      await tester.tapAt(const Offset(8, 8));
      await tester.pumpAndSettle();
      expect(sheet, findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
}
