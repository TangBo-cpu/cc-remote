import 'dart:async';

import 'package:cc_remote/data/native_session_api.dart';
import 'package:cc_remote/data/remote_models.dart';
import 'package:cc_remote/native_session_picker.dart';
import 'package:cc_remote/signal_console_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

NativeDesktopSession session(
  String id, {
  String workspace = '/work/app',
  SessionEngine engine = SessionEngine.codex,
}) => NativeDesktopSession(
  sessionId: id,
  engine: engine,
  title: id,
  workspaceDir: workspace,
  updatedAt: DateTime.fromMillisecondsSinceEpoch(1000),
);

NativeSessionPage page(
  List<NativeDesktopSession> sessions, {
  String? nextCursor,
}) => (
  sessions: sessions,
  nextCursor: nextCursor,
  maxSessionBytes: 20 * 1024 * 1024,
);

Widget picker({
  required Future<NativeSessionPage> Function(SessionEngine, String?) onList,
  Future<void> Function(NativeDesktopSession)? onSync,
  ValueNotifier<bool>? busy,
  double textScale = 1,
}) {
  final busyState = busy ?? ValueNotifier(false);
  if (busy == null) addTearDown(busyState.dispose);
  return MaterialApp(
    theme: buildSignalConsoleTheme(),
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(
        context,
      ).copyWith(textScaler: TextScaler.linear(textScale)),
      child: child!,
    ),
    home: NativeSessionPickerPage(
      initialEngine: SessionEngine.codex,
      onList: onList,
      onSync: onSync ?? (_) async {},
      busyListenable: busyState,
    ),
  );
}

Finder workspaceRow(String path) =>
    find.byKey(ValueKey('native-workspace-$path'));
Finder sessionRow(String id) => find.byKey(ValueKey('native-session-$id'));
final syncButton = find.byKey(const ValueKey('sync-native-session'));

