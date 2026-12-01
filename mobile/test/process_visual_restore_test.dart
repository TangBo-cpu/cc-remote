import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:phosphor_icons/phosphor_icons.dart';
import 'package:cc_remote/activity_disclosure.dart';
import 'package:cc_remote/main.dart';
import 'package:cc_remote/data/remote_models.dart';
import 'package:cc_remote/noto_icon.dart';
import 'package:cc_remote/signal_console_theme.dart';

TranscriptMessage tool(ActivityState state) => TranscriptMessage.activity(
  '读取文件',
  id: 'read',
  kind: ActivityKind.tool,
  state: state,
  tool: 'Read',
  detail: 'README.md',
);

TranscriptMessage thinking() => TranscriptMessage.activity(
  '思考中',
  id: 'thinking',
  kind: ActivityKind.thinking,
  state: ActivityState.running,
);

Widget host(Widget child, {bool reduceMotion = false, double scale = 1}) =>
    MaterialApp(
      theme: buildSignalConsoleTheme(),
      builder: (context, navigator) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
          disableAnimations: reduceMotion,
          textScaler: TextScaler.linear(scale),
        ),
        child: navigator!,
      ),
      home: Scaffold(body: SizedBox(width: 320, child: child)),
    );

Widget turn({required bool running}) => TranscriptView(
  messages: [
    TranscriptMessage.user('检查项目'),
    tool(ActivityState.done),
    if (running) thinking() else TranscriptMessage.assistant('检查完成'),
  ],
  session: null,
  activeSessionId: null,
  runStartedAt: null,
  running: running,
  connected: true,
  offline: false,
  pendingPermissions: const [],
  respondingPermissionIds: const {},
  onFillPrompt: (_) {},
  onPermissionAllow: (_) {},
  onPermissionDeny: (_) {},
  onReconnect: () {},
);

