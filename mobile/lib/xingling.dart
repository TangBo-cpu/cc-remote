import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:phosphor_icons/phosphor_icons.dart';

import 'data/remote_models.dart';
import 'signal_console_theme.dart';

enum XinglingState {
  idle(''),
  running('运行中'),
  thinking('思考中'),
  reading('读代码'),
  editing('改代码'),
  testing('跑测试'),
  replying('回复中'),
  waiting('等你回答'),
  completed('完成啦'),
  failed('出错了');

  const XinglingState(this.label);
  final String label;

  static XinglingState activity(
    List<TranscriptMessage> messages, {
    required bool streaming,
  }) {
    if (streaming) return replying;
    for (final message in messages.reversed) {
      if (message.startsTurn) break;
      if (message.activityState != ActivityState.running) continue;
      if (message.activityKind == ActivityKind.thinking) {
        // beginPrompt inserts this placeholder before the engine responds.
        if (message.activityId == 'thinking') continue;
        return thinking;
      }
      if (message.activityKind != ActivityKind.tool) continue;
      return switch (message.activityTool?.toLowerCase()) {
        'read' ||
        'grep' ||
        'glob' ||
        'read_file' ||
        'fastctx.read' ||
        'fastctx.grep' ||
        'fastctx.glob' ||
        'codebase_memory_mcp.search_code' ||
        'codebase_memory_mcp.get_code_snippet' ||
        'search_code' ||
        'get_code_snippet' => reading,
        'write' ||
        'edit' ||
        'filechange' ||
        'apply_patch' ||
        'fastctx.replace' ||
        'write_file' => editing,
        'shell' || 'bash' => _command(message.activityDetail),
        _ => running,
      };
    }
    return running;
  }

  static final _wrapper = RegExp(
    r'''^(?:"?(?:[a-z]:[/\\][^"]*[/\\])?(?:pwsh|powershell)(?:\.exe)?"? (?:-noprofile )?-command|(?:/[\w/]+/)?(?:bash|zsh|sh) -l?c)\s+['"]?''',
  );
  static final _tests = RegExp(
    r'^(?:(?:npm|pnpm|yarn) (?:run )?test|(?:flutter|dart|go|cargo|dotnet) test|node --test|(?:python3? -m )?(?:pytest|unittest)|(?:npx )?(?:jest|vitest))(\s|$)',
  );
  static final _read = RegExp(
    r'^(?:cat|rg|grep|head|tail|less|type|get-content|select-string|git (?:show|diff|grep))\s',
  );

  static XinglingState _command(String? detail) {
    final command = (detail ?? '')
        .trim()
        .toLowerCase()
        .replaceFirst(_wrapper, '')
        .replaceFirst(RegExp(r'''['"]$'''), '');
    if (command.contains(RegExp(r'[;&|<>\r\n]')) || command.endsWith('…')) {
      return running;
    }
    if (_tests.hasMatch(command)) return testing;
    if (_read.hasMatch(command)) return reading;
    return running;
  }
}

class XinglingAvatar extends StatefulWidget {
  const XinglingAvatar(this.state, {super.key});
  final XinglingState state;

  @override
  State<XinglingAvatar> createState() => _XinglingAvatarState();
}

