import 'dart:async';

import 'package:cc_remote/attachments.dart';
import 'package:cc_remote/data/remote_models.dart';
import 'package:cc_remote/main.dart';
import 'package:cc_remote/model_preference.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  testWidgets('copy confirms only after a successful clipboard write', (
    tester,
  ) async {
    final copied = <String>[];
    var fail = true;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          if (fail) throw PlatformException(code: 'clipboard');
          copied.add((call.arguments as Map)['text'] as String);
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    const text = '**完整回复**\n\n```dart\nprint(1);\n```';
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MessageBlock(message: TranscriptMessage.assistant(text)),
        ),
      ),
    );
    await tester.tap(find.byKey(const ValueKey('assistant-copy')));
    await tester.pump();
    expect(find.text('复制失败，请重试'), findsOneWidget);
    expect(find.byTooltip('已复制'), findsNothing);
    fail = false;
    await tester.tap(find.byKey(const ValueKey('assistant-copy')));
    await tester.pump();
    expect(copied, [text]);
    expect(find.byTooltip('已复制'), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
    expect(find.byTooltip('复制回复'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'one footer follows the whole reply and stays out of process and streaming',
    (tester) async {
      const text =
          '[一](https://one.example.com)\n\n::visualize{path="/tmp/chart.html"}\n\n[二](https://two.example.com)';
      Future<void> pump({bool secondary = false, bool streaming = false}) =>
          tester.pumpWidget(
            MaterialApp(
              home: Scaffold(
                body: SingleChildScrollView(
                  child: MessageBlock(
                    message: TranscriptMessage.assistant(text),
                    secondary: secondary,
                    isStreaming: streaming,
                  ),
                ),
              ),
            ),
          );
      await pump();
      expect(
        find.byKey(const ValueKey('assistant-reply-actions')),
        findsOneWidget,
      );
      expect(find.text('2 个来源'), findsOneWidget);
      await pump(secondary: true);
      expect(
        find.byKey(const ValueKey('assistant-reply-actions')),
        findsNothing,
      );
      await pump(streaming: true);
      expect(
        find.byKey(const ValueKey('assistant-reply-actions')),
        findsNothing,
      );
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  Future<dynamic> start(WidgetTester tester, _DelayedModelStore store) async {
    await tester.pumpWidget(
      CcRemoteApp(
        enableCamera: false,
        demoMode: true,
        modelPreferenceStore: store,
      ),
    );
    await tester.pumpAndSettle();
    final dynamic state = tester.state(find.byType(DemoShell));
    await state.connectDemoDevice();
    await tester.pumpAndSettle();
    state.messages.clear();
    return state;
  }

  Future<void> finish(WidgetTester tester, dynamic state) async {
    await state.lastTranscriptWrite;
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  }

  testWidgets(
    'retry resends the original attachments once and preserves a newer draft',
    (tester) async {
      final store = _DelayedModelStore();
      final dynamic state = await start(tester, store);
      const attachment = RemoteAttachment(
        id: 'image-1',
        name: 'image.png',
        mimeType: 'image/png',
        size: 4,
      );
      final reply = TranscriptMessage.assistant('第一次回复');
      state.messages.addAll([
        TranscriptMessage.user('原提问', attachments: [attachment]),
        reply,
      ]);
      state.promptController.text = '下一条草稿';
      final Future<void> first = state.sendPrompt(retryReply: reply);
      final Future<void> second = state.sendPrompt(retryReply: reply);
      state.promptController.text = '更新后的草稿';
      store.loaded.complete(ClaudeModelPreference.followComputer);
      await tester.pump();
      await Future.wait([first, second]);
      final users = (state.messages as List<TranscriptMessage>)
          .where((m) => m.role == MessageRole.user)
          .toList();
      expect(users, hasLength(2));
      expect(users.last.text, '原提问');
      expect(users.last.attachments.single.id, 'image-1');
      expect(state.promptController.text, '更新后的草稿');
      await finish(tester, state);
    },
  );

  testWidgets('retry cannot follow a session switch or target an older reply', (
    tester,
  ) async {
    final store = _DelayedModelStore();
    final dynamic state = await start(tester, store);
    final oldReply = TranscriptMessage.assistant('旧回复');
    final reply = TranscriptMessage.assistant('当前回复');
    state.messages.addAll([
      TranscriptMessage.user('旧问题'),
      oldReply,
      TranscriptMessage.user('当前问题'),
      reply,
    ]);
    await state.sendPrompt(retryReply: oldReply);
    expect(state.preparingPrompt, isFalse);
    final Future<void> sending = state.sendPrompt(retryReply: reply);
    state.changeActiveSession('other-session');
    state.promptController.text = '另一会话草稿';
    store.loaded.complete(ClaudeModelPreference.followComputer);
    await tester.pump();
    await sending;
    expect(
      (state.messages as List<TranscriptMessage>).where(
        (m) => m.role == MessageRole.user,
      ),
      hasLength(2),
    );
    expect(state.promptController.text, '另一会话草稿');
    await finish(tester, state);
  });

  testWidgets(
    'failure before any reply resends once and retains attachments and draft',
    (tester) async {
      final store = _DelayedModelStore();
      final dynamic state = await start(tester, store);
      const attachment = RemoteAttachment(
        id: 'image-1',
        name: 'image.png',
        mimeType: 'image/png',
        size: 4,
      );
      final failure = TranscriptMessage.system('错误：连接超时');
      state.messages.addAll([
        TranscriptMessage.user('原提问', attachments: [attachment]),
        failure,
      ]);
      state.promptController.text = '保留草稿';
      state.running = true;
      await state.sendPrompt(retryReply: failure);
      expect(state.preparingPrompt, isFalse);
      state.running = false;
      final Future<void> first = state.sendPrompt(retryReply: failure);
      final Future<void> second = state.sendPrompt(retryReply: failure);
      store.loaded.complete(ClaudeModelPreference.followComputer);
      await tester.pump();
      await Future.wait([first, second]);
      final users = (state.messages as List<TranscriptMessage>)
          .where((m) => m.role == MessageRole.user)
          .toList();
      expect(users, hasLength(2));
      expect(users.last.text, '原提问');
      expect(users.last.attachments.single, same(attachment));
      expect(state.promptController.text, '保留草稿');
      expect(state.messages, contains(failure));
      await finish(tester, state);
    },
  );

  testWidgets(
    'transcript routes retry to the latest reply and disables it offline',
    (tester) async {
      final first = TranscriptMessage.assistant('旧回复');
      final last = TranscriptMessage.assistant('当前回复');
      TranscriptMessage? retried;
      Future<void> pump(bool connected) => tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: TranscriptView(
              messages: [
                TranscriptMessage.user('旧问题'),
                first,
                TranscriptMessage.user('当前问题'),
                last,
              ],
              pendingPermissions: const [],
              respondingPermissionIds: const {},
              connected: connected,
              onFillPrompt: (_) {},
              onReconnect: () {},
              onPermissionAllow: (_) {},
              onPermissionDeny: (_) {},
              onRetryReply: (reply) async {
                retried = reply;
              },
            ),
          ),
        ),
      );
      await pump(true);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('assistant-retry')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('assistant-retry')));
      expect(retried, same(last));
      await pump(false);
      expect(
        tester
            .widget<IconButton>(find.byKey(const ValueKey('assistant-retry')))
            .onPressed,
        isNull,
      );
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}

class _DelayedModelStore extends ClaudeModelPreferenceStore {
  final loaded = Completer<ClaudeModelPreference>();
  @override
  Future<ClaudeModelPreference> load() => loaded.future;
}
