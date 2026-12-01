import 'dart:math';

import 'package:cc_remote/appearance_preference.dart';
import 'package:cc_remote/chat_surfaces.dart';
import 'package:cc_remote/conversation_option_sheet.dart';
import 'package:cc_remote/data/remote_models.dart';
import 'package:cc_remote/main.dart';
import 'package:cc_remote/model_preference.dart';
import 'package:cc_remote/reading_font_size.dart';
import 'package:cc_remote/signal_console_theme.dart';
import 'package:cc_remote/wake_slider.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  double contrast(Color foreground, Color background) {
    final l1 = foreground.computeLuminance();
    final l2 = background.computeLuminance();
    return (max(l1, l2) + 0.05) / (min(l1, l2) + 0.05);
  }

  test('settings and status tokens meet WCAG AA 4.5:1 contrast', () {
    for (final palette in [AppPalette.light, AppPalette.dark]) {
      for (final surface in [
        palette.settingsCanvas,
        palette.settingsCard,
        palette.settingsControlFill,
      ]) {
        expect(contrast(palette.ink, surface), greaterThanOrEqualTo(4.5));
        expect(contrast(palette.muted, surface), greaterThanOrEqualTo(4.5));
        expect(contrast(palette.danger, surface), greaterThanOrEqualTo(4.5));
        expect(contrast(palette.link, surface), greaterThanOrEqualTo(4.5));
      }
      final okPillBg = Color.alphaBlend(
        palette.statusOkSoft,
        palette.settingsCard,
      );
      final warnPillBg = Color.alphaBlend(
        palette.statusWarnSoft,
        palette.settingsCard,
      );
      expect(contrast(palette.statusOk, okPillBg), greaterThanOrEqualTo(4.5));
      expect(contrast(palette.warning, warnPillBg), greaterThanOrEqualTo(4.5));
    }
  });

  test('picker surfaces meet WCAG AA over light and dark backdrops', () {
    for (final palette in [
      AppPalette.light,
      AppPalette.dark,
      ...Brightness.values.map(AppPalette.forWallpaper),
    ]) {
      for (final opacity in [AppPalette.pickerGlassOpacity, 1.0]) {
        for (final backdrop in [Colors.black, Colors.white]) {
          final tray = Color.alphaBlend(
            palette.chatGlassFill.withValues(alpha: opacity),
            backdrop,
          );
          final well = Color.alphaBlend(
            palette.pickerWell.withValues(
              alpha: opacity == 1 ? 1 : AppPalette.pickerWellOpacity,
            ),
            tray,
          );
          final planFocus = Color.alphaBlend(palette.composerPlanFill, well);
          for (final (surface, inks) in [
            (tray, [palette.ink, palette.pickerMuted, palette.pickerDangerInk]),
            (well, [palette.ink, palette.pickerMuted, palette.composerPlanInk]),
            (
              planFocus,
              [palette.ink, palette.pickerMuted, palette.composerPlanInk],
            ),
            (
              palette.pickerRaised,
              [
                palette.ink,
                palette.pickerMuted,
                palette.composerPlanInk,
                palette.pickerDangerInk,
              ],
            ),
            (
              palette.pickerDangerWell,
              [palette.pickerDangerInk, palette.pickerMuted],
            ),
            (palette.stop, [palette.onStop]),
          ]) {
            for (final ink in inks) {
              expect(
                contrast(ink, surface),
                greaterThanOrEqualTo(4.5),
                reason: '${palette.brightness}: $ink on $surface',
              );
            }
          }
        }
      }
    }
  });

  group('SessionMoreButton Liquid Glass popover', () {
    Widget buildHeader({
      bool connected = true,
      bool offline = false,
      String? transport = 'p2p',
      String? modelName = 'claude-opus-4-8',
      bool reduceMotion = false,
      bool highContrast = false,
      Brightness brightness = Brightness.light,
      VoidCallback? onWorkspace,
      VoidCallback? onReconnect,
      VoidCallback? onSettings,
    }) {
      return MaterialApp(
        theme: buildSignalConsoleTheme(brightness),
        home: MediaQuery(
          data: MediaQueryData(
            size: const Size(393, 852),
            devicePixelRatio: 1,
            disableAnimations: reduceMotion,
            highContrast: highContrast,
          ),
          child: Scaffold(
            body: SafeArea(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14),
                child: ConnectionHeader(
                  session: SavedSession(
                    origin: Uri.parse('https://relay.example.test'),
                    token: 'demo',
                    deviceName: 'Fixture desktop',
                    workspaceDir: r'C:\fixture\cc-remote',
                  ),
                  running: false,
                  uploadingAttachments: false,
                  connected: connected,
                  offline: offline,
                  modelName: modelName,
                  contextWindow: 200000,
                  remainingContext: 188000,
                  connectionTransport: transport,
                  onReconnect: onReconnect ?? () {},
                  onOpenSettings: onSettings ?? () {},
                  onNewConversation: () {},
                  onOpenSessions: () {},
                  onOpenWorkspace: onWorkspace ?? () {},
                ),
              ),
            ),
          ),
        ),
      );
    }

    testWidgets(
      'opens clearRim glass popover with connection status, model, workspace, and actions',
      (tester) async {
        var openedWorkspace = 0;
        var openedSettings = 0;
        await tester.pumpWidget(
          buildHeader(
            onWorkspace: () => openedWorkspace += 1,
            onSettings: () => openedSettings += 1,
          ),
        );

        await tester.tap(find.byKey(const ValueKey('session-more-button')));
        await tester.pumpAndSettle();

        final menu = find.byKey(const ValueKey('session-overflow-menu'));
        expect(menu, findsOneWidget);
        final glass = tester.widget<ChatGlass>(menu);
        expect(glass.material, ChatGlassMaterial.clearRim);
        expect(find.text('P2P 已连接'), findsOneWidget);
        expect(find.text('Opus 4.8'), findsOneWidget);
        expect(find.bySemanticsLabel('当前模型 Opus 4.8'), findsOneWidget);
        expect(find.textContaining('上下文'), findsNothing);
        expect(find.text('工作区'), findsOneWidget);
        expect(find.text('cc-remote'), findsOneWidget);
        expect(find.text('设置'), findsOneWidget);
        expect(find.text('重新连接'), findsNothing);

        await tester.tap(find.text('工作区'));
        await tester.pumpAndSettle();
        expect(openedWorkspace, 1);
        expect(menu, findsNothing);

        await tester.tap(find.byTooltip('更多'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('设置'));
        await tester.pumpAndSettle();
        expect(openedSettings, 1);
      },
    );

    testWidgets('shows reconnect action when offline and triggers callback', (
      tester,
    ) async {
      var reconnected = 0;
      await tester.pumpWidget(
        buildHeader(
          connected: false,
          offline: true,
          transport: null,
          onReconnect: () => reconnected += 1,
        ),
      );

      await tester.tap(find.byTooltip('更多'));
      await tester.pumpAndSettle();

      expect(find.text('连接已断开'), findsOneWidget);
      expect(find.text('重新连接'), findsOneWidget);
      expect(find.text('立即重试'), findsOneWidget);

      await tester.tap(find.text('重新连接'));
      await tester.pumpAndSettle();
      expect(reconnected, 1);
    });

    testWidgets(
      'dismisses on barrier tap and Escape, and stays opaque in high contrast',
      (tester) async {
        await tester.pumpWidget(
          buildHeader(highContrast: true, brightness: Brightness.dark),
        );

        await tester.tap(find.byTooltip('更多'));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('session-overflow-menu')),
          findsOneWidget,
        );

        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('session-overflow-menu')),
          findsNothing,
        );

        await tester.tap(find.byTooltip('更多'));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('session-overflow-menu')),
          findsOneWidget,
        );
        await tester.tapAt(const Offset(20, 400));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('session-overflow-menu')),
          findsNothing,
        );
      },
    );

    testWidgets('reduced motion opens menu immediately with 48dp touch targets', (
      tester,
    ) async {
      await tester.pumpWidget(buildHeader(reduceMotion: true));

      await tester.tap(find.byTooltip('更多'));
      await tester.pump();
      expect(
        find.byKey(const ValueKey('session-overflow-menu')),
        findsOneWidget,
      );
      expect(
        tester.getSize(
          find.ancestor(
            of: find.text('工作区'),
            matching: find.byType(InkWell),
          ),
        ).height,
        greaterThanOrEqualTo(48),
      );
      expect(tester.takeException(), isNull);
    });
  });

  group('SettingsSheet Option A redesign', () {
    Widget buildSettings({
      ThemeMode mode = ThemeMode.system,
      String? transport = 'p2p',
      double readingFontScale = kReadingFontScaleDefault,
      double textScale = 1.0,
      VoidCallback? onReconnect,
      VoidCallback? onOpenDevices,
      Future<void> Function(double, {bool persist})? onFontChanged,
    }) {
      final controller = AppearanceController(AppearancePreferenceStore());
      controller.value = mode;
      addTearDown(controller.dispose);
      return AppearanceScope(
        controller: controller,
        child: ValueListenableBuilder<ThemeMode>(
          valueListenable: controller,
          builder: (context, activeMode, _) => MaterialApp(
            theme: buildSignalConsoleTheme(Brightness.light),
            darkTheme: buildSignalConsoleTheme(Brightness.dark),
            themeMode: activeMode,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(
                textScaler: TextScaler.linear(textScale),
              ),
              child: child!,
            ),
            home: Scaffold(
              body: SettingsSheet(
                session: SavedSession(
                  origin: Uri.parse('https://relay.example.test'),
                  token: 'demo',
                  deviceName: 'Fixture desktop',
                  workspaceDir: r'C:\fixture\cc-remote',
                ),
                notificationsEnabled: true,
                currentModel: 'claude-sonnet-4-6',
                selectedModel: ClaudeModelPreference.followComputer,
                readingFontScale: readingFontScale,
                connectionTransport: transport,
                onReconnect: onReconnect ?? () {},
                onNotificationsChanged: (v) async => v,
                onModelChanged: (_) async {},
                onReadingFontScaleChanged:
                    onFontChanged ?? (scale, {bool persist = true}) async {},
                onLogout: () {},
                onOpenDevices: onOpenDevices,
              ),
            ),
          ),
        ),
      );
    }

    testWidgets(
      'renders Hero Host card, expands service url on tap, and triggers reconnect and devices',
      (tester) async {
        var reconnected = 0;
        var openedDevices = 0;
        final appearance = AppearanceController(AppearancePreferenceStore());
        addTearDown(appearance.dispose);
        await tester.pumpWidget(
          AppearanceScope(
            controller: appearance,
            child: MaterialApp(
              theme: buildSignalConsoleTheme(Brightness.light),
              home: Scaffold(
                body: Builder(
                  builder: (context) => TextButton(
                    onPressed: () => showSettingsSheet(
                      context,
                      SavedSession(
                        origin: Uri.parse('https://relay.example.test'),
                        token: 'demo',
                        deviceName: 'Fixture desktop',
                        workspaceDir: r'C:\fixture\cc-remote',
                      ),
                      true,
                      'claude-sonnet-4-6',
                      ClaudeModelPreference.followComputer,
                      kReadingFontScaleDefault,
                      () => reconnected += 1,
                      (v) async => v,
                      (_) async {},
                      (scale, {bool persist = true}) async {},
                      () {},
                      onOpenDevices: () => openedDevices += 1,
                      connectionTransport: 'p2p',
                    ),
                    child: const Text('open-settings'),
                  ),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('open-settings'));
        await tester.pumpAndSettle();

        expect(find.text('Fixture desktop'), findsOneWidget);
        expect(find.text('P2P 直连'), findsOneWidget);
        expect(find.text(r'C:\fixture\cc-remote'), findsOneWidget);
        expect(find.textContaining('relay.example.test'), findsNothing);

        await tester.tap(find.text('Fixture desktop'));
        await tester.pumpAndSettle();
        expect(find.textContaining('relay.example.test'), findsOneWidget);

        await tester.tap(
          find.byKey(const ValueKey('settings-reconnect-button')),
        );
        await tester.pumpAndSettle();
        expect(reconnected, 1);

        await tester.tap(find.text('open-settings'));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('paired-devices-setting')));
        await tester.pumpAndSettle();
        expect(openedDevices, 1);
      },
    );

    testWidgets(
      'switches appearance inline via segmented control and uses WakeSlider for font scale',
      (tester) async {
        double? persistedScale;
        await tester.pumpWidget(
          buildSettings(
            onFontChanged: (scale, {bool persist = true}) async {
              if (persist) persistedScale = scale;
            },
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byKey(const ValueKey('appearance-system')), findsOneWidget);
        expect(find.byKey(const ValueKey('appearance-light')), findsOneWidget);
        expect(find.byKey(const ValueKey('appearance-dark')), findsOneWidget);

        await tester.tap(find.byKey(const ValueKey('appearance-dark')));
        await tester.pumpAndSettle();
        expect(
          Theme.of(tester.element(find.byType(SettingsSheet))).brightness,
          Brightness.dark,
        );
        expect(find.byType(ConversationOptionSheet<ThemeMode>), findsNothing);

        expect(find.byType(WakeSlider), findsOneWidget);
        final sliderFinder = find.byKey(
          const ValueKey('reading-font-size-slider'),
        );
        final slider = tester.widget<Slider>(sliderFinder);
        expect(slider.min, kReadingFontScaleMin);
        expect(slider.max, kReadingFontScaleMax);
        expect(slider.divisions, 20);
        slider.onChanged!(1.05);
        await tester.pump();
        expect(find.text('105%'), findsOneWidget);
        slider.onChangeEnd!(1.05);
        await tester.pumpAndSettle();
        expect(persistedScale, 1.05);
      },
    );

    testWidgets('handles dark mode and 1.5x enlarged text without exceptions', (
      tester,
    ) async {
      await tester.pumpWidget(
        buildSettings(
          mode: ThemeMode.dark,
          transport: 'offline',
          textScale: 1.5,
          onOpenDevices: () {},
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('已断开'), findsOneWidget);
      expect(find.text('外观与阅读'), findsOneWidget);
      expect(find.text('对话与提醒'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
