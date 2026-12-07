import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:phosphor_icons/phosphor_icons.dart';

import 'signal_console_theme.dart';

class ActivityMotion {
  static const fast = Duration(milliseconds: 200);
  static const shimmer = Duration(milliseconds: 2000);
  static const rimOrbit = Duration(milliseconds: 3100);
  static const orbCycle = Duration(milliseconds: 4200);
  static const settle = Cubic(0.22, 1, 0.36, 1);
}

/// Marks descendants rendered inside an expanded process rail so nested
/// disclosures stay flat along the hairline track instead of nesting pills.
class ActivityRailScope extends InheritedWidget {
  const ActivityRailScope({
    super.key,
    required this.inRail,
    required super.child,
  });

  final bool inRail;

  static bool isInRail(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<ActivityRailScope>()
          ?.inRail ??
      false;

  @override
  bool updateShouldNotify(ActivityRailScope oldWidget) =>
      inRail != oldWidget.inRail;
}

/// Renders a Phosphor duotone glyph with theme-calibrated inner tint opacity.
class ActivityDuotoneGlyph extends StatelessWidget {
  const ActivityDuotoneGlyph(
    this.icon, {
    super.key,
    required this.color,
    this.size = 16.0,
  });

  final IconData icon;
  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return PhosphorIcon(
      icon,
      size: size,
      color: color,
      duotoneSecondaryOpacity: isDark ? 0.22 : 0.16,
    );
  }
}

/// Transparent optical seat for duotone activity icons along the process rail.
class ActivityIconBadge extends StatelessWidget {
  const ActivityIconBadge({
    super.key,
    required this.color,
    required this.child,
  });

  final Color color;
  final Widget child;
  static const size = 22.0;

  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: size,
    child: Center(child: child),
  );
}

/// Dotted orbital thinking indicator inspired by optical liquid-glass orbs.
class ThinkingOrbIcon extends StatefulWidget {
  const ThinkingOrbIcon({
    super.key,
    this.size = 17.0,
    this.color,
    this.paintKey,
  });

  final double size;
  final Color? color;
  final Key? paintKey;

  @override
  State<ThinkingOrbIcon> createState() => _ThinkingOrbIconState();
}

class _ThinkingOrbIconState extends State<ThinkingOrbIcon>
    with SingleTickerProviderStateMixin {
  late final animation = AnimationController(
    vsync: this,
    duration: ActivityMotion.orbCycle,
  );

  void _syncAnimation() {
    final enabled =
        !MediaQuery.disableAnimationsOf(context) && TickerMode.of(context);
    if (enabled) {
      if (!animation.isAnimating) animation.repeat();
    } else {
      animation.stop();
      animation.value = 0.25;
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncAnimation();
  }

  @override
  void dispose() {
    animation.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final color = widget.color ?? AppPalette.of(context).activityThinking;
    return RepaintBoundary(
      child: AnimatedBuilder(
        animation: animation,
        builder: (context, _) => CustomPaint(
          key: widget.paintKey,
          size: Size.square(widget.size),
          painter: _ThinkingOrbPainter(animation.value, color),
        ),
      ),
    );
  }
}

class _ThinkingOrbPainter extends CustomPainter {
  const _ThinkingOrbPainter(this.phase, this.color);

  final double phase;
  final Color color;

  @override
  bool operator ==(Object other) =>
      other is _ThinkingOrbPainter &&
      other.phase == phase &&
      other.color == color;

  @override
  int get hashCode => Object.hash(phase, color);

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final unit = size.shortestSide / 20.0;
    final outerAngle = phase * math.pi * 2;
    final innerAngle = -phase * math.pi * 2 * 1.4;
    final paint = Paint()..style = PaintingStyle.fill;

    // Outer 6-dot ring rotating clockwise with subtle depth modulation.
    const outerCount = 6;
    const outerRadius = 6.7;
    const outerRadii = [1.35, 1.12, 0.96, 1.22, 1.0, 1.16];
    const outerAlphas = [1.0, 0.72, 0.45, 0.82, 0.52, 0.66];
    for (var i = 0; i < outerCount; i++) {
      final angle = outerAngle + i * (math.pi * 2 / outerCount);
      final pos = Offset(
        center.dx + math.cos(angle) * outerRadius * unit,
        center.dy + math.sin(angle) * outerRadius * unit,
      );
      paint.color = color.withValues(alpha: outerAlphas[i]);
      canvas.drawCircle(pos, outerRadii[i] * unit, paint);
    }

    // Inner 3-dot ring counter-rotating for subtle orbital weave.
    const innerCount = 3;
    const innerRadius = 3.6;
    const innerAlphas = [0.85, 0.60, 0.72];
    for (var i = 0; i < innerCount; i++) {
      final angle = innerAngle + i * (math.pi * 2 / innerCount);
      final pos = Offset(
        center.dx + math.cos(angle) * innerRadius * unit,
        center.dy + math.sin(angle) * innerRadius * unit,
      );
      paint.color = color.withValues(alpha: innerAlphas[i]);
      canvas.drawCircle(pos, 0.88 * unit, paint);
    }

    // Breathing optical core.
    final pulse = 0.5 + 0.5 * math.sin(phase * math.pi * 4);
    final coreRadius = (1.55 + 0.45 * pulse) * unit;
    paint.color = color.withValues(alpha: 0.72 + 0.24 * pulse);
    canvas.drawCircle(center, coreRadius, paint);
  }

  @override
  bool shouldRepaint(covariant _ThinkingOrbPainter oldDelegate) =>
      oldDelegate.phase != phase || oldDelegate.color != color;
}

