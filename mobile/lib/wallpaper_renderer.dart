import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'signal_console_theme.dart';
import 'wallpaper_preference.dart';

List<Color> wallpaperTextColors(AppPalette p) => [
  p.ink,
  p.muted,
  p.messageInk,
  p.messageMuted,
  p.messageLink,
  p.link,
  p.accent,
  p.success,
  p.warning,
  p.danger,
  p.activityThinking,
  p.activitySearch,
  p.activitySkill,
  p.activityShell,
];

double wallpaperContrast(Color a, Color b) {
  final x = a.computeLuminance(), y = b.computeLuminance();
  return (math.max(x, y) + 0.05) / (math.min(x, y) + 0.05);
}

Color wallpaperVeilColor(AppPalette p) => p.brightness == Brightness.light
    ? Colors.white
    : Color.lerp(p.paper, Colors.black, 0.7)!;

// 每个通道的极值包住整张图片，统一遮罩也能保护局部反差很大的区域。
List<int> _extremes(Uint8List rgba) {
  final values = [255, 255, 255, 0, 0, 0];
  for (var i = 0; i < rgba.length; i += 4) {
    for (var c = 0; c < 3; c++) {
      values[c] = math.min(values[c], rgba[i + c]);
      values[c + 3] = math.max(values[c + 3], rgba[i + c]);
    }
  }
  return values;
}

double wallpaperMinimumVeil(AppPalette p, Color darkest, Color lightest) {
  final veil = wallpaperVeilColor(p);
  final worst = p.brightness == Brightness.light ? darkest : lightest;
  bool readable(double alpha) {
    final background = Color.alphaBlend(veil.withValues(alpha: alpha), worst);
    for (final color in wallpaperTextColors(p)) {
      if (wallpaperContrast(color, background) < 4.6) return false;
    }
    final inline = Color.alphaBlend(p.inlineCodeBackground, background);
    return wallpaperContrast(p.inlineCodeForeground, inline) >= 4.6 &&
        wallpaperContrast(p.link, inline) >= 4.6;
  }

  var low = 0.0, high = 1.0;
  for (var i = 0; i < 16; i++) {
    final middle = (low + high) / 2;
    if (readable(middle)) {
      high = middle;
    } else {
      low = middle;
    }
  }
  return (high * 255).ceil() / 255;
}

class WallpaperRenderer {
  WallpaperRenderer(this.store);
  final WallpaperStore store;
  ui.Image? _source;
  String? _file;
  ui.Image? _softened;
  double? _minimumVeil;
  (String, Rect, int, int, double, Brightness)? _softenedKey;
  bool _disposed = false;
  @visibleForTesting
  int decodes = 0;

  void _clearSoftenedCache() {
    _softened?.dispose();
    _softened = null;
    _minimumVeil = null;
    _softenedKey = null;
  }

