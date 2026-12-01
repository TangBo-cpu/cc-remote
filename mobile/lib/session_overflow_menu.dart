import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:phosphor_icons/phosphor_icons.dart';

import 'chat_surfaces.dart';
import 'data/remote_models.dart';
import 'signal_console_theme.dart';

enum SessionHeaderAction { workspace, reconnect, settings }

class SessionMoreButton extends StatefulWidget {
  const SessionMoreButton({
    super.key,
    required this.connected,
    required this.offline,
    this.connectionTransport,
    required this.modelName,
    this.workspaceName,
    required this.onReconnect,
    required this.onOpenWorkspace,
    required this.onOpenSettings,
  });

  final bool connected;
  final bool offline;
  final String? connectionTransport;
  final String? modelName;
  final String? workspaceName;
  final VoidCallback onReconnect;
  final VoidCallback onOpenWorkspace;
  final VoidCallback onOpenSettings;

  @override
  State<SessionMoreButton> createState() => _SessionMoreButtonState();
}

class _SessionMoreButtonState extends State<SessionMoreButton> {
  bool _menuOpen = false;

  Future<void> _openMenu() async {
    if (_menuOpen) return;
    setState(() => _menuOpen = true);
    final action = await showSessionGlassMenu<SessionHeaderAction>(
      context,
      anchor: context,
      label: '更多操作',
      builder: (menuContext) => _SessionOverflowMenuPanel(
        connected: widget.connected,
        offline: widget.offline,
        connectionTransport: widget.connectionTransport,
        modelName: widget.modelName,
        workspaceName: widget.workspaceName,
        onSelected: (action) => Navigator.pop(menuContext, action),
      ),
    );
    if (mounted) setState(() => _menuOpen = false);
    if (!mounted || action == null) return;
    switch (action) {
      case SessionHeaderAction.workspace:
        widget.onOpenWorkspace();
      case SessionHeaderAction.reconnect:
        widget.onReconnect();
      case SessionHeaderAction.settings:
        widget.onOpenSettings();
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return SizedBox.square(
      dimension: AppSizes.touchTarget,
      child: Center(
        child: SignalAnimatedSurface(
          duration: appPressAnimationDuration(context, _menuOpen),
          decoration: BoxDecoration(
            color: _menuOpen
                ? palette.composerControlPressed
                : Colors.transparent,
            shape: BoxShape.circle,
          ),
          child: SizedBox.square(
            dimension: AppSizes.touchTarget,
            child: IconButton(
              key: const ValueKey('session-more-button'),
              tooltip: '更多',
              padding: EdgeInsets.zero,
              onPressed: _openMenu,
              icon: Icon(
                PhosphorIconsRegular.dotsThree,
                size: 22,
                color: palette.ink,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

Future<T?> showSessionGlassMenu<T>(
  BuildContext context, {
  required BuildContext anchor,
  required String label,
  required WidgetBuilder builder,
}) {
  final navigator = Navigator.of(context);
  final overlay = navigator.overlay?.context.findRenderObject();
  final trigger = anchor.findRenderObject();
  final anchorRect = overlay != null && trigger is RenderBox && trigger.hasSize
      ? trigger.localToGlobal(Offset.zero, ancestor: overlay) & trigger.size
      : const Rect.fromLTWH(0, 0, AppSizes.touchTarget, AppSizes.touchTarget);
  return navigator.push<T>(
    _SessionOverflowMenuRoute<T>(
      anchorRect: anchorRect,
      reduceMotion: MediaQuery.disableAnimationsOf(context),
      barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
      themes: InheritedTheme.capture(from: context, to: navigator.context),
      wallpaperActive: AppPalette.of(context).isWallpaper,
      label: label,
      builder: builder,
    ),
  );
}

class _SessionOverflowMenuRoute<T> extends PopupRoute<T> {
  _SessionOverflowMenuRoute({
    required this.anchorRect,
    required this.reduceMotion,
    required this.barrierLabel,
    required this.themes,
    required this.wallpaperActive,
    required this.label,
    required this.builder,
  }) : super(traversalEdgeBehavior: TraversalEdgeBehavior.closedLoop);

  final Rect anchorRect;
  final bool reduceMotion;
  @override
  final String barrierLabel;
  final CapturedThemes themes;
  final bool wallpaperActive;
  final String label;
  final WidgetBuilder builder;

  @override
  bool get barrierDismissible => true;

  @override
  Color? get barrierColor => null;

  @override
  Duration get transitionDuration =>
      reduceMotion ? Duration.zero : AppMotion.standard;

  @override
  Duration get reverseTransitionDuration =>
      reduceMotion ? Duration.zero : AppMotion.fast;

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) {
    final media = MediaQuery.of(context);
    final textDirection = Directionality.of(context);
    final dark = Theme.of(context).brightness == Brightness.dark;
    final textScale = media.textScaler.scale(14.5) / 14.5;
    final menuWidth = textScale > 1.2 ? 268.0 : 244.0;
    final curve = reduceMotion
        ? kAlwaysCompleteAnimation
        : CurvedAnimation(
            parent: animation,
            curve: const Cubic(0.22, 1, 0.36, 1),
            reverseCurve: AppMotion.exit,
          );

    return themes.wrap(
      WallpaperPaletteScope(
        active: wallpaperActive,
        child: Material(
          type: MaterialType.transparency,
          child: Stack(
            children: [
              SheetScrim(
                color: Colors.black.withValues(alpha: dark ? 0.24 : 0.06),
              ),
              CustomSingleChildLayout(
                delegate: _AnchoredPopoverLayoutDelegate(
                  anchorRect: anchorRect,
                  textDirection: textDirection,
                  safePadding: media.padding,
                  menuWidth: menuWidth,
                ),
                child: AnimatedBuilder(
                  animation: curve,
                  child: Semantics(
                    scopesRoute: true,
                    explicitChildNodes: true,
                    label: label,
                    child: Builder(builder: builder),
                  ),
                  builder: (context, child) {
                    if (reduceMotion) return child!;
                    final t = curve.value.clamp(0.0, 1.0);
                    final scale = 0.92 + 0.08 * t;
                    final dy = -6.0 * (1.0 - t);
                    final alignment = textDirection == TextDirection.rtl
                        ? Alignment.topLeft
                        : Alignment.topRight;
                    return Opacity(
                      opacity: (t * 1.25).clamp(0.0, 1.0),
                      child: Transform.translate(
                        offset: Offset(0, dy),
                        child: Transform.scale(
                          scale: scale,
                          alignment: alignment,
                          child: child,
                        ),
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _AnchoredPopoverLayoutDelegate extends SingleChildLayoutDelegate {
  const _AnchoredPopoverLayoutDelegate({
    required this.anchorRect,
    required this.textDirection,
    required this.safePadding,
    required this.menuWidth,
  });

  final Rect anchorRect;
  final TextDirection textDirection;
  final EdgeInsets safePadding;
  final double menuWidth;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) {
    final maxWidth = math.max(
      0.0,
      math.min(menuWidth, constraints.maxWidth - safePadding.horizontal - 24),
    );
    final maxHeight = math.max(
      0.0,
      constraints.maxHeight - safePadding.vertical - 20,
    );
    return BoxConstraints(
      minWidth: maxWidth,
      maxWidth: maxWidth,
      maxHeight: maxHeight,
    );
  }

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    final minX = safePadding.left + 12.0;
    final maxX = math.max(
      minX,
      size.width - safePadding.right - 12.0 - childSize.width,
    );
    final rawX = textDirection == TextDirection.rtl
        ? anchorRect.left
        : anchorRect.right - childSize.width;
    final x = rawX.clamp(minX, maxX);

    final minY = safePadding.top + 8.0;
    final maxY = math.max(
      minY,
      size.height - safePadding.bottom - 12.0 - childSize.height,
    );
    final rawY = anchorRect.bottom + 8.0;
    final y = rawY.clamp(minY, maxY);
    return Offset(x, y);
  }

  @override
  bool shouldRelayout(_AnchoredPopoverLayoutDelegate oldDelegate) =>
      anchorRect != oldDelegate.anchorRect ||
      textDirection != oldDelegate.textDirection ||
      safePadding != oldDelegate.safePadding ||
      menuWidth != oldDelegate.menuWidth;
}

class _SessionOverflowMenuPanel extends StatelessWidget {
  const _SessionOverflowMenuPanel({
    required this.connected,
    required this.offline,
    required this.connectionTransport,
    required this.modelName,
    required this.workspaceName,
    required this.onSelected,
  });

  final bool connected;
  final bool offline;
  final String? connectionTransport;
  final String? modelName;
  final String? workspaceName;
  final ValueChanged<SessionHeaderAction> onSelected;

  String _statusLabel() {
    if (offline) return '连接已断开';
    if (!connected) return '正在连接';
    return switch (connectionTransport) {
      'p2p' => 'P2P 已连接',
      'turn' => 'TURN 已连接',
      'webrtc' => 'WebRTC 已连接',
      _ => '主机已连接',
    };
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final highContrast = MediaQuery.highContrastOf(context);
    final formattedModel = modelName?.trim().isNotEmpty == true
        ? formatModelName(modelName!.trim())
        : null;
    final trimmedWorkspace = workspaceName?.trim();
    final isHealthy = !offline && connected;
    final dotColor = isHealthy ? palette.statusOk : palette.warning;
    final ringColor = isHealthy ? palette.statusOkSoft : palette.statusWarnSoft;

    return SessionGlassMenuPanel(
      surfaceKey: const ValueKey('session-overflow-menu'),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(10, 7, 10, 8),
          child: Row(
            children: [
              Container(
                width: 13,
                height: 13,
                decoration: BoxDecoration(
                  color: ringColor,
                  shape: BoxShape.circle,
                ),
                alignment: Alignment.center,
                child: Container(
                  width: 7,
                  height: 7,
                  decoration: BoxDecoration(
                    color: dotColor,
                    shape: BoxShape.circle,
                  ),
                ),
              ),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  _statusLabel(),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: palette.muted,
                    fontSize: 11.5,
                    fontWeight: FontWeight.w500,
                    height: 1.25,
                  ),
                ),
              ),
              if (formattedModel != null) ...[
                const SizedBox(width: 8),
                Semantics(
                  container: true,
                  excludeSemantics: true,
                  label: '当前模型 $formattedModel',
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 112),
                    child: Text(
                      formattedModel,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: palette.muted,
                        fontFamily: AppTypography.codeFontFamily,
                        fontFamilyFallback:
                            AppTypography.codeFontFamilyFallback,
                        fontSize: 11,
                        fontWeight: FontWeight.w500,
                        height: 1.25,
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
        Container(
          height: highContrast ? 1 : 0.5,
          margin: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
          color: highContrast ? palette.lineStrong : palette.line,
        ),
        SessionGlassMenuActionRow(
          icon: PhosphorIconsRegular.folderOpen,
          label: '工作区',
          trailing: trimmedWorkspace != null && trimmedWorkspace.isNotEmpty
              ? Text(
                  trimmedWorkspace,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: palette.muted,
                    fontSize: 12,
                    height: 1.25,
                  ),
                )
              : null,
          onTap: () => onSelected(SessionHeaderAction.workspace),
        ),
        if (offline)
          SessionGlassMenuActionRow(
            icon: PhosphorIconsRegular.arrowsClockwise,
            label: '重新连接',
            color: palette.link,
            trailing: Text(
              '立即重试',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: palette.link,
                fontSize: 12,
                fontWeight: FontWeight.w500,
                height: 1.25,
              ),
            ),
            onTap: () => onSelected(SessionHeaderAction.reconnect),
          ),
        SessionGlassMenuActionRow(
          icon: PhosphorIconsRegular.gearSix,
          label: '设置',
          trailing: Icon(
            PhosphorIconsRegular.caretRight,
            size: 14,
            color: palette.muted,
          ),
          onTap: () => onSelected(SessionHeaderAction.settings),
        ),
      ],
    );
  }
}

class SessionGlassMenuPanel extends StatelessWidget {
  const SessionGlassMenuPanel({
    super.key,
    this.surfaceKey,
    required this.children,
  });

  final Key? surfaceKey;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final dark = AppPalette.of(context).brightness == Brightness.dark;
    return ChatGlass(
      key: surfaceKey,
      shape: const RoundedSuperellipseBorder(
        borderRadius: BorderRadius.all(Radius.circular(22)),
      ),
      material: ChatGlassMaterial.clearRim,
      blurWhileScrolling: true,
      fillOpacity: dark ? 0.80 : 0.78,
      child: Material(
        type: MaterialType.transparency,
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(6),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: children,
          ),
        ),
      ),
    );
  }
}

class SessionGlassMenuActionRow extends StatelessWidget {
  const SessionGlassMenuActionRow({
    super.key,
    required this.icon,
    required this.label,
    this.color,
    this.trailing,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final Color? color;
  final Widget? trailing;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final foreground = onTap == null ? palette.inactive : color ?? palette.ink;
    final radius = BorderRadius.circular(14);
    return SignalPressEffect(
      enabled: onTap != null,
      scaleOnPress: false,
      builder: (context, pressed, child) => SignalAnimatedSurface(
        duration: appPressAnimationDuration(context, pressed),
        decoration: BoxDecoration(
          color: pressed ? palette.composerControlPressed : Colors.transparent,
          borderRadius: radius,
        ),
        child: child,
      ),
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: onTap,
          borderRadius: radius,
          splashColor: palette.accent.withValues(alpha: 0.08),
          highlightColor: palette.composerControlPressed,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: AppSizes.touchTarget),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
              child: Row(
                children: [
                  Icon(icon, size: 19, color: foreground),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      label,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: foreground,
                        fontSize: 14.5,
                        fontWeight: FontWeight.w500,
                        height: 1.3,
                      ),
                    ),
                  ),
                  if (trailing != null) ...[
                    const SizedBox(width: 8),
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 96),
                      child: trailing!,
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