class ActivityDisclosure extends StatefulWidget {
  const ActivityDisclosure({
    super.key,
    required this.expanded,
    required this.title,
    required this.child,
    this.preview = false,
    this.running = false,
    this.statusText,
    this.tone,
    this.onToggle,
    this.toggleKey,
    this.titleKey,
    this.semanticLabel,
    this.leading,
    this.titleWidget,
    this.compact = false,
    this.pill = false,
    this.rail = false,
    this.contentRevision,
  });

  final bool expanded;
  final String title;
  final Widget child;
  final bool preview;
  final bool running;
  final String? statusText;
  final Color? tone;
  final VoidCallback? onToggle;
  final Key? toggleKey;
  final Key? titleKey;
  final String? semanticLabel;
  final Widget? leading;
  final Widget? titleWidget;
  final Object? contentRevision;

  /// Dense process rows grow with text instead of reserving a full button row.
  final bool compact;

  /// Renders the header as a translucent micro-glass status pill.
  final bool pill;

  /// Connects expanded content to the header with a hairline vertical rail.
  final bool rail;

  @override
  State<ActivityDisclosure> createState() => _ActivityDisclosureState();
}

class _ActivityDisclosureState extends State<ActivityDisclosure> {
  final headerKey = GlobalKey();

  @override
  void didUpdateWidget(covariant ActivityDisclosure oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.expanded == widget.expanded &&
        oldWidget.contentRevision == widget.contentRevision) {
      return;
    }
    final box = headerKey.currentContext?.findRenderObject();
    final position = Scrollable.maybeOf(context)?.position;
    if (box is! RenderBox || position == null) return;
    final anchorTop = box.localToGlobal(Offset.zero).dy;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || Scrollable.maybeOf(context)?.position != position) return;
      final currentBox = headerKey.currentContext?.findRenderObject();
      if (currentBox is! RenderBox ||
          !currentBox.attached ||
          !position.hasContentDimensions) {
        return;
      }
      final delta = currentBox.localToGlobal(Offset.zero).dy - anchorTop;
      if (delta.abs() < 0.5) return;
      final reversed =
          position.axisDirection == AxisDirection.up ||
          position.axisDirection == AxisDirection.left;
      position.jumpTo(
        (position.pixels + (reversed ? -delta : delta)).clamp(
          position.minScrollExtent,
          position.maxScrollExtent,
        ),
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final header = ActivityStatusRow(
      key: headerKey,
      buttonKey: widget.toggleKey,
      titleKey: widget.titleKey,
      title: widget.title,
      leading: widget.leading,
      titleWidget: widget.titleWidget,
      running: widget.running,
      statusText: widget.statusText,
      tone: widget.tone,
      expanded: widget.expanded,
      onTap: widget.onToggle,
      semanticLabel: widget.semanticLabel,
      compact: widget.compact,
      pill: widget.pill,
    );
    final showBody = widget.expanded || widget.preview;
    Widget body = widget.child;
    if (showBody && widget.rail) {
      final railColor = widget.running
          ? palette.activityThinking.withValues(alpha: 0.34)
          : palette.lineStrong.withValues(alpha: 0.72);
      body = ActivityRailScope(
        inRail: true,
        child: Container(
          width: double.infinity,
          margin: const EdgeInsetsDirectional.only(start: 17, top: 6, bottom: 2),
          padding: const EdgeInsetsDirectional.only(start: 12),
          decoration: BoxDecoration(
            border: BorderDirectional(
              start: BorderSide(color: railColor, width: 1),
            ),
          ),
          child: body,
        ),
      );
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        header,
        if (showBody) ...[
          if (!widget.compact && !widget.rail) const SizedBox(height: 6),
          body,
        ],
      ],
    );
  }
}

