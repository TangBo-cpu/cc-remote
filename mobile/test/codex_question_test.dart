import 'dart:convert';

import 'package:cc_remote/codex_question_card.dart';
import 'package:cc_remote/data/api_client.dart';
import 'package:cc_remote/data/websocket_client.dart';
import 'package:cc_remote/signal_console_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

import 'session_mutation_test.dart' show boot, catalog;
import 'websocket_client_test.dart' show FakeWebSocketChannel;

const question = {
  'type': 'codex_question',
  'engine': 'codex',
  'sessionId': 'b',
  'runId': 'run-b',
  'questionId': 'q1',
  'questions': [
    {
      'title': '这两份文件核对后要怎么处理？',
      'options': [
        {'label': '确认后直接发送'},
        {'label': '只暂存，留给我检查'},
      ],
    },
  ],
};

void main() {
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  testWidgets(
    'a running question follows its session and answers immediately',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final channel = FakeWebSocketChannel();
      final dynamic state = await boot(
        tester,
        RemoteApiClient(),
        wsClient: RemoteWebSocketClient(connect: (_) => channel),
      );
      state.connectWs(state.session);
      await tester.pump();
      void receive(Map<String, Object?> data) =>
          channel.incoming.add(jsonEncode(data));
      void activate(String id) {
        receive({
          'type': 'catalog',
          ...catalog(id),
          'sessions': [
            for (final name in ['a', 'b'])
              {
                'id': name,
                'title': name,
                'engine': 'codex',
                'projectId': 'project',
                'running': true,
              },
          ],
        });
        receive({
          'type': 'status',
          'authenticated': true,
          'sessionId': id,
          'runId': 'run-$id',
          'running': true,
        });
      }

      activate('a');
      receive(question);
      await tester.pump();
      expect(find.byType(CodexQuestionCard), findsNothing);
      activate('b');
      receive({
        'type': 'transcript_snapshot',
        'version': 1,
        'revision': 1,
        'sessionId': 'b',
        'runId': 'run-b',
        'running': true,
        'messages': [
          {'role': 'user', 'text': '请核对文件'},
          {
            'role': 'assistant',
            'messageId': 'q1',
            'phase': 'final_answer',
            'text': '问题原文',
          },
        ],
      });
      await tester.pump();
      state.promptController.text = '还没写完的草稿';
      await tester.pump();
      expect(find.byType(CodexQuestionCard), findsOneWidget);
      expect(find.bySemanticsLabel(RegExp('星铃提问')), findsOneWidget);
      expect(find.text('问题原文', findRichText: true), findsNothing);
      expect(
        tester
            .widget<FilledButton>(find.widgetWithText(FilledButton, '发送回答'))
            .onPressed,
        isNull,
      );
      await tester.tap(find.text('只暂存，留给我检查'));
      await tester.pump();
      await tester.tap(find.byTooltip('收起提问'));
      await tester.pump();
      expect(find.text('还没写完的草稿'), findsOneWidget);
      expect(find.text('等你回答'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('session-activity-pill')));
      await tester.pump();
      expect(find.text('发送回答'), findsOneWidget);
      await tester.tap(find.byTooltip('收起提问'));
      await tester.pump();
      await tester.tap(find.text('回答星铃'));
      await tester.pump();
      receive(question);
      await tester.pump();
      final before = channel.sent.length;
      await tester.tap(find.text('发送回答'));
      await tester.tap(find.text('发送回答'));
      await tester.pump();
      expect(channel.sent.length, before + 1);
      expect(jsonDecode(channel.sent.last as String), {
        'type': 'codex_answer',
        'sessionId': 'b',
        'runId': 'run-b',
        'questionId': 'q1',
        'answers': ['只暂存，留给我检查'],
      });
      expect(state.queuedPrompt, isNull);
      expect(find.text('发送中…'), findsOneWidget);
      void result(String status, {String run = 'run-b'}) => receive({
        'type': 'codex_question_result',
        'sessionId': 'b',
        'runId': run,
        'questionId': 'q1',
        'status': status,
      });
      result('expired', run: 'stale');
      result('failed');
      await tester.pump();
      expect(find.text('回答发送失败，请重试'), findsOneWidget);
      await tester.enterText(find.byType(TextField), '等我检查后再发');
      await tester.pump();
      await tester.tap(find.text('发送回答'));
      await tester.pump();
      expect(jsonDecode(channel.sent.last as String)['answers'], ['等我检查后再发']);
      result('answered');
      await tester.pump();
      expect(find.byType(CodexQuestionCard), findsNothing);
      expect(state.running, isTrue);
      expect(state.promptController.text, '还没写完的草稿');
      receive({...question, 'questionId': 'q2'});
      await tester.pump();
      expect(find.byType(CodexQuestionCard), findsOneWidget);
      receive({
        'type': 'done',
        'sessionId': 'b',
        'runId': 'run-b',
        'exitCode': 0,
      });
      await tester.pump();
      expect(find.byType(CodexQuestionCard), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    },
  );

  testWidgets(
    'long choices scroll between the controls on a narrow phone with large type',
    (tester) async {
      tester.view.physicalSize = const Size(320, 680);
      tester.view.devicePixelRatio = 1;
      tester.view.viewInsets = const FakeViewPadding(bottom: 310);
      addTearDown(tester.view.reset);
      final request = CodexQuestion.parse(
        (session: 'a', run: 'r', id: 'q'),
        [
          {
            'title': '选择要发送的文件',
            'options': [
              for (var i = 1; i <= 8; i++)
                {'label': '文件 $i', 'description': '已核对的文件'},
            ],
          },
          {'title': '发给谁？', 'options': []},
        ],
      )!;
      List<String>? sent;
      await tester.pumpWidget(
        MaterialApp(
          theme: buildSignalConsoleTheme(),
          home: Scaffold(
            body: Builder(
              builder: (context) => MediaQuery(
                data: MediaQuery.of(context).copyWith(
                  textScaler: const TextScaler.linear(1.6),
                  disableAnimations: true,
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: Align(
                    alignment: Alignment.bottomCenter,
                    child: CodexQuestionCard(
                      question: request,
                      onAnswer: (answers) => sent = answers,
                      composer: const SizedBox.shrink(),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      final next = find.byTooltip('下一题');
      final collapse = find.byTooltip('收起提问');
      final bottom = tester.getRect(next);
      final top = tester.getRect(collapse);
      expect(find.text('文件 8').hitTestable(), findsNothing);
      await tester.ensureVisible(find.text('文件 8'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('文件 8'));
      await tester.pump();
      expect(tester.getRect(next), bottom);
      expect(tester.getRect(collapse), top);
      expect(sent, isNull);
      await tester.tap(next);
      await tester.pump();
      expect(tester.getSize(find.text('2 / 2')).height, lessThan(48));
      await tester.enterText(find.byType(TextField), '先发给我');
      await tester.pump();
      await tester.tap(find.byTooltip('发送回答'));
      await tester.pump();
      expect(sent, ['文件 8', '先发给我']);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'multi-part input preserves values and masks secret answers on a small phone',
    (tester) async {
      tester.view.physicalSize = const Size(320, 680);
      tester.view.devicePixelRatio = 1;
      tester.view.viewInsets = const FakeViewPadding(bottom: 290);
      addTearDown(tester.view.reset);
      List<String>? sent;
      final request = CodexQuestion.parse(
        (session: 'a', run: 'r', id: 'q'),
        [
          {
            'title': '用什么配色？',
            'options': [
              {'label': '蓝色', 'description': '深色背景'},
            ],
          },
          {'title': '请输入保密回答', 'isSecret': true, 'options': []},
        ],
      )!;
      await tester.pumpWidget(
        MaterialApp(
          theme: buildSignalConsoleTheme(Brightness.dark),
          home: Scaffold(
            body: Align(
              alignment: Alignment.bottomCenter,
              child: CodexQuestionCard(
                question: request,
                onAnswer: (answers) => sent = answers,
                composer: const SizedBox.shrink(),
              ),
            ),
          ),
        ),
      );
      Future<void> tap(String label) async {
        await tester.ensureVisible(find.text(label));
        await tester.pump();
        await tester.tap(find.text(label));
        await tester.pump();
      }

      await tester.enterText(find.byType(TextField), '紫色');
      await tap('蓝色');
      expect(find.text('紫色'), findsNothing);
      await tap('下一题');
      expect(
        tester.widget<TextField>(find.byType(TextField)).obscureText,
        isTrue,
      );
      await tester.enterText(find.byType(TextField), 'secret');
      await tap('上一题');
      await tap('下一题');
      await tap('发送回答');
      expect(sent, ['蓝色', 'secret']);
      expect(tester.takeException(), isNull);
    },
  );
}
