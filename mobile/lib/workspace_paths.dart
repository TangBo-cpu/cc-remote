import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import 'noto_icon.dart';
import 'signal_console_theme.dart';

const workspacePathExtensions = <String>{
  'bat',
  'c',
  'cc',
  'cfg',
  'cmd',
  'conf',
  'cpp',
  'cs',
  'css',
  'csv',
  'dart',
  'env',
  'fs',
  'gif',
  'go',
  'gradle',
  'graphql',
  'h',
  'hpp',
  'htm',
  'html',
  'ini',
  'java',
  'jpeg',
  'jpg',
  'js',
  'json',
  'jsx',
  'kt',
  'kts',
  'less',
  'lock',
  'm',
  'markdown',
  'md',
  'mjs',
  'mm',
  'php',
  'plist',
  'png',
  'properties',
  'proto',
  'ps1',
  'py',
  'rb',
  'rs',
  'scss',
  'sh',
  'sql',
  'svg',
  'svelte',
  'swift',
  'toml',
  'ts',
  'tsx',
  'txt',
  'vue',
  'webp',
  'xml',
  'yaml',
  'yml',
  'zsh',
};

const workspacePathBasenames = <String>{
  'changelog',
  'copying',
  'dockerfile',
  'gemfile',
  'justfile',
  'license',
  'makefile',
  'procfile',
  'rakefile',
};

const _hostTlds = <String>{
  'ai',
  'app',
  'cc',
  'cn',
  'co',
  'com',
  'dev',
  'edu',
  'gov',
  'info',
  'io',
  'me',
  'net',
  'org',
  'tv',
  'uk',
  'us',
  'xyz',
};

final _workspacePathCandidate = RegExp(
  r'[A-Za-z]:[\\/][^\s`<>|]+'
  r'|(?:\.{1,2}[\\/])?(?:[\w.+\-]+[\\/])+[\w.+\-]+'
  r'|[\w.\-]+\.[A-Za-z][A-Za-z0-9]{0,7}'
  r'|\.[\w.\-]+',
);

final _leadingPathPunctuation = RegExp('^[\\s`\'"(\\[{<]+');
final _trailingPathPunctuation = RegExp('[`\'",.;:)\\]}>\\s]+\$');
final _trailingSlashes = RegExp(r'/+$');
final _windowsDrivePrefix = RegExp(r'^[A-Za-z]:/');
final _dotNameLetter = RegExp(r'[A-Za-z_]');

@immutable
class WorkspacePathMatch {
  const WorkspacePathMatch({
    required this.start,
    required this.end,
    required this.path,
  });

  final int start;
  final int end;
  final String path;
}

@immutable
class WorkspaceChangeEcho {
  const WorkspaceChangeEcho({
    required this.changeCount,
    required this.paths,
    this.branch,
  });

  final int changeCount;
  final List<String> paths;
  final String? branch;

  String get label => '已修改 $changeCount 个文件';

  String get caption => '看 diff · 仅桌面工作区';

  String? get focusPath => paths.length == 1 ? paths.first : null;
}

bool workspaceEchoShouldClear({
  required String? currentSessionId,
  required String? nextSessionId,
  String? currentWorkspaceDir,
  String? nextWorkspaceDir,
}) {
  if (currentSessionId != null && currentSessionId != nextSessionId) {
    return true;
  }
  if (currentWorkspaceDir != null &&
      currentWorkspaceDir.isNotEmpty &&
      nextWorkspaceDir != null &&
      nextWorkspaceDir.isNotEmpty &&
      currentWorkspaceDir != nextWorkspaceDir) {
    return true;
  }
  return false;
}

class WorkspacePortal extends InheritedWidget {
  const WorkspacePortal({
    super.key,
    required this.onOpenPath,
    this.workspaceDir,
    required super.child,
  });

  final ValueChanged<String>? onOpenPath;
  final String? workspaceDir;

  static WorkspacePortal? of(BuildContext context) {
    return context.getInheritedWidgetOfExactType<WorkspacePortal>();
  }

  static void openPath(BuildContext context, String path) {
    final portal = of(context);
    final resolved = normalizeWorkspacePath(
      path,
      workspaceDir: portal?.workspaceDir,
    );
    if (resolved == null || portal?.onOpenPath == null) return;
    portal!.onOpenPath!(resolved);
  }

  @override
  bool updateShouldNotify(WorkspacePortal oldWidget) {
    return onOpenPath != oldWidget.onOpenPath ||
        workspaceDir != oldWidget.workspaceDir;
  }
}

