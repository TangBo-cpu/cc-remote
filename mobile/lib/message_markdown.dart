import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:markdown/markdown.dart' as md;

const _maxCachedMarkdownDocs = 64;
const _maxCachedMarkdownChars = 131072;
final _parsedMarkdownCache = <String, List<md.Node>>{};
final _refLinkDefPattern = RegExp(
  r'^[ ]{0,3}\[[^\]\r\n]+\]:',
  multiLine: true,
);
final _fenceMarkerPattern = RegExp(r'^[ ]{0,3}(`{3,}|~{3,})(.*)$');

/// Parses GFM Markdown into AST nodes with a bounded cross-mount LRU cache so
/// scrolling messages back into view or extracting links avoids duplicate parses.
List<md.Node> parseMarkdownNodes(String data) {
  final cached = _parsedMarkdownCache.remove(data);
  if (cached != null) {
    _parsedMarkdownCache[data] = cached;
    return cached;
  }
  final nodes = md.Document(
    extensionSet: md.ExtensionSet.gitHubFlavored,
    encodeHtml: false,
  ).parseLines(const LineSplitter().convert(data));
  if (data.length <= _maxCachedMarkdownChars) {
    _parsedMarkdownCache[data] = nodes;
    while (_parsedMarkdownCache.length > _maxCachedMarkdownDocs) {
      _parsedMarkdownCache.remove(_parsedMarkdownCache.keys.first);
    }
  }
  return nodes;
}

/// Finds the latest safe blank-line boundary outside fenced code blocks where
/// completed prefix blocks cannot be altered by later appended text (unless a
/// reference link definition is later added, which triggers a full re-parse).
int _findSafeStreamingSplit(String data) {
  final len = data.length;
  if (len < 128) return 0;
  var fenceChar = 0;
  var fenceLen = 0;
  var lastBlankEnd = 0;
  var pos = 0;
  while (pos < len) {
    var end = data.indexOf('\n', pos);
    final nextPos = end < 0 ? len : end + 1;
    if (end < 0) end = len;
    final lineEnd = end > pos && data.codeUnitAt(end - 1) == 13 ? end - 1 : end;
    final line = data.substring(pos, lineEnd);
    final fence = _fenceMarkerPattern.firstMatch(line);
    if (fenceLen > 0) {
      if (fence != null) {
        final marker = fence.group(1)!;
        if (marker.codeUnitAt(0) == fenceChar &&
            marker.length >= fenceLen &&
            fence.group(2)!.trim().isEmpty) {
          fenceChar = 0;
          fenceLen = 0;
        }
      }
    } else if (fence != null) {
      final marker = fence.group(1)!;
      fenceChar = marker.codeUnitAt(0);
      fenceLen = marker.length;
    } else if (line.trim().isEmpty && pos > 0 && nextPos < len) {
      lastBlankEnd = nextPos;
    }
    pos = nextPos;
  }
  return lastBlankEnd;
}

/// Adjusts block and list spacing without rebuilding parsed inline spans.
class MessageMarkdownBody extends MarkdownBody {
  const MessageMarkdownBody({
    super.key,
    required super.data,
    required super.styleSheet,
    super.selectable,
    super.softLineBreak,
    super.onTapLink,
    super.builders,
    super.imageBuilder,
    this.builderDependencies,
  });

  final Object? builderDependencies;

  @override
  State<MarkdownWidget> createState() => _MessageMarkdownBodyState();

  Widget _buildBlocks(BuildContext context, List<Widget> children) =>
      super.build(context, children);
}

typedef _RenderedBlock = ({
  List<md.Node> nodes,
  List<Widget> raw,
  List<Widget> children,
  List<GestureRecognizer> links,
});

class _MessageMarkdownBodyState extends State<MessageMarkdownBody> {
  List<_RenderedBlock> _blocks = const [];
  List<Widget> _children = const [];
  ThemeData? _styleTheme;
  TextScaler? _styleScaler;
  MarkdownStyleSheet? _widgetStyleSheet;
  MarkdownStyleSheet? _resolvedStyleSheet;
  String? _lastData;
  int _stablePrefixEnd = 0;
  List<md.Node> _stablePrefixNodes = const [];

  MarkdownStyleSheet _resolveStyleSheet() {
    final theme = Theme.of(context);
    final scaler = MediaQuery.textScalerOf(context);
    final cached = _resolvedStyleSheet;
    if (cached != null &&
        identical(_styleTheme, theme) &&
        _styleScaler == scaler &&
        _widgetStyleSheet == widget.styleSheet) {
      return cached;
    }
    _styleTheme = theme;
    _styleScaler = scaler;
    _widgetStyleSheet = widget.styleSheet;
    return _resolvedStyleSheet = MarkdownStyleSheet.fromTheme(theme)
        .copyWith(textScaler: scaler)
        .merge(widget.styleSheet);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _parse(reuseBlocks: false);
  }

