import 'dart:convert';

import 'package:cc_remote/attachments.dart';

import 'permission_mode.dart';

final _commandDescWhitespace = RegExp(r'\s+');
final _anthropicNamespacePrefix = RegExp(
  r'^(?:(?:global|us|eu|apac)\.)?anthropic\.',
  caseSensitive: false,
);
final _snapshotDateSuffix = RegExp(r'-(?:\d{4}-\d{2}-\d{2}|\d{8})$');
final _snapshotVersionSuffix = RegExp(
  r'-v\d+(?::\d+)?$',
  caseSensitive: false,
);
final _snapshotLatestSuffix = RegExp(r'-latest$', caseSensitive: false);
final _paramSizeToken = RegExp(r'^\d+[bm]$', caseSensitive: false);
final _claudeModelPattern = RegExp(
  r'^claude-([a-z]+)-(\d+)(?:-(\d+))?$',
  caseSensitive: false,
);
final _gptModelPattern = RegExp(
  r'^gpt-(\d+(?:\.\d+)?)(?:-([a-z0-9.]+(?:-[a-z0-9.]+)*))?$',
  caseSensitive: false,
);
final _gptOssPattern = RegExp(
  r'^gpt-oss(?:-([a-z0-9.]+))?$',
  caseSensitive: false,
);
final _codexMiniPattern = RegExp(
  r'^codex-([a-z0-9]+)$',
  caseSensitive: false,
);
final _oSeriesPattern = RegExp(
  r'^(o\d+)(?:-(pro|mini|high))?$',
  caseSensitive: false,
);

Map<String, dynamic> _asStringMap(Map raw) =>
    raw is Map<String, dynamic> ? raw : Map<String, dynamic>.from(raw);

enum CommandSource { builtin, skill, unknown }

class CommandCatalogEntry {
  const CommandCatalogEntry({
    required this.name,
    required this.source,
    this.description = '',
  });

  final String name;
  final CommandSource source;
  final String description;

  static Map<String, CommandCatalogEntry> fromWire(Object? raw) {
    if (raw is! List) return {};
    final entries = <String, CommandCatalogEntry>{};
    for (final item in raw) {
      if (item is! Map) continue;
      final name = item['name'];
      if (name is! String || name.trim().isEmpty) continue;
      final description = item['description'];
      entries[name] = CommandCatalogEntry(
        name: name,
        source: switch (item['source']) {
          'builtin' => CommandSource.builtin,
          'skill' => CommandSource.skill,
          _ => CommandSource.unknown,
        },
        description: description is String
            ? description.replaceAll(_commandDescWhitespace, ' ').trim()
            : '',
      );
    }
    return entries;
  }
}

class PairingPayload {
  const PairingPayload({
    required this.origin,
    required this.nonce,
    required this.deviceName,
    required this.expiresAt,
  });

  final Uri origin;
  final String nonce;
  final String deviceName;
  final DateTime expiresAt;

  static PairingPayload parse(String raw) {
    final data = jsonDecode(raw);
    if (data is! Map<String, dynamic>) {
      throw const FormatException('bad_pairing_payload');
    }
    if (data['type'] != 'cc-remote-pair' || data['version'] != 1) {
      throw const FormatException('bad_pairing_payload');
    }

    final origin = Uri.tryParse(data['origin'] as String? ?? '');
    final nonce = data['nonce'];
    final expiresAt = data['expiresAt'];
    if (origin == null ||
        !origin.hasScheme ||
        (origin.scheme != 'https' && origin.scheme != 'http') ||
        nonce is! String ||
        nonce.trim().isEmpty ||
        expiresAt is! int) {
      throw const FormatException('bad_pairing_payload');
    }
    if (expiresAt <= DateTime.now().millisecondsSinceEpoch) {
      throw const FormatException('expired_pairing_payload');
    }

    return PairingPayload(
      origin: origin,
      nonce: nonce.trim(),
      deviceName: data['deviceName'] as String? ?? 'Unknown PC',
      expiresAt: DateTime.fromMillisecondsSinceEpoch(expiresAt),
    );
  }
}

class SavedSession {
  const SavedSession({
    required this.origin,
    required this.token,
    required this.deviceName,
    this.deviceId,
    this.workspaceDir,
  });

  final Uri origin;
  final String token;
  final String deviceName;
  final String? deviceId;
  final String? workspaceDir;

