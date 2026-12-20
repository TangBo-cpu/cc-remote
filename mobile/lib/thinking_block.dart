import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:phosphor_icons/phosphor_icons.dart';

import 'activity_disclosure.dart';
import 'data/remote_models.dart';
import 'message_markdown.dart';
import 'rolling_number.dart';
import 'signal_console_theme.dart';

String thinkingDurationLabel(int? durationMs) {
  if (durationMs == null || durationMs <= 0) return '';
  final seconds = math.max(1, (durationMs / 1000).round());
  if (seconds < 60) return '$seconds 秒';
  final minutes = seconds ~/ 60;
  final remaining = seconds % 60;
  return remaining == 0 ? '$minutes 分钟' : '$minutes 分 $remaining 秒';
}

String _elapsedLabel(int seconds) => seconds <= 0
    ? '本轮刚开始'
    : seconds < 90
    ? '本轮已运行 $seconds 秒'
    : '本轮已运行 ${(seconds / 60).toStringAsFixed(1)} 分钟';

class ThinkingHistoryBlock extends StatefulWidget {
  const ThinkingHistoryBlock({
    super.key,
    required this.message,
    this.initialElapsedSeconds = 0,
  });

  final TranscriptMessage message;
  final int initialElapsedSeconds;

  @override
  State<ThinkingHistoryBlock> createState() => _ThinkingHistoryBlockState();
}

class _ThinkingHistoryBlockState extends State<ThinkingHistoryBlock> {
  late bool expanded;
  late final ValueNotifier<int> _elapsed;
  Timer? _elapsedTimer;
  ThemeData? _cachedTheme;
  AppPalette? _cachedPalette;
  MarkdownStyleSheet? _cachedMarkdownStyleSheet;

  bool get running => widget.message.activityState == ActivityState.running;
  Object get expansionStorageId =>
      ('thinking-expanded', widget.message.activityId, running);

  void restoreExpansion() {
    expanded =
        PageStorage.maybeOf(
              context,
            )?.readState(context, identifier: expansionStorageId)
            as bool? ??
        false;
  }

  @override
  void initState() {
    super.initState();
    restoreExpansion();
    _elapsed = ValueNotifier(widget.initialElapsedSeconds);
    _syncTimer();
  }

  void _syncTimer() {
    _elapsedTimer?.cancel();
    _elapsedTimer = running
        ? Timer.periodic(const Duration(seconds: 1), (_) => _elapsed.value++)
        : null;
  }

  @override
  void didUpdateWidget(covariant ThinkingHistoryBlock oldWidget) {
    super.didUpdateWidget(oldWidget);
    final changedActivity =
        oldWidget.message.activityId != widget.message.activityId;
    final changedRunning =
        (oldWidget.message.activityState == ActivityState.running) != running;
    if (changedActivity) {
      restoreExpansion();
    } else if (changedRunning) {
      expanded = false;
      PageStorage.maybeOf(
        context,
      )?.writeState(context, false, identifier: expansionStorageId);
    }
    if (changedActivity || changedRunning) {
      _elapsed.value = widget.initialElapsedSeconds;
      _syncTimer();
    } else {
      _elapsed.value = math.max(_elapsed.value, widget.initialElapsedSeconds);
    }
  }

  @override
  void dispose() {
    _elapsedTimer?.cancel();
    _elapsed.dispose();
    super.dispose();
  }

