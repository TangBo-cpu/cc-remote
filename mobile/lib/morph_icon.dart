import 'dart:ui' show lerpDouble;

import 'package:flutter/material.dart';

enum _IconPair { sendStop, copyCheck }

class MorphIcon extends StatefulWidget {
  const MorphIcon.sendStop({
    super.key,
    this.visualKey,
    required bool stopping,
    required this.size,
    this.color,
  }) : active = stopping,
       _pair = _IconPair.sendStop,
       activeColor = null;

  const MorphIcon.copyCheck({
    super.key,
    required bool copied,
    required this.size,
    this.color,
    this.activeColor,
  }) : active = copied,
       _pair = _IconPair.copyCheck,
       visualKey = null;

  final Key? visualKey;
  final bool active;
  final double size;
  final Color? color;
  final Color? activeColor;
  final _IconPair _pair;

  @override
  State<MorphIcon> createState() => _MorphIconState();
}

class _MorphIconState extends State<MorphIcon>
    with SingleTickerProviderStateMixin {
  static const _spring = SpringDescription(
    mass: 0.45,
    stiffness: 700,
    damping: 32,
  );
  double get _target => widget.active ? 1 : 0;
  late final _progress = AnimationController.unbounded(
    vsync: this,
    value: _target,
  );
  bool _animate = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _animate =
        !MediaQuery.disableAnimationsOf(context) && TickerMode.of(context);
    if (!_animate) _progress.value = _target;
  }

  @override
  void didUpdateWidget(covariant MorphIcon oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_animate || oldWidget._pair != widget._pair) {
      _progress.value = _target;
    } else if (oldWidget.active != widget.active) {
      _progress.animateWith(
        ScrollSpringSimulation(
          _spring,
          _progress.value,
          _target,
          _progress.velocity,
          tolerance: const Tolerance(distance: 0.001, velocity: 0.02),
        ),
      );
    }
  }

  @override
  void dispose() {
    _progress.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = IconTheme.of(context);
    final color = widget.color ?? theme.color!;
    final opacity = theme.opacity ?? 1;
    return CustomPaint(
      key: widget.visualKey,
      size: Size.square(widget.size),
      painter: _MorphIconPainter(
        _progress,
        widget._pair,
        color.withValues(alpha: color.a * opacity),
        widget.activeColor?.withValues(alpha: widget.activeColor!.a * opacity),
      ),
    );
  }
}

class _MorphIconPainter extends CustomPainter {
  _MorphIconPainter(this.animation, this.pair, this.color, this.activeColor)
    : super(repaint: animation);

  static const _arrow = [
    Offset(12, 2.5),
    Offset(15, 5.5),
    Offset(21, 11.5),
    Offset(19, 13.5),
    Offset(13.4, 8),
    Offset(13.4, 21),
    Offset(12, 22),
    Offset(10.6, 21),
    Offset(10.6, 8),
    Offset(5, 13.5),
    Offset(3, 11.5),
    Offset(9, 5.5),
  ];
  static const _stop = [
    Offset(12, 4),
    Offset(17, 4),
    Offset(20, 4),
    Offset(20, 8),
    Offset(20, 16),
    Offset(20, 20),
    Offset(12, 20),
    Offset(4, 20),
    Offset(4, 16),
    Offset(4, 8),
    Offset(4, 4),
    Offset(7, 4),
  ];

  static const _copyUpper = [Offset(9, 9), Offset(21, 9), Offset(21, 21)];
  static const _copyLower = [Offset(9, 9), Offset(9, 21), Offset(21, 21)];
  static const _copyBack = [Offset(15, 3), Offset(3, 3), Offset(3, 15)];
  static const _check = [Offset(4.5, 12.5), Offset(9.5, 17.5), Offset(20, 7)];

  final Animation<double> animation;
  final _IconPair pair;
  final Color color;
  final Color? activeColor;

  double get progress => animation.value.clamp(0.0, 1.0);

  Path _outline(List<Offset> points, double radius) {
    final path = Path();
    for (var i = 0; i < points.length; i++) {
      final previous = points[(i + points.length - 1) % points.length];
      final point = points[i];
      final next = points[(i + 1) % points.length];
      final before = _toward(point, previous, radius);
      final after = _toward(point, next, radius);
      if (i == 0) {
        path.moveTo(before.dx, before.dy);
      } else {
        path.lineTo(before.dx, before.dy);
      }
      path.quadraticBezierTo(point.dx, point.dy, after.dx, after.dy);
    }
    return path..close();
  }

  Offset _toward(Offset from, Offset to, double distance) {
    final delta = to - from;
    final length = delta.distance;
    return length == 0
        ? from
        : from + delta * (distance / length).clamp(0, 0.5);
  }

  Path _stroke(List<Offset> from, List<Offset> to, double t) {
    final a = Offset.lerp(from[0], to[0], t)!;
    final b = Offset.lerp(from[1], to[1], t)!;
    final c = Offset.lerp(from[2], to[2], t)!;
    final before = _toward(b, a, 1.5);
    final after = _toward(b, c, 1.5);
    return Path()
      ..moveTo(a.dx, a.dy)
      ..lineTo(before.dx, before.dy)
      ..quadraticBezierTo(b.dx, b.dy, after.dx, after.dy)
      ..lineTo(c.dx, c.dy);
  }

  @override
  void paint(Canvas canvas, Size size) {
    final t = progress;
    final paint = Paint()..color = Color.lerp(color, activeColor ?? color, t)!;
    canvas.save();
    canvas.scale(size.width / 24, size.height / 24);
    switch (pair) {
      case _IconPair.sendStop:
        final points = [
          for (var i = 0; i < _arrow.length; i++)
            Offset.lerp(_arrow[i], _stop[i], t)!,
        ];
        canvas.drawPath(_outline(points, lerpDouble(1, 2.6, t)!), paint);
      case _IconPair.copyCheck:
        final collapsed = List.filled(3, _check.first);
        paint
          ..style = PaintingStyle.stroke
          ..strokeWidth = lerpDouble(1.8, 2.4, t)!
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round;
        if (t < 1) {
          canvas.drawPath(_stroke(_copyBack, collapsed, t), paint);
          canvas.drawPath(_stroke(_copyLower, collapsed, t), paint);
        }
        canvas.drawPath(_stroke(_copyUpper, _check, t), paint);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_MorphIconPainter oldDelegate) =>
      animation != oldDelegate.animation ||
      pair != oldDelegate.pair ||
      color != oldDelegate.color ||
      activeColor != oldDelegate.activeColor;
}
