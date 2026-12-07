import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import 'attachments.dart';
import 'data/peer_transport.dart';
import 'data/remote_models.dart';
import 'delivery_files.dart';
import 'signal_console_theme.dart';

final _visualizationPathSeparator = RegExp(r'[/\\]');
final _visualizationHtmlExtension = RegExp(r'\.html?$', caseSensitive: false);
final _visualizationUnsafeScheme = RegExp(
  r'^(?:https?:|data:|//|\\\\)',
  caseSensitive: false,
);

class AssistantVisualization {
  const AssistantVisualization(this.path, {this.title, this.wide = false});
  final String path;
  final String? title;
  final bool wide;

  String get label => title ?? path.split(_visualizationPathSeparator).last;
}

final _visualizeMarker = RegExp('visualize([^]*)');
final _code = RegExp(
  r'^ {0,3}(`{3,}|~{3,})[^\n]*(?:\n|$)|(`+)([\s\S]*?[^`])\2(?!`)',
  multiLine: true,
);

List<Object> splitAssistantVisualizations(
  String text, {
  bool isStreaming = false,
}) {
  if (!text.contains('')) return [text];
  final parts = <Object>[];
  void prose(String value) {
    var start = 0;
    for (final match in _visualizeMarker.allMatches(value)) {
      if (match.start > start) parts.add(value.substring(start, match.start));
      try {
        final data = jsonDecode(match[1]!);
        if (data is! Map ||
            data['path'] is! String ||
            !_visualizationHtmlExtension.hasMatch(data['path'] as String) ||
            _visualizationUnsafeScheme.hasMatch(data['path'] as String)) {
          throw const FormatException();
        }
        final title = data['title'];
        parts.add(
          AssistantVisualization(
            data['path'] as String,
            title: title is String && title.trim().isNotEmpty
                ? title.trim()
                : null,
            wide: data['mode'] == 'wide',
          ),
        );
      } on FormatException {
        parts.add('〔可视化标记无效〕');
      }
      start = match.end;
    }
    var tail = value.substring(start);
    final pending = tail.lastIndexOf('');
    if (isStreaming && pending >= 0) {
      final suffix = tail.substring(pending);
      if ('visualize'.startsWith(suffix) ||
          suffix.startsWith('visualize')) {
        tail = tail.substring(0, pending);
      }
    }
    if (tail.isNotEmpty) parts.add(tail);
  }

  var cursor = 0;
  for (final code in _code.allMatches(text)) {
    if (code.start < cursor) continue;
    prose(text.substring(cursor, code.start));
    var end = code.end;
    final fence = code[1];
    if (fence != null) {
      final closing = RegExp(
        '^ {0,3}${RegExp.escape(fence[0])}{${fence.length},}'
        r'[ \t]*\r?$',
        multiLine: true,
      ).allMatches(text, end).firstOrNull;
      end = closing == null ? text.length : closing.end;
    }
    parts.add(text.substring(code.start, end));
    cursor = end;
  }
  prose(text.substring(cursor));
  // Keep code spans and adjacent prose in one Markdown document.
  final merged = <Object>[];
  for (final part in parts) {
    if (part is String && merged.isNotEmpty && merged.last is String) {
      merged[merged.length - 1] = (merged.last as String) + part;
    } else {
      merged.add(part);
    }
  }
  return merged;
}

const _resourceSources =
    'blob: data: https://cdnjs.cloudflare.com https://cdn.jsdelivr.net '
    'https://esm.sh https://fonts.bunny.net https://fonts.googleapis.com '
    'https://fonts.gstatic.com https://unpkg.com';
const _componentSource = 'https://persistent.oaistatic.com/plugins/visualize/';
const _frameCsp =
    "default-src 'none'; script-src 'unsafe-inline' 'unsafe-eval' 'wasm-unsafe-eval' $_resourceSources $_componentSource; "
    "style-src 'unsafe-inline' $_resourceSources ${_componentSource}charts/; img-src $_resourceSources; "
    "font-src $_resourceSources; media-src $_resourceSources; worker-src blob:; connect-src blob: data:; "
    "frame-src 'none'; object-src 'none'; base-uri 'none'; form-action 'none'";

Future<List<String>>? _visualizationAssetsFuture;