String? _normalizeWorkspaceRootLower(String? workspaceDir) {
  final root = workspaceDir
      ?.trim()
      .replaceAll(r'\', '/')
      .replaceFirst(_trailingSlashes, '');
  if (root == null || root.isEmpty) return null;
  return '${root.toLowerCase()}/';
}

String? normalizeWorkspacePath(
  String raw, {
  String? workspaceDir,
  String? normalizedRootPrefixLower,
}) {
  var path = raw.trim();
  if (path.length < 2 || path.length > 240) return null;
  if (path.contains(r'\')) path = path.replaceAll(r'\', '/');
  path = path.replaceFirst(_leadingPathPunctuation, '');
  path = path.replaceFirst(_trailingPathPunctuation, '');
  if (path.startsWith('./')) path = path.substring(2);
  final lower = path.toLowerCase();
  if (lower.contains('://') ||
      lower.startsWith('package:') ||
      lower.startsWith('mailto:') ||
      lower.startsWith('tel:')) {
    return null;
  }
  final rootPrefix =
      normalizedRootPrefixLower ?? _normalizeWorkspaceRootLower(workspaceDir);
  if (rootPrefix != null && lower.startsWith(rootPrefix)) {
    path = path.substring(rootPrefix.length);
  }
  if (_windowsDrivePrefix.hasMatch(path) || path.startsWith('/')) {
    return null;
  }
  if (path.startsWith('../') || path.contains('/../')) return null;
  final segments = path.split('/');
  if (segments.any((part) => part.isEmpty || part == '.' || part == '..')) {
    return null;
  }
  if (_looksLikeHostSegment(segments.first)) return null;
  if (path.isEmpty) return null;
  return path;
}

bool looksLikeNormalizedWorkspacePath(String path) {
  if (path.isEmpty || path.contains('://')) return false;
  final name = path.split('/').last;
  if (name.isEmpty || name == '.' || name == '..') return false;
  if (name.startsWith('.') && _dotNameLetter.hasMatch(name)) return true;
  final dot = name.lastIndexOf('.');
  if (dot > 0 && dot < name.length - 1) {
    final ext = name.substring(dot + 1).toLowerCase();
    if (workspacePathExtensions.contains(ext)) return true;
  }
  return workspacePathBasenames.contains(name.toLowerCase());
}

bool looksLikeWorkspacePath(String raw, {String? workspaceDir}) {
  final path = normalizeWorkspacePath(raw, workspaceDir: workspaceDir);
  return path != null && looksLikeNormalizedWorkspacePath(path);
}

List<WorkspacePathMatch> findWorkspacePaths(
  String text, {
  String? workspaceDir,
}) {
  final matches = <WorkspacePathMatch>[];
  final rootPrefixLower = _normalizeWorkspaceRootLower(workspaceDir);
  for (final match in _workspacePathCandidate.allMatches(text)) {
    if (_hasRejectedPathContext(text, match.start)) continue;
    final path = normalizeWorkspacePath(
      match.group(0)!,
      normalizedRootPrefixLower: rootPrefixLower,
    );
    if (path == null || !looksLikeNormalizedWorkspacePath(path)) continue;
    matches.add(
      WorkspacePathMatch(start: match.start, end: match.end, path: path),
    );
  }
  return matches;
}

List<String> extractWorkspacePaths(String text, {String? workspaceDir}) {
  final seen = <String>{};
  return [
    for (final match in findWorkspacePaths(text, workspaceDir: workspaceDir))
      if (seen.add(match.path)) match.path,
  ];
}

bool isSingleWorkspacePath(String text, {String? workspaceDir}) {
  final trimmed = text.trim();
  final normalized = normalizeWorkspacePath(
    trimmed,
    workspaceDir: workspaceDir,
  );
  if (normalized == null) return false;
  final paths = extractWorkspacePaths(trimmed, workspaceDir: workspaceDir);
  return paths.length == 1 && paths.first == normalized;
}

bool _looksLikeHostSegment(String segment) {
  final lower = segment.toLowerCase();
  if (lower.startsWith('www.')) return true;
  final dot = lower.lastIndexOf('.');
  if (dot <= 0 || dot >= lower.length - 1) return false;
  return _hostTlds.contains(lower.substring(dot + 1));
}

bool _isAsciiAlpha(int c) =>
    (c >= 65 && c <= 90) || (c >= 97 && c <= 122);

bool _isSchemeChar(int c) =>
    _isAsciiAlpha(c) ||
    (c >= 48 && c <= 57) ||
    c == 43 || // '+'
    c == 45 || // '-'
    c == 46; // '.'

bool _isRejectedPathPrevCodeUnit(int c) =>
    _isAsciiAlpha(c) ||
    (c >= 48 && c <= 57) ||
    c == 95 || // '_'
    c == 46 || // '.'
    c == 47 || // '/'
    c == 92 || // '\'
    c == 43 || // '+'
    c == 45; // '-'

bool _hasRejectedPathContext(String text, int start) {
  if (start <= 0) return false;
  final prev = text.codeUnitAt(start - 1);
  if (_isRejectedPathPrevCodeUnit(prev)) return true;
  if (prev != 58) return false; // ':'
  // Walk backward across scheme chars [a-zA-Z0-9+.-] in O(scheme_len) without allocating.
  var i = start - 2;
  if (i < 0 || !_isSchemeChar(text.codeUnitAt(i))) return false;
  while (i > 0 && _isSchemeChar(text.codeUnitAt(i - 1))) {
    i--;
  }
  return _isAsciiAlpha(text.codeUnitAt(i));
}

TextSpan workspacePathInlineSpan(
  String text, {
  TextStyle? style,
  String? workspaceDir,
  List<WorkspacePathMatch>? matches,
  ValueChanged<String>? onOpenPath,
  List<TapGestureRecognizer>? recognizers,
  Color linkColor = AppColors.link,
}) {
  final resolvedMatches =
      matches ?? findWorkspacePaths(text, workspaceDir: workspaceDir);
  final base = style ?? const TextStyle();
  if (onOpenPath == null || resolvedMatches.isEmpty) {
    return TextSpan(text: text, style: base);
  }
  final spans = <InlineSpan>[];
  var cursor = 0;
  for (final match in resolvedMatches) {
    if (match.start < cursor) continue;
    if (match.start > cursor) {
      spans.add(TextSpan(text: text.substring(cursor, match.start)));
    }
    final label = text.substring(match.start, match.end);
    final pathStyle = base.copyWith(
      color: linkColor,
      fontWeight: FontWeight.w500,
      decoration: TextDecoration.combine([
        if (base.decoration != null) base.decoration!,
        TextDecoration.underline,
      ]),
      decorationThickness: 1,
    );
    if (label.length > 20) {
      // Long paths must share the parent RichText line metrics; a wrapping
      // Text inside a WidgetSpan can paint over the next paragraph line.
      final tapRecognizers = recognizers;
      final recognizer = tapRecognizers == null
          ? null
          : (TapGestureRecognizer()..onTap = () => onOpenPath(match.path));
      if (recognizer != null) {
        tapRecognizers!.add(recognizer);
      }
      spans.add(
        TextSpan(text: label, style: pathStyle, recognizer: recognizer),
      );
    } else {
      spans.add(
        WidgetSpan(
          alignment: PlaceholderAlignment.baseline,
          baseline: TextBaseline.alphabetic,
          child: MouseRegion(
            cursor: SystemMouseCursors.click,
            child: GestureDetector(
              onTap: () => onOpenPath(match.path),
              child: Text(label, style: pathStyle),
            ),
          ),
        ),
      );
    }
    cursor = match.end;
  }
  if (cursor < text.length) {
    spans.add(TextSpan(text: text.substring(cursor)));
  }
  return TextSpan(style: base, children: spans);
}

class WorkspacePathText extends StatefulWidget {
  const WorkspacePathText(
    this.text, {
    super.key,
    this.style,
    this.maxLines,
    this.overflow,
    this.selectable = false,
  });

  final String text;
  final TextStyle? style;
  final int? maxLines;
  final TextOverflow? overflow;
  final bool selectable;

  @override
  State<WorkspacePathText> createState() => _WorkspacePathTextState();
}

class _WorkspacePathTextState extends State<WorkspacePathText> {
  final recognizers = <TapGestureRecognizer>[];
  (String, TextStyle?, String?, bool, Color)? _spanKey;
  TextSpan? _cachedSpan;

  void _clearRecognizers() {
    for (final recognizer in recognizers) {
      recognizer.dispose();
    }
    recognizers.clear();
  }

  @override
  void dispose() {
    _clearRecognizers();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final portal = WorkspacePortal.of(context);
    final linkColor = AppPalette.of(context).link;
    final interactive = portal?.onOpenPath != null;
    final key = (
      widget.text,
      widget.style,
      portal?.workspaceDir,
      interactive,
      linkColor,
    );
    final TextSpan span;
    if (_cachedSpan != null && _spanKey == key) {
      span = _cachedSpan!;
    } else {
      _clearRecognizers();
      span = workspacePathInlineSpan(
        widget.text,
        style: widget.style,
        workspaceDir: portal?.workspaceDir,
        onOpenPath: interactive
            ? (path) => WorkspacePortal.openPath(context, path)
            : null,
        recognizers: recognizers,
        linkColor: linkColor,
      );
      _spanKey = key;
      _cachedSpan = span;
    }
    if (widget.selectable) {
      return SelectableText.rich(span, maxLines: widget.maxLines);
    }
    return Text.rich(
      span,
      maxLines: widget.maxLines,
      overflow: widget.overflow,
    );
  }
}

class WorkspacePathLink extends StatelessWidget {
  const WorkspacePathLink({super.key, required this.path, this.style});

  final String path;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) {
    final portal = WorkspacePortal.of(context);
    final enabled = portal?.onOpenPath != null;
    final label = Text(
      path,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style:
          (style ??
                  const TextStyle(
                    fontFamily: AppTypography.codeFontFamily,
                    fontFamilyFallback: AppTypography.codeFontFamilyFallback,
                    fontSize: 12,
                    height: 1.35,
                    fontWeight: FontWeight.w500,
                  ))
              .copyWith(
                color: enabled
                    ? AppPalette.of(context).link
                    : AppPalette.of(context).muted,
                decoration: enabled
                    ? TextDecoration.underline
                    : TextDecoration.none,
                decorationThickness: 1,
              ),
    );
    return Semantics(
      button: true,
      enabled: enabled,
      label: '打开工作区文件 $path',
      child: InkWell(
        onTap: enabled ? () => WorkspacePortal.openPath(context, path) : null,
        borderRadius: BorderRadius.circular(AppRadii.compact),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 32),
          child: Align(alignment: Alignment.centerLeft, child: label),
        ),
      ),
    );
  }
}

