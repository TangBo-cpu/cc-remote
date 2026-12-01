import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import 'chat_surfaces.dart';
import 'signal_console_theme.dart';
import 'wallpaper_preference.dart';
import 'wallpaper_renderer.dart';

class WallpaperBackground extends StatefulWidget {
  const WallpaperBackground({
    super.key,
    required this.wallpaper,
    required this.store,
    required this.child,
    this.framing = false,
  });
  final WallpaperPreference? wallpaper;
  final WallpaperStore store;
  final Widget child;
  final bool framing;

  @override
  State<WallpaperBackground> createState() => _WallpaperBackgroundState();
}

class _WallpaperBackgroundState extends State<WallpaperBackground> {
  late final _renderer = WallpaperRenderer(widget.store);
  ui.Image? _image;
  (WallpaperPreference?, Size, double, Brightness, bool)? _wanted;
  Brightness? _paintedBrightness;
  bool _working = false;
  bool _failed = false;

  Future<void> _render() async {
    if (_working) return;
    _working = true;
    while (mounted) {
      final request = _wanted!;
      final wallpaper = request.$1;
      if (wallpaper == null) _renderer.release();
      final image = wallpaper == null
          ? null
          : await _renderer.render(
              wallpaper,
              request.$2,
              request.$3,
              request.$4,
              framing: request.$5,
            );
      if (!mounted) {
        image?.dispose();
        break;
      }
      if (request != _wanted) {
        image?.dispose();
        continue;
      }
      setState(() {
        final old = _image;
        _image = image;
        _paintedBrightness = request.$4;
        _failed = wallpaper != null && image == null;
        WidgetsBinding.instance.addPostFrameCallback((_) => old?.dispose());
      });
      break;
    }
    _working = false;
  }

  @override
  void dispose() {
    _renderer.dispose();
    _image?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    final highContrast = MediaQuery.highContrastOf(context);
    final enabled = widget.wallpaper?.enabled == true && !highContrast;
    final pixelRatio = MediaQuery.devicePixelRatioOf(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final request = (
          enabled ? widget.wallpaper : null,
          constraints.biggest,
          pixelRatio,
          brightness,
          widget.framing,
        );
        if (_wanted != request) {
          _wanted = request;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) unawaited(_render());
          });
        }
        final visible = enabled && brightness == _paintedBrightness
            ? _image
            : null;
        return ChatWallpaperScope(
          picture: visible,
          child: ChatBackdrop(
            key: const ValueKey('chat-background-layer'),
            picture: visible,
            child: Stack(
              fit: StackFit.expand,
              children: [
                WallpaperPaletteScope(
                  active: visible != null && !widget.framing,
                  child: widget.child,
                ),
                if (_failed && enabled && widget.framing)
                  const Center(child: Text('图片无法读取，请返回更换图片')),
              ],
            ),
          ),
        );
      },
    );
  }
}