class ActivityStatusRow extends StatelessWidget {
  const ActivityStatusRow({
    super.key,
    required this.title,
    this.buttonKey,
    this.titleKey,
    this.leading,
    this.titleWidget,
    this.running = false,
    this.expanded,
    this.statusText,
    this.tone,
    this.onTap,
    this.semanticLabel,
    this.compact = false,
    this.pill = false,
  });

  final String title;
  final Key? buttonKey;
  final Key? titleKey;
  final Widget? leading;
  final Widget? titleWidget;
  final bool running;
  final bool? expanded;
  final String? statusText;
  final Color? tone;
  final VoidCallback? onTap;
  final String? semanticLabel;

  /// Full-width process targets use a 32dp minimum and grow with large text.
  final bool compact;

  /// Renders as a compact translucent micro-glass capsule aligned to leading edge.
  final bool pill;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final color = tone ?? palette.muted;
    final label =
        semanticLabel ??
        '$title${statusText == null ? '' : '，$statusText'}';

    if (pill) {
      return _ActivityMicroGlassPill(
        buttonKey: buttonKey,
        titleKey: titleKey,
        title: title,
        leading: leading,
        titleWidget: titleWidget,
        running: running,
        expanded: expanded == true,
        statusText: statusText,
        tone: tone,
        onTap: onTap,
        semanticLabel: label,
      );
    }

