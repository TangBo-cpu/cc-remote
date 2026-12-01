import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'signal_console_theme.dart';

class SegmentedPillOption<T> {
  const SegmentedPillOption({
    required this.value,
    required this.label,
    this.key,
    this.description,
    this.leading,
  });

  final T value;
  final String label;
  final Key? key;
  final String? description;
  final Widget? leading;
}

class SegmentedPillControl<T> extends StatefulWidget {
  const SegmentedPillControl({
    super.key,
    required this.options,
    required this.value,
    required this.onChanged,
  });

  final List<SegmentedPillOption<T>> options;
  final T value;
  final ValueChanged<T>? onChanged;

  @override
  State<SegmentedPillControl<T>> createState() =>
      _SegmentedPillControlState<T>();
}

class _SegmentedPillControlState<T> extends State<SegmentedPillControl<T>>
    with SingleTickerProviderStateMixin {
  static const _spring = SpringDescription(
    mass: 0.45,
    stiffness: 520,
    damping: 25,
  );
  static const _inset = 3.0;
  static const _trackRadius = BorderRadius.all(Radius.circular(AppRadii.pill));

  int get _index =>
      widget.options.indexWhere((item) => item.value == widget.value);
  late final _position = AnimationController.unbounded(
    vsync: this,
    value: _index.toDouble(),
  );
  bool _animate = false;
  int? _focused;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _animate =
        !MediaQuery.disableAnimationsOf(context) && TickerMode.of(context);
    if (!_animate) _position.value = _index.toDouble();
  }

  @override
  void didUpdateWidget(covariant SegmentedPillControl<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    final previous = oldWidget.options.indexWhere(
      (item) => item.value == oldWidget.value,
    );
    if (oldWidget.options.length != widget.options.length || !_animate) {
      _position.value = _index.toDouble();
    } else if (previous != _index) {
      _position.animateWith(
        ScrollSpringSimulation(
          _spring,
          _position.value,
          _index.toDouble(),
          _position.velocity,
          tolerance: const Tolerance(distance: 0.001, velocity: 0.02),
        ),
      );
    }
  }

  @override
  void dispose() {
    _position.dispose();
    super.dispose();
  }

  Widget _content(SegmentedPillOption<T> option, Color color) {
    Widget label(String value, double size, FontWeight weight) => Text(
      value,
      textAlign: TextAlign.center,
      style: TextStyle(
        color: color,
        fontSize: size,
        fontWeight: weight,
        height: 1.2,
      ),
    );

    return Container(
      constraints: const BoxConstraints(minHeight: AppSizes.touchTarget),
      alignment: Alignment.center,
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
      child: Wrap(
        alignment: WrapAlignment.center,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 8,
        runSpacing: 4,
        children: [
          if (option.leading case final leading?)
            IconTheme.merge(
              data: IconThemeData(color: color),
              child: leading,
            ),
          Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              label(option.label, 13, FontWeight.w600),
              if (option.description case final description?)
                label(description, 11, FontWeight.w400),
            ],
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final highContrast = MediaQuery.highContrastOf(context);
    final enabled = widget.onChanged != null;
    final options = widget.options;
    assert(_index >= 0);
    final track = palette.settingsControlFill;
    final thumb = enabled ? palette.cta : Color.lerp(track, palette.cta, 0.62)!;
    final foreground = enabled
        ? (highContrast ? palette.ink : palette.muted)
        : palette.inactive;
    return Material(
      type: MaterialType.transparency,
      child: Ink(
        decoration: BoxDecoration(
          color: track,
          borderRadius: _trackRadius,
          border: highContrast ? Border.all(color: palette.ink) : null,
        ),
        child: Padding(
          padding: const EdgeInsets.all(_inset),
          child: Stack(
            children: [
              IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final (index, option) in options.indexed)
                      Expanded(
                        child: Semantics(
                          button: true,
                          selected: index == _index,
                          enabled: enabled,
                          label: [option.label, ?option.description].join(', '),
                          child: InkWell(
                            key: option.key,
                            borderRadius: _trackRadius,
                            onTap: enabled
                                ? () {
                                    if (widget.value != option.value) {
                                      widget.onChanged!(option.value);
                                    }
                                  }
                                : null,
                            onFocusChange: (focused) {
                              setState(() {
                                if (focused) {
                                  _focused = index;
                                } else if (_focused == index) {
                                  _focused = null;
                                }
                              });
                            },
                            child: ExcludeSemantics(
                              child: _content(option, foreground),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              Positioned.fill(
                child: IgnorePointer(
                  child: ExcludeSemantics(
                    child: ClipRRect(
                      clipper: _PillClipper(
                        _position,
                        options.length,
                        Directionality.of(context),
                      ),
                      child: ColoredBox(
                        color: thumb,
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            for (final option in options)
                              Expanded(child: _content(option, palette.onCta)),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              if (enabled && _focused != null)
                Positioned.fill(
                  child: IgnorePointer(
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (var i = 0; i < options.length; i++)
                          Expanded(
                            child: i == _focused
                                ? Padding(
                                    padding: const EdgeInsets.all(3),
                                    child: DecoratedBox(
                                      decoration: BoxDecoration(
                                        borderRadius: _trackRadius,
                                        border: Border.all(
                                          color: palette.onCta,
                                          width: 1,
                                        ),
                                      ),
                                      child: Padding(
                                        padding: const EdgeInsets.all(1),
                                        child: DecoratedBox(
                                          decoration: BoxDecoration(
                                            borderRadius: _trackRadius,
                                            border: Border.all(
                                              color: palette.cta,
                                              width: highContrast ? 2 : 1.5,
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                  )
                                : const SizedBox.shrink(),
                          ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PillClipper extends CustomClipper<RRect> {
  _PillClipper(this.position, this.count, this.direction)
    : super(reclip: position);

  final AnimationController position;
  final int count;
  final TextDirection direction;

  @override
  RRect getClip(Size size) {
    final width = size.width / count;
    final rtl = direction == TextDirection.rtl;
    final index = position.value.clamp(0.0, count - 1.0);
    final left = (rtl ? count - 1 - index : index) * width;
    final velocity = rtl ? -position.velocity : position.velocity;
    final stretch = math.min(
      velocity.abs() * width * 0.009,
      math.min(8.0, width * 0.1),
    );
    final rect = Rect.fromLTRB(
      math.max(0, left - (velocity < 0 ? stretch : 0)),
      stretch * 0.15,
      math.min(size.width, left + width + (velocity > 0 ? stretch : 0)),
      size.height - stretch * 0.15,
    );
    return RRect.fromRectAndRadius(rect, Radius.circular(rect.height / 2));
  }

  @override
  bool shouldReclip(_PillClipper oldClipper) =>
      position != oldClipper.position ||
      count != oldClipper.count ||
      direction != oldClipper.direction;
}
