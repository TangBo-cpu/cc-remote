import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';

class WallpaperPreference {
  const WallpaperPreference({
    required this.file,
    required this.width,
    required this.height,
    this.enabled = true,
    this.zoom = 1,
    this.x = 0,
    this.y = 0,
    this.blur = 0.3,
    this.lighten = 0.2,
    this.dim = 0.2,
  });

  final String file;
  final int width;
  final int height;
  final bool enabled;
  final double zoom, x, y, blur, lighten, dim;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is WallpaperPreference &&
          other.file == file &&
          other.width == width &&
          other.height == height &&
          other.enabled == enabled &&
          other.zoom == zoom &&
          other.x == x &&
          other.y == y &&
          other.blur == blur &&
          other.lighten == lighten &&
          other.dim == dim;

  @override
  int get hashCode =>
      Object.hash(file, width, height, enabled, zoom, x, y, blur, lighten, dim);

  WallpaperPreference copyWith({
    bool? enabled,
    double? zoom,
    double? x,
    double? y,
    double? blur,
    double? lighten,
    double? dim,
  }) => WallpaperPreference(
    file: file,
    width: width,
    height: height,
    enabled: enabled ?? this.enabled,
    zoom: zoom ?? this.zoom,
    x: x ?? this.x,
    y: y ?? this.y,
    blur: blur ?? this.blur,
    lighten: lighten ?? this.lighten,
    dim: dim ?? this.dim,
  );

  Rect crop(Size picture, Size viewport) {
    if (picture.isEmpty || viewport.isEmpty) return Offset.zero & picture;
    final scale =
        math.max(
          viewport.width / picture.width,
          viewport.height / picture.height,
        ) *
        zoom.clamp(1.0, 5.0);
    final w = viewport.width / scale;
    final h = viewport.height / scale;
    return Rect.fromLTWH(
      (picture.width - w) * (x.clamp(-1.0, 1.0) + 1) / 2,
      (picture.height - h) * (y.clamp(-1.0, 1.0) + 1) / 2,
      w,
      h,
    );
  }

  Map<String, Object> toJson() => {
    'file': file,
    'width': width,
    'height': height,
    'enabled': enabled,
    'zoom': zoom,
    'x': x,
    'y': y,
    'blur': blur,
    'lighten': lighten,
    'dim': dim,
  };

  static WallpaperPreference? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final file = raw['file'], width = raw['width'], height = raw['height'];
    if (file is! String ||
        !WallpaperStore.ownedName.hasMatch(file) ||
        width is! int ||
        height is! int ||
        width <= 0 ||
        height <= 0 ||
        width > 32768 ||
        height > 32768 ||
        width * height > 80000000) {
      return null;
    }
    double number(String key, double fallback, double lo, double hi) {
      final value = raw[key];
      return value is num && value.isFinite
          ? value.toDouble().clamp(lo, hi)
          : fallback;
    }

    return WallpaperPreference(
      file: file,
      width: width,
      height: height,
      enabled: raw['enabled'] != false,
      zoom: number('zoom', 1, 1, 5),
      x: number('x', 0, -1, 1),
      y: number('y', 0, -1, 1),
      blur: number('blur', 0.3, 0, 1),
      lighten: number('lighten', 0.2, 0, 1),
      dim: number('dim', 0.2, 0, 1),
    );
  }
}

class WallpaperImportException implements Exception {
  const WallpaperImportException(this.message);
  final String message;
}

class WallpaperStore {
  WallpaperStore({
    FlutterSecureStorage? storage,
    Future<Directory> Function()? directory,
  }) : storage = storage ?? const FlutterSecureStorage(),
       directory = directory ?? _directory;

  static const key = 'cc_remote_chat_wallpaper_v1';
  static const maxBytes = 15 * 1024 * 1024;
  static const _pngSignature = [137, 80, 78, 71, 13, 10, 26, 10];
  static final ownedName = RegExp(r'^wallpaper_[0-9]+_[0-9]+\.img$');
  static final _directoryChanged = <String, bool>{};
  final FlutterSecureStorage storage;
  final Future<Directory> Function() directory;

  static Future<Directory> _directory() async => Directory(
    '${(await getApplicationSupportDirectory()).path}/wallpaper',
  ).create(recursive: true);

  Future<File> fileFor(WallpaperPreference wallpaper) async {
    if (!ownedName.hasMatch(wallpaper.file)) {
      throw const FormatException('wallpaper file');
    }
    return File('${(await directory()).path}/${wallpaper.file}');
  }

  Future<WallpaperPreference?> load() async {
    try {
      final raw = await storage.read(key: key);
      if (raw == null) return null;
      final value = WallpaperPreference.fromJson(jsonDecode(raw));
      return value != null && await (await fileFor(value)).exists()
          ? value
          : null;
    } catch (_) {
      return null;
    }
  }

  Future<void> save(WallpaperPreference? value) async {
    _directoryChanged[(await directory()).absolute.uri.toString()] = true;
    if (value == null) {
      await storage.delete(key: key);
    } else {
      if (!await (await fileFor(value)).exists()) {
        throw const WallpaperImportException('图片已丢失，请重新选择');
      }
      await storage.write(key: key, value: jsonEncode(value.toJson()));
    }
  }

