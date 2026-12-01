import 'dart:async';
import 'dart:convert';
import 'dart:developer' as developer;
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:cc_remote/data/permission_mode.dart';
import 'package:cc_remote/data/remote_models.dart';
import 'package:cc_remote/main.dart';
import 'package:cc_remote/signal_console_theme.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

void main() => runApp(const ScrollPerformance());

Map<String, Object> summarizeScrollSample(
  List<ui.FrameTiming> frames, {
  required int elapsedUs,
  required double displayHz,
  required int targetHz,
}) {
  if (frames.isEmpty || elapsedUs <= 0 || targetHz <= 0) {
    throw ArgumentError(
      'A scroll sample needs frames, elapsed time and a target.',
    );
  }
  final budgetUs = 1000000 / targetHz;
  final build = frames.map((f) => f.buildDuration.inMicroseconds).toList()
    ..sort();
  final raster = frames.map((f) => f.rasterDuration.inMicroseconds).toList()
    ..sort();
  double percentile(List<int> values, double p) =>
      values[((values.length - 1) * p).round()] / 1000;
  final slowFrames = frames
      .where(
        (f) =>
            f.buildDuration.inMicroseconds > budgetUs ||
            f.rasterDuration.inMicroseconds > budgetUs,
      )
      .length;
  final timedFps = frames.length * 1000000 / elapsedUs;
  final supported = displayHz.isFinite && displayHz >= targetHz - 0.5;
  final cadenceMet = timedFps >= targetHz * 0.99;
  return {
    'target_hz': targetHz,
    'refresh_hz': displayHz,
    'budget_ms': budgetUs / 1000,
    'frames': frames.length,
    'elapsed_ms': elapsedUs / 1000,
    'timed_frames_per_second': timedFps,
    'display_meets_target': supported,
    'cadence_meets_target': cadenceMet,
    'ui_p50_ms': percentile(build, .5),
    'ui_p95_ms': percentile(build, .95),
    'raster_p50_ms': percentile(raster, .5),
    'raster_p95_ms': percentile(raster, .95),
    'slow_frames': slowFrames,
    'within_budget': supported && cadenceMet && slowFrames == 0,
  };
}

class ScrollPerformance extends StatefulWidget {
  const ScrollPerformance({super.key});

  @override
  State<ScrollPerformance> createState() => _ScrollPerformanceState();
}

class _ScrollPerformanceState extends State<ScrollPerformance> {
  final prompt = TextEditingController();
  final frames = <ui.FrameTiming>[];
  bool measuring = true;
  bool markdown = false;
  List<TranscriptMessage> get messages => [
    TranscriptMessage.assistant(
      List.generate(
        300,
        (i) =>
            '${markdown ? '**第 $i 段**' : '第 $i 段'}：这是已经完成的长篇回复，用来检查阅读时的滚动。'
            '正文保留自然段、中文和英文，不包含代码块。'
            'A completed reply should scroll smoothly without changing its content.',
      ).join('\n\n'),
    ),
  ];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addTimingsCallback(recordFrames);
    WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(measure()));
  }

  void recordFrames(List<ui.FrameTiming> batch) {
    if (measuring) frames.addAll(batch);
  }

  Future<void> measure() async {
    await Future<void>.delayed(const Duration(seconds: 3));
    if (!mounted) return;
    ScrollController? controller;
    void visit(Element element) {
      final widget = element.widget;
      if (widget is CustomScrollView &&
          widget.key == const ValueKey('transcript-list')) {
        controller = widget.controller;
      }
      element.visitChildren(visit);
    }

    context.visitChildElements(visit);
    final scroll = controller;
    if (scroll == null ||
        !scroll.hasClients ||
        scroll.position.maxScrollExtent < 12000) {
      throw StateError('The long transcript did not mount.');
    }
    const targetHz = int.fromEnvironment('SCROLL_TARGET_HZ', defaultValue: 120);
    Future<double> nativeRefreshRate() async =>
        defaultTargetPlatform == TargetPlatform.android
        ? await const MethodChannel(
                'cc_remote/display',
              ).invokeMethod<double>('refreshRate') ??
              0
        : View.of(context).display.refreshRate;
    for (final mode in [
      'plain',
      'markdown',
      'plain',
      'markdown',
      'plain',
      'markdown',
    ]) {
      setState(() => markdown = mode.startsWith('markdown'));
      await Future<void>.delayed(const Duration(seconds: 2));
      scroll.jumpTo(2000);
      await scroll.animateTo(
        3000,
        duration: const Duration(seconds: 1),
        curve: Curves.linear,
      );
      await Future<void>.delayed(const Duration(seconds: 1));
      frames.clear();
      final refreshRate = await nativeRefreshRate();
      final start = developer.Timeline.now;
      await scroll.animateTo(
        11000,
        duration: const Duration(seconds: 8),
        curve: Curves.linear,
      );
      final end = developer.Timeline.now;
      await Future<void>.delayed(const Duration(seconds: 1));
      final measured = frames.where((frame) {
        final timestamp = frame.timestampInMicroseconds(
          ui.FramePhase.buildStart,
        );
        return timestamp >= start && timestamp <= end;
      }).toList();
      if (measured.length < 30) {
        throw StateError('Too few frame timings: ${measured.length}');
      }
      final summary = summarizeScrollSample(
        measured,
        elapsedUs: end - start,
        displayHz: math.min(refreshRate, await nativeRefreshRate()),
        targetHz: targetHz,
      );
      if (!mounted) return;
      final result = {
        'mode': mode,
        'build': kReleaseMode
            ? 'release'
            : kProfileMode
            ? 'profile'
            : 'debug',
        'flutter_refresh_hz': View.of(context).display.refreshRate,
        ...summary,
      };
      debugPrint('SCROLL_PERF ${jsonEncode(result)}');
    }
    measuring = false;
    frames.clear();
    debugPrint('SCROLL_PERF complete');
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeTimingsCallback(recordFrames);
    prompt.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
    theme: buildSignalConsoleTheme(),
    home: AppBackground(
      child: ChatScreen(
        session: null,
        running: false,
        connected: true,
        offline: false,
        modelName: null,
        contextWindow: null,
        remainingContext: null,
        messages: messages,
        commands: const [],
        permissionMode: PermissionMode.manual,
        allowBypassPermissions: false,
        pendingPermissions: const [],
        respondingPermissionIds: const {},
        promptController: prompt,
        onFillPrompt: (_) {},
        onReconnect: () {},
        onOpenSettings: () {},
        onOpenModelPicker: (_) {},
        onNewConversation: () {},
        onOpenSessions: () {},
        onOpenWorkspace: () {},
        onPermissionModeSelected: (_) {},
        onPermissionAllow: (_) {},
        onPermissionDeny: (_) {},
        onSend: () {},
        onStop: () {},
      ),
    ),
  );
}
