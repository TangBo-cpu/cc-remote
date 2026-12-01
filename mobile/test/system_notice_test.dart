import 'package:cc_remote/data/remote_models.dart';
import 'package:cc_remote/main.dart';
import 'package:cc_remote/signal_console_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

void main() {
  testWidgets('interruptions and recoverable errors share a readable notice', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    const notices = [
      ('电脑端重启，任务已中断', '任务已中断', LucideIcons.circlePause),
      ('上次任务可能仍在电脑端运行，请重连确认', '任务状态待确认', LucideIcons.circleAlert),
      ('连接已断开，正在等待电脑端状态', '连接暂时断开', LucideIcons.wifiOff),
      ('停止请求未确认，任务仍在运行', '停止尚未确认', LucideIcons.circleAlert),
      ('电脑端离线，请先重连', '电脑端未连接', LucideIcons.wifiOff),
      ('未连接，无法发送停止指令', '电脑端未连接', LucideIcons.wifiOff),
      ('发送失败，正在自动重连', '消息未发送', LucideIcons.circleAlert),
      ('审批发送失败，正在自动重连', '审批未发送', LucideIcons.circleAlert),
      ('停止指令发送失败，正在自动重连', '停止指令未发送', LucideIcons.circleAlert),
      ('本轮没有返回文本，请重试', '未收到回复', LucideIcons.circleAlert),
      ('开启新对话失败，请重试', '操作未完成', LucideIcons.circleAlert),
      ('新建会话失败，请重试', '操作未完成', LucideIcons.circleAlert),
      ('重命名会话失败，请重试', '操作未完成', LucideIcons.circleAlert),
      ('归档会话失败，请重试', '操作未完成', LucideIcons.circleAlert),
      ('删除会话失败，请重试', '操作未完成', LucideIcons.circleAlert),
      ('正在连接电脑端，请稍后再试', '正在连接电脑端', LucideIcons.refreshCw),
    ];
    for (final width in [320.0, 800.0]) {
      tester.view.physicalSize = Size(width, 800);
      for (final brightness in Brightness.values) {
        for (final scale in [1.0, 2.0]) {
          for (final (text, title, icon) in notices) {
            final message = TranscriptMessage.system(text);
            final palette = brightness == Brightness.light
                ? AppPalette.light
                : AppPalette.dark;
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
                    padding: const EdgeInsets.all(16),
                    children: [
                      MessageBlock(message: message),
                      const Text('后续回复'),
                    ],
                  ),
                ),
              ),
            );

            final card = find.byKey(
              const ValueKey('transcript-recovery-notice'),
            );
            final titleWidget = find.text(title);
            final detail = find.byType(SelectableText);
            expect(tester.getSize(card).width, width - 32);
            expect(tester.getSize(card).height, lessThan(270));
            expect(titleWidget, findsOneWidget);
            expect(
              tester.getTopLeft(titleWidget).dx,
              tester.getTopLeft(detail).dx,
            );
            expect(tester.widget<SelectableText>(detail).maxLines, isNull);
            expect(
              tester.widget<Icon>(find.byIcon(icon)).color,
              text == '正在连接电脑端，请稍后再试' ? palette.muted : palette.warning,
            );
            final surface = tester
                .widgetList<Container>(
                  find.descendant(of: card, matching: find.byType(Container)),
                )
                .map((widget) => widget.decoration)
                .whereType<BoxDecoration>()
                .first;
            expect(surface.color, palette.surface);
            expect(
              (surface.border! as Border).top.color,
              scale == 2 ? palette.muted : palette.line,
            );
            expect(find.text('后续回复').hitTestable(), findsOneWidget);
            expect(find.text('已停止'), findsNothing);
            expect(find.text('任务执行失败'), findsNothing);
            expect(message.text, text);
            expect(tester.takeException(), isNull);
          }
        }
      }
    }
  });

  testWidgets('long ordinary notices can use the whole reading column', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    const text = '会话记录已同步，可以继续查看电脑端返回的内容';
    await tester.pumpWidget(
      MaterialApp(
        theme: buildSignalConsoleTheme(),
        home: MediaQuery(
          data: const MediaQueryData(textScaler: TextScaler.linear(2)),
          child: Scaffold(
            body: Padding(
              padding: const EdgeInsets.all(16),
              child: MessageBlock(message: TranscriptMessage.system(text)),
            ),
          ),
        ),
      ),
    );
    final label = find.byType(SelectableText);
    expect(tester.getSize(label).width, 264);
    expect(tester.widget<SelectableText>(label).data, text);
    expect(tester.widget<SelectableText>(label).textAlign, TextAlign.start);
    expect(tester.takeException(), isNull);
  });
}
