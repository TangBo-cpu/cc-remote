import 'dart:convert';
import 'dart:io';

import 'package:cc_remote/attachments.dart';
import 'package:cc_remote/assistant_visualizations.dart';
import 'package:cc_remote/data/remote_models.dart';
import 'package:cc_remote/main.dart';
import 'package:cc_remote/signal_console_theme.dart';
import 'package:cc_remote/workspace_paths.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

String reference(String path, {String? title}) =>
    'visualize${jsonEncode({'path': path, 'title': ?title})}';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('references keep literal paths, order, title, and wide mode', () {
    const path = r'C:\fixture\图 #1 100%.html';
    final parts = splitAssistantVisualizations(
      '前文${reference(path)}后文'
      'visualize{"path":"/fixture/second.htm","mode":"wide","title":"比较"}',
    );
    expect(parts.whereType<String>(), ['前文', '后文']);
    final refs = parts.whereType<AssistantVisualization>().toList();
    expect(refs.first.path, path);
    expect(refs.first.label, '图 #1 100%.html');
    expect(refs.last.label, '比较');
    expect(refs.last.wide, isTrue);
  });

  test(
    'code examples stay literal, invalid markers have a readable fallback',
    () {
      final code =
          '` ${reference('/inline.html')} `\n'
          '```html\n${reference('/fenced.html')}\n```\n'
          '~~~\n${reference('/unfinished.html')}';
      expect(splitAssistantVisualizations(code), [code]);
      for (final marker in [
        'visualize{invalid}',
        'visualize{"path":null}',
        reference('https://example.test/private.html'),
        reference('//host/private.html'),
        reference('/fixture/private.txt'),
      ]) {
        expect(splitAssistantVisualizations(marker), ['〔可视化标记无效〕']);
      }
    },
  );

  test(
    'every streaming prefix hides only the incomplete visualize reference',
    () {
      final marker = reference('/fixture/first.html');
      for (var end = 1; end < marker.length; end++) {
        expect(
          splitAssistantVisualizations(
            '正文${marker.substring(0, end)}',
            isStreaming: true,
          ),
          ['正文'],
        );
      }
      expect(
        splitAssistantVisualizations(marker, isStreaming: true).single,
        isA<AssistantVisualization>(),
      );
      expect(splitAssistantVisualizations('原样 othervalue'), [
        '原样 othervalue',
      ]);
    },
  );

  test('the HTML runtime isolates authored markup and matches appearance settings', () async {
    const fragment =
        '<button id="run" class="btn" onclick="this.textContent=\'运行中\'">继续</button>';
    final html = await visualizationDocument(
      fragment,
      dark: true,
      reduceMotion: true,
      textScale: 2,
    );
    expect(html, contains('sandbox="allow-scripts"'));
    expect(html, isNot(contains('allow-same-origin')));
    expect(html, contains("connect-src blob: data:"));
    expect(html.contains("base-uri 'none'"), isTrue);
    expect(html, contains('color-scheme:dark;--font-size-base:28.0px'));
    expect(html, contains('animation:none!important'));
    expect(html, contains('referrerpolicy="no-referrer"'));
    expect(html, isNot(contains(fragment)));
    expect(
      html,
      contains(const HtmlEscape(HtmlEscapeMode.attribute).convert(fragment)),
    );

    if (const bool.fromEnvironment('CAPTURE_VISUALIZATION')) {
      final output = Directory('build/output/playwright');
      await output.create(recursive: true);
      const fixture =
          '<div id="fixture"><div class="nav nav-pills" role="tablist" aria-label="状态">'
          '<button class="nav-link active" role="tab" id="a" aria-selected="true" aria-controls="pa">运行</button>'
          '<button class="nav-link" role="tab" id="b" aria-selected="false" aria-controls="pb">停止</button></div>'
          '<div role="tabpanel" id="pa" aria-labelledby="a">运行中</div>'
          '<div role="tabpanel" id="pb" aria-labelledby="b" hidden>已停止</div>'
          '<button class="btn" id="counter" onclick="this.textContent=String(Number(this.textContent)+1)">0</button>'
          '<div id="security"></div><script>'
          'try{parent.document.body.dataset.escaped="yes"}catch(e){document.getElementById("security").textContent="isolated"}'
          'fetch("https://example.test/probe").then(()=>document.body.dataset.leaked="yes").catch(()=>document.body.dataset.blocked="yes");'
          '</script></div>';
      for (final dark in [false, true]) {
        await File(
          '${output.path}/${dark ? 'dark' : 'light'}.html',
        ).writeAsString(
          await visualizationDocument(
            fixture,
            dark: dark,
            reduceMotion: true,
            textScale: 1,
          ),
        );
      }
      final source = Platform.environment['VISUALIZATION_SOURCE'];
      if (source != null) {
        await File('${output.path}/actual.html').writeAsString(
          await visualizationDocument(
            await File(source).readAsString(),
            dark: false,
            reduceMotion: false,
            textScale: 1,
          ),
        );
      }
    }
  });
  testWidgets(
    'visualize renders at its position without exposing the protocol',
    (tester) async {
      const path = 'C:/fixture/signal.html';
      await tester.pumpWidget(
        MaterialApp(
          theme: buildSignalConsoleTheme(),
          home: Scaffold(
            body: SingleChildScrollView(
              child: MessageBlock(
                message: TranscriptMessage(
                  MessageRole.assistant,
                  '初稿如下。\n\n${reference(path, title: '任务状态')}\n\n已检查 11 种状态。',
                  attachments: const [
                    RemoteAttachment(
                      id: 'visual-1',
                      name: 'signal.html',
                      mimeType: 'text/html',
                      size: 120,
                      source: path,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      final markdown = tester.widgetList<WorkspacePathText>(
        find.byType(WorkspacePathText),
      );
      expect(markdown.any((body) => body.text.contains('visualize')), isFalse);
      expect(find.text('任务状态'), findsOneWidget);
      expect(find.text('请先连接电脑以加载预览'), findsOneWidget);
      expect(markdown.map((body) => body.text.trim()), [
        '初稿如下。',
        '已检查 11 种状态。',
      ]);
      expect(find.byKey(const ValueKey('delivery-file-card')), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
