import 'package:cc_remote/data/permission_mode.dart';
import 'package:cc_remote/data/remote_models.dart';
import 'package:cc_remote/main.dart';
import 'package:cc_remote/signal_console_theme.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  testWidgets('a deliberate right swipe opens sessions on a phone', (
    tester,
  ) async {
    await setWindow(tester, const Size(412, 915));
    var opens = 0;
    await pumpChat(tester, onOpenSessions: () => opens++);

    await tester.timedDragFrom(
      const Offset(100, 400),
      const Offset(120, 0),
      const Duration(milliseconds: 400),
    );
    expect(opens, 1);
  });

  for (final message in [
    TranscriptMessage.assistant(
      'Swipe across this reply to open the session list.',
    ),
    TranscriptMessage.user(
      'Swipe across this message to open the session list.',
    ),
  ]) {
    testWidgets(
      'an unselected ${message.role.name} message accepts right swipes',
      (tester) async {
        await setWindow(tester, const Size(412, 915));
        var opens = 0;
        final reply = message.text;
        await pumpChat(
          tester,
          onOpenSessions: () => opens++,
          messages: [message],
        );
        final start =
            tester.getTopLeft(find.text(reply)) + const Offset(20, 10);
        await tester.timedDragFrom(
          start,
          const Offset(120, 0),
          const Duration(milliseconds: 400),
        );
        expect(opens, 1);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.android),
    );
  }

  testWidgets('short, leftward and vertical swipes do not open sessions', (
    tester,
  ) async {
    await setWindow(tester, const Size(412, 915));
    var opens = 0;
    await pumpChat(tester, onOpenSessions: () => opens++);

    for (final delta in [
      const Offset(40, 0),
      const Offset(-120, 0),
      const Offset(0, -120),
      const Offset(60, -120),
    ]) {
      await tester.timedDragFrom(
        const Offset(250, 400),
        delta,
        const Duration(milliseconds: 400),
      );
      await tester.pumpAndSettle();
      expect(opens, 0, reason: '$delta must not open sessions');
    }
  });

  testWidgets('a short fast right flick opens sessions', (tester) async {
    await setWindow(tester, const Size(412, 915));
    var opens = 0;
    await pumpChat(tester, onOpenSessions: () => opens++);

    await tester.timedDragFrom(
      const Offset(300, 400),
      const Offset(45, 0),
      const Duration(milliseconds: 36),
      frequency: 120,
    );
    expect(opens, 1);
    for (final delta in [const Offset(20, 0), const Offset(-45, 0)]) {
      await tester.timedDragFrom(
        const Offset(300, 400),
        delta,
        const Duration(milliseconds: 36),
        frequency: 120,
      );
      expect(opens, 1);
    }
  });

  testWidgets('vertical reading keeps scrolling instead of navigating', (
    tester,
  ) async {
    await setWindow(tester, const Size(412, 915));
    var opens = 0;
    await pumpChat(
      tester,
      onOpenSessions: () => opens++,
      messages: [
        TranscriptMessage.assistant(
          List.filled(60, 'Read this reply.').join('\n\n'),
        ),
      ],
    );
    final position = tester
        .state<ScrollableState>(
          find
              .descendant(
                of: find.byType(TranscriptView),
                matching: find.byType(Scrollable),
              )
              .first,
        )
        .position;
    final before = position.pixels;
    await tester.dragFrom(const Offset(220, 400), const Offset(8, 160));
    await tester.pumpAndSettle();
    expect(position.pixels, lessThan(before));
    expect(opens, 0);
  });

  testWidgets('code horizontal scrolling keeps the swipe', (tester) async {
    await setWindow(tester, const Size(412, 915));
    var opens = 0;
    await pumpChat(
      tester,
      onOpenSessions: () => opens++,
      messages: [
        TranscriptMessage.assistant(
          '```dart\nfinal text = "${'long ' * 40}";\n```',
        ),
      ],
    );
    final scrollable = find.descendant(
      of: find.byKey(const ValueKey('code-block-card')),
      matching: find.byType(Scrollable),
    );
    final position = tester.state<ScrollableState>(scrollable).position;
    await tester.dragFrom(tester.getCenter(scrollable), const Offset(-120, 0));
    await tester.pumpAndSettle();
    expect(position.pixels, greaterThan(0));
    expect(opens, 0);

    position.jumpTo(position.maxScrollExtent);
    final end = position.pixels;
    await tester.dragFrom(tester.getCenter(scrollable), const Offset(120, 0));
    await tester.pumpAndSettle();
    expect(position.pixels, lessThan(end));
    expect(opens, 0);

    position.jumpTo(0);
    await tester.dragFrom(tester.getCenter(scrollable), const Offset(120, 0));
    await tester.pumpAndSettle();
    expect(opens, 0, reason: 'The code edge must not hand off to navigation');
  });

  for (final message in [
    TranscriptMessage.assistant(
      'Select this assistant reply without opening sessions.',
    ),
    TranscriptMessage.user(
      'Select this sent message without opening sessions.',
    ),
  ]) {
    testWidgets(
      '${message.role.name} text selection does not turn into session navigation',
      (tester) async {
        await setWindow(tester, const Size(412, 915));
        var opens = 0;
        final reply = message.text;
        await pumpChat(
          tester,
          onOpenSessions: () => opens++,
          messages: [message],
        );
        final bounds = tester.getRect(find.text(reply));
        final start = bounds.topLeft + const Offset(12, 10);
        final selection = await tester.startGesture(start);
        await tester.pump(kLongPressTimeout + const Duration(milliseconds: 50));
        await selection.moveBy(const Offset(100, 0));
        await selection.up();
        await tester.pumpAndSettle();
        expect(opens, 0);
        expect(find.text('复制全部'), findsOneWidget);

        await tester.timedDragFrom(
          start + const Offset(20, 0),
          const Offset(120, 0),
          const Duration(milliseconds: 400),
        );
        await tester.pumpAndSettle();
        expect(opens, 0, reason: 'An active selection must keep its gestures');
      },
      variant: TargetPlatformVariant.only(TargetPlatform.android),
    );
  }

  testWidgets('composer swipes and cancelled body swipes keep the draft', (
    tester,
  ) async {
    await setWindow(tester, const Size(412, 915));
    var opens = 0;
    final controller = await pumpChat(tester, onOpenSessions: () => opens++);
    final field = find.descendant(
      of: find.byType(PromptBar),
      matching: find.byType(TextField),
    );
    await tester.enterText(field, 'Keep this draft while moving the cursor');
    await tester.timedDragFrom(
      tester.getCenter(field),
      const Offset(120, 0),
      const Duration(milliseconds: 400),
    );
    await tester.timedDragFrom(
      const Offset(300, 400),
      const Offset(40, 0),
      const Duration(milliseconds: 400),
    );
    await tester.pumpAndSettle();
    expect(opens, 0);
    expect(controller.text, 'Keep this draft while moving the cursor');
  });

  testWidgets('expanded windows and mouse drags keep the existing navigation', (
    tester,
  ) async {
    await setWindow(tester, const Size(1280, 800));
    var opens = 0;
    await pumpChat(tester, onOpenSessions: () => opens++);
    await tester.dragFrom(const Offset(700, 400), const Offset(120, 0));
    expect(opens, 0);

    tester.view.physicalSize = const Size(412, 915);
    await tester.pumpAndSettle();
    final mouse = await tester.startGesture(
      const Offset(100, 400),
      kind: PointerDeviceKind.mouse,
    );
    await mouse.moveBy(const Offset(120, 0));
    await mouse.up();
    expect(opens, 0);
  });

  testWidgets('swipe navigation preserves the chat and cannot stack sidebars', (
    tester,
  ) async {
    await setWindow(tester, const Size(412, 915));
    final chat = await pumpDemoChat(tester);
    final field = find.descendant(
      of: find.byType(PromptBar),
      matching: find.byType(TextField),
    );
    await tester.enterText(field, 'Keep the current draft');
    final position = tester
        .state<ScrollableState>(
          find
              .descendant(
                of: find.byType(TranscriptView),
                matching: find.byType(Scrollable),
              )
              .first,
        )
        .position;
    final readingOffset = position.pixels;
    final transcriptState = tester.state(find.byType(TranscriptView));

    await tester.dragFrom(const Offset(100, 400), const Offset(120, 0));
    await tester.pumpAndSettle();
    expect(find.byType(SessionNavigatorPage), findsOneWidget);
    expect(tester.getTopLeft(find.byType(SessionNavigatorPage)).dx, 0);
    expect(tester.testTextInput.hasAnyClients, isFalse);
    chat.onOpenSessions();
    await tester.pumpAndSettle();
    expect(find.byType(SessionNavigatorPage), findsOneWidget);

    await tester.dragFrom(const Offset(240, 450), const Offset(-160, 0));
    await tester.pumpAndSettle();
    expect(find.byType(SessionNavigatorPage), findsNothing);
    expect(chat.promptController.text, 'Keep the current draft');
    expect(position.pixels, readingOffset);
    expect(tester.state(find.byType(TranscriptView)), same(transcriptState));
    expect(
      tester.widget<ChatScreen>(find.byType(ChatScreen)).activeSessionId,
      chat.activeSessionId,
    );
  });

  testWidgets('left swipes respect the sidebar search back path', (
    tester,
  ) async {
    await setWindow(tester, const Size(412, 915));
    final chat = await pumpDemoChat(tester);
    chat.onOpenSessions();
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('session-search-open')));
    await tester.pumpAndSettle();
    final search = find.byKey(const ValueKey('session-search-field'));
    await tester.enterText(search, 'Keep editing this session search');
    await tester.dragFrom(tester.getCenter(search), const Offset(-90, 0));
    await tester.pumpAndSettle();
    expect(search, findsOneWidget);

    await tester.dragFrom(const Offset(240, 450), const Offset(-160, 0));
    await tester.pumpAndSettle();
    expect(search, findsNothing);
    expect(find.byType(SessionNavigatorPage), findsOneWidget);
    await tester.dragFrom(const Offset(240, 450), const Offset(-160, 0));
    await tester.pumpAndSettle();
    expect(find.byType(SessionNavigatorPage), findsNothing);
  });
}

