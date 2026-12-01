import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'chat_surfaces.dart';
import 'signal_console_theme.dart';

typedef TickRailAnchor = ({int messageIndex, String text});

class TickRail extends StatefulWidget {
  const TickRail({
    super.key,
    required this.anchors,
    required this.current,
    required this.onSelect,
  });

  static const minimumTurns = 4;
  static const pointerWidth = 32.0;

  final List<TickRailAnchor> anchors;
  final int current;
  final ValueChanged<int> onSelect;

  @override
  State<TickRail> createState() => _TickRailState();
}

class _TickRailState extends State<TickRail> {
  static const _trackInset = 9.0;
  static final _whitespace = RegExp(r'\s+');
  double? _dragY;
  int? _selected;
  bool _dragging = false;
  bool _focused = false;

  @override
  void didUpdateWidget(TickRail oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_selected != null &&
        !widget.anchors.any((anchor) => anchor.messageIndex == _selected)) {
      _clearDrag();
    }
  }

  int _indexAt(double y, double height) =>
      (((y - _trackInset) / (height - 2 * _trackInset)).clamp(0.0, 1.0) *
              (widget.anchors.length - 1))
          .round();

  void _scrub(double y, double height) {
    final next = widget.anchors[_indexAt(y, height)].messageIndex;
    if (next != (_selected ?? widget.anchors[widget.current].messageIndex)) {
      HapticFeedback.selectionClick();
    }
    setState(() {
      _dragY = y.clamp(_trackInset, height - _trackInset);
      _selected = next;
    });
  }

  void _clearDrag() {
    _selected = null;
    _dragging = false;
  }

  void _select(int index) =>
      widget.onSelect(widget.anchors[index].messageIndex);

  @override
  Widget build(BuildContext context) {
    if (widget.anchors.length < TickRail.minimumTurns) {
      return const SizedBox.shrink();
    }
    final palette = AppPalette.of(context);
    final contrast = MediaQuery.highContrastOf(context);
    final motion =
        !MediaQuery.disableAnimationsOf(context) && TickerMode.of(context);
    final count = widget.anchors.length;
    final current = widget.current;
    final selected = widget.anchors.indexWhere(
      (anchor) => anchor.messageIndex == _selected,
    );
    final summary = selected < 0
        ? ''
        : widget.anchors[selected].text.characters
              .take(160)
              .toString()
              .replaceAll(_whitespace, ' ')
              .trim();
    String position(int index) => '第 ${index + 1} 轮，共 $count 轮';
    final previous = current > 0 ? () => _select(current - 1) : null;
    final next = current + 1 < count ? () => _select(current + 1) : null;

    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxHeight < AppSizes.touchTarget ||
            constraints.maxWidth < AppSizes.touchTarget) {
          return const SizedBox.shrink();
        }
        final height = math.min(
          constraints.maxHeight,
          (count * 9.0 + 2 * _trackInset).clamp(AppSizes.touchTarget, 320.0),
        );
        final y = _dragY;
        final width = constraints.maxWidth;
        return Stack(
          fit: StackFit.expand,
          children: [
            if (selected >= 0 && width >= 136)
              Positioned.fill(
                right: TickRail.pointerWidth + 4,
                child: IgnorePointer(
                  child: ExcludeSemantics(
                    child: Align(
                      alignment: Alignment(
                        1,
                        (2 * (y ?? height / 2) - height) /
                            constraints.maxHeight,
                      ),
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 220),
                        child: ChatGlass(
                          key: const ValueKey('tick-rail-preview'),
                          shape: RoundedSuperellipseBorder(
                            borderRadius: BorderRadius.circular(
                              AppRadii.compact,
                            ),
                          ),
                          fillOpacity: 0.9,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 8,
                            ),
                            child: Text(
                              '第 ${selected + 1} 轮${summary.isEmpty ? '' : ' · $summary'}',
                              maxLines:
                                  constraints.maxHeight >=
                                      MediaQuery.textScalerOf(
                                                context,
                                              ).scale(12) *
                                              2.6 +
                                          16
                                  ? 2
                                  : 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: palette.ink,
                                fontSize: 12,
                                height: 1.3,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            Align(
              alignment: Alignment.centerRight,
              child: SizedBox(
                width: AppSizes.touchTarget,
                height: height,
                child: TextFieldTapRegion(
                  child: Focus(
                    onFocusChange: (focused) =>
                        setState(() => _focused = focused),
                    onKeyEvent: (_, event) {
                      if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
                        return KeyEventResult.ignored;
                      }
                      switch (event.logicalKey) {
                        case LogicalKeyboardKey.arrowUp:
                          previous?.call();
                        case LogicalKeyboardKey.arrowDown:
                          next?.call();
                        default:
                          return KeyEventResult.ignored;
                      }
                      return KeyEventResult.handled;
                    },
                    child: Semantics(
                      slider: true,
                      label: '对话轮次',
                      value: position(current),
                      decreasedValue: previous == null
                          ? null
                          : position(current - 1),
                      increasedValue: next == null
                          ? null
                          : position(current + 1),
                      onDecrease: previous,
                      onIncrease: next,
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          IgnorePointer(
                            child: RepaintBoundary(
                              child: TweenAnimationBuilder<double>(
                                tween: Tween(
                                  end: motion && selected >= 0 ? 1 : 0,
                                ),
                                duration: !motion || selected >= 0
                                    ? Duration.zero
                                    : AppMotion.fast,
                                curve: AppMotion.enter,
                                builder: (context, strength, _) => CustomPaint(
                                  painter: _TickPainter(
                                    count: count,
                                    current: current,
                                    selected: selected,
                                    finger: motion ? y : null,
                                    strength: strength,
                                    ink: contrast
                                        ? palette.muted
                                        : palette.ink.withValues(alpha: 0.26),
                                    emphasis: contrast
                                        ? palette.ink
                                        : palette.iconAccent.withValues(
                                            alpha: 0.82,
                                          ),
                                    focused: _focused,
                                  ),
                                ),
                              ),
                            ),
                          ),
                          Positioned(
                            right: 0,
                            top: 0,
                            bottom: 0,
                            width: TickRail.pointerWidth,
                            child: GestureDetector(
                              key: const ValueKey('tick-rail-track'),
                              behavior: HitTestBehavior.opaque,
                              excludeFromSemantics: true,
                              dragStartBehavior: DragStartBehavior.down,
                              onTapDown: (details) =>
                                  _scrub(details.localPosition.dy, height),
                              onTapCancel: () {
                                if (!_dragging) setState(_clearDrag);
                              },
                              onTapUp: (details) {
                                setState(_clearDrag);
                                _select(
                                  _indexAt(details.localPosition.dy, height),
                                );
                              },
                              onVerticalDragStart: (details) {
                                _dragging = true;
                                _scrub(details.localPosition.dy, height);
                              },
                              onVerticalDragUpdate: (details) =>
                                  _scrub(details.localPosition.dy, height),
                              onVerticalDragEnd: (_) {
                                final target = _selected;
                                setState(_clearDrag);
                                if (target != null) widget.onSelect(target);
                              },
                              onVerticalDragCancel: () => setState(_clearDrag),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _TickPainter extends CustomPainter {
  const _TickPainter({
    required this.count,
    required this.current,
    required this.selected,
    required this.finger,
    required this.strength,
    required this.ink,
    required this.emphasis,
    required this.focused,
  });

  final int count;
  final int current;
  final int selected;
  final double? finger;
  final double strength;
  final Color ink;
  final Color emphasis;
  final bool focused;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..strokeCap = StrokeCap.round;
    final right = size.width - 3;
    const inset = _TickRailState._trackInset;
    const quietSpacing = 6.0;
    final pitch = (size.height - inset * 2) / (count - 1);
    final stride = (quietSpacing / pitch).ceil();
    for (var i = 0; i < count; i++) {
      final active = i == current || i == selected;
      if (!active &&
          stride > 1 &&
          (i % stride != 0 ||
              (i - current).abs() * pitch < quietSpacing ||
              (selected >= 0 && (i - selected).abs() * pitch < quietSpacing))) {
        continue;
      }
      final y = inset + pitch * i;
      final influence = finger == null
          ? 0.0
          : (1 - (finger! - y).abs() / 38).clamp(0.0, 1.0);
      final wave = influence * influence * (3 - 2 * influence) * strength;
      final length = (active ? 11 : 6) + 16 * wave;
      paint
        ..strokeWidth = active ? 1.5 : 1
        ..color = active ? emphasis : Color.lerp(ink, emphasis, wave * 0.65)!;
      canvas.drawLine(Offset(right - length, y), Offset(right, y), paint);
    }
    if (focused) {
      paint
        ..color = emphasis
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5;
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(
            size.width - TickRail.pointerWidth,
            0,
            TickRail.pointerWidth,
            size.height,
          ).deflate(1),
          const Radius.circular(8),
        ),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_TickPainter oldDelegate) =>
      count != oldDelegate.count ||
      current != oldDelegate.current ||
      selected != oldDelegate.selected ||
      finger != oldDelegate.finger ||
      strength != oldDelegate.strength ||
      ink != oldDelegate.ink ||
      emphasis != oldDelegate.emphasis ||
      focused != oldDelegate.focused;
}
