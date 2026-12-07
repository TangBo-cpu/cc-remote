import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:highlight/highlight.dart' as hl;

import 'signal_console_theme.dart';

const _backgroundThreshold = 4000;
const _paragraphLines = 32;
const _maxCachedHighlights = 48;
const _maxCachedCodeLength = 65536;

typedef _HighlightRequest = ({
  String code,
  String language,
  AppPalette palette,
});

final _highlightCache = <_HighlightRequest, List<TextSpan>>{};

List<TextSpan>? _readCachedHighlight(_HighlightRequest request) {
  final cached = _highlightCache.remove(request);
  if (cached != null) _highlightCache[request] = cached;
  return cached;
}

void _writeCachedHighlight(_HighlightRequest request, List<TextSpan> spans) {
  if (request.code.length > _maxCachedCodeLength) return;
  _highlightCache.remove(request);
  _highlightCache[request] = spans;
  while (_highlightCache.length > _maxCachedHighlights) {
    _highlightCache.remove(_highlightCache.keys.first);
  }
}

Color? _tokenColor(
  String? kind,
  AppPalette palette,
  String language, {
  String? parentKind,
}) => switch (kind) {
  'comment' || 'quote' => palette.codeComment,
  'keyword' || 'built_in' || 'meta-keyword' => palette.codeKeyword,
  'string' || 'regexp' || 'meta-string' || 'addition' => palette.codeString,
  'number' => palette.codeNumber,
  'literal' || 'symbol' || 'constant' => palette.codeConstant,
  'title' => parentKind == 'class' ? palette.codeType : palette.codeFunction,
  'section' => palette.codeFunction,
  'type' => palette.codeType,
  'variable' || 'template-variable' => palette.codeVariable,
  'attr' when language == 'json' => palette.codeProperty,
  'attr' || 'attribute' => palette.codeAttribute,
  'property' ||
  'tag' ||
  'name' ||
  'selector-tag' ||
  'selector-class' ||
  'deletion' => palette.codeProperty,
  'subst' || 'meta' || 'embedded' => palette.codeEmbedded,
  'operator' || 'punctuation' => palette.codeOperator,
  _ => null,
};

List<TextSpan>? _highlight(_HighlightRequest input) {
  try {
    final nodes = hl.highlight
        .parse(input.code, language: input.language)
        .nodes;
    if (nodes == null) return null;
    return _paragraphs(nodes, input);
  } catch (_) {
    return null;
  }
}

List<TextSpan> _paragraphs(List<hl.Node> nodes, _HighlightRequest input) {
  final result = <TextSpan>[];
  var spans = <TextSpan>[];
  var lines = 0;
  final split = input.code.length >= _backgroundThreshold;

  void visit(hl.Node node, String? parentKind, TextStyle? inherited) {
    final color = _tokenColor(
      node.className,
      input.palette,
      input.language,
      parentKind: parentKind,
    );
    final style = color == null ? inherited : TextStyle(color: color);
    final value = node.value ?? '';
    var start = 0;
    if (split) {
      var newline = value.indexOf('\n');
      while (newline >= 0) {
        if (++lines == _paragraphLines) {
          spans.add(
            TextSpan(text: value.substring(start, newline + 1), style: style),
          );
          result.add(TextSpan(children: spans));
          spans = <TextSpan>[];
          start = newline + 1;
          lines = 0;
        }
        newline = value.indexOf('\n', newline + 1);
      }
    }
    if (start < value.length) {
      spans.add(TextSpan(text: value.substring(start), style: style));
    }
    for (final child in node.children ?? const <hl.Node>[]) {
      visit(child, node.className ?? parentKind, style);
    }
  }

  for (final node in nodes) {
    visit(node, null, null);
  }
  result.add(TextSpan(children: spans));
  return result;
}

class MessageCodeText extends StatefulWidget {
  const MessageCodeText({
    super.key,
    required this.code,
    required this.style,
    this.language,
    this.softWrap = false,
    this.textKey,
  });

  final String code;
  final String? language;
  final TextStyle style;
  final bool softWrap;
  final Key? textKey;

  @override
  State<MessageCodeText> createState() => _MessageCodeTextState();
}

class _MessageCodeTextState extends State<MessageCodeText> {
  _HighlightRequest? request;
  late List<TextSpan> paragraphs;
  bool parsing = false;
  int generation = 0;

  void prepare(_HighlightRequest next) {
    if (next == request) return;
    request = next;
    generation++;
    final cached = next.language.isEmpty ? null : _readCachedHighlight(next);
    if (cached != null) {
      paragraphs = List<TextSpan>.of(cached);
      return;
    }
    if (next.code.length < _backgroundThreshold) {
      final highlighted = next.language.isEmpty ? null : _highlight(next);
      if (highlighted != null) {
        _writeCachedHighlight(next, highlighted);
      }
      paragraphs = highlighted ?? [TextSpan(text: next.code)];
      return;
    }
    paragraphs = _paragraphs([hl.Node(value: next.code)], next);
    if (next.language.isNotEmpty && !parsing) {
      unawaited(highlightInBackground());
    }
  }

  Future<void> highlightInBackground() async {
    parsing = true;
    try {
      while (mounted) {
        final input = request!;
        if (input.code.length < _backgroundThreshold || input.language.isEmpty) {
          return;
        }
        final cached = _readCachedHighlight(input);
        if (cached != null) {
          if (cached.length == paragraphs.length) {
            setState(() => paragraphs = List<TextSpan>.of(cached));
          }
          return;
        }
        final revision = generation;
        final result = await compute(
          _highlight,
          input,
          debugLabel: 'code highlighting',
        );
        if (result != null) {
          _writeCachedHighlight(input, result);
        }
        if (!mounted) return;
        if (revision != generation) continue;
        if (result == null || result.length != paragraphs.length) return;
        // Each new span tree needs shaping, even when only its colors change.
        var start = 0;
        while (start < result.length) {
          final end = widget.softWrap
              ? result.length
              : math.min(start + 2, result.length);
          setState(() => paragraphs.setRange(start, end, result, start));
          if (end == result.length) return;
          start = end;
          await WidgetsBinding.instance.endOfFrame;
          if (!mounted || revision != generation) break;
        }
      }
    } catch (_) {
      // Keep the plain text if the isolate cannot return its result.
    } finally {
      parsing = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    prepare((
      code: widget.code,
      language: widget.language?.trim().toLowerCase() ?? '',
      palette: AppPalette.of(context),
    ));
    if (widget.code.length >= _backgroundThreshold && !widget.softWrap) {
      return Column(
        key: widget.textKey,
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final chunk in paragraphs)
            // Keep the boundary newline selectable without adding an empty row.
            Text.rich(
              chunk,
              style: widget.style,
              softWrap: false,
              maxLines: _paragraphLines,
            ),
        ],
      );
    }
    return Text.rich(
      paragraphs.length == 1
          ? paragraphs.first
          : TextSpan(children: List.of(paragraphs)),
      key: widget.textKey,
      style: widget.style,
      softWrap: widget.softWrap,
    );
  }
}
