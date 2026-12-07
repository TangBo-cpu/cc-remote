import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:http/http.dart' as http;

import 'noto_icon.dart';
import 'data/peer_transport.dart';
import 'signal_console_theme.dart';
import 'workspace_diff_view.dart';
import 'workspace_paths.dart';

Future<void> showWorkspaceDrawer(
  BuildContext context, {
  required Uri origin,
  required String token,
  required String workspaceName,
  bool demoMode = false,
  int initialTab = 0,
  String? initialPath,
}) {
  if (initialTab == 1 || (initialPath?.trim().isNotEmpty ?? false)) {
    return Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => Scaffold(
          body: SafeArea(
            child: WorkspaceDrawer(
              origin: origin,
              token: token,
              workspaceName: workspaceName,
              demoMode: demoMode,
              initialTab: initialTab,
              initialPath: initialPath,
              fullScreen: true,
            ),
          ),
        ),
      ),
    );
  }
  final reduceMotion = MediaQuery.disableAnimationsOf(context);
  return showGeneralDialog<void>(
    context: context,
    barrierDismissible: true,
    barrierLabel: '关闭工作区',
    // Transparent: the fading framework barrier marks the whole overlay dirty
    // every frame and re-renders the chat (blurs included). SheetScrim below
    // fades inside its own repaint boundary instead.
    barrierColor: Colors.transparent,
    transitionDuration: reduceMotion ? Duration.zero : AppMotion.standard,
    pageBuilder: (context, animation, secondaryAnimation) => Stack(
      children: [
        const SheetScrim(),
        Align(
          alignment: Alignment.centerLeft,
          child: SafeArea(
            child: SizedBox(
              width: math.min(MediaQuery.sizeOf(context).width * 0.92, 520),
              height: double.infinity,
              // The slide-in transition then shifts this cached layer instead
              // of re-rasterizing the drawer per frame.
              child: RepaintBoundary(
                child: WorkspaceDrawer(
                  origin: origin,
                  token: token,
                  workspaceName: workspaceName,
                  demoMode: demoMode,
                  initialTab: initialTab,
                  initialPath: initialPath,
                ),
              ),
            ),
          ),
        ),
      ],
    ),
    transitionBuilder: (context, animation, secondaryAnimation, child) {
      if (reduceMotion) return child;
      return SlideTransition(
        position: Tween<Offset>(
          begin: const Offset(-1, 0),
          end: Offset.zero,
        ).animate(CurvedAnimation(parent: animation, curve: AppMotion.enter)),
        child: FadeTransition(opacity: animation, child: child),
      );
    },
  );
}

class WorkspaceDrawer extends StatefulWidget {
  const WorkspaceDrawer({
    super.key,
    required this.origin,
    required this.token,
    required this.workspaceName,
    this.demoMode = false,
    this.api,
    this.initialTab = 0,
    this.initialPath,
    this.fullScreen = false,
  });

  final Uri origin;
  final String token;
  final String workspaceName;
  final bool demoMode;
  final WorkspaceApi? api;
  final int initialTab;
  final String? initialPath;
  final bool fullScreen;

  @override
  State<WorkspaceDrawer> createState() => _WorkspaceDrawerState();
}

class _WorkspaceDrawerState extends State<WorkspaceDrawer> {
  AppPalette get palette => AppPalette.of(context);
  late final WorkspaceApi api;
  WorkspaceSnapshot? snapshot;
  WorkspaceDocument? document;
  bool loading = true;
  bool failed = false;
  late int tab = widget.initialTab.clamp(0, 1);
  bool didOpenInitialPath = false;

  @override
  void initState() {
    super.initState();
    api =
        widget.api ??
        WorkspaceApi(
          origin: widget.origin,
          token: widget.token,
          demoMode: widget.demoMode,
        );
    refresh();
  }

  @override
  void dispose() {
    api.close();
    super.dispose();
  }

  Future<void> refresh() async {
    setState(() {
      loading = true;
      failed = false;
    });
    try {
      final next = await api.snapshot();
      if (!mounted) return;
      setState(() {
        snapshot = next;
        loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        failed = true;
        loading = false;
      });
    }
    if (!mounted) return;
    await openInitialPathIfNeeded();
  }