class _XinglingAvatarState extends State<XinglingAvatar> {
  Timer? blink;
  bool closed = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    syncBlink();
  }

  @override
  void didUpdateWidget(XinglingAvatar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.state != oldWidget.state) syncBlink();
  }

  void syncBlink() {
    if (widget.state != XinglingState.idle ||
        MediaQuery.disableAnimationsOf(context) ||
        !TickerMode.of(context)) {
      blink?.cancel();
      blink = null;
      closed = false;
      return;
    }
    blink ??= Timer(
      closed ? const Duration(milliseconds: 130) : const Duration(seconds: 5),
      () {
        blink = null;
        setState(() => closed = !closed);
        syncBlink();
      },
    );
  }

  @override
  void dispose() {
    blink?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final state = widget.state;
    final reduced =
        MediaQuery.disableAnimationsOf(context) || !TickerMode.of(context);
    final asset = switch (state) {
      XinglingState.idle when closed => 'assets/xingling/blink.webp',
      XinglingState.idle || XinglingState.running => 'assets/agent_avatar.png',
      _ => 'assets/xingling/${state.name}.webp',
    };
    final avatar = Image.asset(
      asset,
      width: AppSizes.touchTarget,
      height: AppSizes.touchTarget,
      gaplessPlayback: true,
      excludeFromSemantics: true,
      filterQuality: FilterQuality.medium,
    );
    if (reduced ||
        state == XinglingState.failed ||
        state == XinglingState.idle ||
        state == XinglingState.running) {
      return avatar;
    }
    final success = state == XinglingState.completed;
    final waiting = state == XinglingState.waiting;
    return TweenAnimationBuilder<double>(
      key: ValueKey(state),
      tween: Tween(begin: 0, end: 1),
      duration: success
          ? const Duration(milliseconds: 720)
          : AppMotion.standard,
      child: avatar,
      builder: (context, t, child) {
        final ease = AppMotion.enter.transform(t);
        final lift = sin(pi * t);
        final angle = switch (state) {
          XinglingState.thinking => -.15,
          XinglingState.waiting => .13,
          XinglingState.reading => -.06,
          XinglingState.editing => .06,
          _ => 0.0,
        };
        return Transform.translate(
          offset: Offset(
            waiting ? 3 * ease : 0,
            success ? -5 * sin(pi * min(1, t * 1.8)) : -2 * lift,
          ),
          child: Transform.rotate(
            angle: angle * ease,
            child: Stack(
              children: [
                child!,
                if (success)
                  Positioned(
                    left: 29,
                    top: 13,
                    child: Transform.scale(
                      scale: lift * lift,
                      child: const Icon(
                        PhosphorIconsFill.sparkle,
                        size: 14,
                        color: Colors.white,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class XinglingIndicator extends StatelessWidget {
  const XinglingIndicator(this.state, this.color, {super.key});
  final XinglingState state;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final reduced =
        MediaQuery.disableAnimationsOf(context) || !TickerMode.of(context);
    final icon = switch (state) {
      XinglingState.thinking => LucideIcons.ellipsis,
      XinglingState.testing => LucideIcons.loaderCircle,
      XinglingState.reading => LucideIcons.search,
      XinglingState.editing => LucideIcons.pencil,
      XinglingState.waiting => LucideIcons.messageCircleQuestionMark,
      XinglingState.replying => LucideIcons.textCursor,
      _ => PhosphorIconsFill.sparkle,
    };
    final glyph = Icon(icon, color: color, size: 12);
    if (reduced || state == XinglingState.running) return glyph;
    return TweenAnimationBuilder<double>(
      key: ValueKey(state),
      tween: Tween(begin: 0, end: 1),
      duration: const Duration(milliseconds: 1400),
      child: glyph,
      builder: (context, t, child) {
        final wave = sin(4 * pi * t);
        return switch (state) {
          XinglingState.thinking => Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (var i = 0; i < 3; i++)
                Transform.translate(
                  offset: Offset(0, -2 * max(0.0, sin(4 * pi * t - i * .9))),
                  child: Icon(Icons.circle, size: 4, color: color),
                ),
            ],
          ),
          XinglingState.reading => Transform.translate(
            offset: Offset(2 * wave, 0),
            child: child,
          ),
          XinglingState.editing || XinglingState.waiting => Transform.rotate(
            angle: .22 * wave,
            child: child,
          ),
          XinglingState.testing => Transform.rotate(
            angle: 4 * pi * t,
            child: SizedBox.square(
              dimension: 12,
              child: CircularProgressIndicator(
                value: .68,
                color: color,
                backgroundColor: color.withValues(alpha: .18),
                strokeWidth: 2,
              ),
            ),
          ),
          XinglingState.replying => Opacity(
            opacity: .65 + .35 * cos(4 * pi * t),
            child: child,
          ),
          _ => child!,
        };
      },
    );
  }
}
