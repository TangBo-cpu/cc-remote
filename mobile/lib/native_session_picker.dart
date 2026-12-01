import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import 'data/native_session_api.dart';
import 'data/remote_models.dart';
import 'noto_icon.dart';
import 'signal_console_theme.dart';

class NativeSessionPickerPage extends StatefulWidget {
  const NativeSessionPickerPage({
    super.key,
    required this.initialEngine,
    required this.onList,
    required this.onSync,
    required this.busyListenable,
  });

  final SessionEngine initialEngine;
  final Future<NativeSessionPage> Function(SessionEngine engine, String? cursor)
  onList;
  final Future<void> Function(NativeDesktopSession session) onSync;
  final ValueListenable<bool> busyListenable;

  @override
  State<NativeSessionPickerPage> createState() =>
      _NativeSessionPickerPageState();
}

class _NativeSessionPickerPageState extends State<NativeSessionPickerPage> {
  late SessionEngine engine = widget.initialEngine;
  final sessions = <NativeDesktopSession>[];
  String? workspaceDir;
  NativeDesktopSession? selected;
  String? nextCursor;
  String? error;
  int? maxSessionBytes;
  bool loading = true;
  bool syncing = false;
  int generation = 0;

  @override
  void initState() {
    super.initState();
    unawaited(load());
  }

  Future<void> load({bool more = false}) async {
    final request = ++generation;
    setState(() {
      loading = true;
      error = null;
      if (!more) {
        sessions.clear();
        workspaceDir = null;
        selected = null;
        nextCursor = null;
      }
    });
    try {
      final page = await widget.onList(engine, more ? nextCursor : null);
      if (!mounted || request != generation) return;
      setState(() {
        final ids = sessions.map((item) => item.sessionId).toSet();
        sessions.addAll(page.sessions.where((item) => ids.add(item.sessionId)));
        nextCursor = page.nextCursor;
        maxSessionBytes = page.maxSessionBytes;
        loading = false;
      });
    } catch (failure) {
      if (!mounted || request != generation) return;
      setState(() {
        loading = false;
        error = nativeSessionErrorMessage(failure);
      });
    }
  }

  void showWorkspaces() {
    setState(() {
      workspaceDir = null;
      selected = null;
      error = null;
    });
  }

