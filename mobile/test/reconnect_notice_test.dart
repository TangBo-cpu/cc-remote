import 'package:cc_remote/data/remote_models.dart';
import 'package:cc_remote/main.dart';
import 'package:cc_remote/signal_console_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets(
    'recovery notices use the reading width at small and large sizes',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      const notices = ['上次任务可能仍在电脑端运行，请重连确认', '连接已断开，正在等待电脑端状态'];
      for (final width in [320.0, 393.0, 800.0]) {
        tester.view.physicalSize = Size(width, 800);
        for (final brightness in Brightness.values) {
          for (final scale in [1.0, 2.0]) {
            for (final text in notices) {
              await tester.pumpWidget(
                MaterialApp(
                  key: ValueKey((width, brightness, scale, text)),
                  theme: buildSignalConsoleTheme(brightness),
                  builder: (context, child) => MediaQuery(
                    data: MediaQuery.of(context).copyWith(
                      textScaler: TextScaler.linear(scale),
                      highContrast: scale == 2,
                    ),
                    child: child!,
                  ),
                  home: Scaffold(
                    body: ListView(
                      padding: const EdgeInsets.all(20),
                      children: [
                        MessageBlock(message: TranscriptMessage.system(text)),
                        const Text('后续回复'),
                      ],
                    ),
                  ),
                ),
              );
              final card = find.byKey(
                const ValueKey('transcript-recovery-notice'),
              );
              final description = find.byWidgetPredicate(
                (widget) => widget is SelectableText && widget.data == text,
              );
              final textColumn = find
                  .ancestor(of: description, matching: find.byType(Column))
                  .first;
              expect(
                tester.getSize(textColumn).width,
                greaterThan(width - 120),
              );
              expect(tester.getSize(card).width, width - 40);
              expect(
                tester.getSize(card).height,
                lessThan(scale == 1 ? 140 : 260),
              );
              expect(find.text('后续回复').hitTestable(), findsOneWidget);
              expect(
                tester.widget<SelectableText>(description).textAlign,
                TextAlign.start,
              );
              expect(tester.takeException(), isNull);
            }
          }
        }
      }
    },
  );
}
