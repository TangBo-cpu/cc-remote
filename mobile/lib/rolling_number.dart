import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';

import 'signal_console_theme.dart';

class RollingNumber extends StatefulWidget {
  const RollingNumber({
    super.key,
    required this.value,
    required this.text,
    this.reserve,
    this.style,
    this.alignment = AlignmentDirectional.centerEnd,
  });

  final num value;
  final String text;
  final String? reserve;
  final TextStyle? style;
  final AlignmentGeometry alignment;

  @override
  State<RollingNumber> createState() => _RollingNumberState();
}

class _RollingNumberState extends State<RollingNumber>
    with SingleTickerProviderStateMixin {
  static final _digits = RegExp(r'[0-9]+');
  late final _roll = AnimationController(
    vsync: this,
    duration: AppMotion.micro,
    value: 1,
  );
  String _previous = '';
  double _direction = 1;
  bool _motion = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _motion =
        !MediaQuery.disableAnimationsOf(context) && TickerMode.of(context);
    if (!_motion) _roll.value = 1;
  }

  @override
  void didUpdateWidget(RollingNumber oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.text == oldWidget.text) return;
    if (!_motion ||
        widget.value == oldWidget.value ||
        !listEquals(
          widget.text.split(_digits),
          oldWidget.text.split(_digits),
        )) {
      _roll.value = 1;
      return;
    }
    if (AppMotion.enter.transform(_roll.value) >= 0.5) {
      _previous = oldWidget.text;
    }
    _direction = widget.value > oldWidget.value ? 1 : -1;
    _roll.forward(from: 0);
  }

  @override
  void dispose() {
    _roll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final style = DefaultTextStyle.of(context).style.merge(widget.style);
    final tabular = style.copyWith(
      fontFeatures: [
        ...?style.fontFeatures,
        const FontFeature.tabularFigures(),
      ],
    );
    final shown = widget.text;
    final reserve = widget.reserve;
    Widget label(String text) => Text(
      text,
      style: tabular,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    );
    final still = reserve == null
        ? label(shown)
        : Stack(
            alignment: widget.alignment,
            children: [
              Opacity(opacity: 0, child: label(reserve)),
              label(shown),
            ],
          );
    final readout = RepaintBoundary(
      child: AnimatedBuilder(
        animation: _roll,
        child: still,
        builder: (context, still) {
        if (_roll.isCompleted) return still!;
        final progress = AppMotion.enter.transform(_roll.value);
        final previous = _digits.allMatches(_previous).iterator;
        final spans = <InlineSpan>[];
        var end = 0;
        for (final run in _digits.allMatches(shown)) {
          spans.add(TextSpan(text: shown.substring(end, run.start)));
          final digits = run[0]!;
          final oldDigits = previous.moveNext() ? previous.current[0]! : '';
          final width = digits.length > oldDigits.length
              ? digits.length
              : oldDigits.length;
          for (var i = width; i > 0; i--) {
            final next = i <= digits.length ? digits[digits.length - i] : '';
            final old = i <= oldDigits.length
                ? oldDigits[oldDigits.length - i]
                : '';
            spans.add(
              old == next
                  ? TextSpan(text: next)
                  : WidgetSpan(
                      alignment: PlaceholderAlignment.baseline,
                      baseline: TextBaseline.alphabetic,
                      // WidgetSpan already scales its child with the paragraph.
                      child: MediaQuery.withNoTextScaling(
                        child: _RollingDigit(
                          previous: old,
                          next: next,
                          style: tabular,
                          displacement: _direction,
                          progress: progress,
                        ),
                      ),
                    ),
            );
          }
          end = run.end;
        }
        spans.add(TextSpan(text: shown.substring(end)));
        final rolling = Text.rich(
          TextSpan(children: spans),
          style: tabular,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        );
        return Stack(
          children: [
            Opacity(opacity: 0, child: still),
            Positioned.fill(
              child: ClipRect(
                child: LayoutBuilder(
                  builder: (context, constraints) => OverflowBox(
                    alignment: widget.alignment,
                    minWidth: 0,
                    // Inline widgets can round advances differently to a single paragraph.
                    maxWidth: constraints.maxWidth + 2,
                    child: rolling,
                  ),
                ),
              ),
            ),
          ],
        );
      },
      ),
    );
    return Semantics(label: shown, excludeSemantics: true, child: readout);
  }
}

class _RollingDigit extends StatelessWidget {
  const _RollingDigit({
    required this.previous,
    required this.next,
    required this.style,
    required this.displacement,
    required this.progress,
  });

  static const _maskGradient = LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    colors: [
      Colors.transparent,
      Colors.white,
      Colors.white,
      Colors.transparent,
    ],
    stops: [0, 0.17, 0.83, 1],
  );

  final String previous;
  final String next;
  final TextStyle style;
  final double displacement;
  final double progress;

  @override
  Widget build(BuildContext context) => ClipRect(
    child: ShaderMask(
      blendMode: BlendMode.dstIn,
      shaderCallback: _maskGradient.createShader,
      child: Stack(
        children: [
          FractionalTranslation(
            translation: Offset(0, (1 - progress) * displacement),
            child: Text(
              next.isEmpty ? previous : next,
              softWrap: false,
              maxLines: 1,
              style: next.isEmpty
                  ? style.copyWith(color: Colors.transparent)
                  : style,
            ),
          ),
          if (previous.isNotEmpty)
            Positioned.fill(
              child: FractionalTranslation(
                translation: Offset(0, -progress * displacement),
                child: Text(
                  previous,
                  style: style,
                  softWrap: false,
                  maxLines: 1,
                ),
              ),
            ),
        ],
      ),
    ),
  );
}