  String get workspaceName {
    final dir = workspaceDir;
    if (dir == null || dir.isEmpty) return 'cc-remote';
    return dir.replaceAll(r'\', '/').split('/').last;
  }

  SavedSession copyWith({String? deviceName, String? workspaceDir}) {
    return SavedSession(
      origin: origin,
      token: token,
      deviceName: deviceName ?? this.deviceName,
      deviceId: deviceId,
      workspaceDir: workspaceDir ?? this.workspaceDir,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'origin': origin.toString(),
      'token': token,
      'deviceName': deviceName,
      if (deviceId != null) 'deviceId': deviceId,
      if (workspaceDir != null) 'workspaceDir': workspaceDir,
    };
  }

  static SavedSession fromJson(Map<String, dynamic> json) {
    final origin = Uri.parse(json['origin'] as String);
    return SavedSession(
      origin: origin,
      token: json['token'] as String,
      deviceName: json['deviceName'] as String? ?? 'Unknown PC',
      deviceId: json['deviceId'] as String?,
      workspaceDir: json['workspaceDir'] as String?,
    );
  }
}

class RemoteDevice {
  const RemoteDevice({
    required this.id,
    required this.name,
    required this.pairedAt,
    required this.current,
    this.lastSeen,
  });

  final String id;
  final String name;
  final int pairedAt;
  final int? lastSeen;
  final bool current;

  static RemoteDevice? tryParse(Map<String, dynamic> json) {
    final id = json['id'];
    final name = json['name'];
    if (id is! String || id.isEmpty || name is! String || name.isEmpty) {
      return null;
    }
    return RemoteDevice(
      id: id,
      name: name,
      pairedAt: json['pairedAt'] is int ? json['pairedAt'] as int : 0,
      lastSeen: json['lastSeen'] is int ? json['lastSeen'] as int : null,
      current: json['current'] == true,
    );
  }
}

class RemoteProjectCatalog {
  const RemoteProjectCatalog({
    required this.activeProjectId,
    required this.activeSessionId,
    required this.projects,
    required this.sessions,
  });

  final String activeProjectId;
  final String activeSessionId;
  final List<RemoteProjectSummary> projects;
  final List<RemoteSessionSummary> sessions;

  RemoteProjectSummary? get activeProject {
    for (final project in projects) {
      if (project.id == activeProjectId) return project;
    }
    return null;
  }

  static RemoteProjectCatalog? tryParse(Map<String, dynamic> json) {
    final activeProjectId = json['activeProjectId'];
    final activeSessionId = json['activeSessionId'];
    final rawProjects = json['projects'];
    final rawSessions = json['sessions'];
    if (activeProjectId is! String ||
        activeSessionId is! String ||
        rawProjects is! List ||
        rawSessions is! List) {
      return null;
    }
    return RemoteProjectCatalog(
      activeProjectId: activeProjectId,
      activeSessionId: activeSessionId,
      projects: rawProjects
          .whereType<Map>()
          .map((item) => RemoteProjectSummary.tryParse(_asStringMap(item)))
          .whereType<RemoteProjectSummary>()
          .toList(),
      sessions: rawSessions
          .whereType<Map>()
          .map((item) => RemoteSessionSummary.tryParse(_asStringMap(item)))
          .whereType<RemoteSessionSummary>()
          .toList(),
    );
  }
}

class RemoteProjectSummary {
  const RemoteProjectSummary({
    required this.id,
    required this.name,
    required this.path,
    required this.sessionCount,
    required this.running,
  });

  final String id;
  final String name;
  final String path;
  final int sessionCount;
  final bool running;

  static RemoteProjectSummary? tryParse(Map<String, dynamic> json) {
    final id = json['id'];
    final name = json['name'];
    final path = json['path'];
    if (id is! String || name is! String || path is! String) return null;
    return RemoteProjectSummary(
      id: id,
      name: name,
      path: path,
      sessionCount: (json['sessionCount'] as num?)?.toInt() ?? 0,
      running: json['running'] == true,
    );
  }
}

enum SessionEngine {
  claude('claude', 'CC'),
  codex('codex', 'Codex');

  const SessionEngine(this.wireName, this.label);

  final String wireName;
  final String label;

