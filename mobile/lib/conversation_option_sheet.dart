import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:phosphor_icons/phosphor_icons.dart';

import 'noto_icon.dart';
import 'signal_console_theme.dart';

Future<T?> showConversationLensPicker<T>(
  BuildContext context, {
  required WidgetBuilder builder,
  bool requestFocus = true,
}) {
  final navigator = Navigator.of(context);
  final overlay = navigator.overlay!.context.findRenderObject()!;
  final trigger = context.findRenderObject();
  final source =
      trigger is RenderBox &&
          trigger.hasSize &&
          trigger.size.width <= 96 &&
          trigger.size.height <= 96
      ? trigger.localToGlobal(Offset.zero, ancestor: overlay) & trigger.size
      : null;
  final themes = InheritedTheme.capture(from: context, to: navigator.context);
  return navigator.push<T>(
    _ConversationLensRoute<T>(
      reduceMotion: MediaQuery.disableAnimationsOf(context),
      requestFocus: requestFocus,
      barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
      pageBuilder: (sheetContext, animation, _) {
        final media = MediaQuery.of(sheetContext);
        return themes.wrap(
          Material(
            type: MaterialType.transparency,
            child: Stack(
              children: [
                SheetScrim(
                  color: AppPalette.of(sheetContext).scrim,
                  onTap: () => Navigator.pop(sheetContext),
                ),
                Flow(
                  key: const ValueKey('conversation-lens-transition'),
                  clipBehavior: Clip.none,
                  delegate: _ConversationLensFlow(
                    animation: animation,
                    source: source,
                    padding: EdgeInsets.fromLTRB(
                      16,
                      media.padding.top + 100,
                      16,
                      math.max(media.padding.bottom, media.viewInsets.bottom) +
                          20,
                    ),
                    maxWidth: media.size.width >= 720 ? 560 : 480,
                  ),
                  children: [
                    SnapshotWhileAnimating(
                      animation: animation,
                      child: builder(sheetContext),
                    ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    ),
  );
}

class _ConversationLensRoute<T> extends RawDialogRoute<T> {
  _ConversationLensRoute({
    required this.reduceMotion,
    required super.pageBuilder,
    required super.barrierLabel,
    required super.requestFocus,
  }) : super(
         barrierColor: Colors.transparent,
         traversalEdgeBehavior: TraversalEdgeBehavior.closedLoop,
         transitionDuration: reduceMotion ? Duration.zero : AppMotion.feedback,
         transitionBuilder: (context, animation, secondaryAnimation, child) =>
             child,
       );

  final bool reduceMotion;

  @override
  Duration get reverseTransitionDuration =>
      reduceMotion ? Duration.zero : AppMotion.fast;
}

class _ConversationLensFlow extends FlowDelegate {
  _ConversationLensFlow({
    required this.animation,
    required this.source,
    required this.padding,
    required this.maxWidth,
  }) : super(repaint: animation);

  final Animation<double> animation;
  final Rect? source;
  final EdgeInsets padding;
  final double maxWidth;

  @override
  BoxConstraints getConstraintsForChild(int index, BoxConstraints constraints) {
    final width = math.max(
      0.0,
      math.min(maxWidth, constraints.maxWidth - padding.horizontal),
    );
    return BoxConstraints(
      minWidth: width,
      maxWidth: width,
      maxHeight: math.max(0, constraints.maxHeight - padding.vertical),
    );
  }

  @override
  void paintChildren(FlowPaintingContext context) {
    final size = context.getChildSize(0)!;
    if (size.isEmpty) return;
    final target = Rect.fromLTWH(
      (context.size.width - size.width) / 2,
      context.size.height - padding.bottom - size.height,
      size.width,
      size.height,
    );
    final origin =
        source ??
        Rect.fromCenter(
          center: target.bottomCenter - const Offset(0, 24),
          width: 48,
          height: 48,
        );
    final progress = AppMotion.enter.transform(animation.value);
    final rect = Rect.lerp(origin, target, progress)!;
    // Paint transforms keep the catalogue laid out once while the lens unfolds.
    context.paintChild(
      0,
      opacity: (animation.value * 5).clamp(0, 1),
      transform: Matrix4.identity()
        ..translateByDouble(rect.left, rect.top, 0, 1)
        ..scaleByDouble(
          rect.width / size.width,
          rect.height / size.height,
          1,
          1,
        ),
    );
  }

  @override
  bool shouldRelayout(_ConversationLensFlow oldDelegate) =>
      padding != oldDelegate.padding || maxWidth != oldDelegate.maxWidth;

  @override
  bool shouldRepaint(_ConversationLensFlow oldDelegate) =>
      animation != oldDelegate.animation ||
      source != oldDelegate.source ||
      shouldRelayout(oldDelegate);
}

class ConversationPickerConfirmation {
  const ConversationPickerConfirmation({
    required this.title,
    required this.description,
    required this.scope,
    required this.action,
  });

  final String title;
  final String description;
  final String scope;
  final String action;
}

class ConversationPickerOption<T> {
  const ConversationPickerOption({
    required this.value,
    required this.id,
    required this.title,
    required this.description,
    this.icon,
    this.separate = false,
    this.enabled = true,
    this.danger = false,
    this.plan = false,
    this.isDefault = false,
    this.confirmation,
  });

  final T value;
  final String id;
  final String title;
  final String description;
  final IconData? icon;
  final bool separate;
  final bool enabled;
  final bool danger;
  final bool plan;
  final bool isDefault;
  final ConversationPickerConfirmation? confirmation;
}

class ConversationOptionSheet<T> extends StatefulWidget {
  const ConversationOptionSheet({
    super.key,
    required this.title,
    required this.detail,
    required this.selected,
    required this.options,
    this.headerAction,
    this.status,
    this.statusIsError = false,
    this.footer,
  });

  final String title;
  final String detail;
  final T selected;
  final List<ConversationPickerOption<T>> options;
  final Widget? headerAction;
  final String? status;
  final bool statusIsError;
  final String? footer;

  @override
  State<ConversationOptionSheet<T>> createState() =>
      _ConversationOptionSheetState<T>();
}

class _ConversationOptionSheetState<T>
    extends State<ConversationOptionSheet<T>> {
  GlobalKey _selectedKey = GlobalKey();
  ConversationPickerOption<T>? _pending;

  @override
  void initState() {
    super.initState();
    _revealSelection();
  }

  @override
  void didUpdateWidget(covariant ConversationOptionSheet<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.options.length != widget.options.length ||
        oldWidget.selected != widget.selected ||
        oldWidget.options.indexWhere(
              (option) => option.value == widget.selected,
            ) !=
            widget.options.indexWhere(
              (option) => option.value == widget.selected,
            )) {
      _revealSelection();
    }
  }

  void _revealSelection() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final selectedContext = _selectedKey.currentContext;
      if (!mounted || _pending != null || selectedContext == null) return;
      Scrollable.ensureVisible(selectedContext, alignment: 0.5);
    });
  }

  void _choose(ConversationPickerOption<T> option) {
    if (option.confirmation == null) {
      Navigator.pop(context, option.value);
      return;
    }
    setState(() => _pending = option);
  }

  void _returnToOptions() {
    setState(() {
      _pending = null;
      _selectedKey = GlobalKey();
    });
    _revealSelection();
  }

  @override
  Widget build(BuildContext context) {
    final pending = _pending;
    final child = pending == null
        ? _buildOptions(context)
        : _PickerConfirmationView(
            key: const ValueKey('conversation-picker-confirmation'),
            confirmation: pending.confirmation!,
            onBack: _returnToOptions,
            onConfirm: () {
              if (_pending != pending ||
                  ModalRoute.of(context)?.isCurrent != true) {
                return;
              }
              Navigator.pop(context, pending.value);
            },
          );
    if (MediaQuery.disableAnimationsOf(context)) return child;
    return AnimatedSize(
      duration: AppMotion.fast,
      curve: AppMotion.enter,
      alignment: Alignment.topCenter,
      child: AnimatedSwitcher(
        duration: AppMotion.fast,
        switchInCurve: AppMotion.enter,
        layoutBuilder: (current, previous) => Stack(
          children: [
            for (final child in previous)
              Positioned.fill(
                child: IgnorePointer(
                  child: ExcludeFocus(child: ExcludeSemantics(child: child)),
                ),
              ),
            ?current,
          ],
        ),
        child: child,
      ),
    );
  }

  Widget _buildOptions(BuildContext context) {
    final palette = AppPalette.of(context);
    final main = widget.options.where((option) => !option.separate).toList();
    final separate = widget.options.where((option) => option.separate).toList();
    return Column(
      key: const ValueKey('conversation-picker-options'),
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            Expanded(
              child: Padding(
                padding: const EdgeInsetsDirectional.only(start: 4),
                child: Wrap(
                  spacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      widget.title,
                      style: TextStyle(
                        color: palette.ink,
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    Semantics(
                      liveRegion: widget.status != null,
                      child: Text(
                        widget.status ?? widget.detail,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: widget.statusIsError
                              ? palette.pickerDangerInk
                              : palette.pickerMuted,
                          fontSize: 11,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            if (widget.headerAction != null) widget.headerAction!,
            ConversationPickerIconButton(
              tooltip: '关闭选择器',
              icon: PhosphorIconsRegular.x,
              onPressed: () => Navigator.pop(context),
            ),
          ],
        ),
        const SizedBox(height: 4),
        Flexible(
          child: SingleChildScrollView(
            key: const ValueKey('conversation-picker-list'),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (main.isNotEmpty) _well(context, main),
                if (main.isNotEmpty && separate.isNotEmpty)
                  const SizedBox(height: 8),
                if (separate.isNotEmpty) _well(context, separate),
                if (widget.footer != null)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(8, 8, 8, 6),
                    child: Text(
                      widget.footer!,
                      textAlign: TextAlign.center,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: palette.pickerMuted,
                        fontSize: 11,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _well(
    BuildContext context,
    List<ConversationPickerOption<T>> options,
  ) {
    final palette = AppPalette.of(context);
    final highContrast = MediaQuery.highContrastOf(context);
    return DecoratedBox(
      decoration: ShapeDecoration(
        color: options.first.danger
            ? palette.pickerDangerWell
            : palette.pickerWell.withValues(
                alpha: highContrast ? 1 : AppPalette.pickerWellOpacity,
              ),
        shape: RoundedSuperellipseBorder(
          borderRadius: BorderRadius.circular(AppRadii.pickerWell),
          side: highContrast
              ? BorderSide(color: palette.lineStrong)
              : BorderSide.none,
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(AppRadii.pickerWellInset),
        child: Column(
          children: [
            for (final option in options)
              KeyedSubtree(
                key: option.value == widget.selected ? _selectedKey : null,
                child: _ConversationOptionRow<T>(
                  key: ValueKey(option.id),
                  option: option,
                  selected: option.value == widget.selected,
                  onTap: option.enabled ? () => _choose(option) : null,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class ConversationPickerIconButton extends StatelessWidget {
  const ConversationPickerIconButton({
    super.key,
    required this.tooltip,
    required this.icon,
    required this.onPressed,
    this.autofocus = false,
  });

  final String tooltip;
  final IconData icon;
  final VoidCallback? onPressed;
  final bool autofocus;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return IconButton(
      tooltip: tooltip,
      autofocus: autofocus,
      onPressed: onPressed,
      constraints: const BoxConstraints.tightFor(width: 44, height: 44),
      style: IconButton.styleFrom(
        minimumSize: const Size.square(44),
        maximumSize: const Size.square(44),
        padding: EdgeInsets.zero,
        visualDensity: VisualDensity.standard,
      ),
      icon: Ink(
        width: 28,
        height: 28,
        decoration: ShapeDecoration(
          color: palette.control,
          shape: CircleBorder(
            side: MediaQuery.highContrastOf(context)
                ? BorderSide(color: palette.lineStrong)
                : BorderSide.none,
          ),
        ),
        child: Center(
          child: SmartIcon(
            icon,
            size: 15,
            color: onPressed == null ? palette.inactive : palette.ink,
          ),
        ),
      ),
    );
  }
}

class _ConversationOptionRow<T> extends StatelessWidget {
  const _ConversationOptionRow({
    super.key,
    required this.option,
    required this.selected,
    required this.onTap,
  });

  final ConversationPickerOption<T> option;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final highContrast = MediaQuery.highContrastOf(context);
    final semanticInk = option.danger
        ? palette.pickerDangerInk
        : option.plan
        ? palette.composerPlanInk
        : palette.ink;
    final titleInk = option.enabled ? semanticInk : palette.pickerMuted;
    final shape = RoundedSuperellipseBorder(
      borderRadius: BorderRadius.circular(AppRadii.pickerRow),
      side: selected && (highContrast || option.danger || option.plan)
          ? BorderSide(
              color: titleInk.withValues(alpha: highContrast ? 1 : 0.28),
            )
          : BorderSide.none,
    );
    final shadow = Colors.black.withValues(
      alpha: palette.brightness == Brightness.dark ? 0.28 : 0.10,
    );
    return Semantics(
      button: true,
      selected: selected,
      enabled: option.enabled,
      child: DecoratedBox(
        decoration: ShapeDecoration(
          shape: shape,
          color: selected ? palette.pickerRaised : null,
          shadows: selected && !highContrast
              ? [
                  BoxShadow(
                    color: shadow,
                    offset: const Offset(0, 1),
                    blurRadius: 2,
                  ),
                  BoxShadow(
                    color: shadow,
                    offset: const Offset(0, 3),
                    blurRadius: 7,
                  ),
                ]
              : null,
        ),
        child: Material(
          type: MaterialType.transparency,
          color: Colors.transparent,
          child: InkWell(
            customBorder: shape,
            focusColor: palette.composerPlanFill,
            onTap: onTap,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 46),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 7,
                ),
                child: Row(
                  children: [
                    if (option.icon != null) ...[
                      SmartIcon(
                        option.enabled
                            ? option.icon!
                            : PhosphorIconsRegular.lockKey,
                        size: 18,
                        color: titleInk,
                      ),
                      const SizedBox(width: 8),
                    ],
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Wrap(
                            spacing: 6,
                            runSpacing: 2,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              Text(
                                option.title,
                                style: TextStyle(
                                  color: titleInk,
                                  fontSize: 14,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              if (option.isDefault)
                                _PickerPill(
                                  label: '默认',
                                  color: palette.pickerWell,
                                ),
                            ],
                          ),
                          if (option.description.isNotEmpty)
                            Text(
                              option.description,
                              maxLines: option.icon == null ? 1 : 2,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: palette.pickerMuted,
                                fontSize: 11.5,
                              ),
                            ),
                        ],
                      ),
                    ),
                    if (selected) ...[
                      const SizedBox(width: 6),
                      SmartIcon(
                        PhosphorIconsBold.check,
                        size: 14,
                        color: titleInk,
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

class _PickerPill extends StatelessWidget {
  const _PickerPill({required this.label, required this.color});

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: ShapeDecoration(color: color, shape: const StadiumBorder()),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      child: Text(
        label,
        style: TextStyle(
          color: AppPalette.of(context).ink,
          fontSize: 11,
          fontWeight: FontWeight.w600,
        ),
      ),
    ),
  );
}

class _PickerConfirmationView extends StatelessWidget {
  const _PickerConfirmationView({
    super.key,
    required this.confirmation,
    required this.onBack,
    required this.onConfirm,
  });

  final ConversationPickerConfirmation confirmation;
  final VoidCallback onBack;
  final VoidCallback onConfirm;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              ConversationPickerIconButton(
                tooltip: '返回选项',
                icon: PhosphorIconsRegular.arrowLeft,
                onPressed: onBack,
                autofocus: true,
              ),
              Expanded(
                child: Semantics(
                  header: true,
                  child: Text(
                    confirmation.title,
                    style: TextStyle(
                      color: palette.pickerDangerInk,
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Text(
              confirmation.description,
              style: TextStyle(
                color: palette.pickerMuted,
                fontSize: 13,
                height: 1.45,
              ),
            ),
          ),
          const SizedBox(height: 10),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: _PickerPill(
              label: confirmation.scope,
              color: palette.pickerWell,
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              TextButton(
                onPressed: onBack,
                style: TextButton.styleFrom(
                  foregroundColor: palette.ink,
                  backgroundColor: palette.pickerWell,
                  minimumSize: const Size(48, 44),
                ),
                child: const Text('取消'),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _HoldToConfirm(
                  label: confirmation.action,
                  onConfirm: onConfirm,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _HoldToConfirm extends StatefulWidget {
  const _HoldToConfirm({required this.label, required this.onConfirm});

  final String label;
  final VoidCallback onConfirm;

  @override
  State<_HoldToConfirm> createState() => _HoldToConfirmState();
}

class _HoldToConfirmState extends State<_HoldToConfirm>
    with SingleTickerProviderStateMixin {
  static const _holdDuration = Duration(milliseconds: 900);
  late final AnimationController _progress;
  bool _focused = false;
  bool _confirmed = false;

  @override
  void initState() {
    super.initState();
    _progress = AnimationController(duration: _holdDuration, vsync: this);
  }

  @override
  void dispose() {
    _progress.dispose();
    super.dispose();
  }

  void _confirm() {
    if (_confirmed || ModalRoute.of(context)?.isCurrent != true) return;
    _confirmed = true;
    unawaited(_feedback());
    widget.onConfirm();
  }

  Future<void> _feedback() async {
    try {
      await HapticFeedback.mediumImpact();
    } on PlatformException {
      return;
    } on MissingPluginException {
      return;
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final reducedMotion = MediaQuery.disableAnimationsOf(context);
    final direction = Directionality.of(context);
    final highContrast = MediaQuery.highContrastOf(context);
    final shape = RoundedSuperellipseBorder(
      borderRadius: BorderRadius.circular(14),
      side: _focused || highContrast
          ? BorderSide(color: palette.danger, width: _focused ? 2 : 1)
          : BorderSide.none,
    );
    Widget label(Color color) => Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        child: Text(
          widget.label,
          textAlign: TextAlign.center,
          style: TextStyle(
            color: color,
            fontSize: 13,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
    );

    return FocusableActionDetector(
      onShowFocusHighlight: (focused) => setState(() => _focused = focused),
      actions: {
        ActivateIntent: CallbackAction<ActivateIntent>(
          onInvoke: (_) => _confirm(),
        ),
        ButtonActivateIntent: CallbackAction<ButtonActivateIntent>(
          onInvoke: (_) => _confirm(),
        ),
      },
      child: Semantics(
        key: const ValueKey('conversation-picker-hold'),
        button: true,
        label: widget.label,
        hint: '按住确认，也可使用键盘或辅助功能激活',
        onTap: _confirm,
        child: RawGestureDetector(
          excludeFromSemantics: true,
          gestures: {
            LongPressGestureRecognizer:
                GestureRecognizerFactoryWithHandlers<
                  LongPressGestureRecognizer
                >(
                  () => LongPressGestureRecognizer(duration: _holdDuration),
                  (gesture) => gesture
                    ..onLongPressDown = (_) {
                      if (!reducedMotion) _progress.forward(from: 0);
                    }
                    ..onLongPressCancel = () {
                      if (!reducedMotion) {
                        _progress.animateBack(
                          0,
                          duration: AppMotion.fast,
                          curve: AppMotion.enter,
                        );
                      }
                    }
                    ..onLongPress = _confirm,
                ),
          },
          child: ExcludeSemantics(
            child: Material(
              clipBehavior: Clip.antiAlias,
              shape: shape,
              color: palette.pickerDangerWell,
              child: Stack(
                children: [
                  ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 44),
                    child: label(palette.pickerDangerInk),
                  ),
                  if (!reducedMotion)
                    Positioned.fill(
                      child: ClipRect(
                        clipper: _HoldProgressClip(_progress, direction),
                        child: ColoredBox(
                          color: palette.stop,
                          child: label(palette.onStop),
                        ),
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

class _HoldProgressClip extends CustomClipper<Rect> {
  _HoldProgressClip(this.progress, this.direction) : super(reclip: progress);

  final Animation<double> progress;
  final TextDirection direction;

  @override
  Rect getClip(Size size) {
    final width = size.width * progress.value;
    final left = direction == TextDirection.ltr ? 0.0 : size.width - width;
    return Rect.fromLTWH(left, 0, width, size.height);
  }

  @override
  bool shouldReclip(_HoldProgressClip oldClipper) =>
      direction != oldClipper.direction || progress != oldClipper.progress;
}