Future<List<String>> _loadVisualizationAssets() {
  final pending = _visualizationAssetsFuture ??= Future.wait([
    for (final name in const [
      'visualize.css',
      'visualize.html',
      'standalone-host-bridge.js',
      'standalone-shell.js',
    ])
      rootBundle.loadString('assets/visualize/$name'),
  ]);
  return pending.catchError((Object error, StackTrace stackTrace) {
    if (identical(_visualizationAssetsFuture, pending)) {
      _visualizationAssetsFuture = null;
    }
    Error.throwWithStackTrace(error, stackTrace);
  });
}

Future<String> visualizationDocument(
  String fragment, {
  required bool dark,
  required bool reduceMotion,
  required double textScale,
}) async {
  final assets = await _loadVisualizationAssets();
  const escape = HtmlEscape(HtmlEscapeMode.attribute);
  final theme = dark ? 'dark' : 'light';
  final styles =
      '${assets[0]}\n:root{color-scheme:$theme;--font-size-base:${14 * textScale}px}'
      'html>body{padding:0}'
      '${reduceMotion ? "*,*::before,*::after{animation:none!important;transition:none!important;scroll-behavior:auto!important}" : ""}';
  final bridge = assets[2].replaceAll('</script', r'<\/script');
  final kit = assets[1].replaceFirst(
    '<!--__INLINE_VISUALIZATION_FRAGMENT__-->',
    fragment,
  );
  final inner =
      '<!doctype html><html data-visualize-standalone data-host-theme="$theme"><head><meta charset="utf-8">'
      '<meta name="viewport" content="width=device-width,initial-scale=1">'
      '<meta name="referrer" content="no-referrer">'
      '<meta http-equiv="Content-Security-Policy" content="${escape.convert(_frameCsp)}">'
      '<style>$styles</style></head><body>'
      '<script type="application/json" id="codex-visualization-widget-state">__CODEX_VISUALIZATION_WIDGET_STATE__</script>'
      '<script>$bridge</script>$kit</body></html>';
  final shellCsp = _frameCsp.replaceFirst(
    "frame-src 'none'",
    "frame-src 'self'",
  );
  return '<!doctype html><html><head><meta charset="utf-8">'
      '<meta name="viewport" content="width=device-width,initial-scale=1">'
      '<meta name="referrer" content="no-referrer">'
      '<meta http-equiv="Content-Security-Policy" content="${escape.convert(shellCsp)}">'
      '<style>:root{color-scheme:$theme}html,body{margin:0;background:transparent}'
      'iframe{display:block;width:100%;height:100vh;border:0}</style></head><body>'
      '<iframe id="codex-visualization" sandbox="allow-scripts" referrerpolicy="no-referrer" '
      'title="交互式可视化" data-srcdoc="${escape.convert(inner)}"></iframe>'
      '<script>${assets[3].replaceAll('</script', r'<\/script')}</script></body></html>';
}

class AssistantVisualizationCard extends StatefulWidget {
  const AssistantVisualizationCard({
    super.key,
    required this.visualization,
    required this.attachment,
    required this.session,
    required this.sessionId,
    this.isStreaming = false,
  });
  final AssistantVisualization visualization;
  final RemoteAttachment? attachment;
  final SavedSession? session;
  final String? sessionId;
  final bool isStreaming;

  @override
  State<AssistantVisualizationCard> createState() =>
      _AssistantVisualizationCardState();
}