  String get displayName => switch (this) {
    SessionEngine.claude => 'Claude Code',
    SessionEngine.codex => 'Codex',
  };

  static SessionEngine fromWire(Object? value) {
    return values.firstWhere(
      (engine) => engine.wireName == value,
      orElse: () => SessionEngine.claude,
    );
  }
}

class RemoteSessionSummary {
  const RemoteSessionSummary({
    required this.id,
    required this.projectId,
    required this.title,
    required this.updatedAt,
    required this.running,
    required this.messageCount,
    this.model,
    this.engine = SessionEngine.claude,
    this.archived = false,
    this.pinned = false,
    this.preview,
    this.needsAttention = false,
  });

  final String id;
  final String projectId;
  final String title;
  final int updatedAt;
  final bool running;
  final int messageCount;
  final String? model;
  final SessionEngine engine;
  final bool archived;
  final bool pinned;
  final String? preview;
  final bool needsAttention;

  String get summary {
    final parts = <String>[];
    if (archived) parts.add('已归档');
    if (running) parts.add('运行中');
    if (model != null) parts.add(formatModelName(model!));
    parts.add('$messageCount 条消息');
    return parts.join(' · ');
  }

  static RemoteSessionSummary? tryParse(Map<String, dynamic> json) {
    final id = json['id'];
    final projectId = json['projectId'];
    final title = json['title'];
    if (id is! String || projectId is! String || title is! String) return null;
    return RemoteSessionSummary(
      id: id,
      projectId: projectId,
      title: title,
      updatedAt: (json['updatedAt'] as num?)?.toInt() ?? 0,
      running: json['running'] == true,
      messageCount: (json['messageCount'] as num?)?.toInt() ?? 0,
      model: json['model'] as String?,
      engine: SessionEngine.fromWire(json['engine']),
      archived: json['archived'] == true || json['archivedAt'] is num,
      pinned: json['pinned'] == true,
      preview: json['preview'] is String ? json['preview'] as String : null,
      needsAttention: json['needsAttention'] == true,
    );
  }
}

enum RemoteSessionSearchRole { title, user, assistant }

class RemoteSessionSearchResult {
  const RemoteSessionSearchResult({
    required this.sessionId,
    required this.projectId,
    required this.title,
    required this.updatedAt,
    required this.archived,
    required this.role,
    required this.messageIndex,
    required this.snippet,
    required this.matchStart,
    required this.matchEnd,
    required this.matchCount,
    this.engine = SessionEngine.claude,
  });

  final String sessionId;
  final String projectId;
  final String title;
  final int updatedAt;
  final bool archived;
  final RemoteSessionSearchRole role;
  final int messageIndex;
  final String snippet;
  final int matchStart;
  final int matchEnd;
  final int matchCount;
  final SessionEngine engine;

  String get roleLabel => switch (role) {
    RemoteSessionSearchRole.title => '会话标题',
    RemoteSessionSearchRole.user => '你的消息',
    RemoteSessionSearchRole.assistant => '${engine.label} 回复',
  };