  Future<WallpaperPreference> importImage(
    XFile source, {
    WallpaperPreference? previous,
  }) async {
    if (await source.length() > maxBytes) {
      throw const WallpaperImportException('请选择 15 MB 以内的图片');
    }
    final folder = await directory();
    _directoryChanged[folder.absolute.uri.toString()] = true;
    await folder.create(recursive: true);
    final name =
        'wallpaper_${DateTime.now().microsecondsSinceEpoch}_${math.Random().nextInt(1 << 30)}.img';
    final target = File('${folder.path}/$name');
    try {
      final sink = target.openWrite();
      try {
        var length = 0;
        await for (final chunk in source.openRead()) {
          length += chunk.length;
          if (length > maxBytes) {
            throw const WallpaperImportException('请选择 15 MB 以内的图片');
          }
          sink.add(chunk);
        }
        await sink.flush();
      } finally {
        await sink.close();
      }
      final input = await target.open();
      late List<int> header;
      try {
        header = await input.read(12);
      } finally {
        await input.close();
      }
      var png = header.length >= 8;
      if (png) {
        for (var i = 0; i < 8; i++) {
          if (header[i] != _pngSignature[i]) {
            png = false;
            break;
          }
        }
      }
      final jpeg =
          header.length >= 3 &&
          header[0] == 255 &&
          header[1] == 216 &&
          header[2] == 255;
      final webp =
          header.length == 12 &&
          header[0] == 0x52 &&
          header[1] == 0x49 &&
          header[2] == 0x46 &&
          header[3] == 0x46 &&
          header[8] == 0x57 &&
          header[9] == 0x45 &&
          header[10] == 0x42 &&
          header[11] == 0x50;
      if (!png && !jpeg && !webp) {
        throw const WallpaperImportException('请选择 PNG、JPEG 或 WebP 静态图片');
      }
      final buffer = await ui.ImmutableBuffer.fromFilePath(target.path);
      try {
        final descriptor = await ui.ImageDescriptor.encoded(buffer);
        try {
          final width = descriptor.width, height = descriptor.height;
          if (width > 32768 || height > 32768 || width * height > 80000000) {
            throw const WallpaperImportException('图片尺寸过大，请缩小后重试');
          }
          final scale = math.min(1.0, 256 / math.max(width, height));
          final codec = await descriptor.instantiateCodec(
            targetWidth: math.max(1, (width * scale).round()),
            targetHeight: math.max(1, (height * scale).round()),
          );
          try {
            if (codec.frameCount != 1) {
              throw const WallpaperImportException('不支持动图，请选择静态图片');
            }
            (await codec.getNextFrame()).image.dispose();
          } finally {
            codec.dispose();
          }
          return WallpaperPreference(
            file: name,
            width: width,
            height: height,
            blur: previous?.blur ?? 0.3,
            lighten: previous?.lighten ?? 0.2,
            dim: previous?.dim ?? 0.2,
          );
        } finally {
          descriptor.dispose();
        }
      } finally {
        buffer.dispose();
      }
    } catch (error) {
      if (await target.exists()) await target.delete();
      if (error is WallpaperImportException) rethrow;
      throw const WallpaperImportException('无法读取或保存图片，请换一张重试');
    }
  }

  Future<void> removeUnusedAtStartup(WallpaperPreference saved) async {
    try {
      final folder = await directory();
      final path = folder.absolute.uri.toString();
      // 写入返回时配置可能仍未落盘，同一进程只在首次读取且未修改时清理。
      if (_directoryChanged.containsKey(path)) return;
      _directoryChanged[path] = false;
      final keep = await fileFor(saved);
      if (!await keep.exists()) return;
      await for (final entry in folder.list(followLinks: false)) {
        if (_directoryChanged[path] != false) return;
        if (entry is File &&
            ownedName.hasMatch(entry.uri.pathSegments.last) &&
            entry.absolute.uri != keep.absolute.uri) {
          await entry.delete();
        }
      }
    } on FileSystemException catch (_) {
      // 下次启动再清理，保留当前背景。
    }
  }

  Future<void> remove(WallpaperPreference value) async {
    try {
      final file = await fileFor(value);
      if (await file.exists()) await file.delete();
    } on FileSystemException catch (_) {
      // 清理失败只留下未使用的副本，不影响已保存的背景。
    }
  }
}

class WallpaperController extends ValueNotifier<WallpaperPreference?> {
  WallpaperController(this.store) : super(null);
  final WallpaperStore store;
  bool _disposed = false;
  int _revision = 0;
  Future<void> _writes = Future.value();

  Future<void> initialize() async {
    final revision = _revision;
    final saved = await store.load();
    if (saved != null) await store.removeUnusedAtStartup(saved);
    if (!_disposed && revision == _revision) value = saved;
  }

  Future<void> apply(WallpaperPreference? next) {
    _revision++;
    final result = _writes.then((_) async {
      await store.save(next);
      if (!_disposed) value = next;
    });
    _writes = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

class WallpaperScope extends InheritedNotifier<WallpaperController> {
  const WallpaperScope({
    super.key,
    required WallpaperController controller,
    required super.child,
  }) : super(notifier: controller);
  static WallpaperController? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<WallpaperScope>()?.notifier;
}