  MarkdownStyleSheet _markdownStyleSheet(
    BuildContext context,
    AppPalette palette,
    TextStyle textStyle,
  ) {
    final theme = Theme.of(context);
    final cached = _cachedMarkdownStyleSheet;
    if (cached != null &&
        identical(_cachedTheme, theme) &&
        _cachedPalette == palette) {
      return cached;
    }
    _cachedTheme = theme;
    _cachedPalette = palette;
    return _cachedMarkdownStyleSheet = MarkdownStyleSheet.fromTheme(theme)
        .copyWith(
          blockSpacing: 4,
          p: textStyle,
          h1: textStyle.copyWith(fontWeight: FontWeight.w600),
          h2: textStyle.copyWith(fontWeight: FontWeight.w600),
          h3: textStyle.copyWith(fontWeight: FontWeight.w600),
          h4: textStyle.copyWith(fontWeight: FontWeight.w600),
          h5: textStyle.copyWith(fontWeight: FontWeight.w600),
          h6: textStyle.copyWith(fontWeight: FontWeight.w600),
          listBullet: textStyle,
          tableBody: textStyle,
          tableHead: textStyle.copyWith(fontWeight: FontWeight.w600),
          a: textStyle.copyWith(color: palette.link),
          blockquote: textStyle.copyWith(color: palette.muted),
          code: textStyle.copyWith(
            fontFamily: AppTypography.codeFontFamily,
            fontFamilyFallback: AppTypography.codeFontFamilyFallback,
            fontSize: AppTypography.activityBodySize,
          ),
          codeblockDecoration: BoxDecoration(
            color: palette.control,
            borderRadius: BorderRadius.circular(AppRadii.compact),
          ),
        );
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final inRail = ActivityRailScope.isInRail(context);
    final message = widget.message;
    final running = message.activityState == ActivityState.running;
    final detail = message.activityDetail?.trim() ?? '';
    if (!running && detail.isEmpty) return const SizedBox.shrink();
    final title = switch (message.activityState) {
      ActivityState.error => '思考失败',
      ActivityState.stopped => '思考已停止',
      ActivityState.running => '思考中',
      _ => '已深度思考',
    };
    final duration = thinkingDurationLabel(message.activityDurationMs);
    final showExpanded = expanded && detail.isNotEmpty;
    final showPreview = running && !expanded && detail.isNotEmpty;
    final leadingColor = switch (message.activityState) {
      ActivityState.error => palette.danger,
      ActivityState.stopped => palette.warning,
      _ => palette.activityThinking,
    };
    final leadingIcon = switch (message.activityState) {
      ActivityState.error => PhosphorIconsDuotone.warningCircle,
      ActivityState.stopped => PhosphorIconsDuotone.stopCircle,
      _ => PhosphorIconsDuotone.sparkle,
    };

    Widget buildBody() {
      if (!showExpanded && !showPreview) return const SizedBox.shrink();
      final textStyle = TextStyle(
        color: palette.muted,
        fontSize: AppTypography.activityBodySize,
        height: 1.4,
      );
      return Container(
        key: const ValueKey('thinking-history-content'),
        width: double.infinity,
        padding: EdgeInsetsDirectional.only(start: inRail ? 12 : 14),
        margin: EdgeInsetsDirectional.only(
          start: inRail ? 10 : 17,
          top: inRail ? 2 : 6,
          bottom: 4,
        ),
        decoration: BoxDecoration(
          border: BorderDirectional(
            start: BorderSide(
              color: running
                  ? palette.activityThinking.withValues(alpha: 0.34)
                  : palette.lineStrong.withValues(alpha: 0.72),
            ),
          ),
        ),
        child: showPreview
            ? _ThinkingPreview(text: detail, style: textStyle)
            : SelectionArea(
                child: MessageMarkdownBody(
                  data: detail,
                  styleSheet: _markdownStyleSheet(context, palette, textStyle),
                ),
              ),
      );
    }

    final onToggle = detail.isNotEmpty
        ? () {
            setState(() => expanded = !expanded);
            PageStorage.maybeOf(context)?.writeState(
              context,
              expanded,
              identifier: expansionStorageId,
            );
          }
        : null;
    final body = buildBody();

    if (!running) {
      return ActivityDisclosure(
        expanded: showExpanded,
        preview: false,
        toggleKey: const ValueKey('thinking-history-toggle'),
        titleKey: const ValueKey('thinking-title'),
        title: title,
        running: false,
        pill: !inRail,
        statusText: duration.isNotEmpty ? duration : null,
        leading: ActivityIconBadge(
          color: leadingColor,
          child: ActivityDuotoneGlyph(
            leadingIcon,
            size: 16,
            color: leadingColor,
          ),
        ),
        compact: true,
        tone: message.activityState == ActivityState.error
            ? palette.danger
            : null,
        semanticLabel: duration.isEmpty ? title : '$title，$duration',
        onToggle: onToggle,
        child: body,
      );
    }

    return ValueListenableBuilder<int>(
      valueListenable: _elapsed,
      builder: (context, seconds, child) => ActivityDisclosure(
        expanded: showExpanded,
        preview: showPreview,
        toggleKey: const ValueKey('thinking-history-toggle'),
        titleKey: const ValueKey('thinking-title'),
        title: title,
        running: true,
        pill: !inRail,
        titleWidget: _ThinkingIndicator(
          key: ValueKey(message.activityId),
          elapsedSeconds: seconds,
        ),
        compact: true,
        semanticLabel: '$title，${_elapsedLabel(seconds)}',
        onToggle: onToggle,
        child: child!,
      ),
      child: body,
    );
  }
}