  Future<void> sync() async {
    final target = selected;
    if (target == null || syncing || loading || widget.busyListenable.value) {
      return;
    }
    setState(() {
      syncing = true;
      error = null;
    });
    try {
      await widget.onSync(target);
      if (!mounted) return;
      setState(() => syncing = false);
      Navigator.of(context).pop();
    } catch (failure) {
      if (!mounted) return;
      setState(() {
        syncing = false;
        error = nativeSessionErrorMessage(failure);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final workspaces = sessions.map((session) => session.workspaceDir).toSet();
    final visibleSessions = sessions.where(
      (session) => session.workspaceDir == workspaceDir,
    );
    return PopScope(
      canPop: !syncing && workspaceDir == null,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && !syncing && workspaceDir != null) showWorkspaces();
      },
      child: Scaffold(
        key: const ValueKey('native-session-picker'),
        backgroundColor: palette.paper,
        appBar: AppBar(
          title: const Text('同步电脑会话'),
          leading: workspaceDir == null
              ? null
              : IconButton(
                  tooltip: '返回工作文件夹',
                  onPressed: syncing ? null : showWorkspaces,
                  icon: const SmartIcon(LucideIcons.arrowLeft),
                ),
          backgroundColor: palette.paper,
          surfaceTintColor: Colors.transparent,
          actions: [
            IconButton(
              tooltip: '刷新电脑会话',
              onPressed: syncing || loading ? null : () => unawaited(load()),
              icon: const SmartIcon(LucideIcons.refreshCw),
            ),
          ],
        ),
        body: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    workspaceDir == null
                        ? '先选择工作文件夹，再选择要同步的会话。'
                        : '每次选择一个会话，重复同步会更新已有记录。',
                  ),
                  const SizedBox(height: 8),
                  Text(
                    maxSessionBytes == null
                        ? '过长或无法读取的会话会自动过滤。'
                        : '超过 ${maxSessionBytes! ~/ (1024 * 1024)} MB 或无法读取的会话已过滤。',
                    style: TextStyle(color: palette.muted),
                  ),
                  const SizedBox(height: 16),
                  SegmentedButton<SessionEngine>(
                    segments: [
                      for (final option in SessionEngine.values)
                        ButtonSegment(
                          value: option,
                          label: Text(option.displayName),
                        ),
                    ],
                    selected: {engine},
                    onSelectionChanged: syncing
                        ? null
                        : (values) {
                            setState(() => engine = values.single);
                            unawaited(load());
                          },
                  ),
                ],
              ),
            ),
            if (error != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
                child: Semantics(
                  liveRegion: true,
                  child: Text(error!, style: TextStyle(color: palette.danger)),
                ),
              ),
            Expanded(
              child: loading && sessions.isEmpty
                  ? const Center(child: CircularProgressIndicator())
                  : ListView(
                      key: ValueKey('native-session-list-$workspaceDir'),
                      children: [
                        if (workspaceDir != null)
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 8),
                            child: AppOptionRow(
                              key: const ValueKey('change-native-workspace'),
                              title: '更换工作文件夹',
                              description: workspaceDir!,
                              selected: false,
                              enabled: !syncing,
                              boxedLeading: false,
                              leading: const SmartIcon(LucideIcons.folder),
                              onTap: syncing ? null : showWorkspaces,
                            ),
                          ),
                        if (sessions.isEmpty)
                          Padding(
                            padding: const EdgeInsets.all(24),
                            child: Text(
                              error != null
                                  ? '请刷新列表后重试'
                                  : nextCursor != null
                                  ? '当前页没有可同步的会话，请加载更多。'
                                  : '没有找到可同步的电脑会话',
                              textAlign: TextAlign.center,
                              style: TextStyle(color: palette.muted),
                            ),
                          ),
                        if (workspaceDir == null)
                          for (final workspace in workspaces)
                            Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                              ),
                              child: AppOptionRow(
                                key: ValueKey('native-workspace-$workspace'),
                                title:
                                    workspace
                                        .split(RegExp(r'[/\\]'))
                                        .where((part) => part.isNotEmpty)
                                        .lastOrNull ??
                                    workspace,
                                description: workspace,
                                selected: false,
                                enabled: !syncing,
                                boxedLeading: false,
                                leading: const SmartIcon(LucideIcons.folder),
                                onTap: syncing
                                    ? null
                                    : () => setState(() {
                                        workspaceDir = workspace;
                                        selected = null;
                                      }),
                              ),
                            ),
                        for (final session in visibleSessions)
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 8),
                            child: AppOptionRow(
                              key: ValueKey(
                                'native-session-${session.sessionId}',
                              ),
                              selected:
                                  selected?.sessionId == session.sessionId,
                              enabled: !syncing,
                              boxedLeading: false,
                              showDisclosure: false,
                              leading: const SmartIcon(
                                LucideIcons.messageSquare,
                              ),
                              title: session.title,
                              description: session.updatedAt
                                  .toLocal()
                                  .toString()
                                  .substring(0, 16),
                              onTap: syncing
                                  ? null
                                  : () => setState(() => selected = session),
                            ),
                          ),
                        if (nextCursor != null)
                          Padding(
                            padding: const EdgeInsets.all(16),
                            child: TextButton(
                              onPressed: loading || syncing
                                  ? null
                                  : () => unawaited(load(more: true)),
                              child: Text(loading ? '正在加载…' : '加载更多'),
                            ),
                          ),
                      ],
                    ),
            ),
          ],
        ),
        bottomNavigationBar: SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
            child: ValueListenableBuilder<bool>(
              valueListenable: widget.busyListenable,
              builder: (_, busy, _) => Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (busy)
                    const Padding(
                      padding: EdgeInsets.only(bottom: 8),
                      child: Text('当前任务或附件操作尚未结束，请稍后同步。'),
                    ),
                  FilledButton.icon(
                    key: const ValueKey('sync-native-session'),
                    onPressed: busy || syncing || loading || selected == null
                        ? null
                        : sync,
                    icon: syncing
                        ? const SizedBox.square(
                            dimension: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const SmartIcon(
                            LucideIcons.refreshCw,
                            size: AppIconSizes.control,
                          ),
                    label: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      child: Text(syncing ? '正在同步会话…' : '同步并打开'),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