  static RemoteSessionSearchResult? tryParse(Map<String, dynamic> json) {
    final sessionId = json['sessionId'];
    final projectId = json['projectId'];
    final title = json['title'];
    final snippet = json['snippet'];
    final role = switch (json['role']) {
      'title' => RemoteSessionSearchRole.title,
      'user' => RemoteSessionSearchRole.user,
      'assistant' => RemoteSessionSearchRole.assistant,
      _ => null,
    };
    if (sessionId is! String ||
        projectId is! String ||
        title is! String ||
        snippet is! String ||
        role == null) {
      return null;
    }
    final matchStart = (json['matchStart'] as num?)?.toInt() ?? 0;
    final matchEnd = (json['matchEnd'] as num?)?.toInt() ?? 0;
    if (matchStart < 0 || matchEnd < matchStart || matchEnd > snippet.length) {
      return null;
    }
    return RemoteSessionSearchResult(
      sessionId: sessionId,
      projectId: projectId,
      title: title,
      updatedAt: (json['updatedAt'] as num?)?.toInt() ?? 0,
      archived: json['archived'] == true,
      role: role,
      messageIndex: (json['messageIndex'] as num?)?.toInt() ?? -1,
      snippet: snippet,
      matchStart: matchStart,
      matchEnd: matchEnd,
      matchCount: (json['matchCount'] as num?)?.toInt() ?? 1,
      engine: SessionEngine.fromWire(json['engine']),
    );
  }
}

String formatModelName(String model) {
  final trimmed = model.trim();
  if (trimmed.isEmpty) return model;
  final formatted = _formatRecognizedModel(trimmed, compact: false);
  return formatted ?? trimmed;
}

/// Formats a compact, pure-text model label for the floating composer capsule.
/// Falls back to the engine name ('Codex' or 'Claude') when no model is set or reported yet.
String formatComposerModelLabel({
  required SessionEngine engine,
  String? modelName,
  String? selectedCodexModel,
  String? selectedClaudeLabel,
}) {
  if (engine == SessionEngine.codex) {
    final raw = (selectedCodexModel ?? modelName)?.trim();
    if (raw == null || raw.isEmpty) return 'Codex';
    final base = _stripModelNamespace(raw);
    return _formatRecognizedModel(base, compact: true) ?? base;
  }
  final explicit = selectedClaudeLabel?.trim();
  if (explicit != null && explicit.isNotEmpty) return explicit;
  final raw = modelName?.trim();
  if (raw == null || raw.isEmpty) return 'Claude';
  final base = _stripModelNamespace(raw);
  return _formatRecognizedModel(base, compact: true) ?? base;
}

String _stripModelNamespace(String raw) {
  final slashIndex = raw.lastIndexOf('/');
  final afterSlash = slashIndex >= 0 && slashIndex + 1 < raw.length
      ? raw.substring(slashIndex + 1)
      : raw;
  return afterSlash.replaceFirst(_anthropicNamespacePrefix, '');
}

String _stripModelSnapshotSuffix(String raw) {
  return raw
      .replaceFirst(_snapshotDateSuffix, '')
      .replaceFirst(_snapshotVersionSuffix, '')
      .replaceFirst(_snapshotLatestSuffix, '');
}

String _titleCaseToken(String token) {
  if (token.isEmpty) return token;
  final lower = token.toLowerCase();
  if (lower == 'gpt' || lower == 'oss') return lower.toUpperCase();
  if (_paramSizeToken.hasMatch(token)) {
    return token.toUpperCase();
  }
  return '${lower[0].toUpperCase()}${lower.substring(1)}';
}

String? _formatRecognizedModel(String input, {required bool compact}) {
  // Keep provider-qualified custom IDs intact in full-name surfaces.
  if (!compact && input.contains('/')) return null;

  final normalized = _stripModelSnapshotSuffix(_stripModelNamespace(input));

  // Claude 4 / 4.5 / 4.6 / 4.8 / 5 / 5.2 / 5.5 (Opus, Sonnet, Haiku, Fable, Mythos...)
  final claude = _claudeModelPattern.firstMatch(normalized);
  if (claude != null) {
    final family = _titleCaseToken(claude.group(1)!);
    final major = claude.group(2)!;
    final minor = claude.group(3);
    final version = minor == null ? major : '$major.$minor';
    return '$family $version';
  }

  // OpenAI GPT-6 planetary tiers (gpt-6.2-astra, gpt-6.2-sol, gpt-6.1-terra, gpt-6-luna)
  // and GPT-5 / GPT-4 / Codex variants (gpt-5.4, gpt-5.3-codex, gpt-5.1-codex-max, gpt-5-thinking).
  final gpt = _gptModelPattern.firstMatch(normalized);
  if (gpt != null) {
    final version = gpt.group(1)!;
    final rest = gpt.group(2);
    if (rest == null || rest.isEmpty) {
      return 'GPT-$version';
    }
    final tokens = rest
        .split('-')
        .where((token) => token.isNotEmpty)
        .toList(growable: false);
    if (tokens.isEmpty) return 'GPT-$version';
    if (!compact) {
      final formattedTokens = tokens.map(_titleCaseToken).join(' ');
      return 'GPT-$version $formattedTokens';
    }
    // Compact composer label drops the redundant "GPT-" prefix when a tier name follows.
    final nonCodex = tokens
        .where((token) => token.toLowerCase() != 'codex')
        .toList(growable: false);
    if (nonCodex.isEmpty) {
      return '$version Codex';
    }
    final primaryTier = _titleCaseToken(nonCodex.first);
    return '$version $primaryTier';
  }

  // OpenAI GPT-OSS open-weight models (e.g. gpt-oss-120b, gpt-oss-20b).
  final gptOss = _gptOssPattern.firstMatch(normalized);
  if (gptOss != null) {
    final size = gptOss.group(1);
    if (size == null) return compact ? 'OSS' : 'GPT-OSS';
    final formattedSize = _titleCaseToken(size);
    return compact ? 'OSS $formattedSize' : 'GPT-OSS $formattedSize';
  }

  // Legacy codex-mini(-latest).
  final codexMini = _codexMiniPattern.firstMatch(normalized);
  if (codexMini != null) {
    return 'Codex ${_titleCaseToken(codexMini.group(1)!)}';
  }

  // OpenAI o-series reasoning models (o3, o3-pro, o4-mini).
  final oSeries = _oSeriesPattern.firstMatch(normalized);
  if (oSeries != null) {
    final base = oSeries.group(1)!.toLowerCase();
    final tier = oSeries.group(2)?.toLowerCase();
    if (tier == null) return base;
    if (tier == 'mini') return '$base-mini';
    return '$base ${_titleCaseToken(tier)}';
  }

  return null;
}

class RemoteStatus {
  const RemoteStatus({
    required this.deviceName,
    required this.workspaceDir,
    required this.running,
    required this.hasSessionInfo,
    this.stopping = false,
    this.runId,
    this.startedAt,
    this.catalog,
    this.modelName,
    this.contextWindow,
    this.remainingContext,
  });