class _ThinkingPreview extends StatefulWidget {
  const _ThinkingPreview({required this.text, required this.style});

  final String text;
  final TextStyle style;

  @override
  State<_ThinkingPreview> createState() => _ThinkingPreviewState();
}

class _ThinkingPreviewState extends State<_ThinkingPreview> {
  static final _whitespace = RegExp(r'\s+');
  int _start = 0;
  late String _shown;
  (String, double, TextStyle, TextDirection, TextScaler, Locale?)? _measureKey;
  double _measuredHeight = 0;
  double _measuredShift = 0;

  @override
  void initState() {
    super.initState();
    _boundTail();
    _shown = _computeShown();
  }

  @override
  void didUpdateWidget(covariant _ThinkingPreview oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.text != oldWidget.text) {
      if (widget.text.length < oldWidget.text.length ||
          !widget.text.startsWith(oldWidget.text.substring(_start), _start)) {
        _start = 0;
      }
      _boundTail();
      _shown = _computeShown();
    }
  }

  String _computeShown() =>
      widget.text.substring(_start).replaceAll(_whitespace, ' ');

  void _boundTail() {
    // shortcut: cap the three-line preview at 4096 code units; revisit if its size grows.
    if (widget.text.length - _start <= 4096) return;
    _start = widget.text.length - 2048;
    final first = widget.text.codeUnitAt(_start);
    if (first >= 0xdc00 && first <= 0xdfff) _start++;
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final shown = _shown;
      final textStyle = DefaultTextStyle.of(context).style.merge(widget.style);
      final textDirection = Directionality.of(context);
      final textScaler = MediaQuery.textScalerOf(context);
      final locale = Localizations.maybeLocaleOf(context);
      final key = (
        shown,
        constraints.maxWidth,
        textStyle,
        textDirection,
        textScaler,
        locale,
      );
      if (_measureKey != key) {
        final painter = TextPainter(
          text: TextSpan(text: shown, style: textStyle),
          textDirection: textDirection,
          textScaler: textScaler,
          locale: locale,
        )..layout(maxWidth: constraints.maxWidth);
        _measuredHeight = painter.preferredLineHeight * 3;
        _measuredShift = math.max(0.0, painter.height - _measuredHeight);
        painter.dispose();
        _measureKey = key;
      }
      final height = _measuredHeight;
      final shift = _measuredShift;
      return SizedBox(
        key: const ValueKey('thinking-preview'),
        height: height,
        child: RepaintBoundary(
          child: ClipRect(
            child: TweenAnimationBuilder<double>(
              key: ValueKey(_start),
              tween: Tween(begin: shift, end: shift),
              duration: MediaQuery.disableAnimationsOf(context)
                  ? Duration.zero
                  : const Duration(milliseconds: 150),
              curve: Curves.linear,
              builder: (context, offset, child) =>
                  Transform.translate(offset: Offset(0, -offset), child: child),
              child: OverflowBox(
                alignment: AlignmentDirectional.topStart,
                minHeight: 0,
                maxHeight: double.infinity,
                child: Text(shown, style: textStyle),
              ),
            ),
          ),
        ),
      );
    },
  );
}

class _ThinkingIndicator extends StatelessWidget {
  const _ThinkingIndicator({super.key, required this.elapsedSeconds});

  final int elapsedSeconds;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        ExcludeSemantics(
          child: ActivityIconBadge(
            color: palette.activityThinking,
            child: ThinkingOrbIcon(
              paintKey: const ValueKey('thinking-icon'),
              size: 17,
              color: palette.activityThinking,
            ),
          ),
        ),
        const SizedBox(width: 6),
        ActivityShimmerText(
          '思考中',
          color: palette.muted,
          fontWeight: FontWeight.w500,
        ),
        const SizedBox(width: 7),
        Flexible(
          child: RollingNumber(
            text: _elapsedLabel(elapsedSeconds),
            value: elapsedSeconds,
            alignment: AlignmentDirectional.centerStart,
            reserve: elapsedSeconds < 90 ? '本轮已运行 88 秒' : '本轮已运行 88.8 分钟',
            key: const ValueKey('thinking-elapsed'),
            style: TextStyle(color: palette.muted, fontSize: 12, height: 1.35),
          ),
        ),
      ],
    );
  }
}