  Future<ui.Image?> render(
    WallpaperPreference value,
    Size size,
    double pixelRatio,
    Brightness brightness, {
    bool framing = false,
  }) async {
    if (_disposed || size.isEmpty) return null;
    final density = math.min(
      math.min(pixelRatio, 2.0),
      2048 / size.longestSide,
    );
    final width = math.max(1, (size.width * density).round());
    final height = math.max(1, (size.height * density).round());
    final sourceSize = Size(value.width.toDouble(), value.height.toDouble());
    final decodeScale = math.min(
      1.0,
      math.min(
        2048 / sourceSize.longestSide,
        width / value.crop(sourceSize, size).width,
      ),
    );
    final decodeWidth = math.max(1, (value.width * decodeScale).round());
    try {
      if (_file != value.file || (_source?.width ?? 0) < decodeWidth) {
        final file = await store.fileFor(value);
        final buffer = await ui.ImmutableBuffer.fromFilePath(file.path);
        try {
          final descriptor = await ui.ImageDescriptor.encoded(buffer);
          try {
            if (descriptor.width > 32768 ||
                descriptor.height > 32768 ||
                descriptor.width * descriptor.height > 80000000) {
              return null;
            }
            final scale = math.min(
              1.0,
              math.min(
                decodeWidth / descriptor.width,
                2048 / math.max(descriptor.width, descriptor.height),
              ),
            );
            final codec = await descriptor.instantiateCodec(
              targetWidth: math.max(1, (descriptor.width * scale).round()),
              targetHeight: math.max(1, (descriptor.height * scale).round()),
            );
            try {
              if (codec.frameCount != 1) return null;
              final image = (await codec.getNextFrame()).image;
              if (_disposed) {
                image.dispose();
                return null;
              }
              _clearSoftenedCache();
              _source?.dispose();
              _source = image;
              _file = value.file;
              decodes++;
            } finally {
              codec.dispose();
            }
          } finally {
            descriptor.dispose();
          }
        } finally {
          buffer.dispose();
        }
      }
      if (_disposed || _source == null) return null;
      final source = _source!;
      final rect = Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble());
      final palette = AppPalette.forWallpaper(brightness);
      final crop = value.crop(
        Size(source.width.toDouble(), source.height.toDouble()),
        size,
      );
      if (framing) {
        final recorder = ui.PictureRecorder();
        final canvas = Canvas(recorder);
        canvas.drawColor(palette.paper, BlendMode.src);
        canvas.drawImageRect(
          source,
          crop,
          rect,
          Paint()..filterQuality = FilterQuality.medium,
        );
        final picture = recorder.endRecording();
        try {
          return await picture.toImage(width, height);
        } finally {
          picture.dispose();
        }
      }

      final cacheKey = (value.file, crop, width, height, value.blur, brightness);
      ui.Image? softened = _softened;
      double? minimum = _minimumVeil;
      if (softened == null || minimum == null || _softenedKey != cacheKey) {
        final recorder = ui.PictureRecorder();
        final canvas = Canvas(recorder);
        canvas.drawColor(palette.paper, BlendMode.src);
        final sigma = value.blur * 24 * density;
        final paint = Paint()..filterQuality = FilterQuality.medium;
        if (sigma > 0) {
          paint.imageFilter = ui.ImageFilter.blur(
            sigmaX: sigma,
            sigmaY: sigma,
            tileMode: ui.TileMode.clamp,
          );
        }
        canvas.drawImageRect(source, crop, rect, paint);
        final picture = recorder.endRecording();
        late ui.Image nextSoftened;
        try {
          nextSoftened = await picture.toImage(width, height);
        } finally {
          picture.dispose();
        }
        final pixels = await nextSoftened.toByteData(
          format: ui.ImageByteFormat.rawRgba,
        );
        if (pixels == null || _disposed) {
          nextSoftened.dispose();
          return null;
        }
        final extremes = await compute(_extremes, pixels.buffer.asUint8List());
        if (_disposed) {
          nextSoftened.dispose();
          return null;
        }
        minimum = wallpaperMinimumVeil(
          palette,
          Color.fromARGB(255, extremes[0], extremes[1], extremes[2]),
          Color.fromARGB(255, extremes[3], extremes[4], extremes[5]),
        );
        _clearSoftenedCache();
        _softened = nextSoftened;
        _minimumVeil = minimum;
        _softenedKey = cacheKey;
        softened = nextSoftened;
      }

      final tone = brightness == Brightness.light ? value.lighten : value.dim;
      final alpha =
          minimum + (math.max(minimum, 0.8) - minimum) * tone.clamp(0.0, 1.0);
      final output = ui.PictureRecorder();
      Canvas(output)
        ..drawImage(softened, Offset.zero, Paint())
        ..drawRect(
          rect,
          Paint()
            ..color = wallpaperVeilColor(palette).withValues(alpha: alpha),
        );
      final composed = output.endRecording();
      try {
        return await composed.toImage(width, height);
      } finally {
        composed.dispose();
      }
    } catch (_) {
      return null;
    }
  }

  void release() {
    _clearSoftenedCache();
    _source?.dispose();
    _source = null;
    _file = null;
  }

  void dispose() {
    _disposed = true;
    release();
  }
}
