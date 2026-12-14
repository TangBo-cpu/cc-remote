import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:cc_remote/activity_disclosure.dart';
import 'package:cc_remote/chat_surfaces.dart';
import 'package:cc_remote/data/remote_models.dart';
import 'package:cc_remote/main.dart';
import 'package:cc_remote/segmented_pill_control.dart';
import 'package:cc_remote/session_overflow_menu.dart';
import 'package:flutter/gestures.dart';
import 'package:cc_remote/signal_console_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const projects = [
  RemoteProjectSummary(
    id: 'p1',
    name: 'cc-remote',
    path: '/work/cc-remote',
    sessionCount: 3,
    running: false,
  ),
  RemoteProjectSummary(
    id: 'p2',
    name: '移动端应用',
    path: '/work/mobile',
    sessionCount: 2,
    running: false,
  ),
];

RemoteSessionSummary item(
  String id, {
  String project = 'p1',
  String? title,
  bool archived = false,
  bool pinned = false,
  bool running = false,
  bool attention = false,
  SessionEngine engine = SessionEngine.claude,
  int? updatedAt,
}) => RemoteSessionSummary(
  id: id,
  projectId: project,
  title: title ?? id,
  engine: engine,
  updatedAt: updatedAt ?? DateTime.now().millisecondsSinceEpoch,
  running: running,
  messageCount: 3,
  archived: archived,
  pinned: pinned,
  needsAttention: attention,
  preview: '已完成消息同步检查，保留当前会话的草稿与阅读位置。',
);

RemoteSessionSearchResult result(String id, {bool archived = false}) =>
    RemoteSessionSearchResult(
      sessionId: id,
      projectId: 'p1',
      title: id,
      updatedAt: 1,
      archived: archived,
      role: RemoteSessionSearchRole.assistant,
      messageIndex: 3,
      snippet: 'The reconnect panel is ready.',
      matchStart: 4,
      matchEnd: 13,
      matchCount: 2,
    );

Widget page({
  List<RemoteSessionSummary>? sessions,
  List<RemoteProjectSummary>? catalogProjects,
  bool running = false,
  ValueChanged<String>? select,
  ValueChanged<RemoteSessionSearchResult>? selectSearch,
  FutureOr<void> Function(String, SessionEngine)? create,
  ValueChanged<SessionEngine>? openDirectory,
  Future<void> Function(String, bool)? pin,
  Future<void> Function(String)? restore,
  SessionSearch? search,
  Brightness brightness = Brightness.light,
  double scale = 1,
  bool highContrast = false,
  bool reduceMotion = true,
}) {
  var theme = buildSignalConsoleTheme(brightness);
  if (const bool.fromEnvironment('CAPTURE_SESSION_CENTER')) {
    theme = theme.copyWith(
      textTheme: theme.textTheme.apply(fontFamily: 'SessionPreview'),
      filledButtonTheme: FilledButtonThemeData(
        style: theme.filledButtonTheme.style?.copyWith(
          textStyle: const WidgetStatePropertyAll(
            TextStyle(
              fontFamily: 'SessionPreview',
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ),
    );
  }
  return RepaintBoundary(
    key: const ValueKey('preview-boundary'),
    child: MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: theme,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
          textScaler: TextScaler.linear(scale),
          disableAnimations: reduceMotion,
          highContrast: highContrast,
        ),
        child: child!,
      ),
      home: SessionNavigatorPage(
        projects: catalogProjects ?? projects,
        sessions: sessions ?? [item('current'), item('other', project: 'p2')],
        activeProjectId: 'p1',
        activeSessionId: 'current',
        running: running,
        onSyncDesktop: () {},
        onSelect: select ?? (_) {},
        onSearchResult: selectSearch ?? (_) {},
        onCreate: create ?? (_, _) {},
        onOpenDirectory: openDirectory,
        onRename: (_, _) async {},
        onArchive: (_) async {},
        onDelete: (_) async {},
        onRestore: restore ?? (_) async {},
        onPin: pin ?? (_, _) async {},
        onSearch: search ?? (_, {projectId, engine, archived}) async => [],
      ),
    ),
  );
}

Future<void> capture(WidgetTester tester, String name) async {
  if (!const bool.fromEnvironment('CAPTURE_SESSION_CENTER')) return;
  void repaintShadows(RenderObject object) {
    if (object is RenderPhysicalModel || object is RenderPhysicalShape) {
      object.markNeedsPaint();
    }
    object.visitChildren(repaintShadows);
  }

  final shadowsDisabled = debugDisableShadows;
  try {
    debugDisableShadows = false;
    tester.binding.renderViews.forEach(repaintShadows);
    await tester.pump();
    final boundary = tester.renderObject<RenderRepaintBoundary>(
      find.byKey(const ValueKey('preview-boundary')),
    );
    await tester.runAsync(() async {
      final image = await boundary.toImage(pixelRatio: 2);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      await Directory('build/session-center-preview').create(recursive: true);
      await File(
        'build/session-center-preview/$name.png',
      ).writeAsBytes(bytes!.buffer.asUint8List());
      image.dispose();
    });
  } finally {
    debugDisableShadows = shadowsDisabled;
    tester.binding.renderViews.forEach(repaintShadows);
    await tester.pump();
  }
}

Future<void> openOptions(WidgetTester tester) async {
  await tester.tap(find.byKey(const ValueKey('session-options-menu')));
  await tester.pumpAndSettle();
}

Future<void> chooseProject(WidgetTester tester, String id) async {
  await tester.tap(find.byKey(const ValueKey('open-project-browser')));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(ValueKey('project-$id')));
  await tester.pumpAndSettle();
}

Future<void> chooseEngine(WidgetTester tester, String engine) async {
  if (find.byKey(const ValueKey('session-engine-filter')).evaluate().isEmpty) {
    await openOptions(tester);
  }
  await tester.tap(find.byKey(const ValueKey('session-engine-filter')));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(ValueKey('session-filter-$engine')));
  await tester.pumpAndSettle();
}