  Future<void> openInitialPathIfNeeded() async {
    final path = widget.initialPath;
    if (didOpenInitialPath || path == null || path.trim().isEmpty) return;
    didOpenInitialPath = true;
    await openResolvedPath(path);
  }

  Future<void> openResolvedPath(String rawPath) async {
    final path = normalizeWorkspacePath(rawPath);
    if (path == null || path.isEmpty) return;
    final data = snapshot;
    if (data != null) {
      for (final change in data.changes) {
        if (change.path == path || change.previousPath == path) {
          setState(() => tab = 1);
          await openChange(change);
          return;
        }
      }
    }
    await openFile(path);
  }

  Future<void> openFile(String path) async {
    setState(() => document = WorkspaceDocument.loading(path));
    try {
      final next = await api.file(path);
      if (mounted) setState(() => document = next);
    } catch (_) {
      if (mounted) setState(() => document = WorkspaceDocument.failed(path));
    }
  }

  Future<void> openChange(WorkspaceChange change) async {
    return openDiff(
      change,
      staged: change.unstaged == null && change.staged != null,
    );
  }

  Future<void> openDiff(WorkspaceChange change, {required bool staged}) async {
    setState(() => document = WorkspaceDocument.loading(change.path));
    try {
      final diff = await api.diff(change.path, staged: staged);
      if (!mounted) return;
      if (diff.trim().isEmpty && change.unstaged == '?') {
        await openFile(change.path);
        return;
      }
      setState(() => document = WorkspaceDocument.diff(change.path, diff));
    } catch (_) {
      if (mounted) {
        setState(() => document = WorkspaceDocument.failed(change.path));
      }
    }
  }