  final String? deviceName;
  final String? workspaceDir;
  final bool running;
  final bool hasSessionInfo;
  final bool stopping;
  final String? runId;
  final DateTime? startedAt;
  final RemoteProjectCatalog? catalog;
  final String? modelName;
  final int? contextWindow;
  final int? remainingContext;

  static RemoteStatus fromJson(Map<String, dynamic> json) {
    final rawSessionInfo = json['sessionInfo'];
    final sessionInfo = rawSessionInfo is Map<String, dynamic>
        ? rawSessionInfo
        : const <String, dynamic>{};
    return RemoteStatus(
      deviceName: json['deviceName'] as String?,
      workspaceDir: json['workspaceDir'] as String?,
      running: json['running'] == true,
      hasSessionInfo: rawSessionInfo is Map<String, dynamic>,
      stopping: json['stopping'] == true,
      runId: json['runId'] as String?,
      startedAt: _dateTimeFromMilliseconds(json['startedAt']),
      catalog: json['catalog'] is Map<String, dynamic>
          ? RemoteProjectCatalog.tryParse(
              json['catalog'] as Map<String, dynamic>,
            )
          : null,
      modelName: sessionInfo['model'] as String?,
      contextWindow: (sessionInfo['contextWindow'] as num?)?.toInt(),
      remainingContext: (sessionInfo['remainingTokens'] as num?)?.toInt(),
    );
  }
}

class RemoteActivity {
  const RemoteActivity({
    required this.id,
    required this.kind,
    required this.state,
    this.toolName,
    this.detail,
    this.durationMs,
    this.numTurns,
    this.permissionDenials,
  });

  final String id;
  final ActivityKind kind;
  final ActivityState state;
  final String? toolName;
  final String? detail;
  final int? durationMs;
  final int? numTurns;
  final int? permissionDenials;

  static RemoteActivity? tryParse(Map<String, dynamic> json) {
    final id = json['id'];
    final kind = switch (json['kind']) {
      'thinking' => ActivityKind.thinking,
      'tool' => ActivityKind.tool,
      'summary' => ActivityKind.summary,
      _ => null,
    };
    final state = switch (json['state']) {
      'running' => ActivityState.running,
      'done' => ActivityState.done,
      'error' => ActivityState.error,
      'stopped' => ActivityState.stopped,
      _ => null,
    };
    if (id is! String || kind == null || state == null) return null;
    return RemoteActivity(
      id: id,
      kind: kind,
      state: state,
      toolName: json['toolName'] as String?,
      detail: json['detail'] as String?,
      durationMs: (json['durationMs'] as num?)?.toInt(),
      numTurns: (json['numTurns'] as num?)?.toInt(),
      permissionDenials: (json['permissionDenials'] as num?)?.toInt(),
    );
  }
}

class RemotePermissionRequest {
  const RemotePermissionRequest({
    required this.requestId,
    required this.toolName,
    this.detail,
    this.title,
    this.displayName,
    this.description,
    this.decisionReason,
  });