void main() {
  testWidgets('chooses a workspace before showing its sessions', (
    tester,
  ) async {
    await tester.pumpWidget(
      picker(
        onList: (_, _) async => page([
          session('first'),
          session('second'),
          session('other', workspace: '/other/app'),
          session('nested', workspace: '/work/app/sub'),
        ]),
      ),
    );
    await tester.pumpAndSettle();

    expect(workspaceRow('/work/app'), findsOneWidget);
    expect(workspaceRow('/other/app'), findsOneWidget);
    expect(find.text('app'), findsNWidgets(2));
    expect(sessionRow('first'), findsNothing);
    expect(tester.widget<FilledButton>(syncButton).onPressed, isNull);

    await tester.tap(workspaceRow('/work/app'));
    await tester.pumpAndSettle();
    expect(sessionRow('first'), findsOneWidget);
    expect(sessionRow('second'), findsOneWidget);
    expect(sessionRow('other'), findsNothing);
    expect(sessionRow('nested'), findsNothing);
    await tester.tap(sessionRow('first'));
    await tester.pump();
    expect(tester.widget<FilledButton>(syncButton).onPressed, isNotNull);

    await tester.tap(find.byKey(const ValueKey('change-native-workspace')));
    await tester.pumpAndSettle();
    expect(workspaceRow('/work/app'), findsOneWidget);
    expect(sessionRow('first'), findsNothing);
    expect(tester.widget<FilledButton>(syncButton).onPressed, isNull);

    await tester.tap(workspaceRow('/other/app'));
    await tester.pumpAndSettle();
    expect(sessionRow('other'), findsOneWidget);
    expect(sessionRow('first'), findsNothing);
    expect(tester.widget<FilledButton>(syncButton).onPressed, isNull);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(workspaceRow('/other/app'), findsOneWidget);
    expect(find.byType(NativeSessionPickerPage), findsOneWidget);
  });

  testWidgets('pagination adds folders and only the chosen folder sessions', (
    tester,
  ) async {
    final requests = <(SessionEngine, String?)>[];
    await tester.pumpWidget(
      picker(
        onList: (engine, cursor) async {
          requests.add((engine, cursor));
          return switch (cursor) {
            null => page([], nextCursor: 'folders'),
            'folders' => page([
              session('first'),
              session('other', workspace: '/other'),
            ], nextCursor: 'more'),
            'more' => page([
              session('first'),
              session('second'),
              session('other-second', workspace: '/other'),
              session('later', workspace: '/later'),
            ]),
            _ => throw StateError('unexpected cursor'),
          };
        },
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('当前页没有可同步的会话，请加载更多。'), findsOneWidget);
    await tester.tap(find.text('加载更多'));
    await tester.pumpAndSettle();
    await tester.tap(workspaceRow('/work/app'));
    await tester.pumpAndSettle();
    await tester.tap(sessionRow('first'));
    await tester.pump();
    await tester.tap(find.text('加载更多'));
    await tester.pumpAndSettle();

    expect(sessionRow('first'), findsOneWidget);
    expect(sessionRow('second'), findsOneWidget);
    expect(tester.widget<AppOptionRow>(sessionRow('first')).selected, isTrue);
    expect(sessionRow('other-second'), findsNothing);
    expect(sessionRow('later'), findsNothing);
    expect(tester.widget<FilledButton>(syncButton).onPressed, isNotNull);
    expect(find.text('加载更多'), findsNothing);
    await tester.tap(find.byTooltip('返回工作文件夹'));
    await tester.pumpAndSettle();
    expect(workspaceRow('/work/app'), findsOneWidget);
    expect(workspaceRow('/other'), findsOneWidget);
    expect(workspaceRow('/later'), findsOneWidget);
    expect(requests, [
      (SessionEngine.codex, null),
      (SessionEngine.codex, 'folders'),
      (SessionEngine.codex, 'more'),
    ]);
  });

  testWidgets('engine changes clear selections and ignore stale pages', (
    tester,
  ) async {
    final stalePage = Completer<NativeSessionPage>();
    await tester.pumpWidget(
      picker(
        onList: (engine, cursor) async {
          if (engine == SessionEngine.claude) {
            return page([
              session('claude', workspace: '/claude', engine: engine),
            ]);
          }
          if (cursor != null) return stalePage.future;
          return page([session('codex')], nextCursor: 'more');
        },
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(workspaceRow('/work/app'));
    await tester.pumpAndSettle();
    await tester.tap(sessionRow('codex'));
    await tester.pump();
    await tester.tap(find.text('加载更多'));
    await tester.pump();
    await tester.tap(find.text(SessionEngine.claude.displayName));
    await tester.pumpAndSettle();
    expect(workspaceRow('/claude'), findsOneWidget);
    expect(workspaceRow('/work/app'), findsNothing);
    expect(tester.widget<FilledButton>(syncButton).onPressed, isNull);

    stalePage.complete(page([session('stale', workspace: '/stale')]));
    await tester.pumpAndSettle();
    expect(workspaceRow('/stale'), findsNothing);
    expect(workspaceRow('/claude'), findsOneWidget);
    await tester.tap(workspaceRow('/claude'));
    await tester.pumpAndSettle();
    expect(sessionRow('claude'), findsOneWidget);
    expect(sessionRow('codex'), findsNothing);
  });

  testWidgets(
    'refresh clears the selection and can recover from a list error',
    (tester) async {
      var requests = 0;
      await tester.pumpWidget(
        picker(
          onList: (_, _) async {
            requests++;
            if (requests == 2) {
              throw const NativeSessionException('native_session_list_failed');
            }
            return page([
              requests == 1
                  ? session('original')
                  : session('new', workspace: '/new'),
            ]);
          },
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(workspaceRow('/work/app'));
      await tester.pumpAndSettle();
      await tester.tap(sessionRow('original'));
      await tester.pump();
      await tester.tap(find.byTooltip('刷新电脑会话'));
      await tester.pumpAndSettle();
      expect(sessionRow('original'), findsNothing);
      expect(find.text('请刷新列表后重试'), findsOneWidget);
      expect(tester.widget<FilledButton>(syncButton).onPressed, isNull);

      await tester.tap(find.byTooltip('刷新电脑会话'));
      await tester.pumpAndSettle();
      expect(workspaceRow('/new'), findsOneWidget);
      expect(workspaceRow('/work/app'), findsNothing);
      expect(find.text('请刷新列表后重试'), findsNothing);
    },
  );

  testWidgets('busy and syncing states still guard folder changes and sync', (
    tester,
  ) async {
    final busy = ValueNotifier(true);
    addTearDown(busy.dispose);
    final pendingSync = Completer<void>();
    var syncRequests = 0;
    await tester.pumpWidget(
      picker(
        busy: busy,
        onList: (_, _) async => page([session('target')]),
        onSync: (target) {
          expect(target.sessionId, 'target');
          syncRequests++;
          return pendingSync.future;
        },
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(workspaceRow('/work/app'));
    await tester.pumpAndSettle();
    await tester.tap(sessionRow('target'));
    await tester.pump();
    expect(tester.widget<FilledButton>(syncButton).onPressed, isNull);
    busy.value = false;
    await tester.pump();
    await tester.tap(syncButton);
    await tester.pump();
    expect(syncRequests, 1);
    expect(tester.widget<FilledButton>(syncButton).onPressed, isNull);
    expect(
      tester
          .widget<IconButton>(
            find.byWidgetPredicate(
              (widget) => widget is IconButton && widget.tooltip == '返回工作文件夹',
            ),
          )
          .onPressed,
      isNull,
    );
    expect(
      tester
          .widget<AppOptionRow>(
            find.byKey(const ValueKey('change-native-workspace')),
          )
          .onTap,
      isNull,
    );
    await tester.binding.handlePopRoute();
    await tester.pump();
    expect(sessionRow('target'), findsOneWidget);
    pendingSync.completeError(
      const NativeSessionException('native_session_too_large'),
    );
    await tester.pumpAndSettle();
    expect(find.text('此会话已超过同步大小限制，请选择其他会话'), findsOneWidget);
    expect(tester.widget<FilledButton>(syncButton).onPressed, isNotNull);
  });

  for (final (workspace, name) in [
    (r'C:\work\a-very-long-project-directory\app\', 'app'),
    ('/', '/'),
  ]) {
    testWidgets('$workspace folders fit a narrow large-text screen', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        picker(
          textScale: 2,
          onList: (_, _) async =>
              page([session('target', workspace: workspace)]),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.widget<AppOptionRow>(workspaceRow(workspace)).title, name);
      expect(tester.takeException(), isNull);
      await tester.tap(find.text(name).first);
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(sessionRow('target'), 100);
      await tester.ensureVisible(find.text('target'));
      await tester.pumpAndSettle();
      expect(find.text('target').hitTestable(), findsOneWidget);
      await tester.tap(find.text('target'));
      await tester.pumpAndSettle();
      expect(tester.widget<FilledButton>(syncButton).onPressed, isNotNull);
      expect(tester.takeException(), isNull);
    });
  }
}
