import 'dart:ui' show Tristate;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:cc_remote/main.dart';
import 'package:cc_remote/data/permission_mode.dart';
import 'package:cc_remote/data/remote_models.dart';
import 'package:cc_remote/session_interaction.dart';

void main() {
  test(
    'missing Codex modes use full access and explicit limits are retained',
    () {
      expect(
        CodexSandboxMode.fromWire(null),
        CodexSandboxMode.dangerFullAccess,
      );
      expect(CodexSandboxMode.fromWire('read-only'), CodexSandboxMode.readOnly);
      expect(CodexSandboxMode.fromWire('unknown'), CodexSandboxMode.readOnly);
      expect(CodexSandboxMode.listFromWire([]), [CodexSandboxMode.readOnly]);
      expect(
        const QueuedPrompt(sessionId: 's', text: 'hello').codexSandboxMode,
        CodexSandboxMode.dangerFullAccess,
      );
      final snapshot = RemoteTranscriptSnapshot.tryParse({
        'version': 1,
        'revision': 1,
        'messages': [],
      });
      expect(snapshot?.codexSandboxMode, CodexSandboxMode.dangerFullAccess);
    },
  );

  testWidgets(
    'Codex confirmation persists scope and cancel preserves selection',
    (tester) async {
      CodexSandboxMode? selected;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showCodexSandboxModePicker(
                  context,
                  selected: CodexSandboxMode.readOnly,
                  onSelected: (value) => selected = value,
                ),
                child: const Text('打开沙箱'),
              ),
            ),
          ),
        ),
      );
      Future<void> openFullAccess() async {
        final full = find.byKey(
          const ValueKey('codex-sandbox-danger-full-access'),
        );
        await tester.ensureVisible(full);
        await tester.pumpAndSettle();
        await tester.tap(full);
        await tester.pumpAndSettle();
      }

      await tester.tap(find.text('打开沙箱'));
      await tester.pumpAndSettle();
      final original = tester.element(find.byType(AppSheetSurface));
      await openFullAccess();
      expect(find.text('当前对话使用完全访问'), findsOneWidget);
      expect(find.text('当前对话后续消息沿用'), findsOneWidget);
      expect(tester.element(find.byType(AppSheetSurface)), same(original));
      expect(find.byType(AppDialog), findsNothing);
      await tester.tap(find.byTooltip('返回选项'));
      await tester.pumpAndSettle();
      await openFullAccess();
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(selected, isNull);
      expect(find.text('Codex 沙箱模式'), findsOneWidget);
      await openFullAccess();
      final button = find.byKey(const ValueKey('conversation-picker-hold'));
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(selected, isNull);
      final early = await tester.startGesture(tester.getCenter(button));
      await tester.pump(const Duration(milliseconds: 450));
      await early.up();
      await tester.pumpAndSettle();
      expect(selected, isNull);
      final full = await tester.startGesture(tester.getCenter(button));
      await tester.pump(const Duration(milliseconds: 899));
      expect(selected, isNull);
      await tester.pump(const Duration(milliseconds: 1));
      await full.up();
      await tester.pumpAndSettle();
      expect(selected, CodexSandboxMode.dangerFullAccess);
    },
  );

  for (final activation in ['Enter', 'Space', 'semantics']) {
    testWidgets(
      'danger confirmation supports $activation with reduced motion',
      (tester) async {
        tester.view.physicalSize = const Size(320, 480);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        var commits = 0;
        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData.dark(),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(
                textScaler: const TextScaler.linear(1.6),
                disableAnimations: true,
                highContrast: true,
              ),
              child: child!,
            ),
            home: Scaffold(
              body: Builder(
                builder: (context) => TextButton(
                  onPressed: () => showCodexSandboxModePicker(
                    context,
                    selected: CodexSandboxMode.readOnly,
                    onSelected: (mode) {
                      expect(mode, CodexSandboxMode.dangerFullAccess);
                      commits++;
                    },
                  ),
                  child: const Text('打开'),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('打开'));
        await tester.pumpAndSettle();
        final full = find.byKey(
          const ValueKey('codex-sandbox-danger-full-access'),
        );
        await tester.ensureVisible(full);
        await tester.tap(full);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(tester.hasRunningAnimations, isFalse);
        final hold = find.byKey(const ValueKey('conversation-picker-hold'));
        await tester.ensureVisible(hold);
        await tester.tap(hold);
        await tester.pumpAndSettle();
        expect(commits, 0);
        if (activation == 'semantics') {
          tester.semantics.tap(find.semantics.byLabel('按住使用完全访问'));
        } else {
          await tester.sendKeyEvent(LogicalKeyboardKey.tab);
          await tester.pump();
          await tester.sendKeyEvent(LogicalKeyboardKey.tab);
          await tester.pump();
          await tester.sendKeyEvent(
            activation == 'Enter'
                ? LogicalKeyboardKey.enter
                : LogicalKeyboardKey.space,
          );
        }
        await tester.pumpAndSettle();
        expect(commits, 1);
        expect(tester.takeException(), isNull);
      },
    );
  }

  test('Codex prompt payload defaults to full access', () {
    final payload = buildPromptMessage(
      promptId: 'prompt',
      text: 'inspect',
      attachmentIds: const [],
      sessionId: 'session',
    );
    expect(payload['sandboxMode'], 'danger-full-access');
  });

  for (final brightness in Brightness.values) {
    testWidgets('sandbox sheet fits short screen in $brightness', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(320, 480);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(brightness: brightness),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: const TextScaler.linear(1.6)),
            child: child!,
          ),
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () {
                  showCodexSandboxModePicker(
                    context,
                    selected: CodexSandboxMode.dangerFullAccess,
                    onSelected: (_) {},
                  );
                },
                child: const Text('打开'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('打开'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      final current = find.byKey(
        const ValueKey('codex-sandbox-danger-full-access'),
      );
      expect(current.hitTestable(), findsOneWidget);
      expect(
        tester.getSemantics(current).flagsCollection.isSelected,
        Tristate.isTrue,
      );
      expect(find.byTooltip('关闭选择器').hitTestable(), findsOneWidget);
      await tester.tap(find.byTooltip('关闭选择器'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  }
}