  final String requestId;
  final String toolName;
  final String? detail;
  final String? title;
  final String? displayName;
  final String? description;
  final String? decisionReason;

  static RemotePermissionRequest? tryParse(Map<String, dynamic> json) {
    final requestId = json['requestId'];
    final toolName = json['toolName'];
    if (requestId is! String || toolName is! String) return null;
    return RemotePermissionRequest(
      requestId: requestId,
      toolName: toolName,
      detail: json['detail'] as String?,
      title: json['title'] as String?,
      displayName: json['displayName'] as String?,
      description: json['description'] as String?,
      decisionReason: json['decisionReason'] as String?,
    );
  }
}

class RemoteTranscriptSnapshot {
  const RemoteTranscriptSnapshot({
    required this.revision,
    required this.running,
    required this.messages,
    required this.permissionMode,
    required this.pendingPermissions,
    this.codexSandboxMode = CodexSandboxMode.dangerFullAccess,
    this.stopping = false,
    this.runId,
    this.startedAt,
    this.modelName,
    this.contextWindow,
    this.remainingContext,
    this.messageStart = 0,
    this.totalMessages = 0,
    this.olderCursor,
    this.windowToken,
  });

  final int revision;
  final bool running;
  final List<TranscriptMessage> messages;
  final PermissionMode permissionMode;
  final List<RemotePermissionRequest> pendingPermissions;
  final CodexSandboxMode codexSandboxMode;
  final bool stopping;
  final String? runId;
  final DateTime? startedAt;
  final String? modelName;
  final int? contextWindow;
  final int? remainingContext;

  final int messageStart;
  final int totalMessages;
  final String? olderCursor;
  final String? windowToken;

  RemoteTranscriptSnapshot withMessages(
    List<TranscriptMessage> messages, {
    int? start,
    String? before,
    bool preserveToken = false,
  }) => RemoteTranscriptSnapshot(
    revision: revision,
    running: running,
    messages: messages,
    permissionMode: permissionMode,
    pendingPermissions: pendingPermissions,
    codexSandboxMode: codexSandboxMode,
    stopping: stopping,
    runId: runId,
    startedAt: startedAt,
    modelName: modelName,
    contextWindow: contextWindow,
    remainingContext: remainingContext,
    messageStart: start ?? messageStart,
    totalMessages: totalMessages > (start ?? messageStart) + messages.length
        ? totalMessages
        : (start ?? messageStart) + messages.length,
    olderCursor: start == null ? olderCursor : before,
    windowToken:
        preserveToken ||
            (messages.length == this.messages.length &&
                messages.asMap().entries.every(
                  (entry) => identical(entry.value, this.messages[entry.key]),
                ))
        ? windowToken
        : null,
  );

  RemoteTranscriptSnapshot retainEarlier(RemoteTranscriptSnapshot? previous) {
    if (previous == null ||
        windowToken == null ||
        messages.isEmpty ||
        previous.messageStart > messageStart ||
        previous.totalMessages > totalMessages) {
      return this;
    }
    final prefixLength = messageStart - previous.messageStart;
    if (prefixLength >= previous.messages.length) return this;
    final anchor = previous.messages[prefixLength];
    final first = messages.first;
    final sameAnchor = first.messageId != null
        ? first.messageId == anchor.messageId
        : first.activityId != null
        ? first.activityId == anchor.activityId
        : jsonEncode(first.toJson()) == jsonEncode(anchor.toJson());
    if (!sameAnchor) return this;
    return withMessages(
      [...previous.messages.take(prefixLength), ...messages],
      start: previous.messageStart,
      before: previous.olderCursor,
      preserveToken: true,
    );
  }

  RemoteTranscriptSnapshot? prepend(RemoteTranscriptSnapshot older) {
    if (older.messageStart + older.messages.length != messageStart) return null;
    return withMessages(
      [...older.messages, ...messages],
      start: older.messageStart,
      before: older.olderCursor,
      preserveToken: true,
    );
  }