  Future<void> copyDocument() async {
    final current = document;
    if (current == null || current.loading || current.failed) return;
    String message;
    try {
      await Clipboard.setData(ClipboardData(text: current.content));
      message = current.isDiff ? '差异已复制' : '文件内容已复制';
    } catch (_) {
      message = '复制失败，请重试';
    }
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final page = document == null
        ? KeyedSubtree(
            key: const ValueKey('workspace-browser-page'),
            child: _browser(),
          )
        : KeyedSubtree(
            key: const ValueKey('workspace-document-page'),
            child: _document(),
          );
    return Material(
      color: Colors.transparent,
      child: Container(
        margin: widget.fullScreen ? EdgeInsets.zero : const EdgeInsets.all(8),
        decoration: BoxDecoration(
          color: widget.fullScreen ? palette.surface : palette.glassStrong,
          borderRadius: widget.fullScreen
              ? BorderRadius.zero
              : BorderRadius.circular(AppRadii.surface),
          boxShadow: widget.fullScreen
              ? null
              : AppElevation.floatingOverlay(context: context),
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          children: [
            _header(),
            Divider(height: 1, color: palette.line),
            Expanded(
              child: AnimatedSwitcher(
                duration: reduceMotion ? Duration.zero : AppMotion.standard,
                reverseDuration: reduceMotion ? Duration.zero : AppMotion.fast,
                switchInCurve: AppMotion.enter,
                switchOutCurve: AppMotion.exit,
                layoutBuilder: (currentChild, previousChildren) => Stack(
                  fit: StackFit.expand,
                  children: [...previousChildren, ?currentChild],
                ),
                transitionBuilder: (child, animation) {
                  final documentPage =
                      child.key == const ValueKey('workspace-document-page');
                  final position = Tween<Offset>(
                    begin: Offset(documentPage ? 0.08 : -0.08, 0),
                    end: Offset.zero,
                  ).animate(animation);
                  return FadeTransition(
                    opacity: animation,
                    child: SlideTransition(position: position, child: child),
                  );
                },
                child: page,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _header() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 9, 8, 9),
      child: Row(
        children: [
          IconButton(
            onPressed: document == null
                ? () => Navigator.pop(context)
                : () => setState(() => document = null),
            icon: AnimatedSwitcher(
              duration: MediaQuery.disableAnimationsOf(context)
                  ? Duration.zero
                  : AppMotion.fast,
              transitionBuilder: (child, animation) => FadeTransition(
                opacity: animation,
                child: ScaleTransition(
                  scale: Tween<double>(begin: 0.25, end: 1).animate(animation),
                  child: child,
                ),
              ),
              child: SmartIcon(
                document == null ? LucideIcons.x : LucideIcons.arrowLeft,
                key: ValueKey(document == null ? 'close' : 'back'),
              ),
            ),
            tooltip: document == null ? '关闭' : '返回文件列表',
          ),
          const SizedBox(width: 2),
          Expanded(
            child: AnimatedSwitcher(
              duration: MediaQuery.disableAnimationsOf(context)
                  ? Duration.zero
                  : AppMotion.standard,
              switchInCurve: AppMotion.enter,
              switchOutCurve: AppMotion.exit,
              transitionBuilder: (child, animation) => FadeTransition(
                opacity: animation,
                child: SlideTransition(
                  position: Tween<Offset>(
                    begin: const Offset(0.04, 0),
                    end: Offset.zero,
                  ).animate(animation),
                  child: child,
                ),
              ),
              child: Column(
                key: ValueKey(document?.path ?? 'workspace-root'),
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    document?.path.split('/').last ?? widget.workspaceName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: palette.ink,
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  Text(
                    document?.path ?? _workspaceSubtitle(),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: palette.muted,
                      fontSize: 12,
                      fontFamily: AppTypography.codeFontFamily,
                      fontFamilyFallback: AppTypography.codeFontFamilyFallback,
                    ),
                  ),
                ],
              ),
            ),
          ),
          AnimatedSwitcher(
            duration: MediaQuery.disableAnimationsOf(context)
                ? Duration.zero
                : AppMotion.fast,
            child: document == null
                ? IconButton(
                    key: const ValueKey('workspace-refresh'),
                    onPressed: loading ? null : refresh,
                    icon: const SmartIcon(LucideIcons.refreshCw),
                    tooltip: '刷新工作区',
                  )
                : IconButton(
                    key: const ValueKey('workspace-document-copy'),
                    onPressed: document!.loading || document!.failed
                        ? null
                        : copyDocument,
                    icon: const SmartIcon(LucideIcons.copy),
                    tooltip: document!.isDiff ? '复制差异' : '复制文件内容',
                  ),
          ),
        ],
      ),
    );
  }

  String _workspaceSubtitle() {
    final data = snapshot;
    if (data == null) return '正在读取工作区';
    if (!data.gitAvailable) return '${data.files.length} 个文件';
    final branch = data.branch == null ? '' : ' · ${data.branch}';
    return '${data.files.length} 个文件$branch';
  }

  Widget _browser() {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 8),
          child: Container(
            padding: const EdgeInsets.all(3),
            decoration: BoxDecoration(
              color: palette.control,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Stack(
              children: [
                Positioned.fill(
                  child: AnimatedAlign(
                    key: const ValueKey('workspace-tab-indicator'),
                    duration: MediaQuery.disableAnimationsOf(context)
                        ? Duration.zero
                        : AppMotion.fast,
                    curve: AppMotion.enter,
                    alignment: tab == 0
                        ? Alignment.centerLeft
                        : Alignment.centerRight,
                    child: FractionallySizedBox(
                      widthFactor: 0.5,
                      heightFactor: 1,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: palette.surface,
                          borderRadius: BorderRadius.circular(9),
                        ),
                      ),
                    ),
                  ),
                ),
                Row(
                  children: [
                    _tabButton(0, LucideIcons.folder, '文件'),
                    _tabButton(
                      1,
                      LucideIcons.gitCompare,
                      '修改${snapshot == null ? '' : ' ${snapshot!.changes.length}'}',
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
        Expanded(
          child: AnimatedSwitcher(
            duration: MediaQuery.disableAnimationsOf(context)
                ? Duration.zero
                : AppMotion.fast,
            switchInCurve: AppMotion.enter,
            switchOutCurve: AppMotion.exit,
            layoutBuilder: (currentChild, previousChildren) => Stack(
              fit: StackFit.expand,
              children: [...previousChildren, ?currentChild],
            ),
            child: _browserBody(),
          ),
        ),
      ],
    );
  }

  Widget _tabButton(int value, IconData icon, String label) {
    final selected = tab == value;
    return Expanded(
      child: InkWell(
        borderRadius: BorderRadius.circular(9),
        onTap: () => setState(() => tab = value),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              TweenAnimationBuilder<Color?>(
                duration: MediaQuery.disableAnimationsOf(context)
                    ? Duration.zero
                    : AppMotion.fast,
                tween: ColorTween(
                  begin: selected ? palette.accent : palette.muted,
                  end: selected ? palette.accent : palette.muted,
                ),
                builder: (context, color, _) =>
                    SmartIcon(icon, size: AppIconSizes.inline, color: color),
              ),
              const SizedBox(width: 6),
              AnimatedDefaultTextStyle(
                duration: MediaQuery.disableAnimationsOf(context)
                    ? Duration.zero
                    : AppMotion.fast,
                style: TextStyle(
                  color: selected ? palette.ink : palette.muted,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                ),
                child: Text(label),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _browserBody() {
    if (loading) {
      return const Center(
        child: SizedBox(
          width: 22,
          height: 22,
          child: CircularProgressIndicator(strokeWidth: 2.2),
        ),
      );
    }
    if (failed || snapshot == null) {
      return _EmptyState(
        icon: LucideIcons.cloudOff,
        title: '无法读取工作区',
        detail: '检查电脑端连接后再刷新',
        action: refresh,
      );
    }
    return tab == 1 ? _changes(snapshot!) : _files(snapshot!);
  }

  Widget _files(WorkspaceSnapshot data) {
    if (data.files.isEmpty) {
      return const _EmptyState(
        icon: LucideIcons.folderX,
        title: '当前目录没有可查看的文件',
        detail: '忽略项和构建产物不会显示',
      );
    }
    final root = _filesRootFor(data);
    return ListView.builder(
      key: const ValueKey('workspace-files'),
      padding: const EdgeInsets.fromLTRB(10, 2, 10, 24),
      itemCount: root.children.length,
      itemBuilder: (context, index) =>
          _TreeNodeTile(node: root.children[index], onFile: openFile),
    );
  }

  // Building the tree walks every path; reuse it across drawer setStates
  // (tab switches, document opens) until a new snapshot arrives.
  WorkspaceSnapshot? _filesRootSnapshot;
  WorkspaceTreeNode? _filesRoot;

  WorkspaceTreeNode _filesRootFor(WorkspaceSnapshot data) {
    if (_filesRoot != null && identical(data, _filesRootSnapshot)) {
      return _filesRoot!;
    }
    _filesRootSnapshot = data;
    return _filesRoot = WorkspaceTreeNode.fromPaths(data.files);
  }

  Widget _changes(WorkspaceSnapshot data) {
    if (!data.gitAvailable) {
      return const _EmptyState(
        icon: LucideIcons.fileCode,
        title: '当前目录不是 Git 仓库',
        detail: '文件仍然可以正常查看',
      );
    }
    if (data.changes.isEmpty) {
      return const _EmptyState(
        icon: LucideIcons.circleCheck,
        title: '工作区没有修改',
        detail: '当前内容和 Git 记录一致',
      );
    }
    return ListView.separated(
      key: const ValueKey('workspace-changes'),
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 24),
      itemCount: data.changes.length,
      separatorBuilder: (_, _) =>
          Divider(height: 1, indent: 42, color: palette.line),
      itemBuilder: (context, index) {
        final change = data.changes[index];
        return SignalPressEffect(
          scaleOnPress: false,
          builder: (context, pressed, child) => SignalAnimatedSurface(
            duration: appPressAnimationDuration(context, pressed),
            decoration: BoxDecoration(
              color: pressed ? palette.control : Colors.transparent,
              borderRadius: BorderRadius.circular(10),
            ),
            child: child,
          ),
          child: ListTile(
            dense: true,
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 6,
              vertical: 3,
            ),
            leading: _ChangeBadge(change: change),
            title: Text(
              change.path.split('/').last,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
            ),
            subtitle: Text(
              change.previousPath == null
                  ? _parentPath(change.path)
                  : '${change.previousPath} →',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12,
                color: palette.muted,
                fontFamily: AppTypography.codeFontFamily,
                fontFamilyFallback: AppTypography.codeFontFamilyFallback,
              ),
            ),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (change.staged != null)
                  _DiffScopeChip(
                    label: '暂存 ${change.staged}',
                    onTap: () => openDiff(change, staged: true),
                  ),
                if (change.unstaged != null) ...[
                  if (change.staged != null) const SizedBox(width: 4),
                  _DiffScopeChip(
                    label: change.unstaged == '?'
                        ? '未跟踪'
                        : '未暂存 ${change.unstaged}',
                    onTap: () => openDiff(change, staged: false),
                  ),
                ],
              ],
            ),
            onTap: () => openChange(change),
          ),
        );
      },
    );
  }

  Widget _document() {
    final current = document!;
    final Widget child;
    if (current.loading) {
      child = const Center(
        key: ValueKey('workspace-document-loading'),
        child: CircularProgressIndicator(strokeWidth: 2.2),
      );
    } else if (current.failed) {
      child = const _EmptyState(
        key: ValueKey('workspace-document-failed'),
        icon: LucideIcons.fileText,
        title: '无法显示这个文件',
        detail: '文件可能过大、是二进制内容或已经被删除',
      );
    } else {
      child = current.isDiff
          ? WorkspaceDiffView(
              key: const ValueKey('workspace-document-diff'),
              diff: current.content,
            )
          : _FileView(
              key: const ValueKey('workspace-document-file'),
              document: current,
            );
    }
    return AnimatedSwitcher(
      duration: MediaQuery.disableAnimationsOf(context)
          ? Duration.zero
          : AppMotion.fast,
      switchInCurve: AppMotion.enter,
      switchOutCurve: AppMotion.exit,
      layoutBuilder: (currentChild, previousChildren) => Stack(
        fit: StackFit.expand,
        children: [...previousChildren, ?currentChild],
      ),
      child: child,
    );
  }
}

class WorkspaceApi {
  WorkspaceApi({
    required this.origin,
    required this.token,
    this.demoMode = false,
    http.Client? client,
  }) : client = client ?? PeerHttpClient();

  final Uri origin;
  final String token;
  final bool demoMode;
  final http.Client client;

  static const timeout = Duration(seconds: 12);

  Map<String, String> get headers => {'Authorization': 'Bearer $token'};

  void close() {
    client.close();
  }

  Future<WorkspaceSnapshot> snapshot() async {
    if (demoMode) return WorkspaceSnapshot.demo();
    final response = await client
        .get(origin.resolve('/api/workspace'), headers: headers)
        .timeout(timeout);
    if (response.statusCode != 200) throw StateError('workspace_failed');
    return WorkspaceSnapshot.fromJson(
      jsonDecode(response.body) as Map<String, dynamic>,
    );
  }

  Future<WorkspaceDocument> file(String path) async {
    if (demoMode) {
      return WorkspaceDocument.file(
        path,
        "import 'package:flutter/material.dart';\n\nvoid main() {\n  runApp(const CcRemoteApp());\n}\n",
        truncated: false,
      );
    }
    final uri = origin
        .resolve('/api/workspace/file')
        .replace(queryParameters: {'path': path});
    final response = await client.get(uri, headers: headers).timeout(timeout);
    if (response.statusCode != 200) throw StateError('file_failed');
    final data = jsonDecode(response.body) as Map<String, dynamic>;
    return WorkspaceDocument.file(
      data['path'] as String,
      data['content'] as String,
      truncated: data['truncated'] == true,
    );
  }

  Future<String> diff(String path, {required bool staged}) async {
    if (demoMode) {
      return "@@ -1,3 +1,4 @@\n import 'package:flutter/material.dart';\n+import 'workspace_drawer.dart';\n \n void main() {";
    }
    final uri = origin
        .resolve('/api/workspace/diff')
        .replace(queryParameters: {'path': path, if (staged) 'staged': '1'});
    final response = await client.get(uri, headers: headers).timeout(timeout);
    if (response.statusCode != 200) throw StateError('diff_failed');
    return (jsonDecode(response.body) as Map<String, dynamic>)['diff']
        as String;
  }
}

class WorkspaceSnapshot {
  const WorkspaceSnapshot({
    required this.rootName,
    required this.gitAvailable,
    required this.files,
    required this.changes,
    this.branch,
  });

  final String rootName;
  final bool gitAvailable;
  final String? branch;
  final List<String> files;
  final List<WorkspaceChange> changes;

  List<String> changedPathsSince(WorkspaceSnapshot before) {
    final previous = {
      for (final change in before.changes) change.path: change.fingerprint,
    };
    return [
      for (final change in changes)
        if (change.path.trim().isNotEmpty &&
            (!previous.containsKey(change.path) ||
                (change.fingerprint != null &&
                    change.fingerprint != previous[change.path])))
          change.path,
    ];
  }

  factory WorkspaceSnapshot.fromJson(Map<String, dynamic> json) {
    return WorkspaceSnapshot(
      rootName: json['rootName'] as String? ?? '',
      gitAvailable: json['gitAvailable'] == true,
      branch: json['branch'] as String?,
      files: (json['files'] as List? ?? const []).whereType<String>().toList(),
      changes: (json['changes'] as List? ?? const [])
          .whereType<Map<String, dynamic>>()
          .map(WorkspaceChange.fromJson)
          .toList(),
    );
  }

  factory WorkspaceSnapshot.demo() {
    return const WorkspaceSnapshot(
      rootName: 'cc-remote',
      gitAvailable: true,
      branch: 'codex/workspace-sidebar',
      files: [
        'README.md',
        'src/daemon.ts',
        'mobile/lib/main.dart',
        'mobile/lib/workspace_drawer.dart',
      ],
      changes: [
        WorkspaceChange(path: 'src/daemon.ts', unstaged: 'M'),
        WorkspaceChange(
          path: 'mobile/lib/workspace_drawer.dart',
          unstaged: '?',
        ),
      ],
    );
  }
}

class WorkspaceChange {
  const WorkspaceChange({
    required this.path,
    this.fingerprint,
    this.previousPath,
    this.staged,
    this.unstaged,
  });

  final String path;
  final String? fingerprint;
  final String? previousPath;
  final String? staged;
  final String? unstaged;

  factory WorkspaceChange.fromJson(Map<String, dynamic> json) {
    return WorkspaceChange(
      path: json['path'] as String? ?? '',
      fingerprint: json['fingerprint'] as String?,
      previousPath: json['previousPath'] as String?,
      staged: json['staged'] as String?,
      unstaged: json['unstaged'] as String?,
    );
  }
}

class WorkspaceDocument {
  const WorkspaceDocument._({
    required this.path,
    this.content = '',
    this.loading = false,
    this.failed = false,
    this.isDiff = false,
    this.truncated = false,
  });

  final String path;
  final String content;
  final bool loading;
  final bool failed;
  final bool isDiff;
  final bool truncated;

  factory WorkspaceDocument.loading(String path) =>
      WorkspaceDocument._(path: path, loading: true);
  factory WorkspaceDocument.failed(String path) =>
      WorkspaceDocument._(path: path, failed: true);
  factory WorkspaceDocument.diff(String path, String diff) =>
      WorkspaceDocument._(path: path, content: diff, isDiff: true);
  factory WorkspaceDocument.file(
    String path,
    String content, {
    required bool truncated,
  }) => WorkspaceDocument._(path: path, content: content, truncated: truncated);
}

class WorkspaceTreeNode {
  WorkspaceTreeNode(this.name, {this.path, this.directory = false})
    : _sortKey = name.toLowerCase();

  final String name;
  final String _sortKey;
  final String? path;
  final bool directory;
  final List<WorkspaceTreeNode> children = [];

  static WorkspaceTreeNode fromPaths(List<String> paths) {
    final root = WorkspaceTreeNode('', directory: true);
    final childrenByParent = <WorkspaceTreeNode, Map<String, WorkspaceTreeNode>>{
      root: <String, WorkspaceTreeNode>{},
    };
    for (final path in paths) {
      final parts = path.split('/');
      var parent = root;
      for (var index = 0; index < parts.length; index += 1) {
        final part = parts[index];
        final isFile = index == parts.length - 1;
        final lookup = childrenByParent.putIfAbsent(
          parent,
          () => <String, WorkspaceTreeNode>{},
        );
        var node = lookup[part];
        if (node == null) {
          node = WorkspaceTreeNode(
            part,
            path: isFile ? path : null,
            directory: !isFile,
          );
          lookup[part] = node;
          parent.children.add(node);
        }
        parent = node;
      }
    }
    void sort(WorkspaceTreeNode node) {
      node.children.sort((a, b) {
        if (a.directory != b.directory) return a.directory ? -1 : 1;
        return a._sortKey.compareTo(b._sortKey);
      });
      for (final child in node.children) {
        if (child.children.isNotEmpty) sort(child);
      }
    }

    sort(root);
    return root;
  }
}

class _TreeNodeTile extends StatelessWidget {
  const _TreeNodeTile({required this.node, required this.onFile});

  final WorkspaceTreeNode node;
  final ValueChanged<String> onFile;

  @override
  Widget build(BuildContext context) {
    if (!node.directory) {
      final palette = AppPalette.of(context);
      final icon = _fileIcon(node.name);
      return SignalPressEffect(
        scaleOnPress: false,
        builder: (context, pressed, child) => SignalAnimatedSurface(
          duration: appPressAnimationDuration(context, pressed),
          decoration: BoxDecoration(
            color: pressed ? palette.control : Colors.transparent,
            borderRadius: BorderRadius.circular(10),
          ),
          child: child,
        ),
        child: ListTile(
          dense: true,
          minTileHeight: 48,
          contentPadding: const EdgeInsets.only(left: 12, right: 8),
          leading: SmartIcon(
            icon,
            size: AppIconSizes.control,
            color: palette.muted,
          ),
          title: Text(
            node.name,
            style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w500),
          ),
          onTap: () => onFile(node.path!),
        ),
      );
    }
    return _DirectoryNodeTile(node: node, onFile: onFile);
  }
}

class _DirectoryNodeTile extends StatefulWidget {
  const _DirectoryNodeTile({required this.node, required this.onFile});

  final WorkspaceTreeNode node;
  final ValueChanged<String> onFile;

  @override
  State<_DirectoryNodeTile> createState() => _DirectoryNodeTileState();
}

class _DirectoryNodeTileState extends State<_DirectoryNodeTile> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    return ExpansionTile(
      tilePadding: const EdgeInsets.only(left: 8, right: 8),
      childrenPadding: const EdgeInsets.only(left: 13),
      dense: true,
      shape: const Border(),
      collapsedShape: const Border(),
      leading: const SmartIcon(LucideIcons.folder, size: AppIconSizes.control),
      title: Text(
        widget.node.name,
        style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
      ),
      onExpansionChanged: (value) {
        if (_expanded != value) setState(() => _expanded = value);
      },
      children: _expanded
          ? [
              for (final child in widget.node.children)
                _TreeNodeTile(node: child, onFile: widget.onFile),
            ]
          : const [SizedBox.shrink()],
    );
  }
}

