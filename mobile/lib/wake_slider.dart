import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/scheduler.dart';

import 'signal_console_theme.dart';

class WakeSlider extends StatefulWidget {
  const WakeSlider({
    super.key,
    required this.value,
    required this.onChanged,
    required this.semanticFormatterCallback,
    this.min = 0.0,
    this.max = 1.0,
    this.divisions = 100,
    this.bars = 36,
    this.label,
    this.onChangeEnd,
    this.sliderKey,
  });

  final double value;
  final ValueChanged<double>? onChanged;
  final SemanticFormatterCallback semanticFormatterCallback;
  final double min;
  final double max;
  final int? divisions;
  final int bars;
  final String? label;
  final ValueChanged<double>? onChangeEnd;
  final Key? sliderKey;

  @override
  State<WakeSlider> createState() => _WakeSliderState();
}

class _WakeSliderState extends State<WakeSlider>
    with SingleTickerProviderStateMixin {
  static const _spring = SpringDescription(
    mass: 1,
    stiffness: 400,
    damping: 22,
  );
  static const _emptyTrack = _EmptyWakeTrack();
  late List<SpringSimulation?> _springs = List<SpringSimulation?>.filled(
    widget.bars,
    null,
  );
  late Float64List _started = Float64List(widget.bars);
  late Float64List _heights = Float64List(widget.bars);
  final ValueNotifier<int> _paintRevision = ValueNotifier<int>(0);
  late final Ticker _ticker;
  double _time = 0;
  double? _previousValue;
  Duration _previousTime = Duration.zero;
  Duration _pointerTime = Duration.zero;
  int? _pointer;
  bool _motion = false;

  double _normalize(double raw) {
    final span = widget.max - widget.min;
    if (span <= 0) return 0.0;
    return ((raw - widget.min) / span).clamp(0.0, 1.0);
  }

  @override
  void initState() {
    super.initState();
    _ticker = createTicker(_tick);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _motion =
        !MediaQuery.disableAnimationsOf(context) && TickerMode.of(context);
    if (!_motion) _clear();
  }

  @override
  void didUpdateWidget(WakeSlider oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.bars != widget.bars) {
      _clear();
      _springs = List<SpringSimulation?>.filled(widget.bars, null);
      _started = Float64List(widget.bars);
      _heights = Float64List(widget.bars);
      _paintRevision.value++;
    } else if (widget.onChanged == null) {
      _clear();
    }
  }

  void _clear() {
    _ticker.stop();
    _springs.fillRange(0, _springs.length, null);
    _heights.fillRange(0, _heights.length, 0);
    _previousValue = null;
    _pointer = null;
    _paintRevision.value++;
  }

  void _tick(Duration elapsed) {
    _time = elapsed.inMicroseconds / Duration.microsecondsPerSecond;
    var moving = false;
    for (var i = 0; i < _springs.length; i++) {
      final spring = _springs[i];
      if (spring == null) {
        _heights[i] = 0;
        continue;
      }
      final age = _time - _started[i];
      if (spring.isDone(age)) {
        _springs[i] = null;
        _heights[i] = 0;
      } else {
        _heights[i] = spring.x(age);
        moving = true;
      }
    }
    if (!moving) _ticker.stop();
    _paintRevision.value++;
  }

  void _change(double rawValue) {
    final value = _normalize(rawValue);
    final time = _pointerTime;
    final previous = _previousValue;
    final barCount = _springs.length;
    if (_motion &&
        barCount > 1 &&
        _pointer != null &&
        previous != null &&
        previous != value) {
      if (!_ticker.isActive) {
        _time = 0;
        _ticker.start();
      }
      final seconds = ((time - _previousTime).inMicroseconds / 1000000).clamp(
        1 / 120,
        1.0,
      );
      final speed = (value - previous).abs() / seconds;
      final impulse = (80 + speed * 100).clamp(80.0, 420.0);
      for (var i = 0; i < barCount; i++) {
        final position = i / (barCount - 1);
        final distance =
            (position -
                    position.clamp(
                      math.min(previous, value),
                      math.max(previous, value),
                    ))
                .abs();
        final influence = (1 - distance / 0.075).clamp(0.0, 1.0);
        if (influence == 0) continue;
        final old = _springs[i];
        final age = _time - _started[i];
        final currentHeight = old?.x(age) ?? 0;
        _springs[i] = SpringSimulation(
          _spring,
          currentHeight,
          0,
          math.min(420, (old?.dx(age) ?? 0) + impulse * influence),
          tolerance: const Tolerance(distance: 0.05, velocity: 0.5),
        );
        _started[i] = _time;
        _heights[i] = currentHeight;
      }
      _paintRevision.value++;
    }
    _previousValue = value;
    _previousTime = time;
    widget.onChanged?.call(rawValue);
  }

  @override
  void dispose() {
    _ticker.dispose();
    _paintRevision.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final normalizedValue = _normalize(widget.value);
    final enabled = widget.onChanged != null;
    final textDirection = Directionality.of(context);
    return Listener(
      onPointerDown: (event) {
        if (_pointer != null || widget.onChanged == null) return;
        _pointer = event.pointer;
        _pointerTime = event.timeStamp;
        _previousValue = null;
      },
      onPointerMove: (event) {
        if (_pointer == event.pointer) _pointerTime = event.timeStamp;
      },
      onPointerUp: (event) {
        if (_pointer == event.pointer) _pointer = null;
      },
      onPointerCancel: (event) {
        if (_pointer == event.pointer) _pointer = null;
      },
      child: SizedBox(
        height: AppSizes.touchTarget,
        child: Stack(
          fit: StackFit.expand,
          children: [
            IgnorePointer(
              child: RepaintBoundary(
                child: CustomPaint(
                  painter: _WakeBarsPainter(
                    repaint: _paintRevision,
                    value: normalizedValue,
                    heights: _heights,
                    activeColor: enabled ? palette.iconAccent : palette.inactive,
                    inactiveColor: enabled
                        ? palette.inactive
                        : palette.inactiveLight,
                    rtl: textDirection == TextDirection.rtl,
                  ),
                ),
              ),
            ),
            SliderTheme(
              data: SliderTheme.of(context).copyWith(
                trackShape: _emptyTrack,
                thumbShape: SliderComponentShape.noThumb,
                tickMarkShape: SliderTickMarkShape.noTickMark,
                overlayShape: const RoundSliderOverlayShape(overlayRadius: 18),
                activeTrackColor: palette.iconAccent,
                inactiveTrackColor: palette.inactive,
                disabledActiveTrackColor: palette.inactive,
                disabledInactiveTrackColor: palette.inactiveLight,
              ),
              child: Slider(
                key: widget.sliderKey,
                value: widget.value.clamp(widget.min, widget.max),
                min: widget.min,
                max: widget.max,
                divisions: widget.divisions,
                label: widget.label,
                padding: EdgeInsets.zero,
                overlayColor: WidgetStateProperty.resolveWith(
                  (states) => states.contains(WidgetState.focused)
                      ? palette.iconAccent.withValues(alpha: 0.12)
                      : Colors.transparent,
                ),
                onChanged: widget.onChanged == null ? null : _change,
                onChangeEnd: widget.onChangeEnd,
                semanticFormatterCallback: widget.semanticFormatterCallback,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _EmptyWakeTrack extends SliderTrackShape {
  const _EmptyWakeTrack();

  @override
  Rect getPreferredRect({
    required RenderBox parentBox,
    Offset offset = Offset.zero,
    required SliderThemeData sliderTheme,
    bool isEnabled = false,
    bool isDiscrete = false,
  }) => Rect.fromLTWH(
    offset.dx + 12,
    offset.dy + parentBox.size.height / 2 - 1,
    math.max(0, parentBox.size.width - 24),
    2,
  );

  @override
  void paint(
    PaintingContext context,
    Offset offset, {
    required RenderBox parentBox,
    required SliderThemeData sliderTheme,
    required Animation<double> enableAnimation,
    required Offset thumbCenter,
    Offset? secondaryOffset,
    bool isEnabled = false,
    bool isDiscrete = false,
    required TextDirection textDirection,
  }) {}
}

class _WakeBarsPainter extends CustomPainter {
  _WakeBarsPainter({
    required Listenable repaint,
    required this.value,
    required this.heights,
    required this.activeColor,
    required this.inactiveColor,
    required this.rtl,
  }) : super(repaint: repaint);

  final double value;
  final Float64List heights;
  final Color activeColor;
  final Color inactiveColor;
  final bool rtl;

  @override
  void paint(Canvas canvas, Size size) {
    final trackLeft = 12.0;
    final trackWidth = math.max(0.0, size.width - 24);
    final centerY = size.height / 2;
    final paint = Paint()..strokeCap = StrokeCap.round;
    for (var i = 0; i < heights.length; i++) {
      final position = heights.length > 1 ? i / (heights.length - 1) : 0.0;
      final selected = position <= value;
      final x = trackLeft + (rtl ? 1 - position : position) * trackWidth;
      final height = (selected ? 14 : 10) + heights[i].clamp(-3.0, 22.0);
      paint
        ..color = selected ? activeColor : inactiveColor
        ..strokeWidth = 2;
      canvas.drawLine(
        Offset(x, centerY - height / 2),
        Offset(x, centerY + height / 2),
        paint,
      );
    }
    final x = trackLeft + (rtl ? 1 - value : value) * trackWidth;
    paint
      ..color = activeColor
      ..strokeWidth = 3;
    canvas.drawLine(Offset(x, centerY - 12), Offset(x, centerY + 12), paint);
  }

  @override
  bool shouldRepaint(covariant _WakeBarsPainter oldDelegate) =>
      oldDelegate.value != value ||
      oldDelegate.heights != heights ||
      oldDelegate.activeColor != activeColor ||
      oldDelegate.inactiveColor != inactiveColor ||
      oldDelegate.rtl != rtl;
}