  static RemoteTranscriptSnapshot? tryParse(
    Map<String, dynamic> json, {
    List<TranscriptMessage>? cachedMessages,
  }) {
    if (json['version'] != 1 || json['revision'] is! num) return null;
    final rawMessages = cachedMessages == null ? json['messages'] : null;
    if (cachedMessages == null && rawMessages is! List) return null;
    final messageCount =
        cachedMessages?.length ?? (rawMessages as List).length;
    final history = json['history'];
    if (history != null &&
        (history is! Map ||
            history['start'] is! int ||
            history['total'] is! int ||
            history['start'] < 0 ||
            history['start'] + messageCount > history['total'] ||
            history['token'] is! String ||
            (history['before'] != null && history['before'] is! String))) {
      return null;
    }
    final rawSessionInfo = json['sessionInfo'];
    final sessionInfo = rawSessionInfo is Map<String, dynamic>
        ? rawSessionInfo
        : const <String, dynamic>{};
    try {
      return RemoteTranscriptSnapshot(
        revision: (json['revision'] as num).toInt(),
        running: json['running'] == true,
        messages:
            cachedMessages ??
            (rawMessages as List)
                .map(
                  (message) =>
                      TranscriptMessage.fromJson(_asStringMap(message as Map)),
                )
                .toList(),
        permissionMode: PermissionMode.fromWire(json['permissionMode']),
        codexSandboxMode: CodexSandboxMode.fromWire(json['sandboxMode']),
        stopping: json['stopping'] == true,
        runId: json['runId'] as String?,
        startedAt: _dateTimeFromMilliseconds(json['startedAt']),
        pendingPermissions: (json['pendingPermissions'] as List? ?? const [])
            .map(
              (item) =>
                  RemotePermissionRequest.tryParse(_asStringMap(item as Map)),
            )
            .whereType<RemotePermissionRequest>()
            .toList(),
        modelName: sessionInfo['model'] as String?,
        contextWindow: (sessionInfo['contextWindow'] as num?)?.toInt(),
        remainingContext: (sessionInfo['remainingTokens'] as num?)?.toInt(),
        messageStart: history?['start'] as int? ?? 0,
        totalMessages: history?['total'] as int? ?? messageCount,
        olderCursor: history?['before'] as String?,
        windowToken: history?['token'] as String?,
      );
    } catch (_) {
      return null;
    }
  }
}

bool shouldApplyRemoteTranscriptSnapshot({
  required RemoteTranscriptSnapshot snapshot,
  required int currentRevision,
  required bool hasLocalMessages,
}) {
  if (snapshot.revision < currentRevision) return false;
  return snapshot.revision != 0 || !hasLocalMessages;
}

DateTime? _dateTimeFromMilliseconds(Object? value) {
  if (value is! num) return null;
  return DateTime.fromMillisecondsSinceEpoch(value.toInt());
}

class TranscriptSnapshot {
  const TranscriptSnapshot({
    required this.messages,
    required this.running,
    this.sessionId,
    this.modelName,
    this.contextWindow,
    this.remainingContext,
  });

  static const schemaVersion = 1;
  final List<TranscriptMessage> messages;
  final bool running;
  final String? sessionId;
  final String? modelName;
  final int? contextWindow;
  final int? remainingContext;

  Map<String, dynamic> toJson() {
    return {
      'version': schemaVersion,
      'sessionId': sessionId,
      'running': running,
      'modelName': modelName,
      'contextWindow': contextWindow,
      'remainingContext': remainingContext,
      'messages': messages.map((message) => message.toJson()).toList(),
    };
  }

  static TranscriptSnapshot fromJson(Map<String, dynamic> json) {
    if (json['version'] != schemaVersion) {
      throw const FormatException('bad_transcript_snapshot');
    }
    final rawMessages = json['messages'];
    if (rawMessages is! List) {
      throw const FormatException('bad_transcript_snapshot');
    }
    return TranscriptSnapshot(
      sessionId: json['sessionId'] as String?,
      running: json['running'] == true,
      modelName: json['modelName'] as String?,
      contextWindow: (json['contextWindow'] as num?)?.toInt(),
      remainingContext: (json['remainingContext'] as num?)?.toInt(),
      messages: rawMessages
          .map(
            (message) =>
                TranscriptMessage.fromJson(message as Map<String, dynamic>),
          )
          .toList(),
    );
  }
}

class TranscriptMessage {
  const TranscriptMessage(
    this.role,
    this.text, {
    this.attachments = const [],
    this.messageId,
    this.phase,
    this.activityId,
    this.activityKind,
    this.activityState,
    this.activityTool,
    this.activityDetail,
    this.activityDurationMs,
  });