class _FileView extends StatefulWidget {
  const _FileView({super.key, required this.document});

  final WorkspaceDocument document;

  @override
  State<_FileView> createState() => _FileViewState();
}

class _FileViewState extends State<_FileView> {
  static const _maxLineCharacters = 12000;
  late List<String> _lines;
  late int _lineNumberDigits;
  late bool _hasLongLine;

  void _syncLines() {
    _lines = widget.document.content.split('\n');
    _lineNumberDigits = _lines.length.toString().length;
    _hasLongLine = _lines.any((line) => line.length > _maxLineCharacters);
  }

  @override
  void initState() {
    super.initState();
    _syncLines();
  }

  @override
  void didUpdateWidget(covariant _FileView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.document.content != widget.document.content) {
      _syncLines();
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final lines = _lines;
    final width = _lineNumberDigits;
    final hasLongLine = _hasLongLine;
    final numberStyle = TextStyle(
      color: palette.inactive,
      fontFamily: AppTypography.codeFontFamily,
      fontFamilyFallback: AppTypography.codeFontFamilyFallback,
      fontSize: 12,
      height: 1.55,
    );
    final codeStyle = TextStyle(
      color: palette.ink,
      fontFamily: AppTypography.codeFontFamily,
      fontFamilyFallback: AppTypography.codeFontFamilyFallback,
      fontSize: 12,
      height: 1.55,
    );
    return Column(
      children: [
        if (widget.document.truncated || hasLongLine)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            color: palette.warningSoft,
            child: Text(
              widget.document.truncated && hasLongLine
                  ? '文件和超长单行均已截断显示'
                  : widget.document.truncated
                  ? '文件较大，只显示前面的内容'
                  : '超长单行已截断显示',
              style: TextStyle(fontSize: 12, color: palette.warning),
            ),
          ),
        Expanded(
          // One SelectionArea for the whole file: per-line SelectableText
          // carries full EditableText machinery and made scrolling files jank.
          child: SelectionArea(
            child: ListView.builder(
              key: const ValueKey('workspace-file-lines'),
              padding: const EdgeInsets.fromLTRB(14, 14, 20, 36),
              itemCount: lines.length,
              itemBuilder: (context, index) {
                final line = lines[index];
                final displayLine = line.length > _maxLineCharacters
                    ? '${line.substring(0, _maxLineCharacters)} … [本行过长，已截断]'
                    : line;
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(
                      width: (width * 8.0) + 18,
                      child: Text(
                        (index + 1).toString().padLeft(width),
                        textAlign: TextAlign.right,
                        style: numberStyle,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Text(
                          displayLine.isEmpty ? ' ' : displayLine,
                          style: codeStyle,
                        ),
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      ],
    );
  }
}

class _ChangeBadge extends StatelessWidget {
  const _ChangeBadge({required this.change});

  final WorkspaceChange change;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final status = change.unstaged ?? change.staged ?? 'M';
    final label = status == '?' ? 'U' : status;
    final color = switch (label) {
      'A' || 'U' => palette.inactive,
      'D' => palette.danger,
      'R' => palette.muted,
      _ => palette.accent,
    };
    return Container(
      width: 28,
      height: 28,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.11),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        label,
        style: TextStyle(
          color: color,
          fontSize: 12,
          fontWeight: FontWeight.w800,
        ),
      ),
    );
  }
}

class _DiffScopeChip extends StatelessWidget {
  const _DiffScopeChip({required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return SignalPressEffect(
      child: InkWell(
        borderRadius: BorderRadius.circular(AppRadii.compact),
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Container(
            alignment: Alignment.center,
            padding: const EdgeInsets.symmetric(horizontal: 8),
            decoration: BoxDecoration(
              color: palette.control,
              borderRadius: BorderRadius.circular(AppRadii.compact),
              border: Border.all(color: palette.line),
            ),
            child: Text(
              label,
              style: TextStyle(
                color: palette.muted,
                fontSize: 12,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState({
    super.key,
    required this.icon,
    required this.title,
    required this.detail,
    this.action,
  });

  final IconData icon;
  final String title;
  final String detail;
  final VoidCallback? action;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SmartIcon(icon, size: AppIconSizes.hero, color: palette.muted),
            const SizedBox(height: 12),
            Text(
              title,
              textAlign: TextAlign.center,
              style: TextStyle(color: palette.ink, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 5),
            Text(
              detail,
              textAlign: TextAlign.center,
              style: TextStyle(color: palette.muted, fontSize: 12),
            ),
            if (action != null) ...[
              const SizedBox(height: 14),
              TextButton.icon(
                onPressed: action,
                icon: const SmartIcon(LucideIcons.refreshCw),
                label: const Text('重新读取'),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

String _parentPath(String path) {
  final index = path.lastIndexOf('/');
  return index < 0 ? '项目根目录' : path.substring(0, index);
}

IconData _fileIcon(String name) {
  final dot = name.lastIndexOf('.');
  final extension = dot >= 0 ? name.substring(dot + 1).toLowerCase() : '';
  return switch (extension) {
    'md' => LucideIcons.fileText,
    'json' || 'yaml' || 'yml' => LucideIcons.braces,
    'png' || 'jpg' || 'jpeg' || 'webp' => LucideIcons.image,
    'dart' || 'ts' || 'js' || 'tsx' || 'jsx' => LucideIcons.fileCode,
    _ => LucideIcons.fileText,
  };
}