Future<void> setWindow(WidgetTester tester, Size size) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

Future<ChatScreen> pumpDemoChat(WidgetTester tester) async {
  await tester.pumpWidget(
    const CcRemoteApp(enableCamera: false, demoMode: true),
  );
  await tester.pump(const Duration(seconds: 1));
  await tester.tap(find.text('连接这台电脑'));
  await tester.pumpAndSettle();
  return tester.widget<ChatScreen>(find.byType(ChatScreen));
}

Future<TextEditingController> pumpChat(
  WidgetTester tester, {
  required VoidCallback onOpenSessions,
  List<TranscriptMessage>? messages,
}) async {
  final controller = TextEditingController();
  addTearDown(controller.dispose);
  await tester.pumpWidget(
    MaterialApp(
      theme: buildSignalConsoleTheme(),
      home: Scaffold(
        body: ChatScreen(
          session: null,
          running: false,
          connected: true,
          offline: false,
          modelName: null,
          contextWindow: null,
          remainingContext: null,
          messages: messages ?? const [],
          commands: const [],
          permissionMode: PermissionMode.manual,
          allowBypassPermissions: false,
          pendingPermissions: const [],
          respondingPermissionIds: const {},
          promptController: controller,
          onFillPrompt: (_) {},
          onReconnect: () {},
          onOpenSettings: () {},
          onOpenModelPicker: (_) {},
          onNewConversation: () {},
          onOpenSessions: onOpenSessions,
          onOpenWorkspace: () {},
          onPermissionModeSelected: (_) {},
          onPermissionAllow: (_) {},
          onPermissionDeny: (_) {},
          onSend: () {},
          onStop: () {},
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return controller;
}
