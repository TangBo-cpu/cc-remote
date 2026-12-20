import 'package:cc_remote/chat_surfaces.dart';
import 'package:cc_remote/data/remote_models.dart';
import 'package:cc_remote/data/websocket_client.dart';
import 'package:cc_remote/main.dart';
import 'package:cc_remote/session_interaction.dart';
import 'package:cc_remote/signal_console_theme.dart';
import 'package:cc_remote/xingling.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Widget host(
  Widget child, {
  Brightness brightness = Brightness.light,
  double scale = 1,
  bool reduced = false,
  bool ticker = true,
}) => MaterialApp(
  theme: buildSignalConsoleTheme(brightness),
  home: MediaQuery(
    data: MediaQueryData(
      disableAnimations: reduced,
      textScaler: TextScaler.linear(scale),
    ),
    child: TickerMode(
      enabled: ticker,
      child: Scaffold(body: child),
    ),
  ),
);

Widget panel(ConsolePhase phase, {VoidCallback? onOpenWorkspace}) =>
    RecoveryStatePanel(
      presentation: ConsolePresentation(phase),
      onReconnect: () {},
      onStop: () {},
      onOpenWorkspace: onOpenWorkspace ?? () {},
    );

void main() {
  test('only current, unambiguous operations drive the nameplate', () {
    final messages = <TranscriptMessage>[];
    void command(String command, XinglingState expected) {
      mergeRemoteActivity(
        messages,
        RemoteActivity(
          id: 'shell',
          kind: ActivityKind.tool,
          state: ActivityState.running,
          toolName: 'Shell',
          detail: command,
        ),
      );
      expect(XinglingState.activity(messages, streaming: false), expected);
    }

    command(
      r'"C:\Program Files\PowerShell\7\pwsh.exe" -Command "npm test"',
      XinglingState.testing,
    );
    command("Get-Content 'private.dart'", XinglingState.reading);
    command("echo 'flutter test'", XinglingState.running);
    command('npm test && npm run build', XinglingState.running);
    command('rg test lib/', XinglingState.reading);
    beginPrompt(messages, 'Next');
    expect(
      XinglingState.activity(messages, streaming: false),
      XinglingState.running,
    );
  });

  testWidgets('idle blink ends and remains off with reduced motion', (
    tester,
  ) async {
    const idle = XinglingAvatar(XinglingState.idle);
    final blink = find.image(const AssetImage('assets/xingling/blink.webp'));
    await tester.pumpWidget(host(idle));
    await tester.pump(const Duration(seconds: 5));
    expect(blink, findsOneWidget);
    await tester.pump(const Duration(milliseconds: 130));
    expect(blink, findsNothing);
    await tester.pumpWidget(host(idle, reduced: true));
    await tester.pump(const Duration(seconds: 5));
    expect(blink, findsNothing);
  });

  testWidgets('avatar hops once per run and rests between alternating tilts', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final controller = TextEditingController();
    addTearDown(controller.dispose);
    final avatar = find.byType(XinglingAvatar);
    Offset center() => tester.getCenter(avatar);
    for (final brightness in Brightness.values) {
      Future<void> chat({
        String id = 'a',
        bool running = true,
        bool stopping = false,
        bool reduced = false,
        bool peeking = false,
        String text = 'reply',
        String? notice,
      }) => tester.pumpWidget(
        host(
          ChatScreen(
            session: null,
            activeSessionId: id,
            running: running,
            stopping: stopping,
            connected: true,
            offline: false,
            modelName: null,
            contextWindow: null,
            remainingContext: null,
            messages: [
              TranscriptMessage.user('test'),
              TranscriptMessage.assistant(text),
              if (notice != null) TranscriptMessage.system(notice),
            ],
            peek: peeking
                ? const SessionPeekView(
                    sessionId: 'b',
                    title: 'B',
                    messages: [],
                  )
                : null,
            commands: const [],
            promptController: controller,
            onFillPrompt: (_) {},
            onReconnect: () {},
            onOpenSettings: () {},
            onOpenModelPicker: (_) {},
            onNewConversation: () {},
            onOpenSessions: () {},
            onOpenWorkspace: () {},
            onSend: () {},
            onStop: () {},
          ),
          brightness: brightness,
          reduced: reduced,
        ),
      );

      await chat(running: false);
      await tester.pump();
      final plate = find.byKey(const ValueKey('agent-nameplate'));
      final first = find.text('test', findRichText: true);
      final messageTop = tester.getTopLeft(first).dy;
      final idle = tester.getRect(plate);
      final rest = center();
      expect(rest.dx, 160);
      await chat();
      await tester.pump(const Duration(milliseconds: 80));
      final expanding = tester.getRect(plate);
      expect(expanding.center, idle.center);
      expect(expanding.width, greaterThan(idle.width));
      expect(tester.getTopLeft(first).dy, messageTop);
      await tester.pump(const Duration(milliseconds: 80));
      expect(center().dy, rest.dy - 4);
      final width = tester.getSize(plate).width;
      await chat(text: 'reply continued');
      expect(tester.getSize(plate).width, width);
      expect(center().dy, rest.dy - 4);
      await tester.pump(const Duration(milliseconds: 200));
      expect(center(), rest);
      final active = tester.getRect(plate);
      expect(active.width, greaterThan(expanding.width));
      expect(active.center, idle.center);
      expect(active.height, idle.height);
      expect(tester.getTopLeft(first).dy, messageTop);
      expect(find.text('星铃'), findsOneWidget);
      expect(find.text('运行中'), findsOneWidget);
      expect(find.byType(SignalActivityIcon), findsNothing);

      Future<void> tiltAfterPause(int direction) async {
        await tester.pump(const Duration(seconds: 3));
        expect(center(), rest);
        await tester.pump(const Duration(seconds: 1));
        await tester.pump(const Duration(milliseconds: 400));
        expect((center().dx - rest.dx) * direction, greaterThan(1));
      }

      await tiltAfterPause(1);
      await tester.pump(const Duration(milliseconds: 450));
      expect(center(), rest);
      await tiltAfterPause(-1);
      await chat(id: 'b');
      expect(center(), rest);
      await tester.pump(const Duration(milliseconds: 160));
      expect(center().dy, lessThan(rest.dy));
      await chat(id: 'b', stopping: true);
      expect(center(), rest);
      await chat();
      await tester.pump(const Duration(milliseconds: 160));
      await chat(peeking: true);
      expect(center(), rest);
      await chat();
      await tester.pump(const Duration(milliseconds: 160));
      await chat(reduced: true);
      expect(center(), rest);
      await tester.pump(const Duration(milliseconds: 160));
      expect(center(), rest);
      for (final notice in [null, '已停止', '错误：timeout']) {
        await chat();
        await tester.pump(const Duration(milliseconds: 160));
        expect(center().dy, lessThan(rest.dy));
        await chat(running: false, notice: notice);
        expect(center(), rest);
      }
      await tester.pump(const Duration(seconds: 5));
      expect(center(), rest);
      await chat(running: false);
      await tester.pumpAndSettle();
      expect(tester.getRect(plate), idle);
      expect(tester.getTopLeft(first).dy, messageTop);
      expect(tester.takeException(), isNull);
    }
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('completion keeps the plate centered until it folds back', (
    tester,
  ) async {
    final completion = Object();
    Future<void> show(bool running) => tester.pumpWidget(
      host(
        Center(
          child: RecoveryStatePanel(
            presentation: ConsolePresentation(
              running ? ConsolePhase.running : ConsolePhase.connected,
            ),
            completionEvent: running ? null : completion,
            onReconnect: () {},
            onStop: () {},
            onOpenWorkspace: () {},
          ),
        ),
      ),
    );
    final plate = find.byKey(const ValueKey('agent-nameplate'));
    await show(true);
    final active = tester.getRect(plate);
    await show(false);
    await tester.pump(const Duration(milliseconds: 80));
    final changing = tester.getRect(plate);
    expect(changing.center, active.center);
    expect(changing.height, active.height);
    await tester.pump(AppMotion.standard);
    final completed = tester.getRect(plate);
    expect(completed.center, changing.center);
    expect(find.text('完成啦'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 1190));
    expect(
      find.byKey(const ValueKey('recovery-state-completed')),
      findsOneWidget,
    );
    await tester.pump(const Duration(milliseconds: 10));
    expect(
      find.byKey(const ValueKey('recovery-state-completed')),
      findsNothing,
    );
    await tester.pump(const Duration(milliseconds: 120));
    final folding = tester.getRect(plate);
    expect(folding.width, lessThan(completed.width));
    expect(folding.height, active.height);
    await tester.pumpAndSettle();
    expect(tester.getSize(plate).width, lessThan(folding.width));
    expect(find.text('星铃'), findsOneWidget);
    expect(find.text('完成啦'), findsNothing);
  });

  testWidgets('activity signal pauses for reduced motion and hidden routes', (
    tester,
  ) async {
    Widget signal({bool reduced = false, bool ticker = true}) => host(
      const SignalActivityIcon(color: Colors.blue),
      reduced: reduced,
      ticker: ticker,
    );
    await tester.pumpWidget(signal());
    await tester.pump(const Duration(milliseconds: 300));
    final state = tester.state(find.byType(SignalActivityIcon));
    final painter = tester
        .widget<CustomPaint>(
          find.byKey(const ValueKey('header-activity-signal')),
        )
        .painter!;
    var paints = 0;
    void repaint() => paints++;
    painter.addListener(repaint);
    await tester.pump(const Duration(milliseconds: 300));
    expect(paints, greaterThan(0));
    await tester.pumpWidget(signal(reduced: true));
    paints = 0;
    await tester.pump(const Duration(seconds: 2));
    expect(paints, 0);
    expect(tester.binding.transientCallbackCount, 0);
    expect(tester.state(find.byType(SignalActivityIcon)), same(state));
    await tester.pumpWidget(signal(ticker: false));
    await tester.pump(const Duration(seconds: 2));
    expect(tester.binding.transientCallbackCount, 0);
    await tester.pumpWidget(signal());
    await tester.pump(const Duration(milliseconds: 300));
    expect(paints, greaterThan(0));
    painter.removeListener(repaint);
    await tester.pumpWidget(const SizedBox.shrink());
    expect(tester.binding.transientCallbackCount, 0);
  });

  testWidgets(
    'all working expressions fit both themes and respect reduced motion',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      for (final width in [320.0, 393.0]) {
        tester.view.physicalSize = Size(width, 700);
        for (final brightness in Brightness.values) {
          for (final scale in [1.0, 2.0]) {
            for (final activity in XinglingState.values.where(
              (s) =>
                  s.index >= XinglingState.running.index &&
                  s.index <= XinglingState.waiting.index,
            )) {
              await tester.pumpWidget(
                host(
                  Padding(
                    padding: const EdgeInsets.all(8),
                    child: ConnectionHeader(
                      session: null,
                      running: true,
                      connected: true,
                      offline: false,
                      uploadingAttachments: false,
                      modelName: null,
                      contextWindow: null,
                      remainingContext: null,
                      notification: RecoveryStatePanel(
                        presentation: const ConsolePresentation(
                          ConsolePhase.running,
                        ),
                        activity: activity,
                        onReconnect: () {},
                        onStop: () {},
                        onOpenWorkspace: () {},
                      ),
                      onReconnect: () {},
                      onOpenSettings: () {},
                      onNewConversation: () {},
                      onOpenSessions: () {},
                      onOpenWorkspace: () {},
                    ),
                  ),
                  brightness: brightness,
                  scale: scale,
                  reduced: true,
                ),
              );
              await tester.pump(const Duration(milliseconds: 300));
              await tester.pump();
              final pill = find.byKey(const ValueKey('session-activity-pill'));
              final rect = tester.getRect(pill);
              expect(rect.center.dx, width / 2);
              expect(rect.height, greaterThanOrEqualTo(48));
              expect(rect.width, lessThanOrEqualTo(160));
              expect(tester.getSemantics(pill).label, '星铃，${activity.label}');
              expect(
                tester
                    .widget<XinglingAvatar>(find.byType(XinglingAvatar))
                    .state,
                activity,
              );
              for (final type in [XinglingAvatar, XinglingIndicator]) {
                expect(
                  find.descendant(
                    of: find.byType(type),
                    matching: find.byType(TweenAnimationBuilder<double>),
                  ),
                  findsNothing,
                );
              }
              expect(tester.takeException(), isNull);
            }
          }
        }
      }
    },
  );

  testWidgets(
    'header capsules fit narrow screens, large text and both palettes',
    (tester) async {
      tester.view.physicalSize = const Size(320, 700);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final semantics = tester.ensureSemantics();
      try {
        for (final brightness in Brightness.values) {
          for (final scale in [1.0, 2.0]) {
            double? height;
            for (final phase in ConsolePhase.values) {
              await tester.pumpWidget(
                host(
                  Padding(
                    padding: const EdgeInsets.all(8),
                    child: ConnectionHeader(
                      presentation: ConsolePresentation(phase),
                      session: null,
                      running: phase == ConsolePhase.running,
                      connected: true,
                      offline: false,
                      uploadingAttachments: false,
                      modelName: null,
                      contextWindow: null,
                      remainingContext: null,
                      notification: panel(phase),
                      onReconnect: () {},
                      onOpenSettings: () {},
                      onNewConversation: () {},
                      onOpenSessions: () {},
                      onOpenWorkspace: () {},
                    ),
                  ),
                  brightness: brightness,
                  scale: scale,
                  reduced: true,
                ),
              );
              await tester.pump();
              expect(
                tester.takeException(),
                isNull,
                reason: '$phase/$scale/$brightness',
              );
              final status = find.byKey(
                const ValueKey('session-activity-pill'),
              );
              final avatar = tester.getRect(find.byType(XinglingAvatar));
              expect(avatar.size, const Size.square(48));
              expect(avatar.center.dx, 160);
              expect(avatar.top, 8);
              final plate = tester.getRect(
                find.byKey(const ValueKey('agent-nameplate')),
              );
              height ??= plate.height;
              expect(plate.height, height);
              expect(plate.center.dx, avatar.center.dx);
              expect(plate.top, avatar.bottom - 8);
              expect(find.text('星铃'), findsOneWidget);
              final notice = find.byKey(
                ValueKey('recovery-state-${phase.name}'),
              );
              final visible = status.evaluate().isNotEmpty ? status : notice;
              if (visible.evaluate().isNotEmpty) {
                expect(
                  tester.getSize(visible).width,
                  inInclusiveRange(48, 160),
                );
                expect(
                  tester.getSize(visible).height,
                  greaterThanOrEqualTo(48),
                );
                expect(tester.getSemantics(visible).label, isNotEmpty);
              }
              for (final key in [
                'session-menu-surface',
                'session-actions-surface',
              ]) {
                final button = tester.getRect(find.byKey(ValueKey(key)));
                expect(button.overlaps(avatar), isFalse);
                expect(button.top, avatar.top);
              }
              expect(find.byType(SignalCompletionIcon), findsNothing);
            }
          }
        }
        await tester.pumpWidget(const SizedBox.shrink());
      } finally {
        semantics.dispose();
      }
    },
  );

  testWidgets('active states retain a compact plate and full touch target', (
    tester,
  ) async {
    var opened = 0;
    Size? previous;
    for (final phase in [ConsolePhase.running, ConsolePhase.uploading]) {
      await tester.pumpWidget(
        host(panel(phase, onOpenWorkspace: () => opened++), reduced: true),
      );
      final pill = find.byKey(const ValueKey('session-activity-pill'));
      final glass = find.byKey(const ValueKey('agent-nameplate'));
      final size = tester.getSize(glass);
      expect(
        tester.widget<ChatGlass>(glass).material,
        ChatGlassMaterial.clearRimReducedBlur,
      );
      expect(size.height, lessThan(48));
      expect(size.width, lessThan(120));
      expect(tester.getSize(pill).height, greaterThanOrEqualTo(48));
      expect(tester.getSemantics(pill).hint, '查看工作区');
      if (previous != null) expect(size.width, previous.width);
      previous = size;
      await tester.tapAt(tester.getTopLeft(pill) + const Offset(20, 2));
      await tester.pump();
    }
    expect(opened, 2);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('reconnect countdown updates without replaying a state fade', (
    tester,
  ) async {
    await tester.pumpWidget(
      host(
        RecoveryStatePanel(
          presentation: const ConsolePresentation(ConsolePhase.offline),
          reconnectSnapshot: RemoteConnectionSnapshot(
            phase: RemoteConnectionPhase.retrying,
            attempt: 1,
            nextRetryAt: DateTime.now().add(const Duration(seconds: 5)),
          ),
          onReconnect: () {},
          onStop: () {},
          onOpenWorkspace: () {},
        ),
      ),
    );
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('重连 · 4 秒后'), findsOneWidget);
    final switcher = find.descendant(
      of: find.byKey(const ValueKey('recovery-state-panel')),
      matching: find.byType(AnimatedSwitcher),
    );
    expect(
      find.descendant(of: switcher, matching: find.byType(FadeTransition)),
      findsOneWidget,
    );
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
