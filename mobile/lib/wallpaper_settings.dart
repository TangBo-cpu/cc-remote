part of 'main.dart';

class WallpaperSettingsPage extends StatefulWidget {
  const WallpaperSettingsPage({
    super.key,
    required this.controller,
    this.pickImage,
  });
  final WallpaperController controller;
  final Future<XFile?> Function()? pickImage;

  @override
  State<WallpaperSettingsPage> createState() => _WallpaperSettingsPageState();
}

class _WallpaperSettingsPageState extends State<WallpaperSettingsPage> {
  WallpaperPreference? _draft;
  final _imports = <WallpaperPreference>[];
  bool _busy = false;
  bool _saving = false;
  String? _committedFile;
  String? _error;

  @override
  void initState() {
    super.initState();
    _draft = widget.controller.value;
  }

  @override
  void dispose() {
    if (!_saving) _discardImports();
    super.dispose();
  }

  void _discardImports() {
    for (final image in _imports) {
      if (image.file != widget.controller.value?.file &&
          image.file != _committedFile) {
        unawaited(widget.controller.store.remove(image));
      }
    }
  }

  Future<void> _pick() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final image =
          await (widget.pickImage?.call() ??
              ImagePicker().pickImage(source: ImageSource.gallery));
      if (image == null || !mounted) return;
      final next = await widget.controller.store.importImage(
        image,
        previous: _draft,
      );
      if (!mounted) {
        await widget.controller.store.remove(next);
        return;
      }
      _imports.add(next);
      setState(() => _draft = next);
    } catch (error) {
      if (mounted) {
        setState(
          () => _error = error is WallpaperImportException
              ? error.message
              : '无法打开图片，请重试',
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _apply() async {
    _saving = true;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.controller.apply(_draft);
      _committedFile = _draft?.file;
      if (mounted) Navigator.pop(context);
    } catch (_) {
      if (mounted) setState(() => _error = '背景保存失败，原背景已保留，请重试');
    } finally {
      _saving = false;
      if (!mounted) _discardImports();
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final value = _draft;
    final dark = Theme.of(context).brightness == Brightness.dark;
    return PopScope(
      canPop: !_busy,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('聊天背景'),
          actions: [
            TextButton(
              onPressed: _busy ? null : _apply,
              child: Text(_busy ? '处理中…' : '应用'),
            ),
          ],
        ),
        body: SafeArea(
          top: false,
          child: ListView(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 28),
            children: [
              Row(
                children: [
                  Expanded(
                    child: _choice(
                      '默认',
                      value?.enabled != true,
                      null,
                      () => setState(
                        () => _draft = value?.copyWith(enabled: false),
                      ),
                    ),
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: _choice(
                      '自定义',
                      value?.enabled == true,
                      value?.copyWith(enabled: true),
                      () => value == null
                          ? _pick()
                          : setState(
                              () => _draft = value.copyWith(enabled: true),
                            ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 20),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Semantics(
                    liveRegion: true,
                    child: Text(
                      _error!,
                      style: TextStyle(color: AppPalette.of(context).danger),
                    ),
                  ),
                ),
              if (value?.enabled == true) ...[
                AppOptionRow(
                  title: '调整位置',
                  description: '拖动或双指缩放，也可使用滑杆',
                  selected: false,
                  enabled: !_busy,
                  onTap: () async {
                    final next = await Navigator.of(context)
                        .push<WallpaperPreference>(
                          AppMaterialPageRoute(
                            reduceMotion: MediaQuery.disableAnimationsOf(
                              context,
                            ),
                            builder: (_) => _WallpaperFramingPage(
                              value: value!,
                              store: widget.controller.store,
                            ),
                          ),
                        );
                    if (mounted && next != null) setState(() => _draft = next);
                  },
                  leading: const SmartIcon(LucideIcons.crop),
                ),
                _WallpaperSlider(
                  label: '模糊',
                  wake: true,
                  value: value!.blur,
                  onChanged: _busy
                      ? null
                      : (v) => setState(() => _draft = value.copyWith(blur: v)),
                ),
                _WallpaperSlider(
                  label: dark ? '压暗' : '提亮',
                  wake: true,
                  value: dark ? value.dim : value.lighten,
                  onChanged: _busy
                      ? null
                      : (v) => setState(
                          () => _draft = dark
                              ? value.copyWith(dim: v)
                              : value.copyWith(lighten: v),
                        ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Text(
                    '浅色和深色分别保存。背景会自动淡化，保证文字清晰。',
                    style: TextStyle(color: AppPalette.of(context).muted),
                  ),
                ),
                AppOptionRow(
                  title: '更换图片',
                  description: 'PNG、JPEG、WebP 静态图片，15 MB 以内',
                  selected: false,
                  enabled: !_busy,
                  onTap: _pick,
                  leading: const SmartIcon(LucideIcons.image),
                ),
              ],
              AppOptionRow(
                title: '全屏预览',
                description: '查看回复、代码和输入框的效果',
                selected: false,
                enabled: !_busy,
                onTap: () => Navigator.of(context).push(
                  AppMaterialPageRoute<void>(
                    reduceMotion: MediaQuery.disableAnimationsOf(context),
                    builder: (_) => _WallpaperPreviewPage(
                      value: value,
                      store: widget.controller.store,
                    ),
                  ),
                ),
                leading: const SmartIcon(LucideIcons.expand),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _choice(
    String label,
    bool selected,
    WallpaperPreference? value,
    VoidCallback action,
  ) {
    return Semantics(
      selected: selected,
      button: true,
      label: label,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: _busy ? null : action,
          borderRadius: BorderRadius.circular(20),
          child: Padding(
            padding: const EdgeInsets.all(4),
            child: Column(
              children: [
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 180),
                  child: AspectRatio(
                    aspectRatio: MediaQuery.sizeOf(context).aspectRatio,
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(20),
                      child: DecoratedBox(
                        position: DecorationPosition.foreground,
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(20),
                          border: Border.all(
                            color: selected
                                ? AppPalette.of(context).iconAccent
                                : AppPalette.of(context).line,
                            width: selected ? 2 : 1,
                          ),
                        ),
                        child: ExcludeSemantics(
                          child: IgnorePointer(
                            child: WallpaperBackground(
                              wallpaper: value,
                              store: widget.controller.store,
                              child: Center(
                                child: Icon(
                                  value == null
                                      ? Icons.chat_bubble_outline
                                      : Icons.image_outlined,
                                  size: 32,
                                  color: AppPalette.of(context).ink,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    if (selected) ...[
                      const Icon(Icons.check, size: 18),
                      const SizedBox(width: 4),
                    ],
                    Flexible(child: Text(label)),
                  ],
                ),
                const SizedBox(height: 8),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _WallpaperSlider extends StatelessWidget {
  const _WallpaperSlider({
    required this.label,
    required this.value,
    required this.onChanged,
    this.min = 0,
    this.max = 1,
    this.wake = false,
  });
  final String label;
  final double value, min, max;
  final bool wake;
  final ValueChanged<double>? onChanged;

  String _valueLabel(double v) => min == 1
      ? '${v.toStringAsFixed(1)}×'
      : '${((v - min) / (max - min) * 100).round()}%';

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Padding(
        padding: const EdgeInsets.only(top: 12),
        child: Text('$label  ${_valueLabel(value)}'),
      ),
      MergeSemantics(
        child: Semantics(
          label: label,
          child: wake
              ? WakeSlider(
                  value: value,
                  onChanged: onChanged,
                  semanticFormatterCallback: _valueLabel,
                )
              : Slider(
                  value: value.clamp(min, max),
                  min: min,
                  max: max,
                  divisions: 100,
                  onChanged: onChanged,
                  semanticFormatterCallback: _valueLabel,
                ),
        ),
      ),
    ],
  );
}

class _WallpaperFramingPage extends StatefulWidget {
  const _WallpaperFramingPage({required this.value, required this.store});
  final WallpaperPreference value;
  final WallpaperStore store;
  @override
  State<_WallpaperFramingPage> createState() => _WallpaperFramingPageState();
}

class _WallpaperFramingPageState extends State<_WallpaperFramingPage> {
  late WallpaperPreference _value = widget.value;
  late WallpaperPreference _start;
  Offset _focal = Offset.zero;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('调整位置'),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, _value),
          child: const Text('完成'),
        ),
      ],
    ),
    body: SafeArea(
      child: LayoutBuilder(
        builder: (context, bounds) => ListView(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
          children: [
            SizedBox(
              height: min(400.0, max(180.0, bounds.maxHeight * 0.55)),
              child: Center(
                child: AspectRatio(
                  aspectRatio: MediaQuery.sizeOf(context).aspectRatio,
                  child: LayoutBuilder(
                    builder: (context, area) => GestureDetector(
                      onScaleStart: (details) {
                        _start = _value;
                        _focal = details.localFocalPoint;
                      },
                      onScaleUpdate: (details) {
                        final zoom = (_start.zoom * details.scale).clamp(
                          1.0,
                          5.0,
                        );
                        final scale =
                            max(
                              area.maxWidth / _value.width,
                              area.maxHeight / _value.height,
                            ) *
                            zoom;
                        final spareX = _value.width * scale - area.maxWidth;
                        final spareY = _value.height * scale - area.maxHeight;
                        final delta = details.localFocalPoint - _focal;
                        setState(
                          () => _value = _value.copyWith(
                            zoom: zoom,
                            x: spareX <= 0
                                ? 0
                                : (_start.x - 2 * delta.dx / spareX).clamp(
                                    -1.0,
                                    1.0,
                                  ),
                            y: spareY <= 0
                                ? 0
                                : (_start.y - 2 * delta.dy / spareY).clamp(
                                    -1.0,
                                    1.0,
                                  ),
                          ),
                        );
                      },
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(20),
                        child: WallpaperBackground(
                          wallpaper: _value,
                          store: widget.store,
                          framing: true,
                          child: const SizedBox.expand(),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 12),
            const Text('拖动图片或双指缩放。下方滑杆也可调整取景。'),
            _WallpaperSlider(
              label: '缩放',
              value: _value.zoom,
              min: 1,
              max: 5,
              onChanged: (v) =>
                  setState(() => _value = _value.copyWith(zoom: v)),
            ),
            _WallpaperSlider(
              label: '水平位置',
              value: _value.x,
              min: -1,
              max: 1,
              onChanged: (v) => setState(() => _value = _value.copyWith(x: v)),
            ),
            _WallpaperSlider(
              label: '垂直位置',
              value: _value.y,
              min: -1,
              max: 1,
              onChanged: (v) => setState(() => _value = _value.copyWith(y: v)),
            ),
            TextButton(
              onPressed: () =>
                  setState(() => _value = _value.copyWith(zoom: 1, x: 0, y: 0)),
              child: const Text('重置位置'),
            ),
          ],
        ),
      ),
    ),
  );
}

class _WallpaperPreviewPage extends StatelessWidget {
  const _WallpaperPreviewPage({required this.value, required this.store});
  final WallpaperPreference? value;
  final WallpaperStore store;

  @override
  Widget build(BuildContext context) => Scaffold(
    body: WallpaperBackground(
      wallpaper: value,
      store: store,
      child: Builder(builder: _preview),
    ),
  );

  Widget _preview(BuildContext context) {
    final palette = AppPalette.of(context);
    return SafeArea(
      child: BackdropGroup(
        child: Column(
          children: [
            _SettingsPageHeader(
              title: '背景预览',
              onClose: () => Navigator.pop(context),
            ),
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Align(
                      alignment: Alignment.centerRight,
                      child: Container(
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(
                          color: palette.userBubble,
                          borderRadius: BorderRadius.circular(22),
                        ),
                        child: const Text('帮我检查这段代码'),
                      ),
                    ),
                    const SizedBox(height: 28),
                    Text(
                      '背景预览',
                      style: TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.w600,
                        color: palette.messageInk,
                      ),
                    ),
                    const SizedBox(height: 16),
                    Text(
                      '这是一段回复示例。长时间阅读时，正文、链接和工具记录都应该清楚。',
                      style: TextStyle(
                        fontSize: 16,
                        height: 1.6,
                        color: palette.messageInk,
                      ),
                    ),
                    const SizedBox(height: 16),
                    Text(
                      '已检查相关文件',
                      style: TextStyle(color: palette.messageMuted),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      '查看文件',
                      style: TextStyle(
                        color: palette.messageLink,
                        decoration: TextDecoration.underline,
                      ),
                    ),
                    const SizedBox(height: 20),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: palette.codeBlockBackground,
                        borderRadius: BorderRadius.circular(16),
                      ),
                      child: Text(
                        'final ready = true;\nprint(ready);',
                        style: TextStyle(
                          fontFamily: 'GeistMono',
                          color: palette.codeString,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            ChatBackdrop(
              veil: true,
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: ChatGlass(
                  shape: RoundedSuperellipseBorder(
                    borderRadius: BorderRadius.circular(28),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(20),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            '输入消息…',
                            style: TextStyle(color: palette.muted),
                          ),
                        ),
                        Icon(Icons.arrow_upward, color: palette.ink),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
