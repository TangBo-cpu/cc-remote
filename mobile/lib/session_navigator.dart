part of 'main.dart';

typedef SessionSearch =
    Future<List<RemoteSessionSearchResult>> Function(
      String query, {
      String? projectId,
      SessionEngine? engine,
      bool? archived,
    });

// 右侧保留聊天区域，点击即可收起左侧会话列表。
const double _sessionSidebarMaxWidth = 400;
const double _sessionSidebarChatStrip = 48;

class _SessionListSwipe extends StatefulWidget {
  const _SessionListSwipe({
    required this.direction,
    required this.onSwipe,
    required this.child,
  });

  final AxisDirection direction;
  final VoidCallback? onSwipe;
  final Widget child;

  @override
  State<_SessionListSwipe> createState() => _SessionListSwipeState();
}

class _SessionListSwipeState extends State<_SessionListSwipe> {
  Offset? origin;
  Offset offset = Offset.zero;

  @override
  Widget build(BuildContext context) {
    if (widget.onSwipe == null) return widget.child;
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      excludeFromSemantics: true,
      supportedDevices: MediaQuery.viewInsetsOf(context).bottom == 0
          ? const {ui.PointerDeviceKind.touch}
          : const <ui.PointerDeviceKind>{},
      dragStartBehavior: DragStartBehavior.down,
      onHorizontalDragStart: (details) {
        origin = details.globalPosition;
        offset = Offset.zero;
      },
      onHorizontalDragUpdate: (details) {
        if (origin != null) offset = details.globalPosition - origin!;
      },
      onHorizontalDragEnd: (details) {
        if (origin == null ||
            MediaQuery.viewInsetsOf(context).bottom > 0 ||
            ModalRoute.of(context)?.isCurrent == false) {
          return;
        }
        origin = null;
        final sign = widget.direction == AxisDirection.left ? -1.0 : 1.0;
        final distance = offset.dx * sign;
        final velocity = (details.primaryVelocity ?? 0) * sign;
        if (offset.dx.abs() > offset.dy.abs() * 1.5 &&
            (distance >= 70 || (distance >= 24 && velocity >= 700))) {
          widget.onSwipe?.call();
        }
      },
      onHorizontalDragCancel: () => origin = null,
      child: widget.child,
    );
  }
}