  @override
  void didUpdateWidget(MessageMarkdownBody oldWidget) {
    super.didUpdateWidget(oldWidget);
    final reuseBlocks =
        oldWidget.styleSheet == widget.styleSheet &&
        oldWidget.selectable == widget.selectable &&
        oldWidget.softLineBreak == widget.softLineBreak &&
        oldWidget.builderDependencies == widget.builderDependencies;
    if (!reuseBlocks || oldWidget.data != widget.data) {
      _parse(reuseBlocks: reuseBlocks);
    }
  }

  void _parse({required bool reuseBlocks}) {
    final data = widget.data;
    final lastData = _lastData;
    List<md.Node> nodes;
    final canIncremental =
        reuseBlocks &&
        lastData != null &&
        _stablePrefixEnd > 0 &&
        _stablePrefixEnd <= lastData.length &&
        data.length > lastData.length &&
        data.startsWith(lastData) &&
        !_refLinkDefPattern.hasMatch(data.substring(lastData.length));

    if (canIncremental) {
      final tail = data.substring(_stablePrefixEnd);
      final tailNodes = md.Document(
        extensionSet: md.ExtensionSet.gitHubFlavored,
        encodeHtml: false,
      ).parseLines(const LineSplitter().convert(tail));
      if (tailNodes.every(_isIndependentBlock)) {
        nodes = [..._stablePrefixNodes, ...tailNodes];
        final tailSplit = _findSafeStreamingSplit(tail);
        if (tailSplit > 0) {
          final tailPrefix = tail.substring(0, tailSplit);
          if (!_refLinkDefPattern.hasMatch(tailPrefix)) {
            final promoted = md.Document(
              extensionSet: md.ExtensionSet.gitHubFlavored,
              encodeHtml: false,
            ).parseLines(const LineSplitter().convert(tailPrefix));
            if (promoted.isNotEmpty &&
                promoted.every(_isFreezeSafeBlock) &&
                _canFreezeAt(promoted)) {
              _stablePrefixEnd += tailSplit;
              _stablePrefixNodes = [..._stablePrefixNodes, ...promoted];
            }
          }
        }
      } else {
        _stablePrefixEnd = 0;
        _stablePrefixNodes = const [];
        nodes = parseMarkdownNodes(data);
      }
    } else {
      // A definition appended at the end can change a link in an earlier block.
      nodes = parseMarkdownNodes(data);
      _stablePrefixEnd = 0;
      _stablePrefixNodes = const [];
      if (reuseBlocks &&
          lastData != null &&
          data.length > lastData.length &&
          data.startsWith(lastData) &&
          !_refLinkDefPattern.hasMatch(data)) {
        final split = _findSafeStreamingSplit(data);
        if (split > 0) {
          final prefixNodes = md.Document(
            extensionSet: md.ExtensionSet.gitHubFlavored,
            encodeHtml: false,
          ).parseLines(const LineSplitter().convert(data.substring(0, split)));
          if (prefixNodes.isNotEmpty &&
              prefixNodes.every(_isFreezeSafeBlock) &&
              _canFreezeAt(prefixNodes)) {
            _stablePrefixEnd = split;
            _stablePrefixNodes = prefixNodes;
          }
        }
      }
    }
    _lastData = data;
    final groups = nodes.every(_isIndependentBlock)
        ? nodes.map((node) => [node])
        : [nodes];
    final styleSheet = _resolveStyleSheet();
    final layout = _MessageMarkdownLayout(
      context,
      blockSpacing: styleSheet.blockSpacing ?? 14,
    );
    final blocks = <_RenderedBlock>[];
    final children = <Widget>[];
    Widget? previousRaw;
    for (final (index, group) in groups.indexed) {
      final old = index < _blocks.length ? _blocks[index] : null;
      final _RenderedBlock block;
      if (reuseBlocks && old != null && _sameNodes(old.nodes, group)) {
        block = old;
      } else {
        if (old != null) _disposeLinks(old);
        block = _renderBlock(group, styleSheet, layout);
      }
      blocks.add(block);
      if (block.raw.isNotEmpty) {
        if (previousRaw != null) {
          children.add(
            SizedBox(height: layout._blockGap(previousRaw, block.raw.first)),
          );
        }
        children.addAll(block.children);
        previousRaw = block.raw.last;
      }
    }
    for (var index = blocks.length; index < _blocks.length; index++) {
      _disposeLinks(_blocks[index]);
    }
    _blocks = blocks;
    _children = children;
  }

