import 'package:cc_remote/data/permission_mode.dart';
import 'package:cc_remote/data/remote_models.dart';
import 'package:cc_remote/effort_preference.dart';
import 'package:cc_remote/main.dart';
import 'package:cc_remote/model_preference.dart';
import 'package:cc_remote/noto_icon.dart';
import 'package:cc_remote/signal_console_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:phosphor_icons/phosphor_icons.dart';

void main() {
  test('November model IDs keep their versions in picker and composer', () {
    for (final (id, full, compact) in [
      ('gpt-6.2-astra', 'GPT-6.2 Astra', '6.2 Astra'),
      ('gpt-6.2-sol', 'GPT-6.2 Sol', '6.2 Sol'),
      ('gpt-6.1-sol', 'GPT-6.1 Sol', '6.1 Sol'),
      ('gpt-6.1-terra', 'GPT-6.1 Terra', '6.1 Terra'),
      ('gpt-6-astra', 'GPT-6 Astra', '6 Astra'),
      ('gpt-6-sol', 'GPT-6 Sol', '6 Sol'),
      ('gpt-6-luna', 'GPT-6 Luna', '6 Luna'),
      ('gpt-5.6-sol', 'GPT-5.6 Sol', '5.6 Sol'),
      ('gpt-5.6-terra', 'GPT-5.6 Terra', '5.6 Terra'),
      ('gpt-5.6-luna', 'GPT-5.6 Luna', '5.6 Luna'),
      ('gpt-5.5', 'GPT-5.5', 'GPT-5.5'),
      ('gpt-5.4', 'GPT-5.4', 'GPT-5.4'),
      ('gpt-5.3-codex', 'GPT-5.3 Codex', '5.3 Codex'),
    ]) {
      expect(formatModelName(id), full);
      expect(
        formatComposerModelLabel(engine: SessionEngine.codex, modelName: id),
        compact,
      );
    }
    for (final (alias, id, label) in [
      ('fable', 'claude-fable-5-2', 'Fable 5.2'),
      ('opus', 'claude-opus-5-5', 'Opus 5.5'),
      ('sonnet', 'claude-sonnet-5-5', 'Sonnet 5.5'),
      ('haiku', 'claude-haiku-5-5', 'Haiku 5.5'),
    ]) {
      expect(ClaudeModelPreference.fromWireName(alias).label, label);
      expect(formatModelName(id), label);
      expect(
        formatComposerModelLabel(engine: SessionEngine.claude, modelName: id),
        label,
      );
    }
    expect(
      ClaudeModelPreference.fromWireName(null),
      ClaudeModelPreference.followComputer,
    );
    expect(formatModelName('GPT-6.2-Daybreak Blue'), 'GPT-6.2-Daybreak Blue');
  });

  test('formatModelName and formatComposerModelLabel adapt 2026 GPT-6, GPT-5, and Claude models', () {
    // OpenAI GPT-6 planetary tiers
    expect(formatModelName('gpt-6.2-astra'), 'GPT-6.2 Astra');
    expect(formatModelName('gpt-6.2-sol'), 'GPT-6.2 Sol');
    expect(formatModelName('gpt-6.1-sol'), 'GPT-6.1 Sol');
    expect(formatModelName('gpt-6.1-terra'), 'GPT-6.1 Terra');
    expect(formatModelName('gpt-6-luna'), 'GPT-6 Luna');
    expect(formatModelName('gpt-6.2-astra-2026-10-01'), 'GPT-6.2 Astra');

    expect(
      formatComposerModelLabel(
        engine: SessionEngine.codex,
        selectedCodexModel: 'gpt-6.2-astra',
      ),
      '6.2 Astra',
    );
    expect(
      formatComposerModelLabel(
        engine: SessionEngine.codex,
        selectedCodexModel: 'gpt-6.2-sol',
      ),
      '6.2 Sol',
    );
    expect(
      formatComposerModelLabel(
        engine: SessionEngine.codex,
        selectedCodexModel: 'gpt-6.1-terra',
      ),
      '6.1 Terra',
    );
    expect(
      formatComposerModelLabel(
        engine: SessionEngine.codex,
        selectedCodexModel: 'gpt-6-luna',
      ),
      '6 Luna',
    );
    expect(
      formatComposerModelLabel(
        engine: SessionEngine.codex,
        selectedCodexModel: 'openai/gpt-6.2-astra-2026-10-01',
      ),
      '6.2 Astra',
    );

    // OpenAI GPT-5 / Codex / o-series / open-weight / custom provider models
    expect(formatModelName('gpt-5.4'), 'GPT-5.4');
    expect(formatModelName('gpt-5.3-codex'), 'GPT-5.3 Codex');
    expect(formatModelName('gpt-5.1-codex-max'), 'GPT-5.1 Codex Max');
    expect(formatModelName('gpt-oss-120b'), 'GPT-OSS 120B');
    expect(formatModelName('codex-mini-latest'), 'Codex Mini');
    expect(formatModelName('o4-mini'), 'o4-mini');
    expect(formatModelName('o3-pro'), 'o3 Pro');
    expect(formatModelName('gpt-test-codex'), 'gpt-test-codex');
    expect(
      formatModelName('workbuddy-ai/deepseek-v4.1-flash'),
      'workbuddy-ai/deepseek-v4.1-flash',
    );

    expect(
      formatComposerModelLabel(
        engine: SessionEngine.codex,
        selectedCodexModel: 'gpt-5.4',
      ),
      'GPT-5.4',
    );
    expect(
      formatComposerModelLabel(
        engine: SessionEngine.codex,
        selectedCodexModel: 'gpt-5.3-codex',
      ),
      '5.3 Codex',
    );
    expect(
      formatComposerModelLabel(
        engine: SessionEngine.codex,
        selectedCodexModel: 'gpt-5.1-codex-max',
      ),
      '5.1 Max',
    );
    expect(
      formatComposerModelLabel(
        engine: SessionEngine.codex,
        selectedCodexModel: 'gpt-5.1-codex-mini',
      ),
      '5.1 Mini',
    );
    expect(
      formatComposerModelLabel(
        engine: SessionEngine.codex,
        selectedCodexModel: 'workbuddy-ai/deepseek-v4.1-flash',
      ),
      'deepseek-v4.1-flash',
    );
    expect(
      formatComposerModelLabel(engine: SessionEngine.codex),
      'Codex',
    );

    // Claude 4 / 4.5 / 4.8 / 5 / 5.2 / 5.5
    expect(formatModelName('claude-opus-4-8'), 'Opus 4.8');
    expect(formatModelName('claude-fable-5-2'), 'Fable 5.2');
    expect(formatModelName('claude-opus-5'), 'Opus 5');
    expect(formatModelName('claude-sonnet-4-5-20250929'), 'Sonnet 4.5');
    expect(formatModelName('global.anthropic.claude-fable-5-2'), 'Fable 5.2');
    expect(formatModelName('anthropic.claude-opus-4-6-v1'), 'Opus 4.6');

    expect(
      formatComposerModelLabel(engine: SessionEngine.claude),
      'Claude',
    );
    expect(
      formatComposerModelLabel(
        engine: SessionEngine.claude,
        modelName: 'claude-fable-5-2',
      ),
      'Fable 5.2',
    );
    expect(
      formatComposerModelLabel(
        engine: SessionEngine.claude,
        modelName: 'claude-fable-5-2',
        selectedClaudeLabel: 'Opus',
      ),
      'Opus',
    );
  });

  testWidgets('model button renders pure-text capsule across engine, theme, and enabled state', (
    tester,
  ) async {
    final controller = TextEditingController();
    addTearDown(controller.dispose);
    var presses = 0;

    for (final brightness in Brightness.values) {
      for (final engine in SessionEngine.values) {
        for (final enabled in [true, false]) {
          await tester.pumpWidget(
            MaterialApp(
              theme: buildSignalConsoleTheme(brightness),
              home: Scaffold(
                body: SizedBox(
                  width: 320,
                  child: PromptBar(
                    controller: controller,
                    commands: const [],
                    running: false,
                    connected: true,
                    offline: false,
                    permissionMode: PermissionMode.manual,
                    allowBypassPermissions: false,
                    engine: engine,
                    onModelPressed: enabled ? (_) => presses++ : null,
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

          final button = find.byKey(const ValueKey('composer-model-button'));
          final expectedLabel =
              engine == SessionEngine.codex ? 'Codex' : 'Claude';
          expect(
            find.descendant(of: button, matching: find.byType(Image)),
            findsNothing,
          );
          final labelWidget = tester.widget<Text>(
            find.descendant(of: button, matching: find.text(expectedLabel)),
          );
          final palette = AppPalette.of(tester.element(button));
          expect(
            labelWidget.style?.color,
            enabled ? palette.composerControlInk : palette.inactive,
          );
          final buttonSize = tester.getSize(button);
          expect(buttonSize.width, greaterThanOrEqualTo(44));
          expect(buttonSize.height, AppSizes.touchTarget);
          expect(
            tester
                .getSize(find.byKey(const ValueKey('composer-model-visual')))
                .height,
            AppSizes.iconControl,
          );
          final previousPresses = presses;
          await tester.tap(button);
          await tester.pumpAndSettle();
          expect(presses, previousPresses + (enabled ? 1 : 0));
          expect(tester.takeException(), isNull);
        }
      }
    }
  });

  testWidgets('composer bottom bar adapts semantic wells, wallpaper, high contrast, and 390dp/320dp layouts', (
    tester,
  ) async {
    final controller = TextEditingController(text: '检查所有状态');
    addTearDown(controller.dispose);
    final fastIcon = find.descendant(
      of: find.byKey(const ValueKey('composer-model-visual')),
      matching: find.byIcon(PhosphorIconsFill.lightning),
    );

    // 1. 390dp phone: Codex GPT-6.2 Astra + xhigh effort + dangerFullAccess + low context + wallpaper
    await tester.pumpWidget(
      MaterialApp(
        theme: buildSignalConsoleTheme(Brightness.dark),
        home: WallpaperPaletteScope(
          active: true,
          child: Scaffold(
            body: Center(
              child: SizedBox(
                width: 366,
                child: PromptBar(
                  controller: controller,
                  commands: const [],
                  running: false,
                  connected: true,
                  offline: false,
                  engine: SessionEngine.codex,
                  selectedCodexModel: 'gpt-6.2-astra',
                  selectedCodexSpeed: CodexSpeedPreference.standard,
                  selectedEffort: ClaudeEffortPreference.xhigh,
                  codexSandboxMode: CodexSandboxMode.dangerFullAccess,
                  permissionMode: PermissionMode.auto,
                  allowBypassPermissions: true,
                  contextWindow: 200000,
                  remainingContext: 24000,
                  onAddAttachment: () {},
                  onModelPressed: (_) {},
                  onEffortSelected: (_) {},
                  onCodexSandboxModeSelected: (_) {},
                  onPermissionModeSelected: (_) {},
                  onCommandSelected: (_) {},
                  onReconnect: () {},
                  onSend: () {},
                  onStop: () {},
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('6.2 Astra'), findsOneWidget);
    expect(find.byTooltip('选择模型：GPT-6.2 Astra'), findsOneWidget);
    expect(fastIcon, findsNothing);
    expect(find.text('完全'), findsOneWidget);
    expect(find.text('12%'), findsOneWidget);

    final effortSurface = tester.widget<SignalAnimatedSurface>(
      find.byKey(const ValueKey('composer-effort-visual')),
    );
    final darkWallpaper = AppPalette.forWallpaper(Brightness.dark);
    expect(
      (effortSurface.decoration as BoxDecoration).color,
      darkWallpaper.composerEffortActiveFill,
    );
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('composer-effort-visual')),
        matching: find.byIcon(PhosphorIconsFill.sparkle),
      ),
      findsOneWidget,
    );

    final permSurface = tester.widget<SignalAnimatedSurface>(
      find.byKey(const ValueKey('permission-mode-visual')),
    );
    expect(
      (permSurface.decoration as BoxDecoration).color,
      darkWallpaper.composerDangerFill,
    );
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('permission-mode-visual')),
        matching: find.byIcon(PhosphorIconsFill.shieldWarning),
      ),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);

    // 2. 390dp phone: Claude Plan mode + streaming with draft keeps Queue, Stop, and Context visible
    await tester.pumpWidget(
      MaterialApp(
        theme: buildSignalConsoleTheme(Brightness.light),
        home: MediaQuery(
          data: const MediaQueryData(highContrast: true),
          child: Scaffold(
            body: Center(
              child: SizedBox(
                width: 366,
                child: PromptBar(
                  controller: controller,
                  commands: const [],
                  running: true,
                  connected: true,
                  offline: false,
                  engine: SessionEngine.claude,
                  selectedCodexSpeed: CodexSpeedPreference.fast,
                  selectedModel: ClaudeModelPreference.opus,
                  selectedEffort: ClaudeEffortPreference.automatic,
                  permissionMode: PermissionMode.plan,
                  allowBypassPermissions: false,
                  contextWindow: 200000,
                  remainingContext: 150000,
                  onAddAttachment: () {},
                  onModelPressed: (_) {},
                  onEffortSelected: (_) {},
                  onPermissionModeSelected: (_) {},
                  onCommandSelected: (_) {},
                  onReconnect: () {},
                  onSend: () {},
                  onStop: () {},
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Opus 5.5'), findsOneWidget);
    expect(fastIcon, findsNothing);
    expect(find.text('规划'), findsOneWidget);
    expect(find.byKey(const ValueKey('composer-queue-action')), findsOneWidget);
    expect(find.byKey(const ValueKey('composer-primary-stop')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('composer-context-indicator')),
      findsOneWidget,
    );
    final highContrastModelSurface = tester.widget<SignalAnimatedSurface>(
      find.byKey(const ValueKey('composer-model-visual')),
    );
    expect(
      (highContrastModelSurface.decoration as BoxDecoration).border,
      isNotNull,
    );
    expect(tester.takeException(), isNull);

    // 3. Narrow 320dp + 1.5x text scale collapses expanded permission label cleanly with zero overflow
    await tester.pumpWidget(
      MaterialApp(
        theme: buildSignalConsoleTheme(Brightness.light),
        home: MediaQuery(
          data: const MediaQueryData(textScaler: TextScaler.linear(1.5)),
          child: Scaffold(
            body: Center(
              child: SizedBox(
                width: 320,
                child: PromptBar(
                  controller: controller,
                  commands: const [],
                  running: false,
                  connected: true,
                  offline: false,
                  engine: SessionEngine.codex,
                  selectedCodexModel: 'workbuddy-ai/deepseek-v4.1-flash',
                  selectedCodexSpeed: CodexSpeedPreference.fast,
                  selectedEffort: ClaudeEffortPreference.high,
                  codexSandboxMode: CodexSandboxMode.readOnly,
                  permissionMode: PermissionMode.auto,
                  allowBypassPermissions: false,
                  contextWindow: 200000,
                  remainingContext: 120000,
                  onAddAttachment: () {},
                  onModelPressed: (_) {},
                  onEffortSelected: (_) {},
                  onCodexSandboxModeSelected: (_) {},
                  onPermissionModeSelected: (_) {},
                  onCommandSelected: (_) {},
                  onReconnect: () {},
                  onSend: () {},
                  onStop: () {},
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(fastIcon, findsOneWidget);
    final modelLabel = find.text('deepseek-v4.1-flash');
    expect(
      tester.getRect(fastIcon).left,
      greaterThanOrEqualTo(tester.getRect(modelLabel).right),
    );
    expect(find.text('只读'), findsNothing);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('permission-mode-visual')),
        matching: find.byIcon(PhosphorIconsRegular.eye),
      ),
      findsOneWidget,
    );
    final plusIcon = tester.widget<SmartIcon>(
      find.descendant(
        of: find.byKey(const ValueKey('composer-expand-button')),
        matching: find.byType(SmartIcon),
      ),
    );
    expect(plusIcon.icon, PhosphorIconsRegular.plus);
    final modelButton = find.byKey(const ValueKey('composer-model-button'));
    expect(tester.getSize(modelButton).width, greaterThanOrEqualTo(48));
    expect(tester.getSize(modelLabel).width, greaterThan(0));
    expect(find.text('60%'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
