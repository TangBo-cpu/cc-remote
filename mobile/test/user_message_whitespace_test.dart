import 'package:cc_remote/attachments.dart';
import 'package:cc_remote/data/remote_models.dart';
import 'package:cc_remote/main.dart';
import 'package:cc_remote/signal_console_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final (name, text, attachments) in [
    ('plain', '复制这条已发送的消息', const <RemoteAttachment>[]),
    (
      'with attachments',
      '\r\n \r\n  中文 **原样** 😀\n\n    第二行\r\n \r\n',
      const [
        RemoteAttachment(
          id: 'document',
          name: 'notes.txt',
          mimeType: 'text/plain',
          size: 10,
        ),
      ],
    ),
  ]) {
    testWidgets(
      'sent messages copy the complete original text: $name',
      (tester) async {
        String? copiedText;
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          (call) async {
            if (call.method == 'Clipboard.setData') {
              copiedText =
                  (call.arguments as Map<Object?, Object?>)['text'] as String?;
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
        final message = TranscriptMessage.user(text, attachments: attachments);
        await tester.pumpWidget(
          MaterialApp(
            theme: buildSignalConsoleTheme(),
            home: Scaffold(body: MessageBlock(message: message)),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byType(SelectionArea), findsOneWidget);
        if (attachments.isNotEmpty) {
          expect(find.text('notes.txt'), findsOneWidget);
        }
        final body = find.descendant(
          of: find.byType(SelectionArea),
          matching: find.byType(Text),
        );
        final bounds = tester.getRect(body);
        await tester.longPressAt(Offset(bounds.left + 8, bounds.top + 12));
        await tester.pumpAndSettle();
        expect(find.text('复制全部'), findsOneWidget);
        await tester.tap(find.text('复制全部'));
        await tester.pumpAndSettle();
        expect(copiedText, text);
        expect(message.text, text);
        expect(find.text('复制全部'), findsNothing);
        expect(tester.takeException(), isNull);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.android),
    );
  }

  testWidgets('attachment-only messages have no empty copy menu', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MessageBlock(
            message: TranscriptMessage.user(
              '',
              attachments: const [
                RemoteAttachment(
                  id: 'document',
                  name: 'notes.txt',
                  mimeType: 'text/plain',
                  size: 10,
                ),
              ],
            ),
          ),
        ),
      ),
    );
    expect(find.text('notes.txt'), findsOneWidget);
    expect(find.byType(SelectionArea), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'synced prompts hide boundary blank lines and preserve inner formatting',
    (tester) async {
      const original = '\r\n \r\n  第一行\n\n    第二行\r\n \r\n';
      final message = TranscriptMessage.user(original);
      Widget bubble(TranscriptMessage value) => MaterialApp(
        theme: buildSignalConsoleTheme(),
        home: Scaffold(body: MessageBlock(message: value, session: null)),
      );
      await tester.pumpWidget(bubble(message));
      expect(find.text('  第一行\n\n    第二行'), findsOneWidget);
      expect(message.text, original);
      final height = tester
          .getSize(find.byKey(const ValueKey('user-message')))
          .height;
      await tester.pumpWidget(
        bubble(TranscriptMessage.user('  第一行\n\n    第二行')),
      );
      expect(
        tester.getSize(find.byKey(const ValueKey('user-message'))).height,
        height,
      );
    },
  );
}
