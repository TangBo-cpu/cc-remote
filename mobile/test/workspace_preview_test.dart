import 'dart:async';
import 'dart:convert';

import 'package:cc_remote/signal_console_theme.dart';
import 'package:cc_remote/workspace_diff_view.dart';
import 'package:cc_remote/workspace_drawer.dart';
import 'package:cc_remote/workspace_paths.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  testWidgets(
    'workspace change summary lists files and expands without navigating',
    (tester) async {
      final opened = <String?>[];
      const paths = [
        'README.md',
        'src/main.dart',
        'mobile/lib/main.dart',
        'docs/README.md',
        'assets/logo.png',
      ];
      Widget summary(WorkspaceChangeEcho echo) => MaterialApp(
        theme: buildSignalConsoleTheme(),
        home: Scaffold(
          body: SingleChildScrollView(
            child: WorkspaceChangeEchoChip(echo: echo, onTap: opened.add),
          ),
        ),
      );
      await tester.pumpWidget(
        summary(const WorkspaceChangeEcho(changeCount: 5, paths: paths)),
      );
      expect(find.text('已修改 5 个文件'), findsOneWidget);
      expect(find.text('工作区根目录'), findsOneWidget);
      expect(find.text('main.dart'), findsNWidgets(2));
      expect(find.text('src'), findsOneWidget);
      expect(find.text('mobile/lib'), findsOneWidget);
      expect(find.text('logo.png'), findsNothing);

      await tester.tap(find.text('查看变更'));
      await tester.tap(
        find.byKey(
          const ValueKey('workspace-change-file-mobile/lib/main.dart'),
        ),
      );
      expect(opened, [null, paths[2]]);
      await tester.tap(find.text('展开其余 2 个文件'));
      await tester.pumpAndSettle();
      expect(opened, [null, paths[2]]);
      expect(find.text('README.md'), findsNWidgets(2));
      expect(find.text('docs'), findsOneWidget);
      expect(find.text('logo.png'), findsOneWidget);
      await tester.tap(find.text('收起文件列表'));
      await tester.pumpAndSettle();
      expect(find.text('logo.png'), findsNothing);

      await tester.tap(find.text('展开其余 2 个文件'));
      await tester.pumpAndSettle();
      await tester.pumpWidget(
        summary(
          const WorkspaceChangeEcho(
            changeCount: 4,
            paths: ['one.txt', 'two.txt', 'three.txt', 'four.txt'],
          ),
        ),
      );
      expect(find.text('展开其余 1 个文件'), findsOneWidget);
      expect(find.text('four.txt'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  for (final brightness in Brightness.values) {
    testWidgets('workspace file list fits narrow large text ($brightness)', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(320, 568));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final semantics = tester.ensureSemantics();
      const longPath =
          'src/a-very-long-directory/another-long-directory/'
          'an_extremely_long_filename_that_must_not_overflow_the_card.dart';
      final paths = [
        longPath,
        'src/main.dart',
        'mobile/lib/main.dart',
        for (var index = 0; index < 17; index++) 'test/file_$index.dart',
      ];
      await tester.pumpWidget(
        MaterialApp(
          theme: buildSignalConsoleTheme(brightness),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
              textScaler: const TextScaler.linear(2),
              disableAnimations: true,
            ),
            child: child!,
          ),
          home: Scaffold(
            body: SingleChildScrollView(
              child: WorkspaceChangeEchoChip(
                echo: WorkspaceChangeEcho(
                  changeCount: paths.length,
                  paths: paths,
                ),
                onTap: (_) {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byTooltip(longPath), findsOneWidget);
      expect(find.text('main.dart'), findsNWidgets(2));
      for (final tile in tester.widgetList<ListTile>(find.byType(ListTile))) {
        expect(tile.minTileHeight, AppSizes.touchTarget);
      }
      await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
      final expand = find.text('展开其余 17 个文件');
      await tester.ensureVisible(expand);
      await tester.tap(expand);
      await tester.pumpAndSettle();
      expect(find.byType(ListTile), findsNWidgets(21));
      expect(
        find.byKey(const ValueKey('workspace-change-file-test/file_16.dart')),
        findsOneWidget,
      );
      semantics.dispose();
      expect(tester.takeException(), isNull);
    });

    for (final count in [1, 2]) {
      testWidgets(
        'workspace change summary opens full screen and copies diff ($brightness, $count files)',
        (tester) async {
          await tester.binding.setSurfaceSize(const Size(320, 568));
          addTearDown(() => tester.binding.setSurfaceSize(null));
          String? copied;
          tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
            SystemChannels.platform,
            (call) async {
              if (call.method == 'Clipboard.setData') {
                copied = (call.arguments as Map)['text'] as String;
              }
              return null;
            },
          );
          addTearDown(
            () => tester.binding.defaultBinaryMessenger
                .setMockMethodCallHandler(SystemChannels.platform, null),
          );
          final echo = WorkspaceChangeEcho(
            changeCount: count,
            paths: ['src/daemon.ts', if (count > 1) 'mobile/lib/main.dart'],
          );
          await tester.pumpWidget(
            MaterialApp(
              theme: buildSignalConsoleTheme(brightness),
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context).copyWith(
                  textScaler: const TextScaler.linear(2),
                  disableAnimations: true,
                ),
                child: child!,
              ),
              home: Scaffold(
                body: Builder(
                  builder: (context) => WorkspaceChangeEchoChip(
                    echo: echo,
                    onTap: (path) => showWorkspaceDrawer(
                      context,
                      origin: Uri.parse('https://example.test'),
                      token: 'test',
                      workspaceName: 'cc-remote',
                      demoMode: true,
                      initialTab: 1,
                      initialPath: path ?? echo.focusPath,
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.tap(find.text('查看变更'));
          await tester.pumpAndSettle();
          if (count > 1) {
            expect(
              find.byKey(const ValueKey('workspace-changes')),
              findsOneWidget,
            );
            await tester.tap(find.text('daemon.ts'));
            await tester.pumpAndSettle();
          }
          expect(
            tester
                .getSize(find.byKey(const ValueKey('workspace-document-page')))
                .width,
            320,
          );
          final diff = tester
              .widget<WorkspaceDiffView>(find.byType(WorkspaceDiffView))
              .diff;
          await tester.tap(find.byTooltip('复制差异'));
          await tester.pumpAndSettle();
          expect(copied, diff);
          expect(find.text('差异已复制'), findsOneWidget);
          await tester.tap(find.byTooltip('返回文件列表'));
          await tester.pumpAndSettle();
          expect(
            find.byKey(const ValueKey('workspace-changes')),
            findsOneWidget,
          );
          await tester.tap(find.byTooltip('关闭'));
          await tester.pumpAndSettle();
          expect(find.byType(WorkspaceDrawer), findsNothing);
          expect(find.byType(WorkspaceChangeEchoChip), findsOneWidget);
          expect(tester.takeException(), isNull);
        },
      );
    }
  }

  testWidgets(
    'workspace preview copies a new file and handles clipboard failure',
    (tester) async {
      const content = '  first line\n\nsecond line\n';
      String? copied;
      var failClipboard = true;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            if (failClipboard) {
              throw PlatformException(code: 'clipboard_unavailable');
            }
            copied = (call.arguments as Map)['text'] as String;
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
      final api = WorkspaceApi(
        origin: Uri.parse('https://example.test'),
        token: 'test',
        client: MockClient(
          (request) async => http.Response(
            jsonEncode(switch (request.url.path) {
              '/api/workspace' => {
                'gitAvailable': true,
                'files': ['new.txt'],
                'changes': [
                  {'path': 'new.txt', 'unstaged': '?'},
                ],
              },
              '/api/workspace/diff' => {'diff': ''},
              '/api/workspace/file' => {'path': 'new.txt', 'content': content},
              _ => throw StateError('unexpected request'),
            }),
            200,
          ),
        ),
      );
      await tester.pumpWidget(
        MaterialApp(
          theme: buildSignalConsoleTheme(),
          home: Scaffold(
            body: WorkspaceDrawer(
              origin: api.origin,
              token: api.token,
              workspaceName: 'test',
              api: api,
              initialTab: 1,
              initialPath: 'new.txt',
              fullScreen: true,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('workspace-document-file')),
        findsOneWidget,
      );
      await tester.tap(find.byTooltip('复制文件内容'));
      await tester.pumpAndSettle();
      expect(find.text('复制失败，请重试'), findsOneWidget);
      expect(copied, isNull);
      failClipboard = false;
      await tester.tap(find.byTooltip('复制文件内容'));
      await tester.pumpAndSettle();
      expect(copied, content);
      expect(find.text('文件内容已复制'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'workspace preview disables copy while loading and after read failure',
    (tester) async {
      final response = Completer<http.Response>();
      final api = WorkspaceApi(
        origin: Uri.parse('https://example.test'),
        token: 'test',
        client: MockClient(
          (request) async => request.url.path == '/api/workspace'
              ? http.Response(
                  jsonEncode({
                    'files': ['broken.txt'],
                  }),
                  200,
                )
              : response.future,
        ),
      );
      await tester.pumpWidget(
        MaterialApp(
          theme: buildSignalConsoleTheme(),
          home: Scaffold(
            body: WorkspaceDrawer(
              origin: api.origin,
              token: api.token,
              workspaceName: 'test',
              api: api,
              initialPath: 'broken.txt',
              fullScreen: true,
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      final copy = find.byKey(const ValueKey('workspace-document-copy'));
      expect(
        find.byKey(const ValueKey('workspace-document-loading')),
        findsOneWidget,
      );
      expect(tester.widget<IconButton>(copy).onPressed, isNull);
      response.complete(http.Response('{}', 500));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('workspace-document-failed')),
        findsOneWidget,
      );
      expect(tester.widget<IconButton>(copy).onPressed, isNull);
      expect(tester.takeException(), isNull);
    },
  );
}