    return Material(
      color: Colors.transparent,
      child: Semantics(
        container: true,
        button: onTap != null,
        expanded: onTap == null ? null : expanded,
        onTap: onTap,
        liveRegion: running,
        label: label,
        excludeSemantics: true,
        child: InkWell(
          key: buttonKey,
          excludeFromSemantics: true,
          onTap: onTap,
          borderRadius: BorderRadius.circular(AppRadii.compact),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              minHeight: compact ? 32 : AppSizes.touchTarget,
            ),
            child: Padding(
              padding: EdgeInsets.symmetric(vertical: compact ? 2 : 4),
              child: LayoutBuilder(
                builder: (context, constraints) => Row(
                  children: [
                    if (leading != null) ...[
                      SizedBox.square(
                        dimension: ActivityIconBadge.size,
                        child: Center(child: leading),
                      ),
                      const SizedBox(width: 6),
                    ],
                    Flexible(
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Flexible(
                            child:
                                titleWidget ??
                                ActivityShimmerText(
                                  title,
                                  key: titleKey,
                                  active: running,
                                  color: color,
                                ),
                          ),
                          if (onTap != null) ...[
                            const SizedBox(width: 6),
                            AnimatedRotation(
                              turns: expanded == true ? 0.25 : 0,
                              duration: MediaQuery.disableAnimationsOf(context)
                                  ? Duration.zero
                                  : ActivityMotion.fast,
                              curve: ActivityMotion.settle,
                              child: Icon(
                                PhosphorIconsRegular.caretRight,
                                size: AppIconSizes.badge,
                                color: color,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                    if (statusText != null) ...[
                      const SizedBox(width: 8),
                      ConstrainedBox(
                        constraints: BoxConstraints(
                          maxWidth: constraints.maxWidth * 0.38,
                        ),
                        child: Text(
                          statusText!,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: color,
                            fontSize: 12,
                            height: 1.4,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ActivityMicroGlassPill extends StatefulWidget {
  const _ActivityMicroGlassPill({
    required this.title,
    required this.running,
    required this.expanded,
    required this.semanticLabel,
    this.buttonKey,
    this.titleKey,
    this.leading,
    this.titleWidget,
    this.statusText,
    this.tone,
    this.onTap,
  });

  final Key? buttonKey;
  final Key? titleKey;
  final String title;
  final Widget? leading;
  final Widget? titleWidget;
  final bool running;
  final bool expanded;
  final String? statusText;
  final Color? tone;
  final VoidCallback? onTap;
  final String semanticLabel;

  @override
  State<_ActivityMicroGlassPill> createState() =>
      _ActivityMicroGlassPillState();
}

class _ActivityMicroGlassPillState extends State<_ActivityMicroGlassPill>
    with SingleTickerProviderStateMixin {
  AnimationController? _rimController;

  AnimationController _ensureRimController() =>
      _rimController ??= AnimationController(
        vsync: this,
        duration: ActivityMotion.rimOrbit,
      );

  void _syncRim() {
    final enabled =
        widget.running &&
        !MediaQuery.disableAnimationsOf(context) &&
        !MediaQuery.highContrastOf(context) &&
        TickerMode.of(context);
    if (enabled) {
      final controller = _ensureRimController();
      if (!controller.isAnimating) controller.repeat();
    } else {
      _rimController?.stop();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncRim();
  }

  @override
  void didUpdateWidget(covariant _ActivityMicroGlassPill oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncRim();
  }

  @override
  void dispose() {
    _rimController?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final isDark = palette.brightness == Brightness.dark;
    final highContrast = MediaQuery.highContrastOf(context);
    final isError = widget.tone == palette.danger;
    final color = widget.tone ?? (widget.running ? palette.ink : palette.muted);
    final showRim =
        widget.running &&
        !highContrast &&
        !MediaQuery.disableAnimationsOf(context) &&
        TickerMode.of(context);

    final Color fill;
    final Color borderColor;
    final Color topHighlight;
    final List<BoxShadow> shadows;

    if (highContrast) {
      fill = palette.surface;
      borderColor = isError ? palette.danger : palette.ink;
      topHighlight = Colors.transparent;
      shadows = const [];
    } else if (isError) {
      fill = palette.danger.withValues(alpha: isDark ? 0.12 : 0.08);
      borderColor = palette.danger.withValues(alpha: isDark ? 0.28 : 0.22);
      topHighlight = Colors.transparent;
      shadows = const [];
    } else if (isDark) {
      fill = Colors.white.withValues(alpha: widget.expanded ? 0.095 : 0.072);
      borderColor = Colors.white.withValues(alpha: 0.125);
      topHighlight = Colors.white.withValues(alpha: 0.22);
      shadows = const [
        BoxShadow(
          color: Color(0x30000000),
          blurRadius: 10,
          spreadRadius: -4,
          offset: Offset(0, 3),
        ),
      ];
    } else {
      fill = palette.surface.withValues(alpha: widget.expanded ? 0.76 : 0.64);
      borderColor = const Color(0x160F172A);
      topHighlight = Colors.white.withValues(alpha: 0.90);
      shadows = const [
        BoxShadow(
          color: Color(0x0A0F172A),
          blurRadius: 10,
          spreadRadius: -4,
          offset: Offset(0, 3),
        ),
        BoxShadow(
          color: Color(0x080F172A),
          blurRadius: 2,
          offset: Offset(0, 1),
        ),
      ];
    }

    final pillRadius = BorderRadius.circular(999);

    return Align(
      alignment: AlignmentDirectional.centerStart,
      child: Material(
        color: Colors.transparent,
        child: Semantics(
          container: true,
          button: widget.onTap != null,
          expanded: widget.onTap == null ? null : widget.expanded,
          onTap: widget.onTap,
          liveRegion: widget.running,
          label: widget.semanticLabel,
          excludeSemantics: true,
          child: InkWell(
            key: widget.buttonKey,
            excludeFromSemantics: true,
            onTap: widget.onTap,
            borderRadius: pillRadius,
            child: RepaintBoundary(
              child: DecoratedBox(
                key: const ValueKey('activity-micro-glass-pill'),
                decoration: BoxDecoration(
                  color: fill,
                  borderRadius: pillRadius,
                  border: Border.all(
                    color: borderColor,
                    width: highContrast ? 1.0 : 0.6,
                  ),
                  boxShadow: shadows,
                ),
                child: CustomPaint(
                  foregroundPainter: _MicroGlassPillEdgePainter(
                    topHighlight: topHighlight,
                    rimAnimation: showRim ? _ensureRimController() : null,
                    rimAccent: palette.activityThinking.withValues(
                      alpha: isDark ? 0.68 : 0.56,
                    ),
                    rimSpecular: Colors.white.withValues(
                      alpha: isDark ? 0.54 : 0.92,
                    ),
                  ),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 34),
                    child: Padding(
                      padding: const EdgeInsetsDirectional.fromSTEB(
                        10,
                        5.5,
                        11,
                        5.5,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (widget.leading != null) ...[
                            SizedBox.square(
                              dimension: 18,
                              child: Center(child: widget.leading),
                            ),
                            const SizedBox(width: 7),
                          ],
                          Flexible(
                            child:
                                widget.titleWidget ??
                                ActivityShimmerText(
                                  widget.title,
                                  key: widget.titleKey,
                                  active: widget.running,
                                  color: color,
                                  fontWeight: FontWeight.w500,
                                ),
                          ),
                          if (widget.statusText != null &&
                              widget.statusText!.isNotEmpty) ...[
                            const SizedBox(width: 6),
                            Container(
                              width: 2.5,
                              height: 2.5,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: palette.inactive.withValues(alpha: 0.7),
                              ),
                            ),
                            const SizedBox(width: 6),
                            Text(
                              widget.statusText!,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: palette.muted,
                                fontSize: 11.5,
                                height: 1.35,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                          ],
                          if (widget.onTap != null) ...[
                            const SizedBox(width: 5),
                            AnimatedRotation(
                              turns: widget.expanded ? 0.25 : 0,
                              duration: MediaQuery.disableAnimationsOf(context)
                                  ? Duration.zero
                                  : ActivityMotion.fast,
                              curve: ActivityMotion.settle,
                              child: Icon(
                                PhosphorIconsRegular.caretRight,
                                size: 13,
                                color: isError
                                    ? palette.danger
                                    : palette.inactive,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _MicroGlassPillEdgePainter extends CustomPainter {
  _MicroGlassPillEdgePainter({
    required this.topHighlight,
    required this.rimAnimation,
    required this.rimAccent,
    required this.rimSpecular,
  }) : super(repaint: rimAnimation);

  final Color topHighlight;
  final Animation<double>? rimAnimation;
  final Color rimAccent;
  final Color rimSpecular;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final rect = Offset.zero & size;
    final radius = Radius.circular(size.height / 2);
    final rrect = RRect.fromRectAndRadius(rect.deflate(0.45), radius);

    // Subtle directional top specular highlight matching ChatGlass.
    if (topHighlight.a > 0) {
      final highlightPaint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.85
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            topHighlight,
            topHighlight.withValues(alpha: 0),
          ],
          stops: const [0.0, 0.45],
        ).createShader(rect);
      canvas.drawRRect(rrect, highlightPaint);
    }

    // Restrained orbiting rim light only while actively running.
    final anim = rimAnimation;
    if (anim != null) {
      final angle = anim.value * math.pi * 2;
      final rimPaint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.15
        ..shader = SweepGradient(
          center: Alignment.center,
          startAngle: 0,
          endAngle: math.pi * 2,
          transform: GradientRotation(angle),
          colors: [
            Colors.transparent,
            Colors.transparent,
            rimAccent,
            rimSpecular,
            Colors.transparent,
          ],
          stops: const [0.0, 0.78, 0.90, 0.96, 1.0],
        ).createShader(rect);
      canvas.drawRRect(
        RRect.fromRectAndRadius(rect.deflate(0.55), radius),
        rimPaint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _MicroGlassPillEdgePainter oldDelegate) =>
      oldDelegate.topHighlight != topHighlight ||
      oldDelegate.rimAnimation != rimAnimation ||
      oldDelegate.rimAccent != rimAccent ||
      oldDelegate.rimSpecular != rimSpecular;
}

class ActivityShimmerText extends StatefulWidget {
  const ActivityShimmerText(
    this.text, {
    super.key,
    this.active = true,
    this.color,
    this.fontWeight,
  });

  final String text;
  final bool active;
  final Color? color;
  final FontWeight? fontWeight;

  @override
  State<ActivityShimmerText> createState() => _ActivityShimmerTextState();
}

class _ActivityShimmerTextState extends State<ActivityShimmerText>
    with SingleTickerProviderStateMixin {
  late final animation = AnimationController(
    vsync: this,
    duration: ActivityMotion.shimmer,
  );

  void syncAnimation() {
    final enabled =
        widget.active &&
        !MediaQuery.disableAnimationsOf(context) &&
        TickerMode.of(context);
    if (enabled) {
      if (!animation.isAnimating) animation.repeat();
    } else {
      animation.stop();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    syncAnimation();
  }

  @override
  void didUpdateWidget(covariant ActivityShimmerText oldWidget) {
    super.didUpdateWidget(oldWidget);
    syncAnimation();
  }

  @override
  void dispose() {
    animation.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final animating =
        widget.active &&
        !MediaQuery.disableAnimationsOf(context) &&
        TickerMode.of(context);
    final base = animating ? palette.ink : widget.color ?? palette.muted;
    final text = Text(
      widget.text,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        color: base,
        fontSize: AppTypography.activityBodySize,
        fontWeight: widget.fontWeight,
        height: 1.4,
      ),
    );
    if (!animating) return text;
    return RepaintBoundary(
      child: AnimatedBuilder(
        animation: animation,
        child: text,
        builder: (context, child) => ShaderMask(
          blendMode: BlendMode.srcIn,
          shaderCallback: (bounds) {
            final band = math.max(44.0, bounds.width * 0.55);
            final start = -band + (bounds.width + band) * animation.value;
            return LinearGradient(
              colors: [base, palette.muted, base],
              stops: const [0, 0.5, 1],
            ).createShader(Rect.fromLTWH(start, 0, band, bounds.height));
          },
          child: child,
        ),
      ),
    );
  }
}