  _RenderedBlock _renderBlock(
    List<md.Node> nodes,
    MarkdownStyleSheet styleSheet,
    _MessageMarkdownLayout layout,
  ) {
    final delegate = _MarkdownDelegate(
      context,
      (text, href, title) => widget.onTapLink?.call(text, href, title),
    );
    final raw = MarkdownBuilder(
      delegate: delegate,
      selectable: widget.selectable,
      styleSheet: styleSheet,
      imageDirectory: widget.imageDirectory,
      imageBuilder: widget.imageBuilder,
      checkboxBuilder: widget.checkboxBuilder,
      bulletBuilder: widget.bulletBuilder,
      builders: widget.builders,
      paddingBuilders: widget.paddingBuilders,
      fitContent: widget.fitContent,
      listItemCrossAxisAlignment: widget.listItemCrossAxisAlignment,
      onSelectionChanged: widget.onSelectionChanged,
      onTapText: widget.onTapText,
      contextMenuBuilder: widget.contextMenuBuilder,
      softLineBreak: widget.softLineBreak,
    ).build(nodes);
    return (
      nodes: nodes,
      raw: raw,
      children: layout.applyChildren(raw),
      links: delegate.links,
    );
  }

  static bool _isIndependentBlock(md.Node node) =>
      node is md.Element &&
      const {
        'p',
        'h1',
        'h2',
        'h3',
        'h4',
        'h5',
        'h6',
        'blockquote',
        'pre',
        'ol',
        'ul',
        'hr',
        'table',
        'section',
      }.contains(node.tag);

  static bool _isFreezeSafeBlock(md.Node node) => _isIndependentBlock(node);

  // A trailing list or blockquote can be continued across a blank line, so only
  // freeze prefixes ending in a self-contained block.
  static bool _canFreezeAt(List<md.Node> prefixNodes) {
    final last = prefixNodes.last;
    if (last is! md.Element) return false;
    return last.tag != 'ol' && last.tag != 'ul' && last.tag != 'blockquote';
  }

  static bool _sameNodes(List<md.Node>? a, List<md.Node>? b) {
    if (identical(a, b)) return true;
    if (a?.length != b?.length) return false;
    if (a == null || b == null) return true;
    for (var index = 0; index < a.length; index++) {
      final left = a[index];
      final right = b[index];
      if (identical(left, right)) continue;
      final equal = switch ((left, right)) {
        (final md.Text a, final md.Text b) => a.text == b.text,
        (final md.Element a, final md.Element b) =>
          a.tag == b.tag &&
              mapEquals(a.attributes, b.attributes) &&
              _sameNodes(a.children, b.children),
        _ => false,
      };
      if (!equal) return false;
    }
    return true;
  }

  void _disposeLinks(_RenderedBlock block) {
    for (final link in block.links) {
      link.dispose();
    }
  }