Future<void> openSearch(WidgetTester tester) async {
  await tester.tap(find.byKey(const ValueKey('session-search-open')));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('opening and closing search reuses catalog sorting', (
    tester,
  ) async {
    final sessions = CountingSessions([
      for (var i = 0; i < 400; i++) item('session-$i', updatedAt: 400 - i),
    ]);
    await tester.pumpWidget(page(sessions: sessions));
    await tester.pumpAndSettle();
    sessions.reads = 0;
    await openSearch(tester);
    await tester.tap(find.byKey(const ValueKey('session-view-back')));
    await tester.pumpAndSettle();
    expect(sessions.reads, 0);
  });

  testWidgets('sidebar creates archived rows only as they enter the viewport', (
    tester,
  ) async {
    var titleReads = 0;
    final sessions = [
      for (var i = 0; i < 400; i++)
        CountedSession('archive-$i', 400 - i, () => titleReads++),
    ];
    await tester.pumpWidget(page(sessions: sessions));
    await tester.pumpAndSettle();
    titleReads = 0;
    await openOptions(tester);
    await tester.tap(find.byKey(const ValueKey('session-archive-toggle')));
    await tester.pumpAndSettle();
    expect(titleReads, lessThan(100));
    await tester.scrollUntilVisible(
      find.text('archive-399'),
      1000,
      scrollable: find.descendant(
        of: find.byType(ListView).last,
        matching: find.byType(Scrollable),
      ),
      maxScrolls: 80,
    );
    expect(find.text('archive-399'), findsOneWidget);
  });

  testWidgets('project catalog changes clear removed filters and cached rows', (
    tester,
  ) async {
    final sessions = [item('current'), item('other', project: 'p2')];
    await tester.pumpWidget(page(sessions: sessions));
    expect(find.text('current'), findsOneWidget);
    expect(find.text('other'), findsNothing);
    await tester.pumpWidget(
      page(sessions: sessions, catalogProjects: [projects.last]),
    );
    await tester.pumpAndSettle();
    expect(find.text('全部项目'), findsOneWidget);
    expect(find.text('other'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  setUpAll(() async {
    if (const bool.fromEnvironment('CAPTURE_SESSION_CENTER')) {
      final bytes = ByteData.sublistView(
        await File(r'C:\Windows\Fonts\msyh.ttc').readAsBytes(),
      );
      for (final family in ['SessionPreview', 'Ahem', 'Roboto']) {
        final font = FontLoader(family)..addFont(Future.value(bytes));
        await font.load();
      }
      final manifest =
          jsonDecode(await rootBundle.loadString('FontManifest.json')) as List;
      for (final entry in manifest.cast<Map<String, dynamic>>()) {
        final font = FontLoader(entry['family'] as String);
        for (final face in entry['fonts'] as List) {
          font.addFont(rootBundle.load(face['asset'] as String));
        }
        await font.load();
      }
    }
  });

  test(
    'parses optional session center fields while retaining old catalogs',
    () {
      final legacy = RemoteSessionSummary.tryParse({
        'id': 'a',
        'projectId': 'p1',
        'title': 'legacy',
      })!;
      expect(legacy.pinned, isFalse);
      expect(legacy.needsAttention, isFalse);
      expect(legacy.preview, isNull);
      final current = RemoteSessionSummary.tryParse({
        'id': 'a',
        'projectId': 'p1',
        'title': 'new',
        'pinned': true,
        'needsAttention': true,
        'preview': 'answer',
      })!;
      expect(current.pinned, isTrue);
      expect(current.needsAttention, isTrue);
      expect(current.preview, 'answer');
    },
  );

  testWidgets('cross-project tasks precede scoped pinned and recent sessions', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    String? selected;
    await tester.pumpWidget(
      page(
        sessions: [
          item('current', pinned: true),
          item('waiting', project: 'p2', attention: true, running: true),
          item('elsewhere', project: 'p2'),
          item('recent', updatedAt: 2),
          item('old', updatedAt: 1),
          item('archive', archived: true),
        ],
        select: (id) => selected = id,
      ),
    );
    expect(find.widgetWithText(TextButton, 'cc-remote'), findsOneWidget);
    expect(find.byKey(const ValueKey('session-search-field')), findsNothing);
    expect(find.text('置顶'), findsOneWidget);
    expect(find.text('最近'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('置顶')).dy,
      lessThan(tester.getTopLeft(find.text('最近')).dy),
    );
    BorderRadiusGeometry? rowCorners(String id) => tester
        .widget<Material>(
          find
              .ancestor(
                of: find.byKey(ValueKey('session-$id')),
                matching: find.byType(Material),
              )
              .first,
        )
        .borderRadius;
    const radius = Radius.circular(17.5);
    expect(rowCorners('current'), const BorderRadius.all(radius));
    expect(rowCorners('recent'), const BorderRadius.vertical(top: radius));
    expect(rowCorners('old'), const BorderRadius.vertical(bottom: radius));
    expect(
      tester.getBottomLeft(find.byKey(const ValueKey('session-recent'))).dy,
      tester.getTopLeft(find.byKey(const ValueKey('session-old'))).dy,
    );
    final waiting = find.byKey(const ValueKey('session-waiting'));
    expect(find.text('elsewhere'), findsNothing);
    expect(find.text('移动端应用 · Claude'), findsOneWidget);
    expect(
      tester.getTopLeft(waiting).dy,
      lessThan(tester.getTopLeft(find.text('置顶')).dy),
    );
    await tester.tap(waiting);
    expect(selected, 'waiting');
    await openSearch(tester);
    expect(waiting, findsNothing);
    await tester.tap(find.byKey(const ValueKey('session-view-back')));
    await tester.pumpAndSettle();
    await chooseProject(tester, 'all');
    expect(waiting, findsOneWidget);
    expect(find.text('elsewhere'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('session-waiting')),
        matching: find.text('待授权'),
      ),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('session-current')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('session-current')));
    expect(selected, 'current');
    await openOptions(tester);
    await tester.tap(find.byKey(const ValueKey('session-archive-toggle')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('session-archive')), findsOneWidget);
    expect(waiting, findsNothing);
    await tester.tap(find.byKey(const ValueKey('session-archive')));
    expect(selected, 'archive');
  });

  testWidgets(
    'live tasks stay reachable while history scrolls and return to their groups',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(342, 720));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      String? selected;
      final history = [
        for (var i = 0; i < 30; i++) item('old-$i', updatedAt: 100 - i),
      ];
      final current = find.byKey(const ValueKey('session-current'));
      final second = find.byKey(const ValueKey('session-second'));
      final list = find.byKey(
        const PageStorageKey('session-list-false-p1-null'),
      );
      await tester.pumpWidget(
        page(
          sessions: [
            item('current', running: true, pinned: true),
            item('second', running: true, updatedAt: 1),
            ...history,
          ],
          select: (id) => selected = id,
        ),
      );
      expect(find.text('置顶'), findsNothing);
      expect(current.hitTestable(), findsOneWidget);
      expect(second.hitTestable(), findsOneWidget);
      final firstY = tester.getTopLeft(current).dy;
      final secondY = tester.getTopLeft(second).dy;
      expect(secondY, lessThan(tester.getTopLeft(find.text('最近')).dy));
      await tester.drag(list, const Offset(0, -860));
      await tester.pumpAndSettle();
      expect(find.text('old-0').hitTestable(), findsNothing);
      expect(tester.getTopLeft(current).dy, firstY);
      expect(tester.getTopLeft(second).dy, secondY);
      await tester.tap(second);
      expect(selected, 'second');
      await tester.drag(list, const Offset(0, 2000));
      await tester.pumpAndSettle();
      await tester.pumpWidget(
        page(
          sessions: [item('current', pinned: true), item('second'), ...history],
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('session-tasks-all')), findsNothing);
      expect(find.bySemanticsLabel('0 条运行中会话'), findsOneWidget);
      expect(find.bySemanticsLabel('0 条待授权会话'), findsOneWidget);
      expect(
        tester.getTopLeft(current).dy,
        greaterThan(tester.getTopLeft(find.text('置顶')).dy),
      );
      expect(
        tester.getTopLeft(second).dy,
        greaterThan(tester.getTopLeft(find.text('最近')).dy),
      );
    },
  );

  testWidgets('a narrow drawer keeps overflowing tasks and history reachable', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(272, 568));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      page(
        scale: 2,
        highContrast: true,
        sessions: [
          item('current', running: true, attention: true),
          for (var i = 0; i < 5; i++)
            item('task-$i', running: true, project: 'p2', updatedAt: 10 - i),
          item('history'),
        ],
      ),
    );
    final tasks = find.byKey(const ValueKey('session-tasks-all'));
    final history = find.byKey(const ValueKey('session-history'));
    expect(
      find.byKey(const ValueKey('session-menu-current')).hitTestable(),
      findsOneWidget,
    );
    expect(history.hitTestable(), findsOneWidget);
    final historyY = tester.getTopLeft(history).dy;
    await tester.drag(tasks, const Offset(0, -650));
    await tester.pumpAndSettle();
    expect(find.text('task-4').hitTestable(), findsOneWidget);
    expect(tester.getTopLeft(history).dy, historyY);
    expect(tester.takeException(), isNull);
  });

  testWidgets('signal filters follow scope and clear when the status ends', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    final current = item('current');
    final waiting = item(
      'waiting',
      engine: SessionEngine.codex,
      attention: true,
      running: true,
    );
    final other = item(
      'other',
      project: 'p2',
      engine: SessionEngine.codex,
      attention: true,
    );
    final archive = item('archive', archived: true, running: true);
    final attention = find.byKey(const ValueKey('session-signal-attention'));
    final running = find.byKey(const ValueKey('session-signal-running'));
    await tester.pumpWidget(
      page(
        sessions: [
          current,
          waiting,
          item('working', running: true),
          other,
          archive,
        ],
      ),
    );
    expect(find.bySemanticsLabel('2 条待授权会话'), findsOneWidget);
    expect(find.bySemanticsLabel('1 条运行中会话'), findsOneWidget);
    expect(
      tester.widget<ThinkingOrbIcon>(find.byType(ThinkingOrbIcon)).size,
      14,
    );
    expect(tester.getSize(attention).height, greaterThanOrEqualTo(48));
    await tester.tap(attention);
    await tester.pumpAndSettle();
    expect(find.text('waiting'), findsOneWidget);
    expect(find.text('other'), findsOneWidget);
    expect(find.text('working'), findsNothing);
    expect(find.text('current'), findsNothing);

    await openSearch(tester);
    expect(attention, findsNothing);
    expect(find.text('current'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('session-view-back')));
    await tester.pumpAndSettle();
    expect(find.text('current'), findsNothing);
    await tester.tap(running);
    await tester.pumpAndSettle();
    expect(find.text('working'), findsOneWidget);
    expect(find.text('waiting'), findsNothing);
    await tester.tap(running);
    await tester.pumpAndSettle();
    expect(find.text('current'), findsOneWidget);

    await tester.tap(attention);
    await tester.pumpAndSettle();
    await chooseEngine(tester, 'claude');
    expect(tester.widget<FilledButton>(attention).onPressed, isNull);
    expect(find.text('current'), findsOneWidget);
    await tester.tap(running);
    await tester.pumpAndSettle();
    await tester.pumpWidget(
      page(sessions: [current, waiting, item('working'), other, archive]),
    );
    await tester.pumpAndSettle();
    expect(tester.widget<FilledButton>(running).onPressed, isNull);
    expect(find.bySemanticsLabel('0 条运行中会话'), findsOneWidget);
    expect(find.text('current'), findsOneWidget);

    await chooseProject(tester, 'p2');
    expect(find.text('other'), findsNothing);
    await chooseEngine(tester, 'all');
    expect(find.bySemanticsLabel('2 条待授权会话'), findsOneWidget);
    expect(find.text('other'), findsOneWidget);
    await openOptions(tester);
    await tester.tap(find.byKey(const ValueKey('session-archive-toggle')));
    await tester.pumpAndSettle();
    expect(attention, findsNothing);
    semantics.dispose();
  });

  testWidgets(
    'recent list scrolls through every session and project selection only filters',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      String? selected;
      await tester.pumpWidget(
        page(
          sessions: [
            item('current', updatedAt: 1000),
            for (var index = 0; index < 20; index++)
              item('extra-$index', updatedAt: 900 - index),
            item('other', project: 'p2', updatedAt: 1100),
          ],
          select: (id) => selected = id,
        ),
      );
      final running = find.byKey(const ValueKey('session-signal-running'));
      final attention = find.byKey(const ValueKey('session-signal-attention'));
      expect(tester.widget<FilledButton>(running).onPressed, isNull);
      expect(tester.widget<FilledButton>(attention).onPressed, isNull);
      final statusY = tester.getTopLeft(running).dy;
      await capture(tester, 'idle');
      expect(
        tester.getSize(find.byKey(const ValueKey('session-current'))).height,
        greaterThanOrEqualTo(58),
      );
      expect(find.text('已完成消息同步检查，保留当前会话的草稿与阅读位置。'), findsNothing);
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('session-extra-19')),
        300,
        scrollable: find.descendant(
          of: find.byType(ListView),
          matching: find.byType(Scrollable),
        ),
      );
      final last = find.byKey(const ValueKey('session-extra-19'));
      expect(last, findsOneWidget);
      await tester.drag(find.byType(ListView), const Offset(0, -250));
      await tester.pumpAndSettle();
      expect(
        tester.getBottomLeft(last).dy,
        lessThan(
          tester.getTopLeft(find.byKey(const ValueKey('create-session'))).dy,
        ),
      );
      expect(last.hitTestable(), findsOneWidget);
      expect(tester.getTopLeft(running).dy, statusY);
      await chooseProject(tester, 'p2');
      expect(tester.getTopLeft(running).dy, statusY);
      expect(find.byKey(const ValueKey('session-other')), findsOneWidget);
      expect(selected, isNull);
      await chooseProject(tester, 'all');
      expect(find.byKey(const ValueKey('session-other')), findsOneWidget);
      expect(find.byKey(const ValueKey('session-current')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('session-other')));
      expect(selected, 'other');
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('session metadata handles relative, missing and invalid dates', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(390, 1100));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final now = DateTime.now();
    final twoHoursAgo = now.subtract(const Duration(hours: 2));
    final cases = [
      (item('current', pinned: true, engine: SessionEngine.codex), '刚刚'),
      (
        item(
          'minutes',
          updatedAt: now
              .subtract(const Duration(minutes: 28))
              .millisecondsSinceEpoch,
        ),
        '28 分钟前',
      ),
      (
        item('hours', updatedAt: twoHoursAgo.millisecondsSinceEpoch),
        DateUtils.isSameDay(twoHoursAgo, now) ? '2 小时前' : '昨天',
      ),
      (
        item(
          'yesterday',
          updatedAt: DateTime(
            now.year,
            now.month,
            now.day - 1,
            12,
          ).millisecondsSinceEpoch,
        ),
        '昨天',
      ),
      (
        item(
          'older',
          updatedAt: DateTime(now.year - 1, 6, 2).millisecondsSinceEpoch,
        ),
        '${now.year - 1}/6/2',
      ),
      (item('missing', updatedAt: 0), '暂无记录'),
      (item('invalid', updatedAt: 9223372036854775807), '暂无记录'),
      (
        item(
          'future',
          updatedAt: now.add(const Duration(minutes: 1)).millisecondsSinceEpoch,
        ),
        '刚刚',
      ),
    ];
    await tester.pumpWidget(
      page(sessions: cases.map((entry) => entry.$1).toList()),
    );
    for (final (session, label) in cases) {
      expect(
        find.descendant(
          of: find.byKey(ValueKey('session-${session.id}')),
          matching: find.text(label),
        ),
        findsOneWidget,
      );
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'the bottom dock pairs a glass search with a 48-point create button',
    (tester) async {
      await tester.pumpWidget(page());
      final button = find.byKey(const ValueKey('create-session'));
      final plus = find.byKey(const ValueKey('create-session-plus'));
      final search = find.byKey(const ValueKey('session-search-open'));
      expect(tester.getSize(button), const Size.square(48));
      expect(tester.getSize(search).height, 48);
      expect(tester.getCenter(plus), tester.getCenter(button));
      expect(tester.getCenter(search).dy, tester.getCenter(button).dy);
      final glass = tester.widget<ChatGlass>(
        find.ancestor(of: search, matching: find.byType(ChatGlass)).first,
      );
      expect(glass.material, ChatGlassMaterial.clearRim);
      expect(glass.shape, isA<StadiumBorder>());

      await tester.tap(plus);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('create-session-confirm')),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'sidebar popovers anchor to their triggers and dismiss via Escape or the barrier',
    (tester) async {
      await tester.pumpWidget(page(sessions: [item('current'), item('other')]));
      final options = find.byKey(const ValueKey('session-options-menu'));
      final navigatorMenu = find.byKey(
        const ValueKey('session-options-popover'),
      );
      final rowMenu = find.byKey(const ValueKey('session-row-actions-popover'));
      final otherMenu = find.byKey(const ValueKey('session-menu-other'));

      await tester.tap(options);
      await tester.pump();
      final glass = tester.widget<ChatGlass>(navigatorMenu);
      expect(glass.material, ChatGlassMaterial.clearRim);
      expect(glass.shape, isA<RoundedSuperellipseBorder>());
      expect(
        tester.getTopLeft(navigatorMenu).dy,
        tester.getBottomLeft(options).dy + 8,
      );
      expect(find.text('全部'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(navigatorMenu, findsNothing);

      expect(otherMenu, findsNothing);
      final other = find.byKey(const ValueKey('session-other'));
      await tester.tap(
        other,
        kind: PointerDeviceKind.mouse,
        buttons: kSecondaryMouseButton,
      );
      await tester.pumpAndSettle();
      expect(
        tester.widget<ChatGlass>(rowMenu).material,
        ChatGlassMaterial.clearRim,
      );
      expect(tester.getTopLeft(rowMenu).dy, tester.getBottomLeft(other).dy + 8);
      await tester.tapAt(const Offset(4, 4));
      await tester.pumpAndSettle();
      expect(rowMenu, findsNothing);
    },
  );

  testWidgets(
    'project and engine filters combine without selecting an active session',
    (tester) async {
      var selected = false;
      await tester.pumpWidget(
        page(
          sessions: [
            item('current'),
            item('codex', project: 'p2', engine: SessionEngine.codex),
          ],
          select: (_) => selected = true,
        ),
      );
      await tester.tap(find.byKey(const ValueKey('open-project-browser')));
      await tester.pumpAndSettle();
      expect(find.text('/work/mobile'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('project-p2')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('session-current')), findsNothing);
      expect(find.byKey(const ValueKey('session-codex')), findsOneWidget);
      await chooseEngine(tester, 'claude');
      await tester.pump();
      expect(find.text('没有符合条件的会话'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('session-filter-clear')));
      await tester.pump();
      expect(find.byKey(const ValueKey('session-current')), findsOneWidget);
      expect(selected, isFalse);
    },
  );

  testWidgets('create sheet switches projects inline and forwards the engine', (
    tester,
  ) async {
    SessionEngine? directoryEngine;
    await tester.pumpWidget(
      page(openDirectory: (engine) => directoryEngine = engine),
    );
    await tester.tap(find.byKey(const ValueKey('create-session')));
    await tester.pumpAndSettle();
    final picker = find.byKey(const ValueKey('create-project-picker'));
    final option = find.byKey(const ValueKey('project-p2'));
    final confirm = find.byKey(const ValueKey('create-session-confirm'));
    final route = ModalRoute.of(tester.element(picker));
    expect(option, findsNothing);
    final footer = tester.getRect(confirm);
    await tester.tap(picker);
    await tester.pump();
    expect(ModalRoute.of(tester.element(option)), same(route));
    expect(route!.isCurrent, isTrue);
    expect(tester.getRect(confirm), footer);
    expect(
      find.ancestor(of: option, matching: find.byType(AnimatedSize)),
      findsNothing,
    );
    expect(
      find.ancestor(
        of: find.byKey(const ValueKey('project-p1')),
        matching: find.byWidgetPredicate(
          (widget) => widget is Semantics && widget.properties.selected == true,
        ),
      ),
      findsOneWidget,
    );
    await tester.tap(option);
    await tester.pumpAndSettle();
    expect(option, findsNothing);
    expect(
      find.descendant(of: picker, matching: find.text('移动端应用')),
      findsOneWidget,
    );
    final path = tester.widget<Text>(
      find.descendant(of: picker, matching: find.text('/work/mobile')),
    );
    expect(path.style!.fontFamily, AppTypography.codeFontFamily);
    expect(
      path.style!.fontFamilyFallback,
      AppTypography.codeFontFamilyFallback,
    );
    await tester.tap(find.byKey(const ValueKey('session-engine-codex')));
    await tester.tap(find.byKey(const ValueKey('open-computer-directory')));
    await tester.pumpAndSettle();
    expect(directoryEngine, SessionEngine.codex);
    expect(confirm, findsNothing);
  });

  testWidgets('create sheet scrolls long project lists above a fixed footer', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 568);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      page(
        highContrast: true,
        reduceMotion: false,
        scale: 2,
        catalogProjects: [
          ...projects,
          for (var index = 3; index <= 12; index++)
            RemoteProjectSummary(
              id: 'p$index',
              name: '工作项目 $index',
              path: '/work/project-$index',
              sessionCount: 1,
              running: false,
            ),
        ],
      ),
    );
    await tester.tap(find.byKey(const ValueKey('create-session')));
    await tester.pumpAndSettle();
    final confirm = find.byKey(const ValueKey('create-session-confirm'));
    final close = find.byTooltip('关闭');
    final picker = find.byKey(const ValueKey('create-project-picker'));
    final lastProject = find.byKey(const ValueKey('project-p12'));
    final footer = tester.getRect(confirm);
    await tester.tap(picker);
    await tester.pumpAndSettle();
    final list = find.byType(AnimatedSize).last;
    expect(tester.widget<AnimatedSize>(list).duration, AppMotion.fast);
    final header = tester.getRect(close);
    final projectList = find.descendant(
      of: list,
      matching: find.byType(ListView),
    );
    expect(tester.getSize(projectList).height, 240);
    await tester.ensureVisible(projectList);
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      lastProject,
      120,
      scrollable: find.descendant(
        of: projectList,
        matching: find.byType(Scrollable),
      ),
    );
    await tester.pumpAndSettle();
    expect(lastProject.hitTestable(), findsOneWidget);
    final codex = find.byKey(const ValueKey('session-engine-codex'));
    await tester.ensureVisible(codex);
    await tester.pumpAndSettle();
    expect(codex.hitTestable(), findsOneWidget);
    await tester.tap(codex);
    await tester.pumpAndSettle();
    final selected = tester.widget<Semantics>(
      find.ancestor(of: codex, matching: find.byType(Semantics)).first,
    );
    expect(selected.properties.selected, isTrue);
    expect(tester.getRect(close), header);
    expect(tester.getRect(confirm), footer);
    expect(confirm.hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'create sheet keeps project and engine after failure and blocks duplicate submission',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 844);
      addTearDown(tester.view.reset);
      var calls = 0;
      final pending = Completer<void>();
      await tester.pumpWidget(
        page(
          create: (project, engine) {
            expect(project, 'p2');
            expect(engine, SessionEngine.codex);
            calls++;
            if (calls == 1) return Future<void>.error(StateError('offline'));
            return pending.future;
          },
        ),
      );
      await tester.tap(find.byKey(const ValueKey('create-session')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('create-project-picker')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('project-p2')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('session-engine-codex')));
      final confirm = find.byKey(const ValueKey('create-session-confirm'));
      await tester.tap(confirm);
      await tester.pumpAndSettle();
      final error = find.text('新建失败，请重试。所选项目与引擎已保留。');
      expect(error, findsOneWidget);
      expect(
        find.ancestor(
          of: error,
          matching: find.byWidgetPredicate(
            (widget) =>
                widget is Semantics && widget.properties.liveRegion == true,
          ),
        ),
        findsOneWidget,
      );
      expect(find.text('/work/mobile'), findsOneWidget);
      final segment = find.byKey(const ValueKey('session-engine-codex'));
      expect(
        find.ancestor(
          of: segment,
          matching: find.byWidgetPredicate(
            (widget) =>
                widget is Semantics && widget.properties.selected == true,
          ),
        ),
        findsOneWidget,
      );
      final retry = tester.widget<FilledButton>(confirm).onPressed!;
      await tester.tap(confirm);
      retry();
      await tester.pump();
      expect(tester.widget<FilledButton>(confirm).onPressed, isNull);
      expect(error, findsNothing);
      expect(find.text('正在新建…'), findsOneWidget);
      expect(
        find.descendant(
          of: confirm,
          matching: find.byType(CircularProgressIndicator),
        ),
        findsOneWidget,
      );
      await tester.tap(find.byTooltip('关闭'));
      await tester.tapAt(const Offset(4, 4));
      await tester.binding.handlePopRoute();
      await tester.pump();
      expect(confirm, findsOneWidget);
      expect(calls, 2);
      pending.complete();
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('create-session-confirm')),
        findsNothing,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'search debounces, applies server filters and discards stale results',
    (tester) async {
      final requests = <String>[];
      final first = Completer<List<RemoteSessionSearchResult>>();
      RemoteSessionSearchResult? selected;
      await tester.pumpWidget(
        page(
          selectSearch: (value) => selected = value,
          search: (query, {projectId, engine, archived}) async {
            requests.add(
              '$query:${projectId ?? 'all'}:${engine?.wireName ?? 'all'}',
            );
            return requests.length == 1
                ? first.future
                : [result('new', archived: true)];
          },
        ),
      );
      await openSearch(tester);
      await tester.enterText(
        find.byKey(const ValueKey('session-search-field')),
        'old',
      );
      await tester.pump(const Duration(milliseconds: 299));
      expect(requests, isEmpty);
      await tester.pump(const Duration(milliseconds: 1));
      expect(requests.length, 1);
      await tester.enterText(
        find.byKey(const ValueKey('session-search-field')),
        'reconnect',
      );
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump();
      first.complete([result('stale')]);
      await tester.pump();
      expect(find.byKey(const ValueKey('search-session-stale')), findsNothing);
      expect(
        find.textContaining('The reconnect panel is ready.'),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey('search-session-new')));
      expect(selected?.messageIndex, 3);
      expect(selected?.archived, isTrue);
      await tester.tap(find.byKey(const ValueKey('open-project-browser')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('project-p2')));
      await tester.pumpAndSettle();
      await chooseEngine(tester, 'codex');
      await tester.pumpAndSettle();
      expect(requests.last, 'reconnect:p2:codex');
      await tester.tap(find.byKey(const ValueKey('session-search-clear')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('session-search-results')),
        findsNothing,
      );
      expect(find.text('没有符合条件的会话'), findsOneWidget);
    },
  );

  testWidgets(
    'pin and restore stay in the session center and failures remain actionable',
    (tester) async {
      String? pinned;
      String? restored;
      await tester.pumpWidget(
        page(
          sessions: [item('current'), item('archive', archived: true)],
          pin: (id, value) async {
            expect(value, true);
            pinned = id;
          },
          restore: (id) async {
            restored = id;
            throw StateError('offline');
          },
        ),
      );
      await tester.tap(find.byKey(const ValueKey('session-menu-current')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('置顶'));
      await tester.pumpAndSettle();
      expect(pinned, 'current');
      expect(find.byType(SessionNavigatorPage), findsOneWidget);
      await openOptions(tester);
      await tester.tap(find.byKey(const ValueKey('session-archive-toggle')));
      await tester.pumpAndSettle();
      await tester.longPress(find.byKey(const ValueKey('session-archive')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('恢复会话'));
      await tester.pumpAndSettle();
      expect(restored, 'archive');
      expect(find.text('操作失败，请重试'), findsOneWidget);
      expect(find.byKey(const ValueKey('session-archive')), findsOneWidget);
    },
  );

  testWidgets(
    'running task keeps history readable and explains unavailable mutations',
    (tester) async {
      String? selected;
      await tester.pumpWidget(
        page(running: true, select: (id) => selected = id),
      );
      expect(
        tester
            .widget<IconButton>(find.byKey(const ValueKey('create-session')))
            .onPressed,
        isNull,
      );
      await chooseProject(tester, 'p2');
      await tester.tap(find.byKey(const ValueKey('session-other')));
      expect(selected, 'other');
      await tester.longPress(find.byKey(const ValueKey('session-other')));
      await tester.pumpAndSettle();
      expect(find.text('任务或附件操作中，暂不能整理会话'), findsOneWidget);
      expect(
        tester
            .widget<SessionGlassMenuActionRow>(
              find.widgetWithText(SessionGlassMenuActionRow, '删除'),
            )
            .onTap,
        isNull,
      );
      await tester.tap(find.text('会话详情'));
      await tester.pumpAndSettle();
      expect(find.textContaining('消息：3 条'), findsOneWidget);
      expect(find.text('/work/mobile'), findsOneWidget);
    },
  );

  testWidgets(
    'last session deletion explains the replacement and native history scope',
    (tester) async {
      await tester.pumpWidget(page(sessions: [item('current')]));
      await tester.tap(find.byKey(const ValueKey('session-menu-current')));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<SessionGlassMenuActionRow>(
              find.widgetWithText(SessionGlassMenuActionRow, '至少保留一个未归档会话'),
            )
            .onTap,
        isNull,
      );
      await tester.tap(find.text('删除'));
      await tester.pumpAndSettle();
      expect(find.textContaining('自动创建一个同引擎的空白会话'), findsOneWidget);
      expect(find.textContaining('原生客户端的历史记录会保留'), findsOneWidget);
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
    },
  );

  testWidgets('search restores the previous list position and filters', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      page(
        sessions: List.generate(
          30,
          (index) => item('session-$index', updatedAt: 100 - index),
        ),
      ),
    );
    final list = find.byKey(const PageStorageKey('session-list-false-p1-null'));
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('session-session-14')),
      180,
      scrollable: find.descendant(of: list, matching: find.byType(Scrollable)),
    );
    await tester.drag(list, const Offset(0, -650));
    await tester.pumpAndSettle();
    final scroll = tester.state<ScrollableState>(
      find.descendant(of: list, matching: find.byType(Scrollable)),
    );
    final before = scroll.position.pixels;
    expect(before, greaterThan(0));
    await openSearch(tester);
    await tester.enterText(
      find.byKey(const ValueKey('session-search-field')),
      'missing',
    );
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('session-view-back')));
    await tester.pumpAndSettle();
    final restored = tester.state<ScrollableState>(
      find.descendant(of: list, matching: find.byType(Scrollable)),
    );
    expect(restored.position.pixels, before);
  });

  testWidgets(
    'large text keeps compact titles and touch targets above the bottom action',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(320, 568));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        page(
          scale: 2,
          sessions: [
            item(
              'first',
              title: '正在检查发布流程中的权限请求与状态',
              running: true,
              attention: true,
            ),
            item('current', title: '修复会话切换后消息同步与草稿恢复', updatedAt: 1),
          ],
        ),
      );
      await tester.pumpAndSettle();
      final list = find.byKey(
        const PageStorageKey('session-list-false-p1-null'),
      );
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('session-current')),
        180,
        scrollable: find.descendant(
          of: list,
          matching: find.byType(Scrollable),
        ),
      );
      await tester.ensureVisible(find.byTooltip('当前会话'));
      await tester.pumpAndSettle();
      expect(
        tester.getBottomLeft(find.byTooltip('当前会话')).dy,
        lessThan(
          tester.getTopLeft(find.byKey(const ValueKey('create-session'))).dy,
        ),
      );
      final menu = find.byKey(const ValueKey('session-menu-current'));
      expect(tester.getSize(menu).width, greaterThanOrEqualTo(48));
      expect(tester.getSize(menu).height, greaterThanOrEqualTo(48));
      expect(
        tester.getSize(find.byKey(const ValueKey('session-current'))).height,
        greaterThanOrEqualTo(50),
      );
      expect(find.text('1/1/1970'), findsNothing);
      expect(tester.takeException(), isNull);
      await capture(tester, 'large-scrolled');
    },
  );

  testWidgets(
    'missing and out of range timestamps stay unknown without breaking the list',
    (tester) async {
      await tester.pumpWidget(
        page(
          sessions: [
            item('current', updatedAt: 0),
            item('invalid', updatedAt: 9223372036854775807),
          ],
        ),
      );
      expect(find.textContaining('1970'), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.tap(find.byKey(const ValueKey('session-menu-current')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('会话详情'));
      await tester.pumpAndSettle();
      expect(find.textContaining('更新于：暂无记录'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'an open session center and create sheet follow live catalog and busy changes',
    (tester) async {
      final busy = ValueNotifier(false);
      final catalog = ValueNotifier<RemoteProjectCatalog?>(null);
      addTearDown(busy.dispose);
      addTearDown(catalog.dispose);
      await tester.pumpWidget(
        MaterialApp(
          theme: buildSignalConsoleTheme(),
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => showSessionNavigator(
                  context,
                  projects: projects,
                  sessions: [item('current')],
                  activeProjectId: 'p1',
                  activeSessionId: 'current',
                  running: false,
                  busyListenable: busy,
                  catalogListenable: catalog,
                  onSelect: (_) {},
                  onSearchResult: (_) {},
                  onCreate: (_, _) {},
                  onRename: (_, _) async {},
                  onArchive: (_) async {},
                  onRestore: (_) async {},
                  onPin: (_, _) async {},
                  onDelete: (_) async {},
                  onSearch: (_, {projectId, engine, archived}) async => [],
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(find.bySemanticsLabel('0 条运行中会话'), findsOneWidget);
      catalog.value = RemoteProjectCatalog(
        activeProjectId: 'p1',
        activeSessionId: 'current',
        projects: projects,
        sessions: [
          item('current'),
          item('live', project: 'p2', running: true),
        ],
      );
      await tester.pump();
      expect(find.bySemanticsLabel('1 条运行中会话'), findsOneWidget);
      expect(find.text('移动端应用 · Claude'), findsOneWidget);
      catalog.value = RemoteProjectCatalog(
        activeProjectId: 'p1',
        activeSessionId: 'current',
        projects: projects,
        sessions: [item('current', title: 'updated title', pinned: true)],
      );
      await tester.pumpAndSettle();
      expect(find.bySemanticsLabel('0 条运行中会话'), findsOneWidget);
      expect(find.text('updated title'), findsOneWidget);
      expect(find.text('置顶'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('create-session')));
      await tester.pumpAndSettle();
      busy.value = true;
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<FilledButton>(
              find.byKey(const ValueKey('create-session-confirm')),
            )
            .onPressed,
        isNull,
      );
      busy.value = false;
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<FilledButton>(
              find.byKey(const ValueKey('create-session-confirm')),
            )
            .onPressed,
        isNotNull,
      );
      await tester.tap(find.byTooltip('关闭'));
      await tester.pumpAndSettle();
      await openOptions(tester);
      await tester.tap(find.byKey(const ValueKey('session-archive-toggle')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('create-session')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('create-session-confirm')));
      await tester.pumpAndSettle();
      expect(find.byType(SessionNavigatorPage), findsNothing);
    },
  );

  testWidgets('120Hz sidebar reuses catalog and cached content', (
    tester,
  ) async {
    tester.view.display.refreshRate = 120;
    addTearDown(tester.view.display.resetRefreshRate);
    final busy = ValueNotifier(false);
    addTearDown(busy.dispose);
    final sessions = CountingSessions([
      item('current'),
      for (var i = 0; i < 400; i++) item('session-$i', updatedAt: 400 - i),
    ]);
    await tester.pumpWidget(
      MaterialApp(
        theme: buildSignalConsoleTheme(),
        home: Builder(
          builder: (context) => AppBackground(
            child: TextButton(
              onPressed: () => showSessionNavigator(
                context,
                projects: projects,
                sessions: sessions,
                activeProjectId: 'p1',
                activeSessionId: 'current',
                running: false,
                busyListenable: busy,
                onSelect: (_) {},
                onSearchResult: (_) {},
                onCreate: (_, _) {},
                onRename: (_, _) async {},
                onArchive: (_) async {},
                onRestore: (_) async {},
                onPin: (_, _) async {},
                onDelete: (_) async {},
                onSearch: (_, {projectId, engine, archived}) async => [],
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    // Isolate route painting from the launch button's ink animation.
    tester
        .widget<TextButton>(find.widgetWithText(TextButton, 'open'))
        .onPressed!();
    await tester.pump();
    await tester.pump(const Duration(microseconds: 8333));
    final snapshot = tester.widget<SnapshotWidget>(
      find.descendant(
        of: find.byType(SlideTransition),
        matching: find.byType(SnapshotWidget),
      ),
    );
    expect(snapshot.controller.allowSnapshotting, isTrue);
    sessions.reads = 0;
    final title = tester.renderObject(find.text('current'));
    final background = tester.renderObject(find.text('open'));
    var titlePaints = 0;
    var backgroundPaints = 0;
    final previousOnPaint = debugOnProfilePaint;
    debugOnProfilePaint = (object) {
      previousOnPaint?.call(object);
      if (object == title) titlePaints++;
      if (object == background) backgroundPaints++;
    };
    try {
      var previousX = tester.getTopLeft(find.byType(SessionNavigatorPage)).dx;
      for (var frame = 0; frame < 12; frame++) {
        if (frame == 3) busy.value = true;
        await tester.pump(const Duration(microseconds: 8333));
        final x = tester.getTopLeft(find.byType(SessionNavigatorPage)).dx;
        expect(x, greaterThan(previousX));
        previousX = x;
      }
      expect(
        sessions.reads,
        0,
        reason: 'busy updates must not re-sort the catalog',
      );
      expect(
        [titlePaints, backgroundPaints],
        [0, 0],
        reason: 'only the snapshot and scrim should paint',
      );
    } finally {
      debugOnProfilePaint = previousOnPaint;
    }
    await tester.pumpAndSettle();
    // The left sidebar leaves the chat on the right available for dismissal.
    final panel = find.byType(SessionNavigatorPage);
    expect(tester.getSize(panel).width, 400);
    expect(tester.getTopLeft(panel).dx, 0);
    expect(snapshot.controller.allowSnapshotting, isFalse);
    await tester.tapAt(const Offset(780, 300));
    await tester.pump();
    expect(snapshot.controller.allowSnapshotting, isTrue);
    await tester.pumpAndSettle();
    expect(panel, findsNothing);
  });

  testWidgets('rounded left sidebar keeps the right chat strip exposed', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final now = DateTime.now();
    await tester.pumpWidget(
      RepaintBoundary(
        key: const ValueKey('preview-boundary'),
        child: MaterialApp(
          theme: buildSignalConsoleTheme().copyWith(
            textTheme: const bool.fromEnvironment('CAPTURE_SESSION_CENTER')
                ? buildSignalConsoleTheme().textTheme.apply(
                    fontFamily: 'SessionPreview',
                  )
                : null,
          ),
          debugShowCheckedModeBanner: false,
          builder: (_, child) => MediaQuery(
            data: const MediaQueryData(
              size: Size(390, 844),
              padding: EdgeInsets.only(top: 24, bottom: 20),
            ),
            child: child!,
          ),
          home: Builder(
            builder: (context) => Scaffold(
              backgroundColor: const Color(0xFFEBF1FE),
              body: TextButton(
                child: const Text('open'),
                onPressed: () => showSessionNavigator(
                  context,
                  projects: projects,
                  sessions: [
                    item(
                      'current',
                      title: '会话列表重新设计',
                      pinned: true,
                      engine: SessionEngine.codex,
                    ),
                    item(
                      'running',
                      title: '修复 Android 键盘遮挡',
                      running: true,
                      updatedAt: now
                          .subtract(const Duration(minutes: 10))
                          .millisecondsSinceEpoch,
                    ),
                    item(
                      'waiting',
                      title: '检查文件上传权限',
                      attention: true,
                      engine: SessionEngine.codex,
                      updatedAt: now
                          .subtract(const Duration(minutes: 28))
                          .millisecondsSinceEpoch,
                    ),
                    item(
                      'messages',
                      title: '调整消息渲染',
                      updatedAt: DateTime(
                        now.year,
                        now.month,
                        now.day - 1,
                        12,
                      ).millisecondsSinceEpoch,
                    ),
                    item(
                      'docs',
                      title: '整理项目文档',
                      engine: SessionEngine.codex,
                      updatedAt: DateTime(
                        now.year,
                        now.month,
                        now.day - 1,
                        10,
                      ).millisecondsSinceEpoch,
                    ),
                  ],
                  activeProjectId: 'p1',
                  activeSessionId: 'current',
                  running: false,
                  onSyncDesktop: () {},
                  onSelect: (_) {},
                  onSearchResult: (_) {},
                  onCreate: (_, _) {},
                  onRename: (_, _) async {},
                  onArchive: (_) async {},
                  onRestore: (_) async {},
                  onPin: (_, _) async {},
                  onDelete: (_) async {},
                  onSearch: (_, {projectId, engine, archived}) async => [],
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pump();
    await tester.pump(AppMotion.standard);
    expect(tester.getSize(find.byType(SessionNavigatorPage)).width, 342);
    expect(tester.getTopLeft(find.byType(SessionNavigatorPage)).dx, 0);
    await capture(tester, 'sidebar-light');
    final boundary = tester.renderObject<RenderRepaintBoundary>(
      find.byKey(const ValueKey('preview-boundary')),
    );
    await tester.runAsync(() async {
      final image = await boundary.toImage();
      final bytes = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      List<int> pixel(int x, int y) =>
          bytes!.buffer.asUint8List((y * image.width + x) * 4, 4);
      expect(pixel(341, 1), pixel(365, 100));
      expect(pixel(341, 842), pixel(365, 100));
      expect(pixel(8, 100), [243, 244, 246, 255]);
      image.dispose();
    });
    await tester.tapAt(const Offset(365, 100));
    await tester.pumpAndSettle();
    expect(find.byType(SessionNavigatorPage), findsNothing);
  });

  testWidgets('search keeps its input and filters usable above the keyboard', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(360, 640));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(page());
    await openSearch(tester);
    tester.view.viewInsets = const FakeViewPadding(bottom: 280);
    addTearDown(tester.view.resetViewInsets);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('create-session')), findsNothing);
    expect(
      tester
          .getBottomLeft(find.byKey(const ValueKey('session-engine-filter')))
          .dy,
      lessThan(360),
    );
    expect(tester.takeException(), isNull);
    await capture(tester, 'search-keyboard');
    await tester.tap(find.byKey(const ValueKey('session-view-back')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('session-search-open')), findsNothing);
    tester.view.resetViewInsets();
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('session-search-open')), findsOneWidget);
  });

  testWidgets('high contrast keeps the current session distinguishable', (
    tester,
  ) async {
    for (final brightness in Brightness.values) {
      await tester.pumpWidget(page(brightness: brightness, highContrast: true));
      await tester.pumpAndSettle();
      final material = tester.widget<Material>(
        find
            .ancestor(
              of: find.byKey(const ValueKey('session-current')),
              matching: find.byType(Material),
            )
            .first,
      );
      final outline = tester.widget<DecoratedBox>(
        find
            .ancestor(
              of: find.byKey(const ValueKey('session-current')),
              matching: find.byWidgetPredicate(
                (widget) =>
                    widget is DecoratedBox &&
                    widget.position == DecorationPosition.foreground &&
                    widget.decoration is BoxDecoration &&
                    (widget.decoration as BoxDecoration).border != null,
              ),
            )
            .first,
      );
      final side =
          ((outline.decoration as BoxDecoration).border! as Border).top;
      final foreground = side.color.computeLuminance();
      final background = material.color!.computeLuminance();
      final ratio = foreground > background
          ? (foreground + 0.05) / (background + 0.05)
          : (background + 0.05) / (foreground + 0.05);
      expect(side.width, greaterThanOrEqualTo(1));
      expect(ratio, greaterThanOrEqualTo(3));
      expect(tester.takeException(), isNull);
    }
  });

  for (final brightness in Brightness.values) {
    for (final large in [false, true]) {
      testWidgets(
        'session center layout ${brightness.name}${large ? ' large' : ''}',
        (tester) async {
          tester.view.devicePixelRatio = 1;
          tester.view.physicalSize = large
              ? const Size(320, 568)
              : const Size(390, 844);
          addTearDown(tester.view.reset);
          await tester.pumpWidget(
            page(
              brightness: brightness,
              scale: large ? 2 : 1,
              openDirectory: large ? null : (_) {},
              sessions: [
                item('current', title: '修复会话切换后消息同步与草稿恢复', pinned: true),
                item(
                  'waiting',
                  title: '检查发布流程中的权限请求',
                  project: 'p2',
                  engine: SessionEngine.codex,
                  attention: true,
                  running: true,
                ),
                item(
                  'today',
                  title: '会话管理页面的信息结构优化',
                  engine: SessionEngine.codex,
                  running: true,
                ),
                item(
                  'old',
                  title: '整理 Android 客户端的历史记录',
                  updatedAt: DateTime.now()
                      .subtract(const Duration(days: 2))
                      .millisecondsSinceEpoch,
                ),
                item('other', project: 'p2', title: '优化 App 重连速度'),
              ],
            ),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          await capture(tester, brightness.name + (large ? '-large' : ''));
          if (const bool.fromEnvironment('CAPTURE_SESSION_CENTER')) {
            final shadowsDisabled = debugDisableShadows;
            try {
              // Paint the menu with real shadows before its route is cached.
              debugDisableShadows = false;
              final menu = find.byKey(const ValueKey('session-menu-current'));
              await tester.ensureVisible(menu);
              await tester.pumpAndSettle();
              await tester.tap(menu);
              await tester.pumpAndSettle();
              expect(find.text('会话详情'), findsOneWidget);
              expect(tester.takeException(), isNull);
              await capture(
                tester,
                '${brightness.name}-menu${large ? '-large' : ''}',
              );
              await tester.tapAt(const Offset(4, 4));
              await tester.pumpAndSettle();
            } finally {
              debugDisableShadows = shadowsDisabled;
            }
          }
          await tester.tap(find.byKey(const ValueKey('create-session')));
          await tester.pumpAndSettle();
          for (final (engine, asset) in [
            ('claude', 'assets/brands/claude-mark.png'),
            ('codex', 'assets/brands/openai-mark.png'),
          ]) {
            final option = find.byKey(ValueKey('session-engine-$engine'));
            final mark = find.descendant(
              of: option,
              matching: find.byType(Image),
            );
            final image = tester.widget<Image>(mark);
            expect((image.image as AssetImage).assetName, asset);
            expect(image.color, isNull);
            expect(image.colorBlendMode, isNull);
            expect(image.excludeFromSemantics, isTrue);
            expect(image.filterQuality, FilterQuality.high);
            if (const bool.fromEnvironment('CAPTURE_SESSION_CENTER')) {
              await tester.runAsync(
                () => precacheImage(image.image, tester.element(mark)),
              );
            }
          }
          final claude = find.byKey(const ValueKey('session-engine-claude'));
          final selected = tester.widget<Semantics>(
            find.ancestor(of: claude, matching: find.byType(Semantics)).first,
          );
          expect(selected.properties.selected, isTrue);
          final palette = AppPalette.of(tester.element(claude));
          final control = find.byType(SegmentedPillControl<SessionEngine>);
          final clip = tester.widget<ClipRRect>(
            find.descendant(of: control, matching: find.byType(ClipRRect)),
          );
          expect((clip.child! as ColoredBox).color, palette.cta);
          expect(
            find.byWidgetPredicate(
              (widget) =>
                  widget is Semantics &&
                  widget.properties.header == true &&
                  widget.child is Text &&
                  (widget.child! as Text).data == '新建会话',
            ),
            findsOneWidget,
          );
          expect(find.byType(ChoiceChip), findsNothing);
          final labelStyle = DefaultTextStyle.of(
            tester.element(find.text('会话引擎')),
          ).style;
          expect(labelStyle.decoration, isNot(TextDecoration.underline));
          expect(
            find.byKey(const ValueKey('create-session-confirm')).hitTestable(),
            findsOneWidget,
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          await capture(
            tester,
            '${brightness.name}-create${large ? '-large' : ''}',
          );
          if (large) {
            await tester.ensureVisible(claude);
            await tester.pumpAndSettle();
            expect(claude.hitTestable(), findsOneWidget);
            await capture(tester, '${brightness.name}-create-engines-large');
          } else if (const bool.fromEnvironment('CAPTURE_SESSION_CENTER')) {
            await tester.tap(
              find.byKey(const ValueKey('create-project-picker')),
            );
            await tester.pumpAndSettle();
            await capture(tester, '${brightness.name}-create-projects');
          }
          expect(find.byTooltip('关闭').hitTestable(), findsOneWidget);
          await tester.tap(find.byTooltip('关闭'));
          await tester.pumpAndSettle();
        },
      );
    }
  }

  for (final width in [360.0, 700.0, 900.0]) {
    testWidgets('create sheet respects safe areas and insets at width $width', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = Size(width, 380);
      tester.view.padding = const FakeViewPadding(top: 24, bottom: 20);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(page());
      await tester.tap(find.byKey(const ValueKey('create-session')));
      await tester.pumpAndSettle();
      final confirm = find.byKey(const ValueKey('create-session-confirm'));
      expect(tester.getBottomLeft(confirm).dy, lessThanOrEqualTo(360));
      tester.view.viewInsets = const FakeViewPadding(bottom: 100);
      await tester.pumpAndSettle();
      final surface = find
          .ancestor(
            of: confirm,
            matching: find.byWidgetPredicate(
              (widget) =>
                  widget is DecoratedBox &&
                  widget.decoration is ShapeDecoration &&
                  (widget.decoration as ShapeDecoration).shape
                      is RoundedSuperellipseBorder,
            ),
          )
          .first;
      final bounds = tester.getRect(surface);
      expect(bounds.width, width < 600 ? width : 520);
      expect(bounds.top, greaterThanOrEqualTo(32));
      expect(bounds.bottom, lessThanOrEqualTo(280));
      final decoration =
          tester.widget<DecoratedBox>(surface).decoration as ShapeDecoration;
      final shape = decoration.shape as RoundedSuperellipseBorder;
      expect(
        shape.borderRadius.resolve(TextDirection.ltr).bottomLeft.x,
        width >= 840 ? 28 : 0,
      );
      expect(confirm.hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.tapAt(const Offset(4, 26));
      await tester.pumpAndSettle();
      expect(confirm, findsNothing);
    });
  }
}

class CountingSessions extends ListBase<RemoteSessionSummary> {
  CountingSessions(this.items);
  final List<RemoteSessionSummary> items;
  int reads = 0;
  @override
  int get length => items.length;
  @override
  set length(int value) => items.length = value;
  @override
  RemoteSessionSummary operator [](int index) {
    reads++;
    return items[index];
  }

  @override
  void operator []=(int index, RemoteSessionSummary value) =>
      items[index] = value;
}

class CountedSession extends RemoteSessionSummary {
  CountedSession(String id, int updatedAt, this.onTitle)
    : super(
        id: id,
        projectId: 'p1',
        title: id,
        engine: SessionEngine.claude,
        updatedAt: updatedAt,
        running: false,
        messageCount: 1,
        archived: true,
        pinned: false,
        needsAttention: false,
        preview: '',
      );
  final VoidCallback onTitle;
  @override
  String get title {
    onTitle();
    return id;
  }
}
