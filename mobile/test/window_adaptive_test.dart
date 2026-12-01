import 'package:cc_remote/main.dart';
import 'package:cc_remote/signal_console_theme.dart';
import 'package:cc_remote/window_adaptive.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
  });

  testWidgets('expanded window mounts the session rail beside the chat', (
    tester,
  ) async {
    await _setWindowSize(tester, const Size(1280, 800));
    await _pumpDemoChat(tester);

    expect(find.byType(SessionRail), findsOneWidget);
    expect(find.byKey(const ValueKey('chat')), findsOneWidget);

    final railWidth = tester.getSize(find.byType(SessionRail)).width;
    final chatWidth = tester.getSize(find.byKey(const ValueKey('chat'))).width;
    expect(railWidth, SessionRail.kSessionRailWidth);
    expect(chatWidth, greaterThan(800));
  });

  testWidgets('the sessions header button toggles the rail on tablets', (
    tester,
  ) async {
    await _setWindowSize(tester, const Size(1280, 800));
    await _pumpDemoChat(tester);

    await tester.tap(find.byTooltip('项目与会话'));
    await tester.pumpAndSettle();
    expect(find.byType(SessionRail), findsNothing);

    await tester.tap(find.byTooltip('项目与会话'));
    await tester.pumpAndSettle();
    expect(find.byType(SessionRail), findsOneWidget);
  });

  testWidgets(
    'the session close button hides the tablet rail and can reopen it',
    (tester) async {
      await _setWindowSize(tester, const Size(1280, 800));
      await _pumpDemoChat(tester);

      await tester.tap(find.byKey(const ValueKey('session-options-menu')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('session-drawer-close')));
      await tester.pumpAndSettle();
      expect(find.byType(SessionRail), findsNothing);
      expect(find.byKey(const ValueKey('chat')), findsOneWidget);

      await tester.tap(find.byTooltip('项目与会话'));
      await tester.pumpAndSettle();
      expect(find.byType(SessionRail), findsOneWidget);
    },
  );

  testWidgets(
    'tablet session rail keeps a fixed width without a resize handle',
    (tester) async {
      await _setWindowSize(tester, const Size(1280, 800));
      await _pumpDemoChat(tester);
      final rail = find.byType(SessionRail);
      expect(
        find.byKey(const ValueKey('session-rail-resize-handle')),
        findsNothing,
      );
      expect(tester.getSize(rail).width, SessionRail.kSessionRailWidth);
      await tester.dragFrom(
        tester.getTopRight(rail) + const Offset(-1, 100),
        const Offset(100, 0),
      );
      await tester.pumpAndSettle();
      expect(tester.getSize(rail).width, SessionRail.kSessionRailWidth);
      tester.view.physicalSize = const Size(840, 800);
      tester.view.padding = FakeViewPadding(left: 32);
      addTearDown(tester.view.resetPadding);
      await tester.pumpAndSettle();
      expect(tester.getSize(rail).width, SessionRail.kSessionRailWidth);
      expect(
        tester.getSize(find.byKey(const ValueKey('chat'))).width,
        greaterThanOrEqualTo(420),
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('compact window keeps the modal sidebar instead of the rail', (
    tester,
  ) async {
    await _setWindowSize(tester, const Size(412, 915));
    await _pumpDemoChat(tester);

    expect(find.byType(SessionRail), findsNothing);

    await tester.tap(find.byTooltip('项目与会话'));
    await tester.pumpAndSettle();
    expect(find.byType(SessionNavigatorPage), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('session-options-menu')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('session-drawer-close')));
    await tester.pumpAndSettle();
    expect(find.byType(SessionNavigatorPage), findsNothing);
    expect(find.byKey(const ValueKey('chat')), findsOneWidget);
  });

  testWidgets('the floating composer stays aligned with the transcript column', (
    tester,
  ) async {
    await _setWindowSize(tester, const Size(1280, 800));
    await _pumpDemoChat(tester);

    final composer = tester.getSize(find.byType(PromptBar));
    expect(composer.width, lessThanOrEqualTo(760));
  });

  testWidgets('return to latest follows the composer and preserves focus', (
    tester,
  ) async {
    await _setWindowSize(tester, const Size(1280, 800));
    await _pumpDemoChat(tester);
    addTearDown(tester.view.resetViewInsets);

    final field = find.byType(TextField);
    await tester.enterText(field, 'A long message\n' * 70);
    await tester.pump();
    await tester.tap(find.byTooltip('发送'));
    await tester.pumpAndSettle();

    final transcript = find.byKey(const ValueKey('transcript-list'));
    final position = tester.widget<ScrollView>(transcript).controller!.position;
    final composer = find.byType(PromptBar);
    final tooltip = find.byTooltip('回到最新');
    final button = find.ancestor(
      of: tooltip,
      matching: find.byType(IconButton),
    );
    final restingComposer = tester.getRect(composer);
    final restingTranscript = tester.getRect(transcript);
    expect(tooltip, findsNothing);

    position.jumpTo(position.minScrollExtent);
    await tester.pumpAndSettle();
    expect(tester.getRect(composer), restingComposer);
    expect(tester.getRect(transcript), restingTranscript);
    expect(tester.getSize(button), const Size.square(48));
    expect(tester.getSize(tooltip), const Size.square(36));
    expect(
      tester.getBottomRight(tooltip),
      restingComposer.topRight - const Offset(8, 8),
    );

    await tester.enterText(field, '/');
    tester.view.viewInsets = const FakeViewPadding(bottom: 240);
    await tester.pumpAndSettle();
    expect(find.byType(CommandSuggestions), findsOneWidget);
    expect(
      tester.getBottomRight(tooltip),
      tester.getTopRight(composer) - const Offset(8, 8),
    );
    final editingComposer = tester.getRect(composer);
    final target = tester.getRect(button);
    await tester.tapAt(target.centerRight - const Offset(2, 0));
    await tester.pumpAndSettle();

    expect(position.extentAfter, closeTo(0, 1));
    expect(tooltip, findsNothing);
    expect(tester.getRect(composer), editingComposer);
    expect(tester.testTextInput.isVisible, isTrue);
    expect(tester.widget<TextField>(field).controller!.text, '/');
  });

  testWidgets('settings sheet caps its width on expanded windows', (
    tester,
  ) async {
    await _setWindowSize(tester, const Size(1280, 800));
    await _pumpDemoChat(tester);

    await tester.tap(find.byTooltip('更多'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('设置').last);
    await tester.pumpAndSettle();

    final surface = tester.getSize(
      find.byKey(const ValueKey('settings-surface')),
    );
    expect(surface.width, lessThanOrEqualTo(640));
  });

  testWidgets('dialogs cap their width on wide windows', (tester) async {
    await _setWindowSize(tester, const Size(1280, 800));
    await tester.pumpWidget(
      MaterialApp(
        theme: buildSignalConsoleTheme(),
        home: const Scaffold(
          body: AppDialog(
            title: Text('宽屏对话框'),
            content: Text('在平板上不应拉伸到屏幕宽度。'),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final dialog = tester.getSize(find.text('宽屏对话框'));
    expect(dialog.width, lessThanOrEqualTo(560));
  });

  test('window width classes follow the Material breakpoints', () {
    expect(kWindowMediumBreakpoint, 600);
    expect(kWindowExpandedBreakpoint, 840);
  });
}

Future<void> _setWindowSize(WidgetTester tester, Size logical) async {
  tester.view.physicalSize = logical;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
}

Future<void> _pumpDemoChat(WidgetTester tester) async {
  await tester.pumpWidget(const CcRemoteApp(enableCamera: false, demoMode: true));
  await tester.pump(const Duration(seconds: 1));
  await tester.tap(find.text('连接这台电脑'));
  await tester.pumpAndSettle();
}