class _AssistantVisualizationCardState
    extends State<AssistantVisualizationCard> {
  PeerHttpClient? client;
  File? file;
  String? error;
  bool loading = false;
  bool expanded = false;
  Future<String>? document;
  (bool, bool, double)? appearance;
  int generation = 0;

  @override
  void initState() {
    super.initState();
    unawaited(load());
  }

  @override
  void didUpdateWidget(covariant AssistantVisualizationCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.attachment?.id != widget.attachment?.id ||
        oldWidget.session?.origin != widget.session?.origin ||
        oldWidget.session?.token != widget.session?.token ||
        oldWidget.sessionId != widget.sessionId ||
        oldWidget.isStreaming != widget.isStreaming) {
      unawaited(load());
    }
  }

  Future<void> load() async {
    final current = ++generation;
    client?.close();
    client = null;
    file = null;
    document = null;
    error = null;
    loading = false;
    final attachment = widget.attachment;
    final session = widget.session;
    final sessionId = widget.sessionId;
    if (widget.isStreaming ||
        attachment == null ||
        session == null ||
        sessionId == null ||
        defaultTargetPlatform != TargetPlatform.android) {
      return;
    }
    setState(() => loading = true);
    final downloadClient = PeerHttpClient();
    client = downloadClient;
    try {
      if (attachment.size > 1_000_000) {
        throw const AttachmentException('attachment_too_large');
      }
      final downloaded = await downloadDelivery(
        client: downloadClient,
        attachment: attachment,
        session: session,
        sessionId: sessionId,
        onProgress: (_) {},
      );
      if (mounted && current == generation) setState(() => file = downloaded);
    } catch (_) {
      if (mounted && current == generation) {
        setState(() => error = '预览加载失败，请重试');
      }
    } finally {
      downloadClient.close();
      if (current == generation) {
        client = null;
        if (mounted) setState(() => loading = false);
      }
    }
  }

  @override
  void dispose() {
    generation++;
    client?.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final nextAppearance = (
      Theme.of(context).brightness == Brightness.dark,
      MediaQuery.disableAnimationsOf(context),
      MediaQuery.textScalerOf(context).scale(14) / 14,
    );
    if (file != null && (document == null || appearance != nextAppearance)) {
      appearance = nextAppearance;
      document = file!.readAsString().then(
        (fragment) => visualizationDocument(
          fragment,
          dark: nextAppearance.$1,
          reduceMotion: nextAppearance.$2,
          textScale: nextAppearance.$3,
        ),
      );
    }
    final note = widget.isStreaming
        ? '正在生成可视化…'
        : widget.attachment == null
        ? '可视化文件暂不可用，请确认电脑端已更新'
        : widget.session == null || widget.sessionId == null
        ? '请先连接电脑以加载预览'
        : defaultTargetPlatform != TargetPlatform.android
        ? '此设备可通过下方交付文件查看'
        : error ?? '正在加载预览…';
    return SelectionContainer.disabled(
      child: Container(
        key: const ValueKey('assistant-visualization'),
        margin: const EdgeInsets.symmetric(vertical: 8),
        decoration: BoxDecoration(
          color: palette.surface,
          border: Border.all(color: palette.line),
          borderRadius: BorderRadius.circular(16),
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 4, 4, 4),
              child: Row(
                children: [
                  Icon(
                    LucideIcons.chartNoAxesCombined,
                    size: 18,
                    color: palette.iconAccent,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      widget.visualization.label,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                  if (file != null)
                    IconButton(
                      tooltip: expanded ? '收起可视化' : '展开可视化',
                      onPressed: () => setState(() => expanded = !expanded),
                      icon: Icon(
                        expanded
                            ? LucideIcons.minimize2
                            : LucideIcons.maximize2,
                        size: 18,
                      ),
                    ),
                ],
              ),
            ),
            if (document != null)
              FutureBuilder<String>(
                key: ValueKey(document),
                future: document,
                builder: (context, snapshot) {
                  if (snapshot.hasError) {
                    return const Padding(
                      padding: EdgeInsets.all(16),
                      child: Text('无法读取预览，可从下方交付文件打开'),
                    );
                  }
                  if (!snapshot.hasData) {
                    return const Padding(
                      padding: EdgeInsets.all(16),
                      child: LinearProgressIndicator(),
                    );
                  }
                  return SizedBox(
                    height: expanded
                        ? MediaQuery.sizeOf(context).height * 0.75
                        : widget.visualization.wide
                        ? 420
                        : 320,
                    child: AndroidView(
                      key: ValueKey(document),
                      viewType: 'cc_remote/visualization',
                      layoutDirection: Directionality.of(context),
                      creationParams: {'html': snapshot.data!},
                      creationParamsCodec: const StandardMessageCodec(),
                      gestureRecognizers: {
                        Factory<OneSequenceGestureRecognizer>(
                          () => EagerGestureRecognizer(),
                        ),
                      },
                    ),
                  );
                },
              )
            else
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (loading)
                      const LinearProgressIndicator(semanticsLabel: '正在加载可视化'),
                    Text(
                      note,
                      style: TextStyle(fontSize: 13, color: palette.muted),
                    ),
                    if (error != null)
                      TextButton(onPressed: load, child: const Text('重试预览')),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}
