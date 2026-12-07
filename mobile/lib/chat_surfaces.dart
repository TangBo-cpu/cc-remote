import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import 'signal_console_theme.dart';

enum ChatGlassMaterial {
  frosted,
  clearRim,
  clearRimReducedBlur,
  staticClearRim;

  bool get hasClearRim => this != frosted;
  bool get filtersBackdrop => this != staticClearRim;
}

class ChatGlass extends StatefulWidget {
  const ChatGlass({
    super.key,
    required this.shape,
    required this.child,
    this.elevated = true,
    this.focused = false,
    this.translucent = true,
    this.blurWhileScrolling = false,
    this.fillOpacity,
    this.material = ChatGlassMaterial.frosted,
  });

  final ShapeBorder shape;
  final Widget child;
  final bool elevated;
  final bool focused;
  final bool translucent;
  final bool blurWhileScrolling;
  final double? fillOpacity;
  final ChatGlassMaterial material;

  @override
  State<ChatGlass> createState() => _ChatGlassState();
}

class _ChatGlassState extends State<ChatGlass> {
  static final _filter = ui.ImageFilter.blur(sigmaX: 16, sigmaY: 16);
  static Future<ui.FragmentProgram?>? _program;
  ui.FragmentShader? _shader;
  bool _requested = false;
  final _shadowCache = _GlassShadowCache();

  Offset? _shadowOrigin() {
    final box = context.findRenderObject();
    return box is RenderBox
        ? MatrixUtils.getAsTranslation(box.getTransformTo(null))
        : null;
  }