class WorkspaceChangeEchoChip extends StatefulWidget {
  const WorkspaceChangeEchoChip({
    super.key,
    required this.echo,
    required this.onTap,
  });

  final WorkspaceChangeEcho echo;
  final ValueChanged<String?> onTap;

  @override
  State<WorkspaceChangeEchoChip> createState() =>
      _WorkspaceChangeEchoChipState();
}

class _WorkspaceChangeEchoChipState extends State<WorkspaceChangeEchoChip> {
  bool expanded = false;

  @override
  void didUpdateWidget(WorkspaceChangeEchoChip oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.echo != widget.echo) expanded = false;
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final echo = widget.echo;
    final paths = expanded ? echo.paths : echo.paths.take(3);
    return Container(
      width: double.infinity,
      decoration: AppLiquidGlass.thin(
        context: context,
        borderRadius: BorderRadius.circular(AppRadii.surface),
      ),
      clipBehavior: Clip.antiAlias,
      child: Material(
        color: Colors.transparent,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              contentPadding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.sm,
              ),
              horizontalTitleGap: 8,
              minLeadingWidth: AppIconSizes.inline,
              minTileHeight: AppSizes.touchTarget,
              leading: SmartIcon(
                LucideIcons.gitCompare,
                size: AppIconSizes.inline,
                color: palette.accentStrong,
              ),
              title: Text(
                echo.label,
                style: TextStyle(
                  color: palette.ink,
                  fontSize: 13,
                  height: 1.25,
                  fontWeight: FontWeight.w700,
                ),
              ),
              subtitle: Text(
                echo.caption,
                style: TextStyle(
                  color: palette.muted,
                  fontSize: 11,
                  height: 1.25,
                ),
              ),
              trailing: Text(
                '查看变更',
                style: TextStyle(color: palette.ink, fontSize: 12),
              ),
              onTap: () => widget.onTap(null),
            ),
            Divider(height: 1, color: palette.line),
            for (final path in paths) _fileRow(context, path),
            if (echo.paths.length > 3)
              SizedBox(
                width: double.infinity,
                child: TextButton.icon(
                  onPressed: () => setState(() => expanded = !expanded),
                  icon: SmartIcon(
                    expanded ? LucideIcons.chevronUp : LucideIcons.chevronDown,
                    size: AppIconSizes.inline,
                    color: palette.muted,
                  ),
                  label: Text(
                    expanded ? '收起文件列表' : '展开其余 ${echo.paths.length - 3} 个文件',
                  ),
                  style: TextButton.styleFrom(foregroundColor: palette.muted),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _fileRow(BuildContext context, String path) {
    final palette = AppPalette.of(context);
    final separator = path.lastIndexOf('/');
    final name = path.substring(separator + 1);
    final directory = separator < 0 ? '工作区根目录' : path.substring(0, separator);
    return Tooltip(
      message: path,
      child: ListTile(
        key: ValueKey('workspace-change-file-$path'),
        contentPadding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm),
        dense: true,
        minTileHeight: AppSizes.touchTarget,
        title: Text(
          name,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            color: palette.ink,
            fontFamily: AppTypography.codeFontFamily,
            fontFamilyFallback: AppTypography.codeFontFamilyFallback,
            fontSize: 13,
            height: 1.25,
            fontWeight: FontWeight.w500,
          ),
        ),
        subtitle: Text(
          directory,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            color: palette.muted,
            fontFamily: AppTypography.codeFontFamily,
            fontFamilyFallback: AppTypography.codeFontFamilyFallback,
            fontSize: 11,
            height: 1.25,
          ),
        ),
        trailing: SmartIcon(
          LucideIcons.chevronRight,
          size: AppIconSizes.inline,
          color: palette.muted,
        ),
        onTap: () => widget.onTap(path),
      ),
    );
  }
}