  @override
  void dispose() {
    for (final block in _blocks) {
      _disposeLinks(block);
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget._buildBlocks(context, _children);
}

class _MarkdownDelegate implements MarkdownBuilderDelegate {
  _MarkdownDelegate(this.context, this.onTapLink);

  @override
  final BuildContext context;
  final MarkdownTapLinkCallback onTapLink;
  final links = <GestureRecognizer>[];

  @override
  GestureRecognizer createLink(String text, String? href, String title) {
    final link = TapGestureRecognizer()
      ..onTap = () => onTapLink(text, href, title);
    links.add(link);
    return link;
  }

  @override
  TextSpan formatText(MarkdownStyleSheet styleSheet, String code) => TextSpan(
    style: styleSheet.code,
    text: code.endsWith('\n') ? code.substring(0, code.length - 1) : code,
  );
}

class _MessageMarkdownLayout {
  _MessageMarkdownLayout(this.context, {required this.blockSpacing});

  final BuildContext context;
  final double blockSpacing;
  final _markerTextWidths = <(String, TextStyle?), double>{};

  // flutter_markdown_plus renders each list as alternating rows and spacers.
  bool _isListRow(Widget widget) {
    if (widget is! Row || widget.children.length != 2) return false;
    final marker = widget.children.first;
    if (marker is! SizedBox || widget.children.last is! Flexible) return false;
    final padding = marker.child;
    if (padding is! Padding) return false;
    return padding.child is Text || padding.child is Icon;
  }

  bool _isBlockSpacer(Widget widget) =>
      widget is SizedBox &&
      widget.height == blockSpacing &&
      widget.width == null &&
      widget.child == null;

  bool _isListColumn(Column column) {
    if (column.children.isEmpty || column.children.length.isEven) return false;
    for (var index = 0; index < column.children.length; index++) {
      final child = column.children[index];
      if (index.isEven ? !_isListRow(child) : !_isBlockSpacer(child)) {
        return false;
      }
    }
    return true;
  }

  double _markerWidth(Row row) {
    final box = row.children.first as SizedBox;
    final padding = box.child! as Padding;
    final marker = padding.child!;
    final inset = padding.padding
        .resolve(Directionality.of(context))
        .horizontal;
    if (marker is Text) {
      final label = marker.data ?? '';
      final width = _markerTextWidths.putIfAbsent((label, marker.style), () {
        final painter = TextPainter(
          text: TextSpan(
            text: label,
            style: DefaultTextStyle.of(context).style.merge(marker.style),
          ),
          textDirection: Directionality.of(context),
          textScaler: MediaQuery.textScalerOf(context),
          maxLines: 1,
        )..layout();
        final width = painter.width.ceilToDouble();
        painter.dispose();
        return width;
      });
      return width + inset;
    }
    return ((marker as Icon).size ?? 16) + inset;
  }

  double _blockInset(Widget widget, {required bool after}) {
    if (widget is Column && widget.children.isNotEmpty) {
      return _blockInset(
        after ? widget.children.last : widget.children.first,
        after: after,
      );
    }
    if (widget is Padding && widget.child is Wrap) {
      final insets = widget.padding.resolve(Directionality.of(context));
      return after ? insets.bottom : insets.top;
    }
    return 0;
  }

  double _blockGap(Widget previous, Widget next) {
    final gap = math.max(
      _blockInset(previous, after: true),
      _blockInset(next, after: false),
    );
    return gap > 0 ? gap : blockSpacing;
  }

  List<Widget> applyChildren(
    List<Widget> children, {
    bool isList = false,
    double? markerWidth,
  }) {
    final result = <Widget>[];
    for (final (index, child) in children.indexed) {
      if (_isBlockSpacer(child) && index > 0 && index < children.length - 1) {
        final height = isList
            ? 6.0
            : _blockGap(children[index - 1], children[index + 1]);
        result.add(SizedBox(height: height));
      } else {
        result.add(apply(child, markerWidth: markerWidth));
      }
    }
    return result;
  }

  Widget apply(Widget widget, {double? markerWidth}) {
    if (widget is Column) {
      final isList = _isListColumn(widget);
      final width = isList
          ? widget.children.whereType<Row>().map(_markerWidth).reduce(math.max)
          : null;
      return Column(
        key: widget.key,
        mainAxisAlignment: widget.mainAxisAlignment,
        mainAxisSize: widget.mainAxisSize,
        crossAxisAlignment: widget.crossAxisAlignment,
        textDirection: widget.textDirection,
        verticalDirection: widget.verticalDirection,
        textBaseline: widget.textBaseline,
        spacing: widget.spacing,
        children: applyChildren(
          widget.children,
          isList: isList,
          markerWidth: width,
        ),
      );
    }
    if (_isListRow(widget)) {
      final row = widget as Row;
      final marker = row.children.first as SizedBox;
      final body = row.children.last as Flexible;
      return Row(
        key: row.key,
        mainAxisAlignment: row.mainAxisAlignment,
        mainAxisSize: row.mainAxisSize,
        crossAxisAlignment: row.crossAxisAlignment,
        textDirection: row.textDirection,
        verticalDirection: row.verticalDirection,
        textBaseline: row.textBaseline,
        spacing: row.spacing,
        children: [
          SizedBox(
            key: marker.key,
            width: markerWidth ?? _markerWidth(row),
            height: marker.height,
            child: marker.child,
          ),
          Flexible(
            key: body.key,
            flex: body.flex,
            fit: body.fit,
            child: apply(body.child),
          ),
        ],
      );
    }
    if (widget is Padding && widget.child != null) {
      final insets = widget.padding.resolve(Directionality.of(context));
      final padding = widget.child is Wrap && insets.vertical > 0
          ? insets.copyWith(top: 0, bottom: 0)
          : widget.padding;
      return Padding(
        key: widget.key,
        padding: padding,
        child: apply(widget.child!),
      );
    }
    if (widget is DecoratedBox && widget.child != null) {
      return DecoratedBox(
        key: widget.key,
        decoration: widget.decoration,
        position: widget.position,
        child: apply(widget.child!),
      );
    }
    return widget;
  }
}