  Future<void> _load() async {
    if (_requested ||
        !widget.material.filtersBackdrop ||
        (!widget.translucent && !widget.material.hasClearRim) ||
        MediaQuery.highContrastOf(context) ||
        MediaQuery.disableAnimationsOf(context) ||
        !ui.ImageFilter.isShaderFilterSupported) {
      return;
    }
    _requested = true;
    final program = await (_program ??=
        ui.FragmentProgram.fromAsset(
          'shaders/chat_glass.frag',
        ).then<ui.FragmentProgram?>(
          (value) => value,
          onError: (Object error) {
            debugPrint('Glass refraction unavailable: $error');
            return null;
          },
        ));
    if (mounted && program != null) {
      setState(() => _shader = program.fragmentShader());
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _load();
  }

  @override
  void didUpdateWidget(ChatGlass oldWidget) {
    super.didUpdateWidget(oldWidget);
    _load();
  }

  @override
  void dispose() {
    _shadowCache.image?.dispose();
    _shader?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final highContrast = MediaQuery.highContrastOf(context);
    final isAndroid = defaultTargetPlatform == TargetPlatform.android;
    final needsScrollState =
        !widget.blurWhileScrolling ||
        (isAndroid && widget.material == ChatGlassMaterial.clearRim);
    final scrolling = needsScrollState
        ? SignalScrollBlurState.isScrolling(context)
        : false;
    final opaque =
        !widget.translucent ||
        highContrast ||
        (!widget.blurWhileScrolling && scrolling);
    final filterBackdrop = !opaque && widget.material.filtersBackdrop;
    final shader = !filterBackdrop || MediaQuery.disableAnimationsOf(context)
        ? null
        : _shader;
    final material =
        isAndroid && scrolling && widget.material == ChatGlassMaterial.clearRim
        ? ChatGlassMaterial.clearRimReducedBlur
        : widget.material;
    final fill = palette.chatGlassFill.withValues(
      alpha: opaque ? 1 : widget.fillOpacity ?? 0.44,
    );
    final shadowDpr = widget.blurWhileScrolling && shader != null && isAndroid
        ? View.of(context).devicePixelRatio
        : null;
    return CustomPaint(
      painter: widget.elevated
          ? _ChatGlassShadow(
              widget.shape,
              palette,
              shadowDpr,
              _shadowOrigin,
              _shadowCache,
            )
          : null,
      child: ClipPath(
        clipper: ShapeBorderClipper(shape: widget.shape),
        child: BackdropFilter.grouped(
          enabled: filterBackdrop && shader == null,
          filter: _filter,
          child: _GlassFilter(
            shader: shader,
            shape: widget.shape,
            tint: fill,
            textDirection: Directionality.of(context),
            viewSize:
                View.of(context).physicalSize /
                View.of(context).devicePixelRatio,
            material: material,
            child: CustomPaint(
              foregroundPainter: _ChatGlassEdges(
                widget.shape,
                palette,
                widget.focused,
                highContrast,
                !opaque,
                widget.material.hasClearRim,
              ),
              child: DecoratedBox(
                decoration: ShapeDecoration(
                  shape: widget.shape,
                  color: shader == null ? fill : Colors.transparent,
                ),
                child: widget.child,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _GlassFilter extends SingleChildRenderObjectWidget {
  const _GlassFilter({
    required this.shader,
    required this.shape,
    required this.tint,
    required this.textDirection,
    required this.viewSize,
    required this.material,
    required super.child,
  });

  final ui.FragmentShader? shader;
  final ShapeBorder shape;
  final Color tint;
  final TextDirection textDirection;
  final Size viewSize;
  final ChatGlassMaterial material;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderGlassFilter(
    shader,
    shape,
    tint,
    textDirection,
    viewSize,
    material,
  );

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderGlassFilter renderObject,
  ) {
    final hadShader = renderObject.shader != null;
    final hasShader = shader != null;
    final changed =
        renderObject.shader != shader ||
        renderObject.shape != shape ||
        renderObject.tint != tint ||
        renderObject.textDirection != textDirection ||
        renderObject.viewSize != viewSize ||
        renderObject.material != material;
    if (!changed) return;
    renderObject
      ..shader = shader
      ..shape = shape
      ..tint = tint
      ..textDirection = textDirection
      ..viewSize = viewSize
      ..material = material;
    if (hadShader != hasShader) {
      renderObject.markNeedsCompositingBitsUpdate();
    }
    renderObject.markNeedsPaint();
  }
}

class _RenderGlassFilter extends RenderProxyBox {
  static final _blur = ui.ImageFilter.blur(sigmaX: 8, sigmaY: 8);
  static final _softPreBlur = ui.ImageFilter.blur(sigmaX: 1.6, sigmaY: 1.6);

  _RenderGlassFilter(
    this.shader,
    this.shape,
    this.tint,
    this.textDirection,
    this.viewSize,
    this.material,
  );

  ui.FragmentShader? shader;
  ShapeBorder shape;
  Color tint;
  TextDirection textDirection;
  Size viewSize;
  ChatGlassMaterial material;
  ({
    ui.FragmentShader shader,
    Rect bounds,
    Size size,
    ShapeBorder shape,
    Color tint,
    TextDirection direction,
    Size viewSize,
    ChatGlassMaterial material,
  })?
  _filterInputs;
  ui.ImageFilter? _cachedFilter;

  @override
  bool get alwaysNeedsCompositing => shader != null;

  @override
  void paint(PaintingContext context, Offset offset) {
    final effect = shader;
    if (effect == null || size.isEmpty) {
      layer = null;
      super.paint(context, offset);
      return;
    }
    final filterLayer =
        layer as _GlassBackdropLayer? ?? _GlassBackdropLayer(_updateFilter);
    layer = filterLayer;
    context.pushLayer(filterLayer, super.paint, offset);
  }

  ui.ImageFilter _updateFilter() {
    final effect = shader!;
    // 背景纹理使用整页坐标；归一化后也能跟随按压缩放和截图倍率。
    final bounds = MatrixUtils.transformRect(
      getTransformTo(null),
      Offset.zero & size,
    );
    final inputs = (
      shader: effect,
      bounds: bounds,
      size: size,
      shape: shape,
      tint: tint,
      direction: textDirection,
      viewSize: viewSize,
      material: material,
    );
    final cached = _cachedFilter;
    if (cached != null && _filterInputs == inputs) return cached;

    final half = size.shortestSide / 2;
    final radii = switch (shape) {
      RoundedSuperellipseBorder(:final borderRadius) ||
      RoundedRectangleBorder(
        :final borderRadius,
      ) => borderRadius.resolve(textDirection),
      _ => BorderRadius.circular(half),
    };
    final clearRim = material.hasClearRim;
    final reducedBlur = material == ChatGlassMaterial.clearRimReducedBlur;
    final bevel = clearRim ? (size.shortestSide * 0.24).clamp(9.0, 14.0) : 5.0;
    final refract = clearRim ? bevel * (reducedBlur ? 0.42 : 0.465) : 3.5;
    final centerBlur = clearRim ? (bevel * 0.343).clamp(3.8, 4.8) : 0.0;
    final darkTint =
        (0.2126 * tint.r + 0.7152 * tint.g + 0.0722 * tint.b) <= 0.5;
    effect
      ..setFloat(2, size.width)
      ..setFloat(3, size.height)
      ..setFloat(4, math.min(half, radii.topLeft.x))
      ..setFloat(5, math.min(half, radii.topRight.x))
      ..setFloat(6, math.min(half, radii.bottomRight.x))
      ..setFloat(7, math.min(half, radii.bottomLeft.x))
      ..setFloat(8, tint.r)
      ..setFloat(9, tint.g)
      ..setFloat(10, tint.b)
      ..setFloat(11, tint.a)
      ..setFloat(12, bounds.left / viewSize.width)
      ..setFloat(13, bounds.top / viewSize.height)
      ..setFloat(14, bounds.width / viewSize.width)
      ..setFloat(15, bounds.height / viewSize.height)
      ..setFloat(16, bevel)
      ..setFloat(17, refract)
      ..setFloat(18, reducedBlur ? centerBlur * 1.13 : centerBlur)
      ..setFloat(19, clearRim ? (darkTint ? 0.18 : 0.12) : 0.0);
    _filterInputs = inputs;
    final refraction = ui.ImageFilter.shader(effect);
    if (reducedBlur) return _cachedFilter = refraction;
    return _cachedFilter = ui.ImageFilter.compose(
      outer: refraction,
      inner: clearRim ? _softPreBlur : _blur,
    );
  }
}

class _GlassBackdropLayer extends ContainerLayer {
  _GlassBackdropLayer(this.updateFilter);
  final ui.ImageFilter Function() updateFilter;

  // 按压缩放只更新合成层，背景坐标也要逐帧跟随。
  @override
  bool get alwaysNeedsAddToScene => true;

  @override
  void addToScene(ui.SceneBuilder builder) {
    engineLayer = builder.pushBackdropFilter(
      updateFilter(),
      oldLayer: engineLayer as ui.BackdropFilterEngineLayer?,
    );
    addChildrenToScene(builder);
    builder.pop();
  }
}

class _GlassShadowCache {
  ({
    ShapeBorder shape,
    AppPalette palette,
    Size size,
    double dpr,
    Offset phase,
  })?
  key;
  ui.Image? image;
}

class _ChatGlassShadow extends CustomPainter {
  const _ChatGlassShadow(
    this.shape,
    this.palette,
    this.dpr,
    this.origin,
    this.cache,
  );
  static final _imagePaint = Paint();
  static const _shadowPadding = 80.0;

  final ShapeBorder shape;
  final AppPalette palette;
  final double? dpr;
  final Offset? Function() origin;
  final _GlassShadowCache cache;

  @override
  void paint(Canvas canvas, Size size) {
    final ratio = dpr;
    final translation = ratio == null ? null : origin();
    if (ratio == null ||
        translation == null ||
        !translation.isFinite ||
        size.isEmpty) {
      _paintShadow(canvas, size);
      return;
    }
    final deviceOrigin = translation * ratio;
    // 缓存沿用屏幕上的亚像素位置，避免阴影边缘偏移。
    final phase = Offset(deviceOrigin.dx % 1, deviceOrigin.dy % 1);
    final key = (
      shape: shape,
      palette: palette,
      size: size,
      dpr: ratio,
      phase: phase,
    );
    final deviceBounds = (Offset.zero & (size * ratio))
        .shift(phase)
        .inflate(_shadowPadding * ratio);
    final left = deviceBounds.left.floorToDouble();
    final top = deviceBounds.top.floorToDouble();
    final width = deviceBounds.right.ceil() - left.toInt();
    final height = deviceBounds.bottom.ceil() - top.toInt();
    if (width * height > 2 * 1024 * 1024) {
      _paintShadow(canvas, size);
      return;
    }
    if (cache.key != key) {
      final recorder = ui.PictureRecorder();
      final recording = Canvas(recorder);
      recording.translate(phase.dx - left, phase.dy - top);
      recording.scale(ratio);
      _paintShadow(recording, size);
      final picture = recorder.endRecording();
      final image = picture.toImageSync(width, height);
      picture.dispose();
      cache.image?.dispose();
      cache.key = key;
      cache.image = image;
    }
    canvas.save();
    canvas.translate((left - phase.dx) / ratio, (top - phase.dy) / ratio);
    canvas.scale(1 / ratio);
    canvas.drawImage(cache.image!, Offset.zero, _imagePaint);
    canvas.restore();
  }

  void _paintShadow(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final outline = shape.getOuterPath(rect);
    final outside = Path.combine(
      PathOperation.difference,
      Path()..addRect(rect.inflate(_shadowPadding)),
      outline,
    );
    final dark = palette.brightness == Brightness.dark;
    canvas.save();
    // 阴影只落在外部，避免透过半透明填充使玻璃发灰。
    canvas.clipPath(outside);
    for (final shadow in [
      BoxShadow(
        color: palette.chatShadow.withValues(alpha: dark ? 0.18 : 0.05),
        blurRadius: 16,
        offset: const Offset(0, 3),
      ),
      BoxShadow(
        color: palette.chatShadow.withValues(alpha: dark ? 0.12 : 0.03),
        blurRadius: 2,
        offset: const Offset(0, 1),
      ),
    ]) {
      canvas.drawPath(outline.shift(shadow.offset), shadow.toPaint());
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_ChatGlassShadow old) =>
      old.shape != shape || old.palette != palette || old.dpr != dpr;
}

class _ChatGlassEdges extends CustomPainter {
  const _ChatGlassEdges(
    this.shape,
    this.palette,
    this.focused,
    this.highContrast,
    this.translucent,
    this.clearRim,
  );
  final ShapeBorder shape;
  final AppPalette palette;
  final bool focused;
  final bool highContrast;
  final bool translucent;
  final bool clearRim;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final width = focused
        ? 1.5
        : highContrast
        ? 1.0
        : 0.5;
    final dark = palette.brightness == Brightness.dark;
    final edgeColor = focused || highContrast
        ? palette.liquidFocus
        : clearRim && !dark
        ? const Color(0x1A000000)
        : palette.chatGlassEdge;
    final path = shape.getOuterPath(rect.deflate(width / 2));
    final brush = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = width
      ..color = edgeColor;
    canvas.drawPath(path, brush);
    if (translucent && !highContrast) {
      canvas.drawPath(
        shape.getOuterPath(rect.deflate(0.75)),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 0.75
          ..shader = LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: clearRim
                ? [
                    Colors.white.withValues(alpha: dark ? 0.30 : 0.78),
                    Colors.white.withValues(alpha: dark ? 0.06 : 0.16),
                    Colors.white.withValues(alpha: dark ? 0.03 : 0.05),
                    Colors.white.withValues(alpha: dark ? 0.16 : 0.34),
                  ]
                : [
                    Colors.white.withValues(alpha: dark ? 0.22 : 0.66),
                    Colors.white.withValues(alpha: dark ? 0.04 : 0.12),
                    Colors.white.withValues(alpha: dark ? 0.02 : 0.04),
                    Colors.white.withValues(alpha: dark ? 0.10 : 0.28),
                  ],
            stops: const [0, 0.38, 0.66, 1],
          ).createShader(rect),
      );
    }
  }

  @override
  bool shouldRepaint(_ChatGlassEdges old) =>
      old.shape != shape ||
      old.palette != palette ||
      old.focused != focused ||
      old.highContrast != highContrast ||
      old.translucent != translucent ||
      old.clearRim != clearRim;
}

class ChatWallpaperScope extends InheritedWidget {
  const ChatWallpaperScope({
    super.key,
    required this.picture,
    required super.child,
  });
  final ui.Image? picture;
  static ui.Image? of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<ChatWallpaperScope>()?.picture;
  @override
  bool updateShouldNotify(ChatWallpaperScope oldWidget) =>
      picture != oldWidget.picture;
}

class ChatBackdrop extends SingleChildRenderObjectWidget {
  const ChatBackdrop({
    super.key,
    required super.child,
    this.veil = false,
    this.picture,
  });
  final bool veil;
  final ui.Image? picture;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderChatBackdrop(
    AppPalette.of(context),
    veil,
    picture ?? ChatWallpaperScope.of(context),
    veil ? MediaQuery.viewInsetsOf(context).bottom : 0,
    veil ? MediaQuery.sizeOf(context) : Size.zero,
  );

  @override
  void updateRenderObject(
    BuildContext context,
    covariant RenderObject renderObject,
  ) {
    (renderObject as _RenderChatBackdrop).update(
      AppPalette.of(context),
      veil,
      picture ?? ChatWallpaperScope.of(context),
      veil ? MediaQuery.viewInsetsOf(context).bottom : 0,
      veil ? MediaQuery.sizeOf(context) : Size.zero,
    );
  }
}

class _RenderChatBackdrop extends RenderProxyBox {
  _RenderChatBackdrop(
    this.palette,
    this.veil,
    this.picture,
    this.viewportInsetBottom,
    this.viewportSize,
  );
  static final _imagePaint = Paint()..filterQuality = FilterQuality.medium;
  static final _saveLayerPaint = Paint();
  static final _veilMask = _veilGradient(Colors.black);
  static final _lightVeil = _veilGradient(AppPalette.light.paper);
  static final _darkVeil = _veilGradient(AppPalette.dark.paper);
  AppPalette palette;
  bool veil;
  ui.Image? picture;
  double viewportInsetBottom;
  Size viewportSize;

  static LinearGradient _veilGradient(Color color) => LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    colors: [color.withAlpha(0), color.withAlpha(10), color.withAlpha(51)],
    stops: const [0, 0.78, 1],
  );

  void update(
    AppPalette nextPalette,
    bool nextVeil,
    ui.Image? nextPicture,
    double nextViewportInsetBottom,
    Size nextViewportSize,
  ) {
    if (palette == nextPalette &&
        veil == nextVeil &&
        picture == nextPicture &&
        viewportInsetBottom == nextViewportInsetBottom &&
        viewportSize == nextViewportSize) {
      return;
    }
    palette = nextPalette;
    veil = nextVeil;
    picture = nextPicture;
    viewportInsetBottom = nextViewportInsetBottom;
    viewportSize = nextViewportSize;
    markNeedsPaint();
  }

  void _background(Canvas canvas, Size area) {
    final rect = Offset.zero & area;
    final image = picture;
    if (image != null) {
      canvas.drawImageRect(
        image,
        Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble()),
        rect,
        _imagePaint,
      );
      return;
    }
    canvas.drawRect(rect, Paint()..color = palette.paper);
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final canvas = context.canvas;
    final rect = offset & size;
    RenderObject? ancestor = veil ? parent : null;
    while (ancestor != null &&
        !(ancestor is _RenderChatBackdrop && !ancestor.veil)) {
      ancestor = ancestor.parent;
    }
    final background = ancestor is _RenderChatBackdrop ? ancestor : this;
    // 使用整页坐标重画背景，键盘和输入框高度变化时不会产生色带。
    final origin = background == this
        ? Offset.zero
        : MatrixUtils.transformPoint(getTransformTo(background), Offset.zero);
    if (veil && background.picture == null) {
      final gradient = background.palette.brightness == Brightness.dark
          ? _darkVeil
          : _lightVeil;
      canvas.drawRect(
        rect.intersect((offset - origin) & background.size),
        Paint()..shader = gradient.createShader(rect),
      );
    } else {
      canvas.save();
      canvas.clipRect(rect);
      if (veil) canvas.saveLayer(rect, _saveLayerPaint);
      canvas.translate(offset.dx - origin.dx, offset.dy - origin.dy);
      background._background(canvas, background.size);
      if (veil) {
        canvas.translate(origin.dx, origin.dy);
        canvas.drawRect(
          Offset.zero & size,
          Paint()
            ..blendMode = BlendMode.dstIn
            ..shader = _veilMask.createShader(Offset.zero & size),
        );
        canvas.restore();
      }
      canvas.restore();
    }
    super.paint(context, offset);
  }
}