void main() {
  testWidgets('running tools show their detail without a card or sheet', (
    tester,
  ) async {
    await tester.pumpWidget(
      host(ActivityTimelineCard(activities: [tool(ActivityState.running)])),
    );
    expect(
      find.byKey(const ValueKey('activity-timeline-surface')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey('activity-step-toggle-read')),
      findsOneWidget,
    );
    expect(find.byType(ActivityIconBadge), findsWidgets);
    expect(
      find.descendant(
        of: find.byType(ActivityTimelineCard),
        matching: find.byType(NotoIcon),
      ),
      findsNothing,
    );
    expect(find.byKey(const ValueKey('activity-micro-glass-pill')), findsOneWidget);
    expect(find.byType(ThinkingOrbIcon), findsWidgets);
    expect(find.byKey(const ValueKey('activity-detail-read')), findsOneWidget);
    expect(find.byKey(const ValueKey('tool-activity-sheet')), findsNothing);
    final materials = tester.widgetList<Material>(
      find.descendant(
        of: find.byType(ActivityTimelineCard),
        matching: find.byType(Material),
      ),
    );
    expect(
      materials.every((material) => material.color == Colors.transparent),
      isTrue,
    );
    expect(materials.every((material) => material.shape == null), isTrue);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('live thinking remains animated outside collapsed tool history', (
    tester,
  ) async {
    await tester.pumpWidget(host(turn(running: true)));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(find.byKey(const ValueKey('activity-process-toggle')));
    await tester.pump(const Duration(milliseconds: 220));
    final icon = find.byKey(const ValueKey('thinking-icon'));
    expect(icon, findsOneWidget);
    final before = tester.widget<CustomPaint>(icon).painter!;
    await tester.pump(const Duration(milliseconds: 250));
    final after = tester.widget<CustomPaint>(icon).painter!;
    expect(after.shouldRepaint(before), isTrue);
    expect(find.byKey(const ValueKey('thinking-elapsed')), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('completed history defaults to folded beside the final reply', (
    tester,
  ) async {
    await tester.pumpWidget(host(turn(running: false), reduceMotion: true));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('process-history-surface')), findsNothing);
    expect(find.byType(ActivityIconBadge), findsWidgets);
    expect(find.text('检查完成'), findsOneWidget);
    expect(find.byKey(const ValueKey('activity-detail-read')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('activity-process-toggle')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('activity-detail-read')), findsOneWidget);
    expect(find.byKey(const ValueKey('tool-activity-sheet')), findsNothing);
  });

  testWidgets('tool badges use Phosphor duotone icons without solid boxes in both themes', (
    tester,
  ) async {
    for (final brightness in Brightness.values) {
      final palette = brightness == Brightness.light
          ? AppPalette.light
          : AppPalette.dark;
      for (final (name, icon, color) in [
        ('Read', PhosphorIconsDuotone.fileText, palette.link),
        ('Edit', PhosphorIconsDuotone.pencilSimpleLine, palette.success),
        ('Bash', PhosphorIconsDuotone.terminalWindow, palette.activityShell),
        ('Shell', PhosphorIconsDuotone.terminalWindow, palette.activityShell),
        ('Grep', PhosphorIconsDuotone.magnifyingGlass, palette.activitySearch),
        ('Skill', PhosphorIconsDuotone.puzzlePiece, palette.activitySkill),
        ('Task', PhosphorIconsDuotone.squaresFour, palette.iconAccent),
        ('custom_tool', PhosphorIconsDuotone.wrench, palette.iconAccent),
      ]) {
        await tester.pumpWidget(
          MaterialApp(
            theme: buildSignalConsoleTheme(brightness),
            home: Scaffold(
              body: Center(
                child: Builder(
                  builder: (context) => buildActivityIcon(
                    TranscriptMessage.activity(
                      name,
                      id: name,
                      kind: ActivityKind.tool,
                      state: ActivityState.done,
                      tool: name,
                    ),
                    context,
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byType(NotoIcon), findsNothing);
        expect(
          tester.getSize(find.byType(ActivityIconBadge)),
          const Size(22, 22),
        );
        final glyph = tester.widget<PhosphorIcon>(find.byType(PhosphorIcon));
        expect(glyph.icon, icon);
        expect(glyph.color, color);
        expect(glyph.size, 16.0);
        expect(color.r == color.g && color.g == color.b, isFalse);
        expect(
          find.descendant(
            of: find.byType(ActivityIconBadge),
            matching: find.byType(Container),
          ),
          findsNothing,
        );
        final foregroundLuminance = color.computeLuminance();
        final backgroundLuminance = palette.paper.computeLuminance();
        final contrast = foregroundLuminance > backgroundLuminance
            ? (foregroundLuminance + 0.05) / (backgroundLuminance + 0.05)
            : (backgroundLuminance + 0.05) / (foregroundLuminance + 0.05);
        expect(contrast, greaterThanOrEqualTo(3));
        expect(tester.takeException(), isNull);
      }
    }
  });

  testWidgets('process entry uses micro-glass pill with duotone sparkle glyph', (
    tester,
  ) async {
    for (final brightness in Brightness.values) {
      await tester.pumpWidget(
        MaterialApp(
          theme: buildSignalConsoleTheme(brightness),
          home: Scaffold(
            body: ActivityTimelineCard(
              activities: [tool(ActivityState.done)],
              expanded: false,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final palette = brightness == Brightness.light
          ? AppPalette.light
          : AppPalette.dark;
      expect(
        find.byKey(const ValueKey('activity-micro-glass-pill')),
        findsOneWidget,
      );
      final badge = find.byType(ActivityIconBadge);
      expect(
        tester.widget<ActivityIconBadge>(badge).color,
        palette.activityThinking,
      );
      final glyph = tester.widget<PhosphorIcon>(
        find.descendant(of: badge, matching: find.byType(PhosphorIcon)),
      );
      expect(glyph.icon, PhosphorIconsDuotone.sparkle);
      expect(glyph.color, palette.activityThinking);
    }
  });

  testWidgets(
    'completed process pill stays normal even if a tool step failed',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: buildSignalConsoleTheme(Brightness.light),
          home: Scaffold(
            body: ActivityTimelineCard(
              activities: [
                tool(ActivityState.error),
                TranscriptMessage.activity(
                  '运行测试',
                  id: 'test-pass',
                  kind: ActivityKind.tool,
                  state: ActivityState.done,
                  tool: 'Bash',
                  detail: 'flutter test',
                ),
              ],
              running: false,
              expanded: false,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final badge = find.byType(ActivityIconBadge);
      expect(
        tester.widget<ActivityIconBadge>(badge).color,
        AppPalette.light.activityThinking,
      );
      final glyph = tester.widget<PhosphorIcon>(
        find.descendant(of: badge, matching: find.byType(PhosphorIcon)),
      );
      expect(glyph.icon, PhosphorIconsDuotone.sparkle);
      expect(glyph.color, AppPalette.light.activityThinking);
    },
  );

  testWidgets('compact status follows the title without a wide empty column', (
    tester,
  ) async {
    for (final scale in [1.0, 2.0]) {
      await tester.pumpWidget(
        host(
          ActivityStatusRow(
            title: '读取',
            statusText: '已完成',
            compact: true,
            expanded: false,
            onTap: () {},
          ),
          scale: scale,
        ),
      );
      final title = tester.getRect(find.text('读取'));
      final status = tester.getRect(find.text('已完成'));
      expect(status.left - title.right, inInclusiveRange(24, 28));
      expect(
        tester.getSize(find.byType(InkWell)).height,
        greaterThanOrEqualTo(32),
      );
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets(
    'reduced motion keeps a static thinking icon and readable elapsed time',
    (tester) async {
      await tester.pumpWidget(
        host(
          ThinkingHistoryBlock(message: thinking(), initialElapsedSeconds: 12),
          reduceMotion: true,
          scale: 2,
        ),
      );
      final icon = find.byKey(const ValueKey('thinking-icon'));
      expect(icon, findsOneWidget);
      final before = tester.widget<CustomPaint>(icon).painter!;
      await tester.pump(const Duration(seconds: 1));
      final after = tester.widget<CustomPaint>(icon).painter!;
      expect(after.shouldRepaint(before), isFalse);
      expect(find.byType(ShaderMask), findsNothing);
      expect(find.textContaining('本轮已运行 13 秒'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );
}