Future<void> showSessionNavigator(
  BuildContext context, {
  required List<RemoteProjectSummary> projects,
  required List<RemoteSessionSummary> sessions,
  required String? activeProjectId,
  required String? activeSessionId,
  String? viewingSessionId,
  required bool running,
  ValueChanged<SessionEngine>? onOpenDirectory,
  VoidCallback? onSyncDesktop,
  ValueListenable<RemoteProjectCatalog?>? catalogListenable,
  ValueListenable<bool>? busyListenable,
  required ValueChanged<String> onSelect,
  required ValueChanged<RemoteSessionSearchResult> onSearchResult,
  required FutureOr<void> Function(String projectId, SessionEngine engine)
  onCreate,
  required Future<void> Function(String sessionId, String title) onRename,
  required Future<void> Function(String sessionId) onArchive,
  required Future<void> Function(String sessionId) onRestore,
  required Future<void> Function(String sessionId, bool pinned) onPin,
  required Future<void> Function(String sessionId) onDelete,
  required SessionSearch onSearch,
}) {
  FocusManager.instance.primaryFocus?.unfocus();
  final reduceMotion = MediaQuery.disableAnimationsOf(context);
  return showGeneralDialog<void>(
    context: context,
    barrierDismissible: true,
    barrierLabel: '关闭会话列表',
    // Transparent barrier: the framework barrier fade marks the whole overlay
    // dirty every frame and re-renders the chat below, blurs included.
    // SheetScrim fades inside its own repaint boundary instead, and the
    // transparent barrier still catches taps on the exposed chat strip.
    barrierColor: Colors.transparent,
    transitionDuration: reduceMotion ? Duration.zero : AppMotion.standard,
    pageBuilder: (pageContext, animation, secondaryAnimation) {
      final width = MediaQuery.sizeOf(pageContext).width;
      final panelWidth = min(
        _sessionSidebarMaxWidth,
        width - _sessionSidebarChatStrip,
      );
      return Stack(
        children: [
          const SheetScrim(),
          Align(
            alignment: Alignment.centerLeft,
            child: SizedBox(
              width: panelWidth,
              height: double.infinity,
              // The slide transition shifts this cached layer instead of
              // re-rasterizing the panel per frame.
              child: RepaintBoundary(
                child: SlideTransition(
                  position:
                      Tween<Offset>(
                        begin: const Offset(-1, 0),
                        end: Offset.zero,
                      ).animate(
                        CurvedAnimation(
                          parent: animation,
                          curve: AppMotion.enter,
                        ),
                      ),
                  child: SnapshotWhileAnimating(
                    animation: animation,
                    child: ClipRRect(
                      borderRadius: const BorderRadius.horizontal(
                        right: Radius.circular(AppRadii.overlay),
                      ),
                      child: _OptionalValueListenableBuilder<RemoteProjectCatalog?>(
                        valueListenable: catalogListenable,
                        builder: (catalog) => _OptionalValueListenableBuilder<bool>(
                          valueListenable: busyListenable,
                          builder: (busyValue) => _SessionListSwipe(
                            direction: AxisDirection.left,
                            onSwipe: isExpandedWindow(pageContext)
                                ? null
                                : () => unawaited(
                                    Navigator.of(pageContext).maybePop(),
                                  ),
                            child: SessionNavigatorPage(
                              projects: catalog?.projects ?? projects,
                              sessions: catalog?.sessions ?? sessions,
                              activeProjectId:
                                  catalog?.activeProjectId ?? activeProjectId,
                              activeSessionId:
                                  viewingSessionId ??
                                  catalog?.activeSessionId ??
                                  activeSessionId,
                              running: busyValue ?? running,
                              onSelect: (id) {
                                Navigator.pop(pageContext);
                                onSelect(id);
                              },
                              onSearchResult: (result) {
                                Navigator.pop(pageContext);
                                onSearchResult(result);
                              },
                              onCreate: onCreate,
                              busyListenable: busyListenable,
                              onOpenDirectory: onOpenDirectory == null
                                  ? null
                                  : (engine) {
                                      Navigator.pop(pageContext);
                                      onOpenDirectory(engine);
                                    },
                              onRename: onRename,
                              onSyncDesktop: onSyncDesktop == null
                                  ? null
                                  : () {
                                      Navigator.pop(pageContext);
                                      onSyncDesktop();
                                    },
                              onArchive: onArchive,
                              onRestore: onRestore,
                              onPin: onPin,
                              onDelete: onDelete,
                              onSearch: onSearch,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      );
    },
    // The panel slides itself through the route animation above; the default
    // material dialog fade would double-animate it.
    transitionBuilder: (context, animation, secondaryAnimation, child) => child,
  );
}

enum _SessionAction { details, pin, rename, archive, restore, delete }

class _OptionalValueListenableBuilder<T> extends StatelessWidget {
  const _OptionalValueListenableBuilder({
    required this.valueListenable,
    required this.builder,
  });

  final ValueListenable<T>? valueListenable;
  final Widget Function(T? value) builder;

  @override
  Widget build(BuildContext context) {
    final listenable = valueListenable;
    if (listenable == null) return builder(null);
    return ValueListenableBuilder<T>(
      valueListenable: listenable,
      builder: (_, value, _) => builder(value),
    );
  }
}

enum _SessionNavigatorAction { engine, archive, close }

enum _SessionSignal {
  attention('待授权'),
  running('运行中');

  const _SessionSignal(this.label);

  final String label;

  static _SessionSignal? of(RemoteSessionSummary session) =>
      session.needsAttention ? attention : (session.running ? running : null);

  Color ink(AppPalette palette) =>
      this == attention ? palette.warning : palette.activityThinking;

  Color fill(AppPalette palette) => this == attention
      ? palette.statusWarnSoft
      : palette.activityThinking.withValues(
          alpha: palette.brightness == Brightness.dark ? 0.17 : 0.12,
        );
}

/// Persistent left rail for expanded windows (tablets). It reuses the modal
/// sidebar's page; unlike [showSessionNavigator] nothing pops on selection —
/// the rail stays mounted beside the chat.
class SessionRail extends StatelessWidget {
  const SessionRail({
    super.key,
    required this.projects,
    required this.sessions,
    required this.activeProjectId,
    required this.activeSessionId,
    this.viewingSessionId,
    required this.running,
    required this.onClose,
    this.onOpenDirectory,
    this.onSyncDesktop,
    this.catalogListenable,
    this.busyListenable,
    required this.onSelect,
    required this.onSearchResult,
    required this.onCreate,
    required this.onRename,
    required this.onArchive,
    required this.onRestore,
    required this.onPin,
    required this.onDelete,
    required this.onSearch,
    this.width = kSessionRailWidth,
  });

  static const double kSessionRailWidth = 360;

  final List<RemoteProjectSummary> projects;
  final List<RemoteSessionSummary> sessions;
  final String? activeProjectId;
  final String? activeSessionId;
  final String? viewingSessionId;
  final bool running;
  final ValueChanged<SessionEngine>? onOpenDirectory;
  final VoidCallback? onSyncDesktop;
  final ValueListenable<RemoteProjectCatalog?>? catalogListenable;
  final ValueListenable<bool>? busyListenable;
  final ValueChanged<String> onSelect;
  final ValueChanged<RemoteSessionSearchResult> onSearchResult;
  final FutureOr<void> Function(String projectId, SessionEngine engine)
  onCreate;
  final Future<void> Function(String sessionId, String title) onRename;
  final Future<void> Function(String sessionId) onArchive;
  final Future<void> Function(String sessionId) onRestore;
  final Future<void> Function(String sessionId, bool pinned) onPin;
  final Future<void> Function(String sessionId) onDelete;
  final SessionSearch onSearch;
  final double width;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return Material(
      color: palette.settingsCanvas,
      child: DecoratedBox(
        decoration: BoxDecoration(
          border: Border(right: BorderSide(color: palette.line, width: 1)),
        ),
        child: SizedBox(
          width: width,
          child: RepaintBoundary(
            child: _OptionalValueListenableBuilder<RemoteProjectCatalog?>(
              valueListenable: catalogListenable,
              builder: (catalog) => _OptionalValueListenableBuilder<bool>(
                valueListenable: busyListenable,
                builder: (busyValue) => SessionNavigatorPage(
                  onClose: onClose,
                  projects: catalog?.projects ?? projects,
                  sessions: catalog?.sessions ?? sessions,
                  activeProjectId: catalog?.activeProjectId ?? activeProjectId,
                  activeSessionId:
                      viewingSessionId ??
                      catalog?.activeSessionId ??
                      activeSessionId,
                  running: busyValue ?? running,
                  busyListenable: busyListenable,
                  onSelect: onSelect,
                  onSearchResult: onSearchResult,
                  onCreate: onCreate,
                  onOpenDirectory: onOpenDirectory,
                  onSyncDesktop: onSyncDesktop,
                  onRename: onRename,
                  onArchive: onArchive,
                  onRestore: onRestore,
                  onPin: onPin,
                  onDelete: onDelete,
                  onSearch: onSearch,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class SessionNavigatorPage extends StatefulWidget {
  const SessionNavigatorPage({
    super.key,
    required this.projects,
    required this.sessions,
    required this.activeProjectId,
    required this.activeSessionId,
    required this.running,
    required this.onSelect,
    required this.onSearchResult,
    required this.onCreate,
    required this.onRename,
    required this.onArchive,
    required this.onRestore,
    required this.onPin,
    required this.onDelete,
    required this.onSearch,
    this.onOpenDirectory,
    this.onSyncDesktop,
    this.busyListenable,
    this.onClose,
  });

  final List<RemoteProjectSummary> projects;
  final List<RemoteSessionSummary> sessions;
  final String? activeProjectId;
  final String? activeSessionId;
  final bool running;
  final ValueChanged<String> onSelect;
  final ValueChanged<RemoteSessionSearchResult> onSearchResult;
  final FutureOr<void> Function(String projectId, SessionEngine engine)
  onCreate;
  final Future<void> Function(String sessionId, String title) onRename;
  final Future<void> Function(String sessionId) onArchive;
  final Future<void> Function(String sessionId) onRestore;
  final Future<void> Function(String sessionId, bool pinned) onPin;
  final Future<void> Function(String sessionId) onDelete;
  final SessionSearch onSearch;
  final ValueChanged<SessionEngine>? onOpenDirectory;
  final VoidCallback? onSyncDesktop;
  final ValueListenable<bool>? busyListenable;
  final VoidCallback? onClose;

  @override
  State<SessionNavigatorPage> createState() => _SessionNavigatorPageState();
}

class _SessionNavigatorPageState extends State<SessionNavigatorPage> {
  final searchController = TextEditingController();
  final searchFocus = FocusNode();
  Timer? searchDebounce;
  int searchGeneration = 0;
  String searchQuery = '';
  String? projectFilter;
  bool searchOpen = false;
  bool projectsOpen = false;
  SessionEngine? engineFilter;
  _SessionSignal? signalFilter;
  bool showArchived = false;
  bool searching = false;
  String? searchError;
  String? mutatingId;

  // Sidebar panels sit above the chat Scaffold, so a SnackBar there would be
  // hidden behind the panel; mutation failures report inline instead.
  String? mutationError;
  List<RemoteSessionSearchResult> searchResults = const [];
  List<RemoteSessionSummary>? filteredSessions;
  List<RemoteSessionSummary> pinnedSessions = [];
  List<RemoteSessionSummary> unpinnedSessions = [];
  final signalSessions = <_SessionSignal, List<RemoteSessionSummary>>{};
  Map<String, RemoteProjectSummary>? projectIndex;
  Map<String, int>? unarchivedSessionCounts;

  @override
  void initState() {
    super.initState();
    projectFilter = widget.activeProjectId;
  }

  Map<String, RemoteProjectSummary> get projectsById => projectIndex ??= {
    for (final project in widget.projects) project.id: project,
  };

  Map<String, int> get activeSessionCounts {
    if (unarchivedSessionCounts != null) return unarchivedSessionCounts!;
    final counts = <String, int>{};
    for (final session in widget.sessions) {
      if (!session.archived) {
        counts[session.projectId] = (counts[session.projectId] ?? 0) + 1;
      }
    }
    return unarchivedSessionCounts = counts;
  }

  @override
  void didUpdateWidget(covariant SessionNavigatorPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.sessions, widget.sessions)) {
      filteredSessions = null;
      unarchivedSessionCounts = null;
    }
    if (!identical(oldWidget.projects, widget.projects)) {
      projectIndex = null;
      if (projectFilter != null &&
          !widget.projects.any((project) => project.id == projectFilter)) {
        projectFilter = null;
        signalFilter = null;
        filteredSessions = null;
        if (searchQuery.isNotEmpty) {
          searchChanged(searchController.text, immediate: true);
        }
      }
    }
  }

  bool get busy =>
      (widget.busyListenable?.value ?? widget.running) || mutatingId != null;
  SessionEngine get activeEngine =>
      widget.sessions
          .where((item) => item.id == widget.activeSessionId)
          .firstOrNull
          ?.engine ??
      SessionEngine.claude;

  @override
  void dispose() {
    searchGeneration++;
    searchDebounce?.cancel();
    searchController.dispose();
    searchFocus.dispose();
    super.dispose();
  }

  String projectName(String? id) =>
      id == null ? '全部项目' : projectsById[id]?.name ?? '未知项目';

  void searchChanged(String value, {bool immediate = false}) {
    searchDebounce?.cancel();
    final query = value.trim();
    final generation = ++searchGeneration;
    setState(() {
      searchQuery = query;
      searching = query.isNotEmpty;
      searchError = null;
      searchResults = const [];
    });
    if (query.isEmpty) return;
    if (immediate) {
      unawaited(runSearch(query, generation));
    } else {
      searchDebounce = Timer(
        const Duration(milliseconds: 300),
        () => runSearch(query, generation),
      );
    }
  }

  Future<void> runSearch(String query, int generation) async {
    try {
      final results = await widget.onSearch(
        query,
        projectId: projectFilter,
        engine: engineFilter,
        archived: showArchived ? true : null,
      );
      if (!mounted || generation != searchGeneration) return;
      setState(() {
        searchResults = results;
        searching = false;
      });
    } catch (_) {
      if (!mounted || generation != searchGeneration) return;
      setState(() {
        searching = false;
        searchError = '搜索失败，请重试';
      });
    }
  }

  void updateFilters(VoidCallback update) {
    setState(() {
      update();
      filteredSessions = null;
    });
    if (searchQuery.isNotEmpty) {
      searchChanged(searchController.text, immediate: true);
    }
  }

  Future<void> chooseProjectFilter() async {
    searchFocus.unfocus();
    setState(() => projectsOpen = true);
  }

  Future<void> createSession() async {
    if (busy || widget.projects.isEmpty) return;
    searchFocus.unfocus();
    final projectId =
        projectFilter ?? widget.activeProjectId ?? widget.projects.first.id;
    final engine = activeEngine;
    final created = await showGeneralDialog<bool>(
      context: context,
      barrierColor: Colors.transparent,
      useRootNavigator: false,
      requestFocus: false,
      transitionDuration: MediaQuery.disableAnimationsOf(context)
          ? Duration.zero
          : AppMotion.standard,
      transitionBuilder: (_, _, _, child) => child,
      pageBuilder: (_, _, _) => _OptionalValueListenableBuilder<bool>(
        valueListenable: widget.busyListenable,
        builder: (_) => _NewSessionSheet(
          projects: widget.projects,
          initialProjectId: projectId,
          initialEngine: engine,
          isBusy: () => busy,
          onCreate: (id, engine) => widget.onCreate(id, engine),
          onOpenDirectory: widget.onOpenDirectory,
        ),
      ),
    );
    if (created != true || !mounted) return;
    if (signalFilter != null) setState(() => signalFilter = null);
    if (widget.onClose == null && Navigator.of(context).canPop()) {
      Navigator.of(context).pop();
    }
  }

  Future<void> handleAction(
    RemoteSessionSummary item,
    _SessionAction action,
  ) async {
    if (action == _SessionAction.details) {
      await showAppOptionPicker<void>(
        context,
        builder: (_) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SelectableText(
              item.title,
              style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 20),
            SelectableText(
              '项目：${projectName(item.projectId)}\n引擎：${item.engine.displayName}\n模型：${item.model == null ? '暂无信息' : formatModelName(item.model!)}\n消息：${item.messageCount} 条\n更新于：${updatedDate(item.updatedAt)?.toString().split('.').first ?? '暂无记录'}',
            ),
            const SizedBox(height: 16),
            SelectableText(
              projectsById[item.projectId]?.path ?? '项目路径不可用',
            ),
            if (item.preview?.isNotEmpty == true) ...[
              const SizedBox(height: 16),
              SelectableText('最近消息：${item.preview}'),
            ],
          ],
        ),
      );
      return;
    }
    if (busy || item.running) return;
    String? title;
    if (action == _SessionAction.rename) {
      title = await promptSessionTitle(context, initial: item.title);
      if (!mounted || title == null || title.trim().isEmpty) return;
    }
    if (action == _SessionAction.delete) {
      final last = !item.archived && activeSessionCounts[item.projectId] == 1;
      if (await confirmSessionDelete(context, item.title, lastSession: last) !=
              true ||
          !mounted) {
        return;
      }
    }
    if (busy) return;
    setState(() {
      mutatingId = item.id;
      mutationError = null;
    });
    try {
      switch (action) {
        case _SessionAction.details:
          return;
        case _SessionAction.pin:
          await widget.onPin(item.id, !item.pinned);
        case _SessionAction.rename:
          await widget.onRename(item.id, title!);
        case _SessionAction.archive:
          await widget.onArchive(item.id);
        case _SessionAction.restore:
          await widget.onRestore(item.id);
        case _SessionAction.delete:
          await widget.onDelete(item.id);
      }
      if (!mounted) return;
      if (searchQuery.isNotEmpty) {
        searchChanged(searchController.text, immediate: true);
      }
    } catch (failure) {
      if (!mounted) return;
      setState(() {
        mutationError = failure.toString().contains('last_session')
            ? '项目至少需要保留一个未归档会话'
            : '操作失败，请重试';
      });
    } finally {
      if (mounted) setState(() => mutatingId = null);
    }
  }

  Future<void> showSessionActions(
    RemoteSessionSummary item,
    BuildContext anchor,
  ) async {
    if (mutatingId != null) return;
    final action = await showSessionGlassMenu<_SessionAction>(
      context,
      anchor: anchor,
      label: '会话操作',
      builder: (menuContext) {
        final canMutate = !busy && !item.running;
        final canArchive = (activeSessionCounts[item.projectId] ?? 0) > 1;

        Widget row(
          _SessionAction action,
          IconData icon,
          String label, {
          bool enabled = true,
          Color? color,
        }) => SessionGlassMenuActionRow(
          icon: icon,
          label: label,
          color: color,
          onTap: enabled ? () => Navigator.pop(menuContext, action) : null,
        );

        return SessionGlassMenuPanel(
          surfaceKey: const ValueKey('session-row-actions-popover'),
          children: [
            row(_SessionAction.details, PhosphorIconsRegular.info, '会话详情'),
            if (!canMutate)
              Padding(
                padding: const EdgeInsets.fromLTRB(10, 4, 10, 8),
                child: Text(
                  '任务或附件操作中，暂不能整理会话',
                  style: TextStyle(
                    fontSize: 12,
                    color: AppPalette.of(menuContext).muted,
                  ),
                ),
              ),
            row(
              _SessionAction.pin,
              item.pinned
                  ? PhosphorIconsRegular.pushPinSlash
                  : PhosphorIconsRegular.pushPin,
              item.pinned ? '取消置顶' : '置顶',
              enabled: canMutate,
            ),
            row(
              _SessionAction.rename,
              PhosphorIconsRegular.pencilSimple,
              '重命名',
              enabled: canMutate,
            ),
            if (item.archived)
              row(
                _SessionAction.restore,
                PhosphorIconsRegular.arrowUUpLeft,
                '恢复会话',
                enabled: canMutate,
              )
            else
              row(
                _SessionAction.archive,
                PhosphorIconsRegular.archive,
                canArchive ? '归档' : '至少保留一个未归档会话',
                enabled: canMutate && canArchive,
              ),
            row(
              _SessionAction.delete,
              PhosphorIconsRegular.trash,
              '删除',
              enabled: canMutate,
              color: AppPalette.of(menuContext).danger,
            ),
          ],
        );
      },
    );
    if (mounted && action != null) await handleAction(item, action);
  }

  DateTime? updatedDate(int timestamp) {
    if (timestamp <= 0) return null;
    try {
      return DateTime.fromMillisecondsSinceEpoch(timestamp);
    } on RangeError {
      return null;
    }
  }

  String updatedLabel(int timestamp) {
    final date = updatedDate(timestamp);
    if (date == null) return '暂无记录';
    final now = DateTime.now();
    final age = now.difference(date);
    if (age.inMinutes < 1) return '刚刚';
    if (age.inHours < 1) return '${age.inMinutes} 分钟前';
    if (DateUtils.isSameDay(date, now)) return '${age.inHours} 小时前';
    if (DateUtils.isSameDay(date, DateTime(now.year, now.month, now.day - 1))) {
      return '昨天';
    }
    return '${date.year == now.year ? '' : '${date.year}/'}${date.month}/${date.day}';
  }

  Widget sessionRow(
    RemoteSessionSummary item, {
    required bool first,
    required bool last,
  }) {
    final palette = AppPalette.of(context);
    final active = item.id == widget.activeSessionId;
    final signal = _SessionSignal.of(item);
    final live = signal != null && !searchOpen && !showArchived;
    final engine = item.engine == SessionEngine.codex ? 'Codex' : 'Claude';
    final title = Text(
      item.title,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        fontSize: 15,
        color: palette.ink,
        height: live ? 1.25 : null,
        fontWeight: active || live ? FontWeight.w600 : FontWeight.w500,
      ),
    );
    return _SessionGroupRow(
      first: first,
      last: last,
      selected: active,
      child: Builder(
        builder: (rowContext) {
          void openActions() => unawaited(showSessionActions(item, rowContext));
          return Semantics(
            selected: active,
            label:
                '${projectName(item.projectId)}，${item.engine.label}'
                '${item.archived ? '，已归档，只读查看' : ''}',
            customSemanticsActions: {
              const CustomSemanticsAction(label: '会话操作'): openActions,
            },
            child: Tooltip(
              message: active ? '当前会话' : item.title,
              triggerMode: TooltipTriggerMode.manual,
              child: InkWell(
                key: ValueKey('session-${item.id}'),
                onTap: mutatingId == null
                    ? () => widget.onSelect(item.id)
                    : null,
                onLongPress: mutatingId == null ? openActions : null,
                onSecondaryTap: mutatingId == null ? openActions : null,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 58),
                  child: Stack(
                    alignment: Alignment.centerLeft,
                    children: [
                      if (active)
                        Positioned(
                          left: 0,
                          top: 10,
                          bottom: 10,
                          width: 3,
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              color: palette.cta,
                              borderRadius: BorderRadius.circular(2),
                            ),
                          ),
                        ),
                      Padding(
                        padding: EdgeInsets.only(
                          left: 12,
                          right: active ? 2 : 12,
                        ),
                        child: Row(
                          children: [
                            if (live) ...[
                              _TaskDisplay(
                                key: ValueKey(item.id),
                                signal: signal,
                              ),
                              const SizedBox(width: 10),
                            ],
                            Expanded(
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  vertical: 8,
                                ),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    if (live)
                                      title
                                    else
                                      LayoutBuilder(
                                        builder: (context, constraints) => Row(
                                          children: [
                                            Expanded(child: title),
                                            const SizedBox(width: 6),
                                            ConstrainedBox(
                                              constraints: BoxConstraints(
                                                maxWidth:
                                                    constraints.maxWidth * 0.4,
                                              ),
                                              child: Text(
                                                updatedLabel(item.updatedAt),
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                textAlign: TextAlign.end,
                                                style: TextStyle(
                                                  fontSize: 11.5,
                                                  color: palette.inactive,
                                                  fontFeatures: const [
                                                    ui.FontFeature.tabularFigures(),
                                                  ],
                                                ),
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    const SizedBox(height: 3),
                                    if (live)
                                      taskMetadata(
                                        signal,
                                        engine,
                                        item.projectId,
                                      )
                                    else
                                      Wrap(
                                        spacing: 5,
                                        runSpacing: 3,
                                        crossAxisAlignment:
                                            WrapCrossAlignment.center,
                                        children: [
                                          metadataPill(
                                            engine,
                                            fill: palette.settingsControlFill,
                                            style: TextStyle(
                                              color: palette.muted,
                                              fontFamily:
                                                  AppTypography.codeFontFamily,
                                              fontFamilyFallback: AppTypography
                                                  .codeFontFamilyFallback,
                                            ),
                                          ),
                                          if (projectFilter == null)
                                            Text(
                                              projectName(item.projectId),
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: TextStyle(
                                                fontSize: 11.5,
                                                color: palette.muted,
                                              ),
                                            ),
                                          if (signal != null)
                                            metadataPill(
                                              signal.label,
                                              fill: signal.fill(palette),
                                              style: TextStyle(
                                                color: signal.ink(palette),
                                              ),
                                            ),
                                        ],
                                      ),
                                  ],
                                ),
                              ),
                            ),
                            if (active)
                              Builder(
                                builder: (anchor) => SizedBox.square(
                                  dimension: AppSizes.touchTarget,
                                  child: IconButton(
                                    key: ValueKey('session-menu-${item.id}'),
                                    tooltip: '${item.title} 的更多操作',
                                    onPressed: mutatingId == null
                                        ? () => showSessionActions(item, anchor)
                                        : null,
                                    icon: const Icon(
                                      PhosphorIconsRegular.dotsThree,
                                      size: 21,
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget taskMetadata(_SessionSignal signal, String engine, String projectId) {
    final palette = AppPalette.of(context);
    final style = TextStyle(fontSize: 11.5, height: 1.25, color: palette.muted);
    return Row(
      children: [
        Text(
          signal.label,
          style: style.copyWith(
            color: signal.ink(palette),
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(width: 6),
        Expanded(
          child: Text(
            '${projectName(projectId)} · $engine',
            style: style,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ],
    );
  }

  Widget metadataPill(
    String label, {
    required Color fill,
    required TextStyle style,
  }) => DecoratedBox(
    decoration: BoxDecoration(
      color: fill,
      borderRadius: BorderRadius.circular(5),
    ),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
      child: Text(
        label,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: style.copyWith(fontSize: 10.5, height: 1.1),
      ),
    ),
  );

  Widget sectionTitle(String label) => Padding(
    padding: const EdgeInsets.fromLTRB(4, 12, 0, 6),
    child: Semantics(
      header: true,
      child: Text(
        label,
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w600,
          color: AppPalette.of(context).muted,
        ),
      ),
    ),
  );

  Widget emptyState(
    String title,
    String description, {
    bool clear = false,
    double bottomPadding = 24,
  }) => ListView(
    padding: EdgeInsets.fromLTRB(8, 24, 8, bottomPadding),
    children: [
      Text(
        title,
        style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w500),
      ),
      const SizedBox(height: 8),
      Text(
        description,
        style: TextStyle(fontSize: 13, color: AppPalette.of(context).muted),
      ),
      if (clear)
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton(
            key: const ValueKey('session-filter-clear'),
            onPressed: () => updateFilters(() {
              projectFilter = null;
              engineFilter = null;
              signalFilter = null;
            }),
            child: const Text('清除筛选'),
          ),
        ),
    ],
  );

  void prepareScopedSessions() {
    if (filteredSessions != null) return;
    int newestFirst(RemoteSessionSummary a, RemoteSessionSummary b) {
      final order = b.updatedAt.compareTo(a.updatedAt);
      return order != 0 ? order : a.id.compareTo(b.id);
    }

    signalSessions.clear();
    final sessions = <RemoteSessionSummary>[];
    for (final item in widget.sessions) {
      if (item.archived != showArchived ||
          (engineFilter != null && item.engine != engineFilter)) {
        continue;
      }
      // Keep concurrent tasks in reach even when browsing another project.
      if (_SessionSignal.of(item) case final signal? when !showArchived) {
        (signalSessions[signal] ??= []).add(item);
      }
      if (projectFilter == null || item.projectId == projectFilter) {
        sessions.add(item);
      }
    }
    for (final tasks in signalSessions.values) {
      tasks.sort(newestFirst);
    }
    sessions.sort(newestFirst);
    filteredSessions = sessions;
    pinnedSessions = [];
    unpinnedSessions = [];
    for (final session in sessions) {
      if (_SessionSignal.of(session) != null) continue;
      (session.pinned ? pinnedSessions : unpinnedSessions).add(session);
    }
    if (!signalSessions.containsKey(signalFilter)) signalFilter = null;
  }

  Widget sessionList({required double bottomPadding}) {
    final sessions = filteredSessions!;
    final signal = showArchived || searchOpen ? null : signalFilter;
    final tasks = [
      if (!searchOpen && !showArchived)
        for (final status in _SessionSignal.values)
          if (signal == null || signal == status) ...?signalSessions[status],
    ];
    if (sessions.isEmpty && tasks.isEmpty) {
      return emptyState(
        showArchived ? '没有已归档的会话' : '没有符合条件的会话',
        showArchived ? '归档后会话会保留在这里，可随时查看或恢复。' : '试试其他筛选条件，或新建会话。',
        clear: projectFilter != null || engineFilter != null,
        bottomPadding: bottomPadding,
      );
    }
    final rows = [
      if (showArchived)
        (null, sessions)
      else if (searchOpen && signalSessions.isNotEmpty) ...[
        ('置顶', sessions.where((item) => item.pinned).toList()),
        ('最近', sessions.where((item) => !item.pinned).toList()),
      ] else if (signal == null) ...[
        ('置顶', pinnedSessions),
        ('最近', unpinnedSessions),
      ],
    ].where((group) => group.$2.isNotEmpty).toList();
    final history = ListView.builder(
      key: PageStorageKey(
        'session-list-$showArchived-$projectFilter-$engineFilter'
        '${searchOpen ? '-search' : ''}',
      ),
      padding: EdgeInsets.only(
        top: showArchived ? 8 : 0,
        bottom: bottomPadding,
      ),
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      itemCount: rows.fold<int>(
        0,
        (count, group) => count + group.$2.length + (group.$1 == null ? 0 : 1),
      ),
      itemBuilder: (_, index) {
        for (final (label, items) in rows) {
          if (label != null) {
            if (index == 0) return sectionTitle(label);
            index--;
          }
          if (index < items.length) {
            return sessionRow(
              items[index],
              first: index == 0,
              last: index == items.length - 1,
            );
          }
          index -= items.length;
        }
        return null;
      },
    );
    if (tasks.isEmpty) return history;
    final liveList = ListView.builder(
      key: ValueKey('session-tasks-${signal?.name ?? 'all'}'),
      primary: false,
      shrinkWrap: true,
      padding: EdgeInsets.only(bottom: rows.isEmpty ? bottomPadding : 0),
      itemCount: tasks.length,
      itemBuilder: (_, index) => sessionRow(
        tasks[index],
        first: index == 0,
        last: index == tasks.length - 1,
      ),
    );
    if (rows.isEmpty) return liveList;
    return LayoutBuilder(
      builder: (_, constraints) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ConstrainedBox(
            constraints: BoxConstraints(maxHeight: constraints.maxHeight / 2),
            child: liveList,
          ),
          Expanded(child: history),
        ],
      ),
    );
  }

  Widget highlightedSnippet(RemoteSessionSearchResult result) {
    final start = result.matchStart.clamp(0, result.snippet.length);
    final end = result.matchEnd.clamp(start, result.snippet.length);
    final palette = AppPalette.of(context);
    return Text.rich(
      TextSpan(
        children: [
          TextSpan(text: result.snippet.substring(0, start)),
          TextSpan(
            text: result.snippet.substring(start, end),
            style: TextStyle(
              fontWeight: FontWeight.w700,
              backgroundColor: palette.navigatorAccent.withValues(alpha: 0.12),
            ),
          ),
          TextSpan(text: result.snippet.substring(end)),
        ],
      ),
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(fontSize: 13, height: 1.4, color: palette.ink),
    );
  }

  Widget searchBody() {
    if (searching) {
      return const Center(
        child: CircularProgressIndicator(semanticsLabel: '正在搜索会话'),
      );
    }
    if (searchError != null) {
      return Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Text(searchError!),
          TextButton(
            onPressed: () =>
                searchChanged(searchController.text, immediate: true),
            child: const Text('重试'),
          ),
        ],
      );
    }
    if (searchResults.isEmpty) {
      return emptyState('没有找到匹配内容', '试试会话标题或消息关键词，也可以调整项目与引擎筛选。');
    }
    return ListView.separated(
      key: const PageStorageKey('session-search-results'),
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: const EdgeInsets.only(top: 12, bottom: 20),
      itemCount: searchResults.length,
      separatorBuilder: (_, _) => const Divider(height: 1),
      itemBuilder: (_, index) {
        final result = searchResults[index];
        return ListTile(
          key: ValueKey('search-session-${result.sessionId}'),
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 12,
            vertical: 8,
          ),
          title: Text(
            result.title,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          subtitle: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const SizedBox(height: 6),
              highlightedSnippet(result),
              const SizedBox(height: 6),
              Text(
                '${projectName(result.projectId)} · ${result.engine.label} · ${result.matchCount} 条匹配内容'
                '${result.archived ? ' · 已归档，只读查看' : ''}',
                style: TextStyle(
                  fontSize: 12,
                  color: AppPalette.of(context).muted,
                ),
              ),
            ],
          ),
          onTap: mutatingId == null
              ? () => widget.onSearchResult(result)
              : null,
        );
      },
    );
  }

  void closeSearch() {
    searchFocus.unfocus();
    searchController.clear();
    searchChanged('');
    setState(() => searchOpen = false);
  }

  void openSearch() {
    setState(() => searchOpen = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && searchOpen) searchFocus.requestFocus();
    });
  }

  Future<void> chooseEngineFilter() async {
    searchFocus.unfocus();
    final value = await showAppOptionPicker<String>(
      context,
      builder: (sheetContext) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const AppOptionSheetHeader(title: '筛选引擎'),
          for (final engine in <SessionEngine?>[null, ...SessionEngine.values])
            AppOptionRow(
              key: ValueKey('session-filter-${engine?.wireName ?? 'all'}'),
              title: engine?.displayName ?? '全部引擎',
              description: '',
              boxedLeading: false,
              showDisclosure: false,
              selected: engineFilter == engine,
              onTap: () => Navigator.pop(sheetContext, engine?.wireName ?? ''),
            ),
        ],
      ),
    );
    if (!mounted || value == null) return;
    updateFilters(
      () => engineFilter = SessionEngine.values
          .where((engine) => engine.wireName == value)
          .firstOrNull,
    );
  }

  Widget navigatorMenu() => Builder(
    builder: (anchor) => _SessionIconButton(
      key: const ValueKey('session-options-menu'),
      tooltip: '更多会话选项',
      icon: PhosphorIconsRegular.dotsThree,
      onPressed: mutatingId == null ? () => openNavigatorMenu(anchor) : null,
    ),
  );

  Future<void> openNavigatorMenu(BuildContext anchor) async {
    final action = await showSessionGlassMenu<_SessionNavigatorAction>(
      context,
      anchor: anchor,
      label: '更多会话选项',
      builder: (menuContext) {
        final palette = AppPalette.of(menuContext);
        final highContrast = MediaQuery.highContrastOf(menuContext);
        return SessionGlassMenuPanel(
          surfaceKey: const ValueKey('session-options-popover'),
          children: [
            SessionGlassMenuActionRow(
              key: const ValueKey('session-engine-filter'),
              icon: PhosphorIconsRegular.funnelSimple,
              label: '筛选引擎',
              trailing: Text(
                engineFilter?.displayName ?? '全部',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.end,
                style: TextStyle(color: palette.muted, fontSize: 12),
              ),
              onTap: () =>
                  Navigator.pop(menuContext, _SessionNavigatorAction.engine),
            ),
            SessionGlassMenuActionRow(
              key: const ValueKey('session-archive-toggle'),
              icon: PhosphorIconsRegular.archive,
              label: showArchived ? '最近会话' : '已归档会话',
              onTap: () =>
                  Navigator.pop(menuContext, _SessionNavigatorAction.archive),
            ),
            Divider(
              height: 5,
              thickness: highContrast ? 1 : 0.5,
              indent: 8,
              endIndent: 8,
              color: highContrast ? palette.lineStrong : palette.line,
            ),
            SessionGlassMenuActionRow(
              key: const ValueKey('session-drawer-close'),
              icon: PhosphorIconsRegular.x,
              label: '收起会话列表',
              onTap: () =>
                  Navigator.pop(menuContext, _SessionNavigatorAction.close),
            ),
          ],
        );
      },
    );
    if (!mounted || action == null) return;
    switch (action) {
      case _SessionNavigatorAction.engine:
        await chooseEngineFilter();
      case _SessionNavigatorAction.archive:
        closeSearch();
        updateFilters(() => showArchived = !showArchived);
      case _SessionNavigatorAction.close:
        if (widget.onClose != null) {
          widget.onClose!();
        } else {
          Navigator.pop(context);
        }
    }
  }

  Widget projectSwitcher() {
    final palette = AppPalette.of(context);
    return TextButton(
      key: const ValueKey('open-project-browser'),
      onPressed: mutatingId == null ? chooseProjectFilter : null,
      style: TextButton.styleFrom(
        minimumSize: const Size(0, AppSizes.touchTarget),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        backgroundColor: palette.settingsControlFill,
        disabledBackgroundColor: palette.settingsControlFill,
        foregroundColor: palette.ink,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
      child: Row(
        children: [
          const Icon(PhosphorIconsRegular.folder, size: 17),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              projectName(projectFilter),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          const SizedBox(width: 4),
          const Icon(PhosphorIconsRegular.caretDown, size: 13),
        ],
      ),
    );
  }

  Widget projectBrowser() {
    final palette = AppPalette.of(context);
    return ListView.builder(
      key: const PageStorageKey('session-projects'),
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 20),
      itemCount: widget.projects.length + 1,
      itemBuilder: (_, index) {
        final project = index == 0 ? null : widget.projects[index - 1];
        final selected = projectFilter == project?.id;
        return _SessionGroupRow(
          first: index == 0,
          last: index == widget.projects.length,
          selected: selected,
          child: ListTile(
            key: ValueKey('project-${project?.id ?? 'all'}'),
            selected: selected,
            selectedColor: palette.ink,
            minTileHeight: 58,
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 12,
              vertical: 4,
            ),
            leading: Icon(
              project == null
                  ? PhosphorIconsRegular.folders
                  : PhosphorIconsRegular.folder,
              size: 20,
              color: palette.muted,
            ),
            title: Text(
              project?.name ?? '全部项目',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            subtitle: project == null
                ? null
                : Text(
                    project.path,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12, color: palette.muted),
                  ),
            trailing: selected
                ? Icon(
                    PhosphorIconsRegular.check,
                    size: 18,
                    color: palette.link,
                  )
                : null,
            onTap: () => updateFilters(() {
              if (projectFilter != project?.id) signalFilter = null;
              projectFilter = project?.id;
              projectsOpen = false;
            }),
          ),
        );
      },
    );
  }

  Widget sessionSignalPill(_SessionSignal signal) {
    final palette = AppPalette.of(context);
    final count = signalSessions[signal]?.length ?? 0;
    final selected = signalFilter == signal;
    final enabled = count > 0 && mutatingId == null;
    final ink = signal.ink(palette);
    final fill = signal.fill(palette);
    final highContrast = MediaQuery.highContrastOf(context);
    return Semantics(
      selected: selected,
      label: '$count 条${signal.label}会话',
      child: FilledButton(
        key: ValueKey('session-signal-${signal.name}'),
        style: FilledButton.styleFrom(
          foregroundColor: palette.ink,
          backgroundColor: fill,
          disabledBackgroundColor: palette.settingsControlFill,
          disabledForegroundColor: palette.inactive,
          minimumSize: const Size(0, 32),
          tapTargetSize: MaterialTapTargetSize.padded,
          visualDensity: VisualDensity.standard,
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          shape: const StadiumBorder(),
          side: selected
              ? BorderSide(color: ink, width: 1.25)
              : highContrast
              ? BorderSide(color: palette.lineStrong)
              : BorderSide.none,
          textStyle: Theme.of(context).textTheme.labelLarge?.copyWith(
            fontSize: 12,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
          ),
        ),
        onPressed: enabled
            ? () => setState(() => signalFilter = selected ? null : signal)
            : null,
        child: ExcludeSemantics(
          child: Wrap(
            spacing: 5,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (signal == _SessionSignal.running)
                TickerMode(
                  enabled: count > 0,
                  child: ThinkingOrbIcon(
                    size: 14,
                    color: enabled ? ink : palette.inactive,
                  ),
                )
              else
                Container(
                  width: 14,
                  height: 14,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: ink.withValues(alpha: 0.14),
                    shape: BoxShape.circle,
                  ),
                  child: Container(
                    width: 5.5,
                    height: 5.5,
                    decoration: BoxDecoration(
                      color: enabled ? ink : palette.inactive,
                      shape: BoxShape.circle,
                    ),
                  ),
                ),
              Text(signal.label),
              RollingNumber(
                text: count > 99 ? '99+' : '$count',
                value: count,
                style: TextStyle(
                  fontFamily: AppTypography.codeFontFamily,
                  fontFamilyFallback: AppTypography.codeFontFamilyFallback,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget header() {
    final palette = AppPalette.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
      child: Row(
        children: [
          if (projectsOpen || searchOpen || showArchived) ...[
            _SessionIconButton(
              key: const ValueKey('session-view-back'),
              tooltip: '返回会话列表',
              icon: PhosphorIconsRegular.caretLeft,
              onPressed: mutatingId == null ? backToSessionList : null,
            ),
            const SizedBox(width: 4),
            Expanded(
              child: searchOpen && !projectsOpen
                  ? searchField()
                  : Semantics(
                      header: true,
                      child: Text(
                        projectsOpen ? '选择项目' : '已归档',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w600,
                          color: palette.ink,
                        ),
                      ),
                    ),
            ),
            if (showArchived && !searchOpen && !projectsOpen) navigatorMenu(),
          ] else ...[
            Expanded(child: projectSwitcher()),
            const SizedBox(width: 4),
            if (widget.onSyncDesktop != null)
              _SessionIconButton(
                key: const ValueKey('open-native-session-picker'),
                tooltip: '同步电脑会话',
                icon: PhosphorIconsRegular.arrowsClockwise,
                onPressed: busy ? null : widget.onSyncDesktop,
              ),
            navigatorMenu(),
          ],
        ],
      ),
    );
  }

  void backToSessionList() {
    if (projectsOpen) {
      setState(() => projectsOpen = false);
    } else if (searchOpen) {
      closeSearch();
    } else if (showArchived) {
      updateFilters(() => showArchived = false);
    }
  }

  Widget searchField() {
    final palette = AppPalette.of(context);
    final border = OutlineInputBorder(
      borderRadius: BorderRadius.circular(12),
      borderSide: MediaQuery.highContrastOf(context)
          ? BorderSide(color: palette.lineStrong)
          : BorderSide.none,
    );
    return TextField(
      key: const ValueKey('session-search-field'),
      controller: searchController,
      focusNode: searchFocus,
      textInputAction: TextInputAction.search,
      style: const TextStyle(fontSize: 15),
      onChanged: searchChanged,
      onSubmitted: (value) => searchChanged(value, immediate: true),
      decoration: InputDecoration(
        hintText: '搜索标题与消息',
        filled: true,
        fillColor: palette.settingsControlFill,
        border: border,
        enabledBorder: border,
        focusedBorder: border.copyWith(
          borderSide: BorderSide(color: palette.link),
        ),
        contentPadding: const EdgeInsets.symmetric(
          vertical: 12,
          horizontal: 12,
        ),
        suffixIcon: searchController.text.isEmpty
            ? null
            : IconButton(
                key: const ValueKey('session-search-clear'),
                tooltip: '清除搜索',
                onPressed: () {
                  searchController.clear();
                  searchChanged('');
                },
                icon: const Icon(PhosphorIconsRegular.x, size: 18),
              ),
      ),
    );
  }

  Widget thumbDock(bool canCreate) {
    final palette = AppPalette.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
      child: Row(
        children: [
          Expanded(
            child: ChatGlass(
              shape: const StadiumBorder(),
              material: ChatGlassMaterial.clearRim,
              blurWhileScrolling: true,
              child: TextButton(
                key: const ValueKey('session-search-open'),
                onPressed: mutatingId == null ? openSearch : null,
                style: TextButton.styleFrom(
                  minimumSize: const Size(0, AppSizes.touchTarget),
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  foregroundColor: palette.ink,
                  shape: const StadiumBorder(),
                ),
                child: Row(
                  children: [
                    const Icon(PhosphorIconsRegular.magnifyingGlass, size: 18),
                    const SizedBox(width: 8),
                    const Expanded(
                      child: Text(
                        '搜索会话',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(width: 12),
          SignalPressEffect(
            enabled: canCreate,
            child: SizedBox.square(
              dimension: AppSizes.touchTarget,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  boxShadow: canCreate
                      ? AppElevation.surfaceCard(context: context)
                      : null,
                ),
                child: IconButton.filled(
                  key: const ValueKey('create-session'),
                  tooltip: '新建会话',
                  onPressed: canCreate ? createSession : null,
                  style: IconButton.styleFrom(
                    backgroundColor: palette.cta,
                    foregroundColor: palette.onCta,
                    disabledBackgroundColor: palette.composerControlRest,
                    disabledForegroundColor: palette.inactive,
                    shape: const CircleBorder(),
                    side: MediaQuery.highContrastOf(context)
                        ? BorderSide(color: palette.ink)
                        : null,
                  ),
                  icon: const Icon(
                    key: ValueKey('create-session-plus'),
                    PhosphorIconsRegular.plus,
                    size: 22,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final keyboardInset = MediaQuery.viewInsetsOf(context).bottom;
    final showDock = keyboardInset == 0 && !searchOpen;
    final canCreate = !busy && widget.projects.isNotEmpty;
    if (!projectsOpen && searchQuery.isEmpty) prepareScopedSessions();
    return PopScope(
      canPop:
          mutatingId == null && !projectsOpen && !searchOpen && !showArchived,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && mutatingId == null) backToSessionList();
      },
      child: Material(
        key: const ValueKey('session-navigator-page'),
        color: palette.settingsCanvas,
        child: SafeArea(
          child: Padding(
            padding: EdgeInsets.only(bottom: keyboardInset),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                header(),
                if (projectsOpen)
                  Expanded(child: projectBrowser())
                else ...[
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (searchOpen)
                          Row(
                            children: [
                              Expanded(child: projectSwitcher()),
                              const SizedBox(width: 4),
                              Flexible(
                                child: TextButton(
                                  key: const ValueKey('session-engine-filter'),
                                  onPressed: mutatingId == null
                                      ? chooseEngineFilter
                                      : null,
                                  child: Text(
                                    engineFilter?.displayName ?? '全部引擎',
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    textAlign: TextAlign.center,
                                    style: const TextStyle(fontSize: 13),
                                  ),
                                ),
                              ),
                            ],
                          )
                        else ...[
                          if (showArchived) projectSwitcher(),
                          if (!showArchived && signalSessions.isNotEmpty)
                            Row(
                              spacing: 6,
                              children: [
                                for (final signal in _SessionSignal.values)
                                  Expanded(child: sessionSignalPill(signal)),
                              ],
                            ),
                          if (engineFilter != null)
                            TextButton.icon(
                              key: const ValueKey('session-engine-clear'),
                              onPressed: () =>
                                  updateFilters(() => engineFilter = null),
                              icon: const Icon(
                                PhosphorIconsRegular.x,
                                size: 14,
                              ),
                              label: Text(
                                engineFilter!.displayName,
                                style: const TextStyle(fontSize: 13),
                              ),
                            ),
                        ],
                        if (widget.running)
                          Padding(
                            padding: const EdgeInsets.fromLTRB(8, 4, 8, 8),
                            child: Text(
                              '任务或附件操作中，暂不能新建或整理会话。',
                              style: TextStyle(
                                fontSize: 12,
                                color: palette.muted,
                              ),
                            ),
                          ),
                        if (mutationError != null)
                          Padding(
                            padding: const EdgeInsets.fromLTRB(8, 4, 8, 8),
                            child: Semantics(
                              liveRegion: true,
                              child: Text(
                                mutationError!,
                                style: TextStyle(
                                  fontSize: 12,
                                  color: palette.danger,
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                  Expanded(
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 16),
                          child: searchQuery.isEmpty
                              ? sessionList(bottomPadding: showDock ? 88 : 20)
                              : searchBody(),
                        ),
                        if (showDock) ...[
                          Positioned(
                            left: 0,
                            right: 0,
                            bottom: 0,
                            height: 84,
                            child: IgnorePointer(
                              child: DecoratedBox(
                                decoration: BoxDecoration(
                                  gradient: LinearGradient(
                                    begin: Alignment.topCenter,
                                    end: Alignment.bottomCenter,
                                    colors: [
                                      palette.settingsCanvas.withValues(
                                        alpha: 0,
                                      ),
                                      palette.settingsCanvas,
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                          Positioned(
                            left: 0,
                            right: 0,
                            bottom: 0,
                            child: thumbDock(canCreate),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _TaskDisplay extends StatelessWidget {
  const _TaskDisplay({super.key, required this.signal});

  final _SessionSignal signal;

  @override
  Widget build(BuildContext context) {
    Widget screen(bool stride) => CustomPaint(
      size: const Size.square(38),
      painter: _TaskDisplayPainter(signal, stride),
    );
    if (signal == _SessionSignal.attention ||
        MediaQuery.disableAnimationsOf(context)) {
      return screen(false);
    }
    return RepaintBoundary(
      child: TweenAnimationBuilder<int>(
        tween: StepTween(begin: 0, end: 4),
        duration: const Duration(milliseconds: 720),
        builder: (_, frame, _) => screen(frame.isOdd),
      ),
    );
  }
}

class _TaskDisplayPainter extends CustomPainter {
  const _TaskDisplayPainter(this.signal, this.stride);

  final _SessionSignal signal;
  final bool stride;
  static const running = [
    '       ##    ',
    '       #     ',
    '    ######## ',
    ' - ##########',
    '   ###  #  ##',
    '-- ###  #  ##',
    '   ##########',
    ' -  ######## ',
    '     #   #   ',
    '   ##     ## ',
  ];
  static const waiting = [
    '            #',
    '    ##      #',
    '     #      #',
    '  ########   ',
    ' ########## #',
    ' ##  ##  ##  ',
    ' ##  ##  ##  ',
    ' ##########  ',
    '  ########   ',
    '  ##    ##   ',
  ];

  @override
  void paint(Canvas canvas, Size size) {
    final pixels = signal == _SessionSignal.attention ? waiting : running;
    final light = signal.ink(AppPalette.dark);
    final paint = Paint()..color = const Color(0xFF202433);
    canvas.drawRRect(
      RRect.fromRectAndRadius(Offset.zero & size, const Radius.circular(11)),
      paint,
    );
    canvas.translate((size.width - 26) / 2, (size.height - 20) / 2);
    final dim = light.withValues(alpha: 0.09);
    final trail = light.withValues(alpha: 0.65);
    for (var y = 0; y < pixels.length; y++) {
      final row = stride && y == 9 ? '     ## ##   ' : pixels[y];
      for (var x = 0; x < row.length; x++) {
        paint.color = switch (row[x]) {
          '#' => light,
          '-' when !stride => trail,
          _ => dim,
        };
        canvas.drawRect(Rect.fromLTWH(x * 2.0, y * 2.0, 1.75, 1.75), paint);
      }
    }
  }

  @override
  bool shouldRepaint(_TaskDisplayPainter oldDelegate) =>
      oldDelegate.signal != signal || oldDelegate.stride != stride;
}

class _SessionIconButton extends StatelessWidget {
  const _SessionIconButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onPressed,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return SizedBox.square(
      dimension: AppSizes.touchTarget,
      child: IconButton(
        onPressed: onPressed,
        tooltip: tooltip,
        padding: EdgeInsets.zero,
        icon: DecoratedBox(
          decoration: BoxDecoration(
            color: palette.settingsControlFill,
            shape: BoxShape.circle,
          ),
          child: SizedBox.square(
            dimension: 32,
            child: Center(
              child: Icon(
                icon,
                size: 17,
                color: onPressed == null ? palette.inactive : palette.muted,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _SessionGroupRow extends StatelessWidget {
  const _SessionGroupRow({
    required this.first,
    required this.last,
    required this.selected,
    required this.child,
  });

  final bool first;
  final bool last;
  final bool selected;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final highContrast = MediaQuery.highContrastOf(context);
    final borderColor = highContrast
        ? palette.lineStrong
        : palette.settingsCardBorder;
    final thickness = highContrast ? 1.0 : 0.5;
    const corner = Radius.circular(18);
    final innerCorner = Radius.circular(18 - thickness);
    final radius = BorderRadius.vertical(
      top: first ? corner : Radius.zero,
      bottom: last ? corner : Radius.zero,
    );
    final innerRadius = BorderRadius.vertical(
      top: first ? innerCorner : Radius.zero,
      bottom: last ? innerCorner : Radius.zero,
    );
    return DecoratedBox(
      decoration: BoxDecoration(color: borderColor, borderRadius: radius),
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          thickness,
          first ? thickness : 0,
          thickness,
          last ? thickness : 0,
        ),
        child: Material(
          color: selected
              ? Color.alphaBlend(
                  palette.composerControlRest,
                  palette.settingsCard,
                )
              : palette.settingsCard,
          borderRadius: innerRadius,
          clipBehavior: first || last ? Clip.antiAlias : Clip.none,
          child: DecoratedBox(
            position: DecorationPosition.foreground,
            decoration: BoxDecoration(
              borderRadius: innerRadius,
              border: selected && highContrast
                  ? Border.all(color: palette.ink)
                  : null,
            ),
            child: Stack(
              children: [
                child,
                if (!first)
                  PositionedDirectional(
                    top: 0,
                    start: 12,
                    end: 12,
                    height: 0.5,
                    child: IgnorePointer(child: ColoredBox(color: borderColor)),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _NewSessionSheet extends StatefulWidget {
  const _NewSessionSheet({
    required this.projects,
    required this.initialProjectId,
    required this.initialEngine,
    required this.isBusy,
    required this.onCreate,
    required this.onOpenDirectory,
  });

  final List<RemoteProjectSummary> projects;
  final String initialProjectId;
  final SessionEngine initialEngine;
  final bool Function() isBusy;
  final FutureOr<void> Function(String, SessionEngine) onCreate;
  final ValueChanged<SessionEngine>? onOpenDirectory;

  @override
  State<_NewSessionSheet> createState() => _NewSessionSheetState();
}

class _NewSessionSheetState extends State<_NewSessionSheet> {
  late String projectId = widget.initialProjectId;
  late SessionEngine engine = widget.initialEngine;
  bool projectsOpen = false;
  bool creating = false;
  bool failed = false;

  void dismiss() {
    if (!creating) Navigator.pop(context);
  }

  Future<void> submit() async {
    if (creating || widget.isBusy()) return;
    setState(() {
      creating = true;
      failed = false;
    });
    try {
      await widget.onCreate(projectId, engine);
      if (mounted) Navigator.pop(context, true);
    } catch (_) {
      if (!mounted) return;
      setState(() {
        creating = false;
        failed = true;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final media = MediaQuery.of(context);
    final widthClass = windowWidthClassOf(context);
    final compact = widthClass == WindowWidthClass.compact;
    final expanded = widthClass == WindowWidthClass.expanded;
    final radius = const Radius.circular(AppRadii.overlay);
    final shape = RoundedSuperellipseBorder(
      borderRadius: expanded
          ? BorderRadius.all(radius)
          : BorderRadius.vertical(top: radius),
      side: BorderSide(
        color: media.highContrast
            ? palette.lineStrong
            : palette.settingsCardBorder,
        width: media.highContrast ? 1 : 0.5,
      ),
    );
    final surface = SnapshotWhileAnimating(
      child: DecoratedBox(
        decoration: ShapeDecoration(
          color: palette.settingsCanvas,
          shape: shape,
          shadows: AppElevation.overlay(context: context),
        ),
        child: ClipPath(
          clipper: ShapeBorderClipper(shape: shape),
          child: Material(
            type: MaterialType.transparency,
            child: SafeArea(
              top: false,
              left: false,
              right: false,
              bottom: !expanded,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  buildHeader(palette),
                  Flexible(child: buildBody(palette, media.disableAnimations)),
                  buildFooter(palette, media.highContrast),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    final animation = ModalRoute.of(context)!.animation!;
    return PopScope(
      canPop: !creating,
      child: Stack(
        fit: StackFit.expand,
        children: [
          SheetScrim(onTap: creating ? null : dismiss),
          Padding(
            padding: EdgeInsets.fromLTRB(
              media.padding.left + (compact ? 0 : 16),
              media.padding.top + 8,
              media.padding.right + (compact ? 0 : 16),
              media.viewInsets.bottom +
                  (expanded ? max(8.0, media.padding.bottom) : 0),
            ),
            child: Align(
              alignment: expanded ? Alignment.center : Alignment.bottomCenter,
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: adaptiveSheetMaxWidth(context, wideWidth: 520),
                  maxHeight: media.size.height * 0.94,
                ),
                child: expanded
                    ? FadeTransition(opacity: animation, child: surface)
                    : SlideTransition(
                        position: animation.drive(
                          Tween(
                            begin: const Offset(0, 1),
                            end: Offset.zero,
                          ).chain(CurveTween(curve: AppMotion.enter)),
                        ),
                        child: surface,
                      ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget buildBody(AppPalette palette, bool reduceMotion) {
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const _SettingsSectionLabel('工作目录'),
          const SizedBox(height: 6),
          buildProjectCard(palette, reduceMotion),
          const SizedBox(height: 16),
          const _SettingsSectionLabel('会话引擎'),
          const SizedBox(height: 6),
          _SettingsGroupCard(
            children: [
              _NewSessionEngineControl(
                selected: engine,
                onSelected: creating
                    ? null
                    : (option) => setState(() => engine = option),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget buildHeader(AppPalette palette) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 10, 10, 0),
      child: Column(
        children: [
          Container(
            width: 32,
            height: 4,
            margin: const EdgeInsets.only(right: 10, bottom: 8),
            decoration: BoxDecoration(
              color: palette.lineStrong.withValues(alpha: 0.6),
              borderRadius: BorderRadius.circular(AppRadii.pill),
            ),
          ),
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Semantics(
                      header: true,
                      child: Text(
                        '新建会话',
                        style: TextStyle(
                          color: palette.ink,
                          fontSize: 20,
                          fontWeight: FontWeight.w700,
                          letterSpacing: -0.3,
                          height: 1.2,
                        ),
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '每个会话独立保存引擎，创建后不可更改',
                      style: TextStyle(
                        fontSize: 12,
                        height: 1.35,
                        color: palette.muted,
                      ),
                    ),
                  ],
                ),
              ),
              _SessionIconButton(
                tooltip: '关闭',
                onPressed: creating ? null : dismiss,
                icon: PhosphorIconsRegular.x,
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget buildProjectCard(AppPalette palette, bool reduceMotion) {
    final project = widget.projects
        .where((item) => item.id == projectId)
        .firstOrNull;
    final canSwitch = widget.projects.length > 1;
    final expanded = canSwitch && projectsOpen;
    final projectList = !expanded
        ? const SizedBox.shrink()
        : Column(
            children: [
              const _SettingsDivider(),
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 240),
                child: ListView.separated(
                  shrinkWrap: true,
                  primary: false,
                  padding: EdgeInsets.zero,
                  itemCount: widget.projects.length,
                  separatorBuilder: (_, _) => const _SettingsDivider(),
                  itemBuilder: (_, index) {
                    final item = widget.projects[index];
                    final selected = item.id == projectId;
                    return Semantics(
                      selected: selected,
                      child: _NewSessionProjectRow(
                        key: ValueKey('project-${item.id}'),
                        title: item.name,
                        path: item.path,
                        leading: const SizedBox(width: 32),
                        selected: selected,
                        trailing: selected
                            ? Icon(
                                PhosphorIconsRegular.check,
                                size: 17,
                                color: palette.link,
                              )
                            : null,
                        onTap: creating
                            ? null
                            : () => setState(() {
                                projectId = item.id;
                                projectsOpen = false;
                              }),
                      ),
                    );
                  },
                ),
              ),
            ],
          );
    return _SettingsGroupCard(
      children: [
        Semantics(
          expanded: canSwitch ? expanded : null,
          child: _NewSessionProjectRow(
            key: const ValueKey('create-project-picker'),
            title: project?.name ?? '选择项目',
            path: project?.path ?? '',
            leading: Container(
              width: 32,
              height: 32,
              decoration: BoxDecoration(
                color: palette.settingsControlFill,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(
                PhosphorIconsRegular.folder,
                size: 17,
                color: palette.ink,
              ),
            ),
            trailing: canSwitch
                ? DecoratedBox(
                    decoration: ShapeDecoration(
                      color: palette.settingsControlFill,
                      shape: const StadiumBorder(),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 4,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            expanded ? '收起' : '切换',
                            style: TextStyle(
                              fontSize: 11.5,
                              color: palette.muted,
                            ),
                          ),
                          const SizedBox(width: 4),
                          Icon(
                            expanded
                                ? PhosphorIconsRegular.caretUp
                                : PhosphorIconsRegular.caretDown,
                            size: 12,
                            color: palette.muted,
                          ),
                        ],
                      ),
                    ),
                  )
                : null,
            onTap: canSwitch && !creating
                ? () => setState(() => projectsOpen = !projectsOpen)
                : null,
          ),
        ),
        if (reduceMotion)
          projectList
        else
          AnimatedSize(
            alignment: Alignment.topCenter,
            duration: AppMotion.fast,
            curve: AppMotion.enter,
            child: projectList,
          ),
        if (widget.onOpenDirectory case final openDirectory?) ...[
          const _SettingsDivider(),
          _SettingsNavRow(
            key: const ValueKey('open-computer-directory'),
            icon: PhosphorIconsRegular.folderOpen,
            title: '打开电脑目录',
            onTap: creating
                ? null
                : () {
                    if (creating) return;
                    Navigator.pop(context);
                    openDirectory(engine);
                  },
          ),
        ],
      ],
    );
  }

  Widget buildFooter(AppPalette palette, bool highContrast) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (failed) ...[
            Semantics(
              liveRegion: true,
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 8,
                ),
                decoration: BoxDecoration(
                  color: palette.danger.withValues(
                    alpha: palette.brightness == Brightness.dark ? 0.16 : 0.09,
                  ),
                  borderRadius: BorderRadius.circular(12),
                  border: highContrast
                      ? Border.all(color: palette.danger)
                      : null,
                ),
                child: Row(
                  children: [
                    Icon(
                      PhosphorIconsRegular.warningCircle,
                      size: 16,
                      color: palette.danger,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        '新建失败，请重试。所选项目与引擎已保留。',
                        style: TextStyle(fontSize: 12.5, color: palette.danger),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 8),
          ],
          FilledButton(
            key: const ValueKey('create-session-confirm'),
            onPressed: creating || widget.isBusy() ? null : submit,
            style: FilledButton.styleFrom(
              minimumSize: const Size(double.infinity, 50),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
              ),
              backgroundColor: palette.cta,
              foregroundColor: palette.onCta,
              disabledBackgroundColor: creating ? palette.cta : null,
              disabledForegroundColor: creating ? palette.onCta : null,
            ),
            child: creating
                ? Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      SizedBox.square(
                        dimension: 16,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: palette.onCta,
                        ),
                      ),
                      const SizedBox(width: 8),
                      const Flexible(child: Text('正在新建…')),
                    ],
                  )
                : const Text('新建会话'),
          ),
        ],
      ),
    );
  }
}

class _NewSessionProjectRow extends StatelessWidget {
  const _NewSessionProjectRow({
    super.key,
    required this.title,
    required this.path,
    required this.leading,
    required this.onTap,
    this.trailing,
    this.selected,
  });

  final String title;
  final String path;
  final Widget leading;
  final Widget? trailing;
  final bool? selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        onTap: onTap,
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: selected == null ? 60 : 48),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            child: Row(
              children: [
                leading,
                const SizedBox(width: 11),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: palette.ink,
                          fontSize: selected == null ? 15 : 14,
                          fontWeight: selected == false
                              ? FontWeight.w500
                              : FontWeight.w600,
                          height: 1.25,
                        ),
                      ),
                      if (path.isNotEmpty)
                        Text(
                          path,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: palette.muted,
                            fontSize: 11.5,
                            height: 1.25,
                            fontFamily: AppTypography.codeFontFamily,
                            fontFamilyFallback:
                                AppTypography.codeFontFamilyFallback,
                          ),
                        ),
                    ],
                  ),
                ),
                if (trailing != null) ...[const SizedBox(width: 8), trailing!],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _NewSessionEngineControl extends StatelessWidget {
  const _NewSessionEngineControl({
    required this.selected,
    required this.onSelected,
  });

  final SessionEngine selected;
  final ValueChanged<SessionEngine>? onSelected;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return Padding(
      padding: const EdgeInsets.all(6),
      child: SegmentedPillControl(
        value: selected,
        onChanged: onSelected,
        options: [
          for (final option in SessionEngine.values)
            SegmentedPillOption(
              key: ValueKey('session-engine-${option.wireName}'),
              value: option,
              label: option.displayName,
              description: option == SessionEngine.claude
                  ? 'Anthropic'
                  : 'OpenAI CLI',
              leading: Container(
                width: 28,
                height: 28,
                padding: const EdgeInsets.all(5),
                decoration: BoxDecoration(
                  color: palette.brightness == Brightness.dark
                      ? const Color(0xFFF5F6F8)
                      : palette.settingsCanvas,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                    color: palette.settingsCardBorder,
                    width: 0.5,
                  ),
                ),
                child: Image.asset(
                  option == SessionEngine.claude
                      ? 'assets/brands/claude-mark.png'
                      : 'assets/brands/openai-mark.png',
                  excludeFromSemantics: true,
                  filterQuality: FilterQuality.high,
                ),
              ),
            ),
        ],
      ),
    );
  }
}
