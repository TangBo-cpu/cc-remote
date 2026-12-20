import 'package:cc_remote/chat_surfaces.dart';
import 'package:cc_remote/data/remote_models.dart';
import 'package:cc_remote/main.dart';
import 'package:cc_remote/signal_console_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('top fade stays sharp while header and composer glass blur', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(432, 960);
    tester.view.devicePixelRatio = 1;
    tester.view.display.refreshRate = 120;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.display.resetRefreshRate);
    final controller = TextEditingController();
    addTearDown(controller.dispose);
    var sessionOpens = 0;
    var newConversations = 0;

    for (final dark in [false, true]) {
      await tester.pumpWidget(
        MaterialApp(
          key: ValueKey(dark),
          debugShowCheckedModeBanner: false,
          theme: buildSignalConsoleTheme(
            dark ? Brightness.dark : Brightness.light,
          ),
          home: MediaQuery(
            data: MediaQueryData(
              padding: const EdgeInsets.only(top: 24),
              textScaler: TextScaler.linear(dark ? 1.6 : 1),
            ),
            child: AppBackground(
              child: ChatScreen(
                session: null,
                running: false,
                connected: !dark,
                offline: dark,
                modelName: null,
                contextWindow: null,
                remainingContext: null,
                messages: [
                  TranscriptMessage.assistant(
                    List.filled(
                      60,
                      'Keep the transcript and the floating controls readable.',
                    ).join('\n\n'),
                  ),
                ],
                commands: const [],
                promptController: controller,
                onFillPrompt: (_) {},
                onReconnect: () {},
                onOpenSettings: () {},
                onOpenModelPicker: (_) {},
                onNewConversation: () => newConversations++,
                onOpenSessions: () => sessionOpens++,
                onOpenWorkspace: () {},
                onSend: () {},
                onStop: () {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final header = find.byType(ConnectionHeader);
      final avatar = find.image(const AssetImage('assets/agent_avatar.png'));
      expect(tester.getCenter(avatar).dx, 216);
      expect(tester.getTopLeft(avatar).dy, 32);
      if (!dark) {
        final name = find.descendant(of: header, matching: find.text('星铃'));
        expect(find.text('给星铃发消息'), findsOneWidget);
        expect(find.bySemanticsLabel(RegExp('星铃的回复')), findsOneWidget);
        expect(tester.getCenter(name).dx, 216);
        expect(
          tester.getTopLeft(name).dy,
          greaterThan(tester.getBottomLeft(avatar).dy),
        );
        await tester.tap(find.byTooltip('新对话'));
        expect(newConversations, 1);
      }
      final topOverlay = find.ancestor(
        of: header,
        matching: find.byType(SizeChangedLayoutNotifier),
      );
      final fade = find.byKey(const ValueKey('chat-top-fade'));
      final fadeBounds = tester.getRect(fade);
      final headerBottom = tester.getRect(topOverlay).bottom - fadeBounds.top;
      expect(fadeBounds.height, closeTo(headerBottom / 2 + 14, 0.1));
      final decoration = tester.widget<DecoratedBox>(fade).decoration;
      final gradient = (decoration as BoxDecoration).gradient as LinearGradient;
      expect(gradient.stops, [0, 0.5, 1]);
      expect(gradient.colors.first.a, closeTo(dark ? 0.24 : 0.18, 0.001));
      expect(gradient.colors.last.a, 0);

      final composer = find.byKey(const ValueKey('composer'));
      expect(
        tester.widget<ChatGlass>(composer).material,
        ChatGlassMaterial.clearRim,
      );
      for (final key in ['session-menu-surface', 'session-actions-surface']) {
        final glass = find.descendant(
          of: find.byKey(ValueKey(key)),
          matching: find.byType(ChatGlass),
        );
        expect(
          tester.widget<ChatGlass>(glass).material,
          ChatGlassMaterial.clearRimReducedBlur,
        );
      }
      final composerElement = tester.element(composer);
      final field = dark ? null : tester.element(find.byType(TextField));
      controller.text = 'Keep the draft while scrolling';
      Iterable<BackdropFilter> filtersIn(Finder control) =>
          tester.widgetList<BackdropFilter>(
            find.descendant(of: control, matching: find.byType(BackdropFilter)),
          );
      expect(filtersIn(composer).single.enabled, isTrue);
      expect(filtersIn(header).every((filter) => filter.enabled), isTrue);

      final gesture = await tester.startGesture(const Offset(216, 500));
      await gesture.moveBy(const Offset(0, -100));
      await tester.pump();
      await tester.pump();
      expect(SignalScrollBlurState.isScrolling(tester.element(header)), isTrue);
      expect(filtersIn(header), isNotEmpty);
      expect(filtersIn(header).every((filter) => filter.enabled), isTrue);
      expect(filtersIn(composer).single.enabled, isTrue);
      expect(tester.element(composer), same(composerElement));
      if (field != null) {
        expect(tester.element(find.byType(TextField)), same(field));
      }
      expect(controller.text, 'Keep the draft while scrolling');
      expect(
        find.descendant(of: header, matching: find.byType(ChatGlass)),
        findsNWidgets(3),
      );
      expect(
        find.ancestor(of: fade, matching: find.byType(BackdropFilter)),
        findsNothing,
      );
      await gesture.up();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 45));
      expect(SignalScrollBlurState.isScrolling(tester.element(header)), isTrue);

      final reverse = await tester.startGesture(const Offset(216, 500));
      await reverse.moveBy(const Offset(0, 100));
      await tester.pump();
      expect(SignalScrollBlurState.isScrolling(tester.element(header)), isTrue);
      await reverse.up();
      await tester.pump(const Duration(milliseconds: 120));
      await tester.pumpAndSettle();
      expect(SignalScrollBlurState.isScrolling(tester.element(header)), isFalse);
      expect(filtersIn(composer).single.enabled, isTrue);
      expect(filtersIn(header).every((filter) => filter.enabled), isTrue);
      expect(tester.element(composer), same(composerElement));
      if (field != null) {
        expect(tester.element(find.byType(TextField)), same(field));
      }
      expect(controller.text, 'Keep the draft while scrolling');

      await tester.tap(find.byTooltip('项目与会话'));
      expect(sessionOpens, dark ? 2 : 1);
      expect(tester.takeException(), isNull);
    }
  });
}
