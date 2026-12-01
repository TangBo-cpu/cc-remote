import 'package:cc_remote/chat_surfaces.dart';
import 'package:cc_remote/data/websocket_client.dart';
import 'package:cc_remote/main.dart';
import 'package:cc_remote/signal_console_theme.dart';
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
                if (scale == 1) {
                  final capsule = tester.getRect(
                    find.descendant(
                      of: visible,
                      matching: find.byType(ChatGlass),
                    ),
                  );
                  for (final key in [
                    'session-menu-surface',
                    'session-actions-surface',
                  ]) {
                    final neighbor = tester.getRect(
                      find.descendant(
                        of: find.byKey(ValueKey(key)),
                        matching: find.byType(ChatGlass),
                      ),
                    );
                    expect(capsule.top, closeTo(neighbor.top, 0.01));
                    expect(capsule.bottom, closeTo(neighbor.bottom, 0.01));
                  }
                }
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

  testWidgets('active states retain workspace action and fixed glass width', (
    tester,
  ) async {
    var opened = 0;
    Size? previous;
    for (final phase in [
      ConsolePhase.running,
      ConsolePhase.awaitingPermission,
      ConsolePhase.uploading,
    ]) {
      await tester.pumpWidget(
        host(panel(phase, onOpenWorkspace: () => opened++), reduced: true),
      );
      final pill = find.byKey(const ValueKey('session-activity-pill'));
      final glass = find.descendant(of: pill, matching: find.byType(ChatGlass));
      final size = tester.getSize(glass);
      if (previous != null) expect(size.width, previous.width);
      previous = size;
      await tester.tapAt(tester.getTopLeft(pill) + const Offset(20, 2));
      await tester.pump();
    }
    expect(opened, 3);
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