  factory TranscriptMessage.user(
    String text, {
    List<RemoteAttachment> attachments = const [],
  }) => TranscriptMessage(MessageRole.user, text, attachments: attachments);
  factory TranscriptMessage.assistant(
    String text, {
    String? messageId,
    String? phase,
  }) => TranscriptMessage(
    MessageRole.assistant,
    text,
    messageId: messageId,
    phase: phase,
  );
  factory TranscriptMessage.system(String text) =>
      TranscriptMessage(MessageRole.system, text);
  factory TranscriptMessage.activity(
    String text, {
    required String id,
    required ActivityKind kind,
    required ActivityState state,
    String? tool,
    String? detail,
    int? durationMs,
  }) => TranscriptMessage(
    MessageRole.activity,
    text,
    activityId: id,
    activityKind: kind,
    activityState: state,
    activityTool: tool,
    activityDetail: detail,
    activityDurationMs: durationMs,
  );

  final MessageRole role;
  final String text;
  final List<RemoteAttachment> attachments;
  final String? messageId;
  final String? phase;
  final String? activityId;
  final ActivityKind? activityKind;
  final ActivityState? activityState;
  final String? activityTool;
  final String? activityDetail;
  final int? activityDurationMs;

  Map<String, dynamic> toJson() {
    return {
      'role': role.name,
      'text': text,
      if (messageId != null) 'messageId': messageId,
      if (phase != null) 'phase': phase,
      if (attachments.isNotEmpty)
        'attachments': attachments
            .map((attachment) => attachment.toJson())
            .toList(),
      if (activityId != null) 'activityId': activityId,
      if (activityKind != null) 'activityKind': activityKind!.name,
      if (activityState != null) 'activityState': activityState!.name,
      if (activityTool != null) 'activityTool': activityTool,
      if (activityDetail != null) 'activityDetail': activityDetail,
      if (activityDurationMs != null) 'activityDurationMs': activityDurationMs,
    };
  }

  static TranscriptMessage fromJson(Map<String, dynamic> json) {
    final role = switch (json['role']) {
      'user' => MessageRole.user,
      'assistant' => MessageRole.assistant,
      'system' => MessageRole.system,
      'activity' => MessageRole.activity,
      _ => throw const FormatException('bad_transcript_message'),
    };
    final text = json['text'];
    if (text is! String) throw const FormatException('bad_transcript_message');
    final rawAttachments = json['attachments'];
    final attachments = rawAttachments is List
        ? rawAttachments
              .map(
                (attachment) =>
                    RemoteAttachment.fromJson(_asStringMap(attachment as Map)),
              )
              .toList()
        : const <RemoteAttachment>[];
    if (role != MessageRole.activity) {
      return TranscriptMessage(
        role,
        text,
        attachments: attachments,
        messageId: role == MessageRole.assistant && json['messageId'] is String
            ? json['messageId'] as String
            : null,
        phase: role == MessageRole.assistant
            ? assistantPhase(json['phase'])
            : null,
      );
    }

    final id = json['activityId'];
    final kind = switch (json['activityKind']) {
      'thinking' => ActivityKind.thinking,
      'tool' => ActivityKind.tool,
      'summary' => ActivityKind.summary,
      _ => null,
    };
    final state = switch (json['activityState']) {
      'running' => ActivityState.running,
      'done' => ActivityState.done,
      'error' => ActivityState.error,
      'stopped' => ActivityState.stopped,
      _ => null,
    };
    if (id is! String || kind == null || state == null) {
      throw const FormatException('bad_transcript_message');
    }
    return TranscriptMessage.activity(
      text,
      id: id,
      kind: kind,
      state: state,
      tool: json['activityTool'] as String?,
      detail: json['activityDetail'] as String?,
      durationMs: (json['activityDurationMs'] as num?)?.toInt(),
    );
  }
}

enum MessageRole { user, assistant, system, activity }

String? assistantPhase(Object? value) => switch (value) {
  'commentary' || 'partial_answer' || 'final_answer' => value as String,
  _ => null,
};

enum ActivityKind { thinking, tool, summary }

enum ActivityState { running, done, error, stopped }
