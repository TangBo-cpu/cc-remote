import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:device_info_plus/device_info_plus.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:phosphor_icons/phosphor_icons.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:image_picker/image_picker.dart';
import 'package:markdown/markdown.dart' as md;
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:url_launcher/url_launcher.dart';

import 'activity_disclosure.dart';
import 'assistant_citations.dart';
import 'assistant_visualizations.dart';
import 'attachments.dart';
import 'camera_permission.dart';
import 'chat_surfaces.dart';
import 'conversation_option_sheet.dart';
import 'codex_model_picker.dart';
import 'appearance_preference.dart';
import 'data/api_client.dart';
import 'data/peer_transport.dart';
import 'data/remote_image.dart';
import 'data/directory_api.dart';
import 'data/native_session_api.dart';
import 'data/permission_mode.dart';
import 'data/remote_models.dart';
import 'data/websocket_client.dart';
import 'directory_picker.dart';
import 'delivery_file_card.dart';
import 'pairing_code_form.dart';
import 'native_session_picker.dart';
import 'effort_gauge.dart';
import 'effort_preference.dart';
import 'failure_log.dart';
import 'model_preference.dart';
import 'morph_icon.dart';
import 'noto_icon.dart';
import 'notification_service.dart';
import 'reading_font_size.dart';
import 'rolling_number.dart';
import 'message_markdown.dart';
import 'message_code.dart';
import 'segmented_pill_control.dart';
import 'signal_console_theme.dart';
import 'workspace_drawer.dart';
import 'workspace_paths.dart';
import 'session_interaction.dart';
import 'session_memory.dart';
import 'session_overflow_menu.dart';
import 'thinking_block.dart';
import 'tick_rail.dart';
import 'tool_activity_detail.dart';
import 'transcript_motion.dart';
import 'window_adaptive.dart';
import 'wallpaper_background.dart';
import 'wallpaper_preference.dart';
import 'wake_slider.dart';

export 'thinking_block.dart';

part 'device_manager.dart';
part 'session_navigator.dart';
part 'wallpaper_settings.dart';

typedef ChatSessionInfo = ({
  String? modelName,
  int? contextWindow,
  int? remainingContext,
});

void main() {
  const isPreview = bool.fromEnvironment('CC_REMOTE_PREVIEW');
  runApp(CcRemoteApp(enableCamera: !isPreview, demoMode: isPreview));
}

/// Keep a healthy chat socket across app resume / picker returns.
/// Manual reconnect and offline recovery still force a new connection.
bool shouldPreserveLiveWebSocket({
  required bool forceReconnect,
  required bool wsReady,
  required bool remoteOffline,
  required bool hasChannel,
}) {
  return !forceReconnect && wsReady && !remoteOffline && hasChannel;
}

bool shouldForceReconnectAfterBackground({
  required Duration? backgroundDuration,
  required Duration livenessThreshold,
}) {
  return backgroundDuration != null && backgroundDuration >= livenessThreshold;
}

class CcRemoteApp extends StatefulWidget {
  const CcRemoteApp({
    super.key,
    this.enableCamera = true,
    this.demoMode = false,
    this.wsClient,
    this.apiClient,
    this.notificationService,
    this.notificationPreferenceStore,
    this.modelPreferenceStore,
    this.effortPreferenceStore,
    this.appearancePreferenceStore,
    this.wallpaperStore,
    this.readingFontSizePreferenceStore,
    this.cameraPermissionService,
  });

  final bool enableCamera;
  final bool demoMode;
  final RemoteWebSocketClient? wsClient;
  final RemoteApiClient? apiClient;
  final BackgroundNotificationService? notificationService;
  final NotificationPreferenceStore? notificationPreferenceStore;
  final ClaudeModelPreferenceStore? modelPreferenceStore;
  final ClaudeEffortPreferenceStore? effortPreferenceStore;
  final AppearancePreferenceStore? appearancePreferenceStore;
  final WallpaperStore? wallpaperStore;
  final ReadingFontSizePreferenceStore? readingFontSizePreferenceStore;
  final CameraPermissionService? cameraPermissionService;

  @override
  State<CcRemoteApp> createState() => _CcRemoteAppState();
}

class _CcRemoteAppState extends State<CcRemoteApp> {
  late final ThemeData _lightTheme = buildSignalConsoleTheme();
  late final ThemeData _darkTheme = buildSignalConsoleTheme(Brightness.dark);
  late final ReadingFontSizePreferenceStore readingFontSizePreferenceStore;
  final ValueNotifier<double> readingFontScale = ValueNotifier(
    kReadingFontScaleDefault,
  );
  int readingFontSizeRevision = 0;
  late final AppearanceController appearance;
  late final WallpaperController wallpaper;

  @override
  void initState() {
    super.initState();
    readingFontSizePreferenceStore =
        widget.readingFontSizePreferenceStore ??
        ReadingFontSizePreferenceStore();
    unawaited(initializeReadingFontSize());
    appearance = AppearanceController(
      widget.appearancePreferenceStore ?? AppearancePreferenceStore(),
    );
    unawaited(appearance.initialize());
    wallpaper = WallpaperController(widget.wallpaperStore ?? WallpaperStore());
    unawaited(wallpaper.initialize());
  }

  @override
  void dispose() {
    readingFontScale.dispose();
    appearance.dispose();
    wallpaper.dispose();
    super.dispose();
  }

  Future<void> initializeReadingFontSize() async {
    final revision = readingFontSizeRevision;
    final scale = await readingFontSizePreferenceStore.load();
    if (!mounted || revision != readingFontSizeRevision) return;
    readingFontScale.value = scale;
  }

  Future<void> setReadingFontScale(double scale, {bool persist = true}) async {
    final snapped = snapReadingFontScale(scale);
    readingFontSizeRevision += 1;
    readingFontScale.value = snapped;
    if (!persist) return;
    await readingFontSizePreferenceStore.save(snapped);
  }

  @override
  Widget build(BuildContext context) {
    return WallpaperScope(
      controller: wallpaper,
      child: AppearanceScope(
        controller: appearance,
        child: ListenableBuilder(
          listenable: appearance,
          builder: (context, _) => MaterialApp(
            title: 'CC Remote',
            debugShowCheckedModeBanner: false,
            theme: _lightTheme,
            darkTheme: _darkTheme,
            themeMode: appearance.value,
            themeAnimationDuration: Duration.zero,
            home: DemoShell(
              enableCamera: widget.enableCamera,
              demoMode: widget.demoMode,
              wsClient: widget.wsClient,
              apiClient: widget.apiClient,
              notificationService: widget.notificationService,
              notificationPreferenceStore: widget.notificationPreferenceStore,
              modelPreferenceStore: widget.modelPreferenceStore,
              effortPreferenceStore: widget.effortPreferenceStore,
              cameraPermissionService: widget.cameraPermissionService,
              readingFontScaleListenable: readingFontScale,
              onReadingFontScaleChanged: setReadingFontScale,
            ),
          ),
        ),
      ),
    );
  }
}

class DemoShell extends StatefulWidget {
  const DemoShell({
    super.key,
    required this.enableCamera,
    required this.demoMode,
    this.wsClient,
    this.apiClient,
    this.notificationService,
    this.notificationPreferenceStore,
    this.modelPreferenceStore,
    this.effortPreferenceStore,
    this.cameraPermissionService,
    ValueListenable<double>? readingFontScaleListenable,
    Future<void> Function(double scale, {bool persist})?
    onReadingFontScaleChanged,
  }) : readingFontScaleListenable =
           readingFontScaleListenable ??
           const _StaticReadingFontScaleListenable(kReadingFontScaleDefault),
       onReadingFontScaleChanged =
           onReadingFontScaleChanged ?? _noopReadingFontScaleChanged;

  final bool enableCamera;
  final bool demoMode;
  final RemoteWebSocketClient? wsClient;
  final RemoteApiClient? apiClient;
  final BackgroundNotificationService? notificationService;
  final NotificationPreferenceStore? notificationPreferenceStore;
  final ClaudeModelPreferenceStore? modelPreferenceStore;
  final ClaudeEffortPreferenceStore? effortPreferenceStore;
  final CameraPermissionService? cameraPermissionService;
  final ValueListenable<double> readingFontScaleListenable;
  final Future<void> Function(double scale, {bool persist})
  onReadingFontScaleChanged;

  static Future<void> _noopReadingFontScaleChanged(
    double _, {
    bool persist = true,
  }) async {}

  @override
  State<DemoShell> createState() => _DemoShellState();
}

class TranscriptJumpRequest {
  const TranscriptJumpRequest({
    required this.generation,
    required this.sessionId,
    required this.messageIndex,
    required this.role,
    required this.snippet,
  });

  final int generation;
  final String sessionId;
  final int messageIndex;
  final RemoteSessionSearchRole role;
  final String snippet;
}

class _StaticReadingFontScaleListenable implements ValueListenable<double> {
  const _StaticReadingFontScaleListenable(this.value);

  @override
  final double value;

  @override
  void addListener(VoidCallback listener) {}

  @override
  void removeListener(VoidCallback listener) {}
}

class _DemoShellState extends State<DemoShell> with WidgetsBindingObserver {
  static const networkTimeout = Duration(seconds: 12);
  static const backgroundReconnectThreshold = Duration(seconds: 60);
  static const interruptedRunMessage = '上次任务可能仍在电脑端运行，请重连确认';
  static const disconnectedRunMessage = '连接已断开，正在等待电脑端状态';
  static const sessionScopedMessageTypes = <String>{
    'status',
    'prompt_accepted',
    'transcript_snapshot',
    'permission_request',
    'permission_resolved',
    'permission_expired',
    'text',
    'commands',
    'session_info',
    'activity',
    'done',
    'stopped',
    'error',
  };
  static const runScopedMessageTypes = <String>{
    'prompt_accepted',
    'text',
    'activity',
    'permission_request',
    'permission_resolved',
    'permission_expired',
    'done',
    'stopped',
    'error',
  };

  ShellRoute route = ShellRoute.boot;
  BootstrapPhase bootstrapPhase = BootstrapPhase.readingConnection;
  bool running = false;
  bool stopping = false;
  bool pairing = false;
  bool handlingQr = false;
  bool wsReady = false;
  bool remoteOffline = false;
  bool multiDeviceSupported = false;
  bool parallelCodexSupported = false;
  final ValueNotifier<int> devicesRevision = ValueNotifier(0);
  bool sessionRailVisible = true;
  RemoteConnectionSnapshot reconnectSnapshot =
      const RemoteConnectionSnapshot.idle();
  String? pausedQrRaw;
  String? pairError;
  final sessionInfo = ValueNotifier<ChatSessionInfo>((
    modelName: null,
    contextWindow: null,
    remainingContext: null,
  ));
  String? get modelName => sessionInfo.value.modelName;
  set modelName(String? value) => sessionInfo.value = (
    modelName: value,
    contextWindow: contextWindow,
    remainingContext: remainingContext,
  );
  int? get contextWindow => sessionInfo.value.contextWindow;
  set contextWindow(int? value) => sessionInfo.value = (
    modelName: modelName,
    contextWindow: value,
    remainingContext: remainingContext,
  );
  int? get remainingContext => sessionInfo.value.remainingContext;
  set remainingContext(int? value) => sessionInfo.value = (
    modelName: modelName,
    contextWindow: contextWindow,
    remainingContext: value,
  );
  void setSessionInfo({
    required String? modelName,
    required int? contextWindow,
    required int? remainingContext,
  }) {
    sessionInfo.value = (
      modelName: modelName,
      contextWindow: contextWindow,
      remainingContext: remainingContext,
    );
  }
  String? activeProjectId;
  String? activeSessionId;
  String? activeRunId;
  DateTime? runStartedAt;
  WorkspaceChangeEcho? workspaceChangeEcho;
  WorkspaceSnapshot? workspaceChangeBaseline;
  int workspaceEchoGeneration = 0;
  int remoteTranscriptRevision = 0;
  bool allowBypassPermissions = false;
  List<CodexSandboxMode> codexSandboxModes = CodexSandboxMode.supportedModes;
  bool notificationsEnabled = true;
  bool notificationsReady = false;
  bool currentRunFailed = false;
  bool uploadingAttachments = false;
  ClaudeModelPreference selectedModel = ClaudeModelPreference.followComputer;
  String? selectedCodexModel;
  CodexSpeedPreference selectedCodexSpeed = CodexSpeedPreference.followComputer;
  final codexModelPreferenceStore = CodexModelPreferenceStore();
  bool preparingPrompt = false;
  ClaudeEffortPreference selectedEffort = ClaudeEffortPreference.automatic;
  CodexSandboxMode selectedCodexSandboxMode = CodexSandboxMode.dangerFullAccess;
  CodexSandboxMode activeCodexSandboxMode = CodexSandboxMode.dangerFullAccess;
  PermissionMode selectedPermissionMode = PermissionMode.auto;
  PermissionMode activePermissionMode = PermissionMode.auto;
  SavedSession? session;
  late final RemoteWebSocketClient wsClient =
      widget.wsClient ?? RemoteWebSocketClient();
  final TokenStore tokenStore = TokenStore();
  final TranscriptStore transcriptStore = TranscriptStore();
  final SessionMemoryStore sessionMemoryStore = SessionMemoryStore();
  late final Future<void> sessionMemoryInitialization;
  bool restoringPromptDraft = false;
  late final RemoteApiClient apiClient = widget.apiClient ??
      RemoteApiClient(client: PeerHttpClient(() => wsClient.peerTransport));
  final TextEditingController promptController = TextEditingController();
  final AttachmentPicker attachmentPicker = AttachmentPicker();
  final List<TranscriptMessage> messages = [];
  final TranscriptMotion transcriptMotion = TranscriptMotion();
  final ValueNotifier<int> transcriptRevision = ValueNotifier(0);
  Timer? activityRefreshTimer;
  final ValueNotifier<bool> directoryBusy = ValueNotifier(false);
  final ValueNotifier<RemoteProjectCatalog?> sessionCatalog = ValueNotifier(
    null,
  );
  final List<AttachmentDraft> pendingAttachments = [];
  final List<String> commands = [];
  final Map<String, CommandCatalogEntry> commandEntries = {};
  bool commandsLoading = false;
  bool commandsFailed = false;
  String? commandsSessionId;
  int commandCatalogGeneration = 0;
  final List<RemoteProjectSummary> projects = [];
  final List<RemoteSessionSummary> remoteSessions = [];
  final List<RemotePermissionRequest> pendingPermissions = [];
  final Set<String> respondingPermissionIds = {};
  Future<void> lastTranscriptWrite = Future<void>.value();
  Future<void>? refreshConnectionInFlight;
  bool refreshConnectionForcesReconnect = false;
  int connectionRefreshGeneration = 0;
  bool _recoveringUnauthorizedSession = false;
  DateTime? appBackgroundedAt;
  // ponytail: batch stream paint/persist; tighten if first glyph feels late
  static const streamTextBatchInterval = Duration(milliseconds: 80);
  static const streamPersistInterval = Duration(milliseconds: 1500);
  String pendingAssistantText = '';
  String? pendingAssistantMessageId;
  String? pendingAssistantPhase;
  Timer? streamTextFlushTimer;
  Timer? streamPersistTimer;
  DateTime? lastStreamPersistAt;
  late final Future<void> modelPreferenceInitialization;
  int modelPreferenceRevision = 0;
  late final Future<void> effortPreferenceInitialization;
  int effortPreferenceRevision = 0;
  int transcriptJumpGeneration = 0;
  TranscriptJumpRequest? transcriptJumpRequest;
  late final BackgroundNotificationService notificationService;
  late final NotificationPreferenceStore notificationPreferenceStore;
  late final BackgroundNotificationController notificationController;
  late final ClaudeModelPreferenceStore modelPreferenceStore;
  late final ClaudeEffortPreferenceStore effortPreferenceStore;
  late final CameraPermissionService cameraPermissionService;
  String? pendingNotificationSessionId;
  final lastCodexQuestion = <String, (String, String)>{};
  QueuedPrompt? queuedPrompt;
  int peekGeneration = 0;
  String? viewingSessionId;
  String? peekTitle;
  List<TranscriptMessage> peekMessages = [];
  bool peekLoading = false;
  bool peekFailed = false;
  int liveMessageCountAtPeek = 0;
  String? selectingSessionId;
  String? expectedSelectionCatalogId;
  bool selectionCatalogReceived = false;
  int sessionSelectionGeneration = 0;
  Future<void> sessionSelectionOperation = Future<void>.value();
  Completer<void>? sessionSelectionAcknowledged;
  final historyReads = <(Uri, String, String)>{};
  final historyReadFailures = <(Uri, String, String)>{};
  final sessionTranscriptCache =
      <(Uri, String, String), ({
        int revision,
        List<TranscriptMessage> messages,
        RemoteTranscriptSnapshot? snapshot,
      })>{};

  bool get canAnimateLiveFeedback =>
      viewingSessionId == null &&
      (WidgetsBinding.instance.lifecycleState == null ||
          WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed);

  bool get runningBlocksSessionSwitch =>
      running &&
      (!parallelCodexSupported ||
          activeSessionEngine != SessionEngine.codex ||
          queuedPrompt != null);

  bool get directorySwitchBlocked =>
      runningBlocksSessionSwitch ||
      uploadingAttachments ||
      queuedPrompt != null ||
      pendingPermissions.isNotEmpty;

  Object? get ws => wsClient.channel;
  SessionEngine get activeSessionEngine {
    for (final item in remoteSessions) {
      if (item.id == activeSessionId) return item.engine;
    }
    return SessionEngine.claude;
  }

  @override
  void initState() {
    super.initState();
    notificationService =
        widget.notificationService ?? LocalBackgroundNotificationService();
    notificationPreferenceStore =
        widget.notificationPreferenceStore ?? NotificationPreferenceStore();
    modelPreferenceStore =
        widget.modelPreferenceStore ?? ClaudeModelPreferenceStore();
    effortPreferenceStore =
        widget.effortPreferenceStore ?? ClaudeEffortPreferenceStore();
    cameraPermissionService =
        widget.cameraPermissionService ?? const SystemCameraPermissionService();
    notificationController = BackgroundNotificationController(
      service: notificationService,
      lifecycleState:
          WidgetsBinding.instance.lifecycleState ?? AppLifecycleState.resumed,
    );
    WidgetsBinding.instance.addObserver(this);
    promptController.addListener(handlePromptChanged);
    sessionMemoryInitialization = sessionMemoryStore.load();
    unawaited(initializePermissions());
    modelPreferenceInitialization = initializeModelPreference();
    unawaited(modelPreferenceInitialization);
    effortPreferenceInitialization = initializeEffortPreference();
    unawaited(effortPreferenceInitialization);
    bootstrap();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    if (route == ShellRoute.chat) {
      flushStreamTextBatch();
      persistTranscriptSnapshotNow();
    }
    savePromptDraft();
    unawaited(sessionMemoryStore.flush());
    streamTextFlushTimer?.cancel();
    streamPersistTimer?.cancel();
    closeWs();
    apiClient.close();
    promptController.dispose();
    transcriptRevision.dispose();
    sessionInfo.dispose();
    devicesRevision.dispose();
    activityRefreshTimer?.cancel();
    directoryBusy.dispose();
    sessionCatalog.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) transcriptMotion.discardEntrances();
    notificationController.lifecycleState = state;

    if (state != AppLifecycleState.resumed) {
      if (state == AppLifecycleState.inactive ||
          state == AppLifecycleState.hidden ||
          state == AppLifecycleState.paused ||
          state == AppLifecycleState.detached) {
        appBackgroundedAt ??= DateTime.now();
        if (route == ShellRoute.chat) {
          flushStreamTextBatch();
          persistTranscriptSnapshotNow();
        }
        savePromptDraft();
        unawaited(sessionMemoryStore.flush());
      }
      return;
    }

    final backgroundDuration = appBackgroundedAt == null
        ? null
        : DateTime.now().difference(appBackgroundedAt!);
    appBackgroundedAt = null;
    final forceReconnect = shouldForceReconnectAfterBackground(
      backgroundDuration: backgroundDuration,
      livenessThreshold: backgroundReconnectThreshold,
    );

    unawaited(cancelNotifications());
    openPendingNotificationSession();
    // Preserve healthy sockets and handshakes already started by auto-recovery.
    unawaited(
      wsClient
          .ensureConnected(
            retryNow: true,
            probeTimeout: RemoteWebSocketClient.resumeProbeTimeout,
            reconnectNowOnProbeFailure: true,
          )
          .then((_) async {
            if (!mounted || wsClient.isAuthenticated) return;
            await refreshConnection(forceReconnect: forceReconnect);
          }),
    );
  }

  Future<void> initializeNotifications() async {
    final storedEnabled = await notificationPreferenceStore.load();
    notificationController.enabled = storedEnabled;
    if (widget.demoMode) {
      notificationsEnabled = storedEnabled;
      notificationsReady = true;
      return;
    }
    var enabled = storedEnabled;
    try {
      await notificationService.initialize(onTap: handleNotificationTap);
      if (enabled) {
        enabled = await notificationService.requestPermission();
        if (!enabled) await notificationPreferenceStore.save(false);
      }
    } catch (_) {
      enabled = false;
    }
    notificationController.enabled = enabled;
    if (!mounted) return;
    setState(() {
      notificationsEnabled = enabled;
      notificationsReady = true;
    });
  }

  Future<void> initializePermissions() async {
    await requestInitialCameraPermission();
    await initializeNotifications();
  }

  Future<void> cancelNotifications() async {
    if (widget.demoMode) return;
    try {
      await notificationService.cancelAll();
    } catch (_) {}
  }

  Future<bool> setNotificationsEnabled(bool enabled) async {
    var next = enabled;
    if (enabled && !widget.demoMode) {
      try {
        next = await notificationService.requestPermission();
      } catch (_) {
        next = false;
      }
    }
    notificationController.enabled = next;
    await notificationPreferenceStore.save(next);
    if (!next && !widget.demoMode) {
      try {
        await notificationService.cancelAll();
      } catch (_) {}
    }
    if (mounted) setState(() => notificationsEnabled = next);
    return next;
  }

  Future<void> initializeModelPreference() async {
    final revision = modelPreferenceRevision;
    final preference = await modelPreferenceStore.load();
    final codexPreference = await codexModelPreferenceStore.load();
    final codexSpeed = await codexModelPreferenceStore.loadSpeed();
    if (!mounted || revision != modelPreferenceRevision) return;
    setState(() {
      selectedModel = preference;
      selectedCodexModel = codexPreference;
      selectedCodexSpeed = codexSpeed;
    });
  }

  Future<void> setModelPreference(ClaudeModelPreference preference) async {
    modelPreferenceRevision += 1;
    await modelPreferenceStore.save(preference);
    if (mounted) setState(() => selectedModel = preference);
  }

  Future<void> openModelPicker(BuildContext context) async {
    await modelPreferenceInitialization;
    if (!context.mounted) return;
    if (activeSessionEngine == SessionEngine.codex) {
      final sessionId = activeSessionId;
      final next = await showCodexModelPicker(
        context,
        selected: selectedCodexModel,
        loadModels: loadCodexModels,
        speed: selectedCodexSpeed,
        onSpeedSelected: (speed) async {
          await codexModelPreferenceStore.saveSpeed(speed);
          if (mounted) setState(() => selectedCodexSpeed = speed);
        },
      );
      if (next == null || !context.mounted || activeSessionId != sessionId) {
        return;
      }
      try {
        await codexModelPreferenceStore.save(next);
        if (mounted) {
          setState(() => selectedCodexModel = normalizeCodexModel(next));
        }
      } catch (_) {
        if (!context.mounted) return;
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('模型设置保存失败，请重试')));
      }
      return;
    }
    final next = await showClaudeModelPicker(
      context,
      selected: selectedModel,
      currentModel: modelName,
    );
    if (next == null || next == selectedModel || !context.mounted) return;
    try {
      await setModelPreference(next);
    } catch (_) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('模型设置保存失败，请重试')));
    }
  }

  Future<List<CodexModelOption>> loadCodexModels() async {
    final saved = session;
    final sessionId = activeSessionId;
    if (saved == null || sessionId == null || widget.demoMode) {
      throw const FormatException('model_catalog_unavailable');
    }
    final response = await apiClient.get(
      saved.origin,
      '/api/models?sessionId=${Uri.encodeQueryComponent(sessionId)}',
      token: saved.token,
      timeout: const Duration(seconds: 35),
    );
    if (response.statusCode != 200 ||
        !mounted ||
        session?.origin != saved.origin ||
        session?.token != saved.token ||
        activeSessionId != sessionId) {
      throw const FormatException('model_catalog_unavailable');
    }
    final data = jsonDecode(response.body);
    if (data is! Map ||
        data['sessionId'] != sessionId ||
        data['engine'] != 'codex') {
      throw const FormatException('invalid_model_catalog');
    }
    return CodexModelOption.fromWire(data['models']);
  }

  void resetCommandCatalog() {
    commandCatalogGeneration++;
    commandsSessionId = null;
    commandsLoading = false;
    commandsFailed = false;
  }

  void savePromptDraft() {
    final sessionId = activeSessionId;
    if (sessionId == null || restoringPromptDraft || route != ShellRoute.chat) {
      return;
    }
    final memory = sessionMemoryStore.forSession(sessionId);
    final value = promptController.value.copyWith(composing: TextRange.empty);
    if (memory.draft == value) return;
    final cleared = memory.draft.text.isNotEmpty && value.text.isEmpty;
    memory.draft = value;
    if (cleared) {
      unawaited(sessionMemoryStore.flush());
    } else {
      sessionMemoryStore.scheduleSave();
    }
  }

  void changeActiveSession(String? sessionId) {
    if (activeSessionId == sessionId) return;
    final unassignedDraft = activeSessionId == null
        ? promptController.value.copyWith(composing: TextRange.empty)
        : null;
    savePromptDraft();
    activeSessionId = sessionId;
    if (sessionId != null && unassignedDraft?.text.isNotEmpty == true) {
      sessionMemoryStore.forSession(sessionId).draft = unassignedDraft!;
    }
    restoringPromptDraft = true;
    try {
      promptController.value = sessionId == null
          ? TextEditingValue.empty
          : sessionMemoryStore.forSession(sessionId).draft;
    } finally {
      restoringPromptDraft = false;
    }
    unawaited(sessionMemoryStore.flush());
  }

  void handlePromptChanged() {
    if (restoringPromptDraft) return;
    savePromptDraft();
    if (commandQuery(promptController.text) != null &&
        commandsSessionId != activeSessionId) {
      unawaited(refreshCommandCatalog());
    }
  }

  Future<void> refreshCommandCatalog() async {
    final saved = session;
    final sessionId = activeSessionId;
    if (saved == null || sessionId == null || widget.demoMode) return;
    final generation = ++commandCatalogGeneration;
    setState(() {
      commandsSessionId = sessionId;
      commandsLoading = true;
      commandsFailed = false;
    });
    try {
      final response = await apiClient.get(
        saved.origin,
        '/api/commands?sessionId=${Uri.encodeQueryComponent(sessionId)}',
        token: saved.token,
        timeout: const Duration(seconds: 35),
      );
      if (!mounted ||
          generation != commandCatalogGeneration ||
          session?.origin != saved.origin ||
          session?.token != saved.token ||
          activeSessionId != sessionId) {
        return;
      }
      if (response.statusCode != 200) {
        throw const FormatException('commands_unavailable');
      }
      final data = jsonDecode(response.body);
      if (data is! Map ||
          data['sessionId'] != sessionId ||
          data['engine'] != activeSessionEngine.wireName ||
          data['commands'] is! List) {
        throw const FormatException('invalid_command_catalog');
      }
      setState(() {
        commands
          ..clear()
          ..addAll((data['commands'] as List).whereType<String>());
        commandEntries
          ..clear()
          ..addAll(CommandCatalogEntry.fromWire(data['commandEntries']));
        commandsLoading = false;
      });
    } catch (_) {
      if (!mounted ||
          generation != commandCatalogGeneration ||
          session?.origin != saved.origin ||
          session?.token != saved.token ||
          activeSessionId != sessionId) {
        return;
      }
      setState(() {
        commandsLoading = false;
        commandsFailed = true;
      });
    }
  }

  Future<void> initializeEffortPreference() async {
    final revision = effortPreferenceRevision;
    final preference = await effortPreferenceStore.load();
    if (!mounted || revision != effortPreferenceRevision) return;
    setState(() => selectedEffort = preference);
  }

  Future<void> setEffortPreference(ClaudeEffortPreference preference) async {
    effortPreferenceRevision += 1;
    try {
      await effortPreferenceStore.save(preference);
      if (mounted) setState(() => selectedEffort = preference);
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('思考强度保存失败，请重试')));
    }
  }

  void resetSessionOnlyEffort() {
    if (selectedEffort != ClaudeEffortPreference.max) return;
    effortPreferenceRevision += 1;
    selectedEffort = ClaudeEffortPreference.automatic;
  }

  Future<void> requestInitialCameraPermission() async {
    if (!widget.enableCamera || widget.demoMode) return;
    try {
      if (await cameraPermissionService.shouldRequestOnLaunch()) {
        await cameraPermissionService.request();
      }
    } catch (_) {}
  }

  void handleNotificationTap(String? payload) {
    if (payload == null || !payload.startsWith('session:')) return;
    pendingNotificationSessionId = payload.substring('session:'.length);
    openPendingNotificationSession();
  }

  void openPendingNotificationSession() {
    final sessionId = pendingNotificationSessionId;
    if (sessionId == null || route != ShellRoute.chat) return;
    if (uploadingAttachments) return;
    // A notification tap can arrive before authentication and the catalog.
    if (sessionId != activeSessionId &&
        ((!wsReady && !running) || remoteSessions.isEmpty)) {
      return;
    }
    pendingNotificationSessionId = null;
    if (sessionId == activeSessionId) {
      if (viewingSessionId != null) {
        setState(clearSessionPeek);
      }
      return;
    }
    selectRemoteSession(sessionId);
  }

  void showBackgroundNotification({
    required String key,
    required String title,
    String? detail,
    RemoteSessionSummary? source,
  }) {
    if (!notificationsReady) return;
    final remoteSession = source ??
        remoteSessions.where((s) => s.id == activeSessionId).firstOrNull;
    final target = remoteSession?.id ?? activeSessionId;
    final projectId = remoteSession?.projectId ?? activeProjectId;
    final project = projects.where((p) => p.id == projectId).firstOrNull;
    unawaited(
      notificationController
          .notify(
            AppNotification(
              key: key,
              title: title,
              body: notificationBody(
                projectName:
                    project?.name ??
                    (target == activeSessionId ? session?.workspaceName : null),
                sessionTitle: remoteSession?.title,
                detail: detail,
              ),
              sessionId: target,
            ),
          )
          .catchError((_) {}),
    );
  }

  String? lastAssistantSnippet() {
    for (final message in messages.reversed) {
      if (message.role != MessageRole.assistant) continue;
      final text = message.text.replaceAll(RegExp(r'\s+'), ' ').trim();
      if (text.isEmpty) return null;
      return text.length <= 120 ? text : '${text.substring(0, 120)}…';
    }
    return null;
  }

  Future<void> persistTranscriptSnapshot() {
    final snapshot = TranscriptSnapshot(
      sessionId: activeSessionId,
      messages: List<TranscriptMessage>.of(messages),
      running: running,
      modelName: modelName,
      contextWindow: contextWindow,
      remainingContext: remainingContext,
    );
    return lastTranscriptWrite = transcriptStore
        .save(snapshot)
        .catchError((Object _) {});
  }

  void persistTranscriptSnapshotLater() {
    unawaited(persistTranscriptSnapshot());
  }

  Future<void> restoreTranscriptSnapshot() async {
    final snapshot = await transcriptStore.load();
    if (snapshot == null || !mounted) return;
    // Bootstrap no longer waits for this read, so a host snapshot can land
    // first; that state is authoritative and must not be overwritten.
    if (remoteTranscriptRevision > 0 ||
        (activeSessionId != null && activeSessionId != snapshot.sessionId)) {
      return;
    }
    setState(() {
      changeActiveSession(snapshot.sessionId);
      transcriptMotion.reset();
      messages
        ..clear()
        ..addAll(snapshot.messages);
      running = snapshot.running;
      stopping = false;
      setSessionInfo(
        modelName: snapshot.modelName,
        contextWindow: snapshot.contextWindow,
        remainingContext: snapshot.remainingContext,
      );
      if (snapshot.running &&
          !messages.any((message) => message.text == interruptedRunMessage)) {
        messages.add(TranscriptMessage.system(interruptedRunMessage));
      }
    });
    await persistTranscriptSnapshot();
  }

  Future<void> clearTranscriptStore() async {
    lastCodexQuestion.clear();
    pendingNotificationSessionId = null;
    clearStreamTextBatch(apply: false);
    streamPersistTimer?.cancel();
    streamPersistTimer = null;
    lastStreamPersistAt = null;
    restoringPromptDraft = true;
    try {
      promptController.clear();
    } finally {
      restoringPromptDraft = false;
    }
    await sessionMemoryStore.clear();
    await (lastTranscriptWrite = transcriptStore.clear().catchError(
      (Object _) {},
    ));
  }

  void removeInterruptedRunNotice() {
    messages.removeWhere(
      (message) =>
          message.role == MessageRole.system &&
          message.text == interruptedRunMessage,
    );
  }

  void removeDisconnectedRunNotice() {
    messages.removeWhere(
      (message) =>
          message.role == MessageRole.system &&
          message.text == disconnectedRunMessage,
    );
  }

  bool acceptWsMessage(Map<String, dynamic> decoded) {
    final type = decoded['type'];
    if (type is! String) return false;

    if (type == 'permission_capabilities') {
      final messageSessionId = decoded['sessionId'];
      if (messageSessionId is String &&
          activeSessionId != null &&
          messageSessionId != activeSessionId) {
        return false;
      }
    }

    if (sessionScopedMessageTypes.contains(type)) {
      final messageSessionId = decoded['sessionId'];
      if (messageSessionId is! String) return false;
      if (activeSessionId != null && messageSessionId != activeSessionId) {
        return false;
      }
    }

    if (!runScopedMessageTypes.contains(type)) return true;
    final messageRunId = decoded['runId'];
    if (messageRunId is! String) {
      return activeRunId == null;
    }
    if (activeRunId != null && messageRunId != activeRunId) return false;
    activeRunId ??= messageRunId;
    return true;
  }

  Future<void> refreshConnection({bool forceReconnect = true}) {
    final inFlight = refreshConnectionInFlight;
    if (inFlight != null) {
      if (!forceReconnect || refreshConnectionForcesReconnect) {
        return inFlight;
      }
      // An immediate retry request follows an in-flight soft refresh.
      late final Future<void> forced;
      forced = inFlight
          .then((_) {
            if (!mounted) return Future<void>.value();
            return _refreshConnection(forceReconnect: true);
          })
          .whenComplete(() {
            if (identical(refreshConnectionInFlight, forced)) {
              refreshConnectionInFlight = null;
              refreshConnectionForcesReconnect = false;
            }
          });
      refreshConnectionInFlight = forced;
      refreshConnectionForcesReconnect = true;
      return forced;
    }
    late final Future<void> operation;
    operation = _refreshConnection(forceReconnect: forceReconnect).whenComplete(
      () {
        if (identical(refreshConnectionInFlight, operation)) {
          refreshConnectionInFlight = null;
          refreshConnectionForcesReconnect = false;
        }
      },
    );
    refreshConnectionInFlight = operation;
    refreshConnectionForcesReconnect = forceReconnect;
    return operation;
  }

  Future<void> _refreshConnection({required bool forceReconnect}) async {
    final current = session;
    if (widget.demoMode || route != ShellRoute.chat || current == null) return;

    final generation = connectionRefreshGeneration;
    final keepLiveSocket = shouldPreserveLiveWebSocket(
      forceReconnect: false,
      wsReady: wsReady,
      remoteOffline: remoteOffline,
      hasChannel: wsClient.channel != null,
    );
    if (!keepLiveSocket) {
      setState(() {
        wsReady = false;
        remoteOffline = false;
      });
    }
    if (wsClient.isActive) {
      unawaited(wsClient.ensureConnected(retryNow: forceReconnect));
    } else {
      connectWs(current);
    }

    try {
      final status = await fetchStatus(current);
      if (!mounted ||
          session != current ||
          generation != connectionRefreshGeneration) {
        return;
      }
      final hasLiveSocket = wsClient.isAuthenticated;
      final restored = current.copyWith(
        deviceName: status.deviceName,
        workspaceDir: hasLiveSocket
            ? current.workspaceDir
            : status.workspaceDir,
      );
      final wasRunning = running;
      setState(() {
        session = restored;
        remoteOffline = false;
        // A delayed HTTP response must not overwrite newer WebSocket state.
        if (!hasLiveSocket) {
          running = status.running;
          stopping = status.running && status.stopping;
          activeRunId = status.running ? status.runId : null;
          runStartedAt = status.running ? status.startedAt : null;
          if (status.hasSessionInfo) {
            setSessionInfo(
              modelName: status.modelName,
              contextWindow: status.contextWindow,
              remainingContext: status.remainingContext,
            );
          }
          if (!status.running) removeInterruptedRunNotice();
          applyCatalog(status.catalog);
        }
      });
      persistTranscriptSnapshotLater();
      reconcileIdleRun(wasRunning);
    } catch (err) {
      if (!mounted ||
          session != current ||
          generation != connectionRefreshGeneration) {
        return;
      }
      if (err is UnauthorizedSession) {
        await recoverUnauthorizedSession();
        return;
      }
      if (wsClient.isAuthenticated) return;
      setState(() {
        remoteOffline = true;
      });
      persistTranscriptSnapshotLater();
    }
  }

  Future<void> bootstrap() async {
    await sessionMemoryInitialization;
    if (!mounted) return;
    if (widget.demoMode) {
      if (mounted && route == ShellRoute.boot) {
        setState(() => route = ShellRoute.pair);
      }
      return;
    }

    final saved = await tokenStore.load();
    if (!mounted) return;
    if (saved == null) {
      updateBootstrapPhase(BootstrapPhase.preparingPairing);
      await clearTranscriptStore();
      if (!mounted) return;
      setState(() => route = ShellRoute.pair);
      return;
    }

    updateBootstrapPhase(BootstrapPhase.restoringSession);
    // Load the cached transcript without blocking the handshake: secure
    // storage reads for long sessions must not delay the first connect.
    final transcriptRestored = restoreTranscriptSnapshot();
    if (!mounted) return;
    updateBootstrapPhase(BootstrapPhase.contactingHost);
    setState(() {
      session = saved;
      route = ShellRoute.chat;
      wsReady = false;
      remoteOffline = false;
    });
    connectWs(saved);

    try {
      final status = await fetchStatus(saved);
      // Merge the cached transcript before applying status so a late disk
      // read cannot overwrite fresher host state.
      await transcriptRestored;
      if (!mounted ||
          route != ShellRoute.chat ||
          session == null ||
          _recoveringUnauthorizedSession) {
        return;
      }
      final current = session!;
      final hasLiveSocket = wsClient.isAuthenticated;
      final restored = current.copyWith(
        deviceName: status.deviceName,
        workspaceDir: hasLiveSocket
            ? current.workspaceDir
            : status.workspaceDir,
      );
      final wasRunning = running;
      setState(() {
        session = restored;
        remoteOffline = false;
        if (!hasLiveSocket) {
          running = status.running;
          stopping = status.running && status.stopping;
          activeRunId = status.running ? status.runId : null;
          runStartedAt = status.running ? status.startedAt : null;
          if (status.hasSessionInfo) {
            setSessionInfo(
              modelName: status.modelName,
              contextWindow: status.contextWindow,
              remainingContext: status.remainingContext,
            );
          }
          applyCatalog(status.catalog);
          if (!status.running) removeInterruptedRunNotice();
        }
      });
      persistTranscriptSnapshotLater();
      reconcileIdleRun(wasRunning);
    } catch (err) {
      await transcriptRestored;
      if (!mounted ||
          route != ShellRoute.chat ||
          session == null ||
          _recoveringUnauthorizedSession) {
        return;
      }
      if (err is UnauthorizedSession) {
        await recoverUnauthorizedSession();
        return;
      }
      if (!wsClient.isAuthenticated) {
        setState(() {
          wsReady = false;
          remoteOffline = true;
          stopping = false;
        });
      }
      persistTranscriptSnapshotLater();
    }
  }

  void updateBootstrapPhase(BootstrapPhase phase) {
    if (!mounted || route != ShellRoute.boot || bootstrapPhase == phase) return;
    setState(() => bootstrapPhase = phase);
  }

  Future<void> connectDemoDevice() async {
    await clearTranscriptStore();
    if (!mounted) return;
    setState(() {
      session = SavedSession(
        origin: Uri.parse('https://cc-remote.example.com'),
        token: 'demo',
        deviceName: 'My PC',
        workspaceDir: 'cc-remote',
      );
      route = ShellRoute.chat;
      running = false;
      stopping = false;
      wsReady = true;
      remoteOffline = false;
      modelName = 'claude-opus-4-8';
      contextWindow = 200000;
      remainingContext = 174919;
      activeRunId = null;
      runStartedAt = null;
      messages.clear();
      commands
        ..clear()
        ..addAll(['caveman:caveman-help', 'frontend-design', 'review']);
      projects
        ..clear()
        ..addAll(const [
          RemoteProjectSummary(
            id: 'demo-cc-remote',
            name: 'cc-remote',
            path: '/workspace/cc-remote',
            sessionCount: 2,
            running: false,
          ),
          RemoteProjectSummary(
            id: 'demo-mobile',
            name: 'mobile',
            path: '/workspace/cc-remote/mobile',
            sessionCount: 1,
            running: false,
          ),
        ]);
      remoteSessions
        ..clear()
        ..addAll(const [
          RemoteSessionSummary(
            id: 'demo-session-polish',
            projectId: 'demo-cc-remote',
            title: '图标改成实心小标',
            updatedAt: 3,
            running: false,
            messageCount: 8,
          ),
          RemoteSessionSummary(
            id: 'demo-session-glass',
            projectId: 'demo-cc-remote',
            title: '玻璃控制面',
            updatedAt: 2,
            running: false,
            messageCount: 4,
          ),
          RemoteSessionSummary(
            id: 'demo-session-mobile',
            projectId: 'demo-mobile',
            title: '配对页扫码',
            engine: SessionEngine.codex,
            updatedAt: 1,
            running: false,
            messageCount: 3,
          ),
        ]);
      activeProjectId = 'demo-cc-remote';
      changeActiveSession('demo-session-polish');
    });
  }

  void cancelSessionSelection() {
    sessionSelectionGeneration++;
    selectingSessionId = null;
    expectedSelectionCatalogId = null;
    selectionCatalogReceived = false;
    sessionSelectionAcknowledged?.complete();
    sessionSelectionAcknowledged = null;
  }

  void closeWs() {
    cancelSessionSelection();
    sessionTranscriptCache.clear();
    wsClient.close();
    wsReady = false;
    reconnectSnapshot = const RemoteConnectionSnapshot.idle();
  }

  void connectWs(SavedSession saved) {
    if (widget.demoMode) {
      setState(() => wsReady = true);
      return;
    }

    setState(() => wsReady = false);

    try {
      wsClient.connect(
        origin: saved.origin,
        token: saved.token,
        onMessage: handleWsMessage,
        onError: (Object err) => handleWsClosed('连接错误：$err'),
        onDone: () => handleWsClosed('连接已断开'),
        onState: handleWsConnectionState,
        transcriptResume: () {
          final id = activeSessionId;
          final token = id == null ? null : cachedSessionTranscript(id)?.snapshot?.windowToken;
          return token == null ? null : {'sessionId': id, 'token': token};
        },
      );
    } catch (err) {
      handleWsClosed('连接失败：$err');
    }
  }

  void handleWsConnectionState(RemoteConnectionSnapshot snapshot) {
    final reconnected = snapshot.phase == RemoteConnectionPhase.connected &&
        reconnectSnapshot.phase != RemoteConnectionPhase.connected;
    reconnectSnapshot = snapshot;
    if (!mounted || route != ShellRoute.chat) return;
    setState(() {
      reconnectSnapshot = snapshot;
      if (snapshot.phase == RemoteConnectionPhase.connecting) {
        expectedSelectionCatalogId = null;
        respondingPermissionIds.clear();
      }
      if (snapshot.phase == RemoteConnectionPhase.connected) {
        wsReady = true;
        remoteOffline = false;
      }
    });
    if (reconnected && selectingSessionId != null && !peekFailed) {
      wsClient.send({'type': 'select_session', 'sessionId': selectingSessionId});
    }
  }

  void reconnectNow() {
    if (widget.demoMode || route != ShellRoute.chat || session == null) return;
    connectionRefreshGeneration += 1;
    refreshConnectionInFlight = null;
    refreshConnectionForcesReconnect = false;
    if (wsClient.reconnect()) {
      setState(() {
        wsReady = false;
        remoteOffline = true;
      });
      return;
    }
    unawaited(refreshConnection(forceReconnect: true));
  }

  void handleWsMessage(
    dynamic data, {
    RemoteTranscriptSnapshot? parsedSnapshot,
  }) {
    final decoded = data is Map<String, dynamic>
        ? data
        : data is Map
        ? Map<String, dynamic>.from(data)
        : jsonDecode(data.toString());
    if (decoded is! Map<String, dynamic>) return;

    if (decoded['authenticated'] == false) {
      unawaited(recoverUnauthorizedSession());
      return;
    }

    List<TranscriptMessage>? reusedMessages;
    if (parsedSnapshot == null &&
        decoded['type'] == 'transcript_snapshot' &&
        decoded['unchanged'] == true) {
      final id = decoded['sessionId'];
      final cached = id is String
          ? cachedSessionTranscript(id)?.snapshot
          : null;
      final history = decoded['history'];
      if (cached == null ||
          history is! Map ||
          history['token'] != cached.windowToken) {
        wsClient.send({'type': 'get_transcript', 'sessionId': id});
        return;
      }
      reusedMessages = cached.messages;
      decoded['history'] = {
        ...history,
        'start': cached.messageStart,
        'before': cached.olderCursor,
      };
    }
    final receivedSnapshot =
        parsedSnapshot ??
        (decoded['type'] == 'transcript_snapshot'
            ? RemoteTranscriptSnapshot.tryParse(
                decoded,
                cachedMessages: reusedMessages,
              )
            : null);
    if (receivedSnapshot != null) {
      final id = decoded['sessionId'];
      if (id is String) {
        cacheSessionTranscript(
          id,
          receivedSnapshot.messages,
          snapshot: receivedSnapshot,
        );
        if (id == viewingSessionId) {
          setState(() {
            peekMessages = cachedSessionTranscript(id)!.messages;
            peekLoading = false;
          });
        }
      }
    }
    if (!acceptWsMessage(decoded)) return;

    switch (decoded['type']) {
      case 'codex_question':
        // This is a notification for any running session, never a chat mutation.
        final id = decoded['sessionId'];
        final run = decoded['runId'];
        final questionId = decoded['questionId'];
        if (decoded['engine'] != 'codex' ||
            id is! String ||
            run is! String ||
            run.isEmpty ||
            questionId is! String ||
            questionId.isEmpty ||
            (id == activeSessionId &&
                activeRunId != null &&
                run != activeRunId) ||
            lastCodexQuestion[id] == (run, questionId)) {
          return;
        }
        final source = remoteSessions.where((s) => s.id == id).firstOrNull;
        if (source == null || source.engine != SessionEngine.codex) return;
        lastCodexQuestion[id] = (run, questionId);
        final question = decoded['question'];
        showBackgroundNotification(
          key: 'question-$id-$run-$questionId',
          title: 'Codex 有问题需要你回答',
          detail: question is String ? question : null,
          source: source,
        );
      case 'catalog':
        final catalog = RemoteProjectCatalog.tryParse(decoded);

        if (catalog == null) return;
        if (expectedSelectionCatalogId != null &&
            catalog.activeSessionId != expectedSelectionCatalogId) {
          return;
        }
        expectedSelectionCatalogId = null;
        final previousSession = session;
        setState(() => applyCatalog(catalog));
        if (session != null &&
            (previousSession == null ||
                previousSession.origin != session!.origin ||
                previousSession.token != session!.token ||
                previousSession.deviceName != session!.deviceName ||
                previousSession.deviceId != session!.deviceId ||
                previousSession.workspaceDir != session!.workspaceDir)) {
          unawaited(tokenStore.save(session!));
        }
        openPendingNotificationSession();
      case 'status':
        final wasRunning = running;
        setState(() {
          wsReady = decoded['authenticated'] == true;
          remoteOffline = false;
          if (decoded.containsKey('multiDevice')) {
            multiDeviceSupported = decoded['multiDevice'] == true;
          }
          if (decoded['connectionProbe'] == true) {
            final limit = decoded['codexConcurrentRuns'];
            parallelCodexSupported = limit is num && limit >= 2;
          }
          running = decoded['running'] == true;
          stopping = running && decoded['stopping'] == true;
          final nextRunId = decoded['runId'];
          activeRunId = running && nextRunId is String ? nextRunId : null;
          final nextStartedAt = (decoded['startedAt'] as num?)?.toInt();
          runStartedAt = running && nextStartedAt != null
              ? DateTime.fromMillisecondsSinceEpoch(nextStartedAt)
              : null;
          removeDisconnectedRunNotice();
          if (running) currentRunFailed = false;
          if (!running) removeInterruptedRunNotice();
        });
        openPendingNotificationSession();
        persistTranscriptSnapshotLater();
        reconcileIdleRun(wasRunning);

      case 'devices':
        devicesRevision.value += 1;

      case 'prompt_accepted':
        return;
      case 'transcript_snapshot':
        if (receivedSnapshot == null) return;
        final cached =
            cachedSessionTranscript(decoded['sessionId'] as String)?.snapshot;
        final snapshot = cached != null && cached.revision >= receivedSnapshot.revision
            ? cached
            : receivedSnapshot;
        applyRemoteTranscriptSnapshot(decoded['sessionId'] as String, snapshot);

      case 'permission_capabilities':
        setState(() {
          allowBypassPermissions = decoded['allowBypassPermissions'] == true;
          codexSandboxModes =
              CodexSandboxMode.listFromWire(decoded['codexSandboxModes']) ??
              CodexSandboxMode.supportedModes;
          if (!codexSandboxModes.contains(selectedCodexSandboxMode)) {
            selectedCodexSandboxMode = codexSandboxModes.first;
          }
          if (!allowBypassPermissions &&
              selectedPermissionMode == PermissionMode.bypassPermissions) {
            selectedPermissionMode = PermissionMode.auto;
          }
        });
      case 'permission_request':
        final request = RemotePermissionRequest.tryParse(decoded);
        if (request == null) return;
        setState(() {
          if (viewingSessionId != null) clearSessionPeek();

          final index = pendingPermissions.indexWhere(
            (item) => item.requestId == request.requestId,
          );
          if (index >= 0) {
            pendingPermissions[index] = request;
          } else {
            pendingPermissions.add(request);
            if (canAnimateLiveFeedback) {
              transcriptMotion.recordPermission(request.requestId);
            }
            // A permission decision is the product's highest-stakes moment;
            // give it the same physical nudge the gauge detents already use.
            HapticFeedback.selectionClick();
          }
        });
        showBackgroundNotification(
          key: 'permission-${request.requestId}',
          title: '需要权限确认',
          detail:
              request.description ??
              request.detail ??
              request.displayName ??
              request.toolName,
        );
      case 'permission_resolved':
        final requestId = decoded['requestId'];
        if (requestId is! String) return;
        setState(() {
          pendingPermissions.removeWhere(
            (request) => request.requestId == requestId,
          );
          respondingPermissionIds.remove(requestId);
        });
      case 'permission_expired':
        final requestId = decoded['requestId'];
        if (requestId is! String) return;
        setState(() {
          if (viewingSessionId != null) clearSessionPeek();
          pendingPermissions.removeWhere(
            (request) => request.requestId == requestId,
          );
          respondingPermissionIds.remove(requestId);
          messages.add(TranscriptMessage.system('这个审批请求已失效'));
        });

        persistTranscriptSnapshotLater();
      case 'text':
        queueAssistantText(
          decoded['text'] as String? ?? '',
          messageId: decoded['messageId'] as String?,
          phase: assistantPhase(decoded['phase']),
          replace: decoded['replace'] == true,
        );
      case 'commands':
        final items = decoded['commands'];
        if (items is! List) return;
        setState(() {
          commands
            ..clear()
            ..addAll(items.whereType<String>());
          commandEntries
            ..clear()
            ..addAll(CommandCatalogEntry.fromWire(decoded['commandEntries']));
          commandsSessionId = decoded['loaded'] == false
              ? null
              : activeSessionId;
          commandsLoading = decoded['loading'] == true;
          commandsFailed = decoded['error'] != null;
        });
      case 'session_info':
        sessionInfo.value = (
          modelName: decoded['model'] as String?,
          contextWindow: (decoded['contextWindow'] as num?)?.toInt(),
          remainingContext: (decoded['remainingTokens'] as num?)?.toInt(),
        );
        scheduleStreamPersist();
      case 'activity':
        final activity = RemoteActivity.tryParse(decoded);
        if (activity == null || activity.kind == ActivityKind.summary) return;
        mergeRemoteActivity(messages, activity);
        activityRefreshTimer ??= Timer(
          streamTextBatchInterval,
          notifyTranscriptChanged,
        );
        scheduleStreamPersist();
      case 'done':
        final failed = currentRunFailed;
        final completedRun =
            decoded['runId'] ??
            messages
                .where((message) => message.role == MessageRole.user)
                .lastOrNull;
        final successful = !failed && decoded['exitCode'] == 0;
        flushStreamTextBatch();
        setState(() {
          running = false;
          stopping = false;
          currentRunFailed = false;
          if (successful && completedRun != null && canAnimateLiveFeedback) {
            transcriptMotion.completeRun(completedRun);
          }
          activeRunId = null;
          runStartedAt = null;
          removeDisconnectedRunNotice();
          activePermissionMode = selectedPermissionMode;
          pendingPermissions.clear();
          respondingPermissionIds.clear();
          removeCurrentTurnActivities(messages);
          if (!hasAssistantReplyAfterLastUser(messages)) {
            messages.add(TranscriptMessage.system('本轮没有返回文本，请重试'));
          }
        });
        if (!failed) {
          showBackgroundNotification(
            key: 'done-${activeSessionId ?? 'current'}',
            title: '任务已完成',
            detail: lastAssistantSnippet(),
          );
        }
        persistTranscriptSnapshotNow();
        unawaited(refreshWorkspaceChangeEcho());
        releaseQueuedPromptAfterTurn('done');

      case 'stopped':
        flushStreamTextBatch();
        setState(() {
          running = false;
          stopping = false;
          currentRunFailed = false;
          activeRunId = null;
          runStartedAt = null;
          removeDisconnectedRunNotice();
          activePermissionMode = selectedPermissionMode;
          pendingPermissions.clear();
          respondingPermissionIds.clear();
          finishRunningActivities(messages, ActivityState.stopped);
          messages.add(TranscriptMessage.system('已停止'));
        });
        showBackgroundNotification(
          key: 'stopped-${activeSessionId ?? 'current'}',
          title: '任务已停止',
        );
        persistTranscriptSnapshotNow();
        unawaited(refreshWorkspaceChangeEcho());
        releaseQueuedPromptAfterTurn('stopped');

      case 'error':
        final errorMessage = switch (decoded['message']) {
          'codex_concurrency_limit' => '已有两个 Codex 会话在运行，等一个结束后再发送',
          'claude_is_busy' => '电脑端正忙，请稍后重试',
          'native_session_is_busy' => '电脑端仍在处理这个会话，请等它完成后再发送',
          'native_history_sync_failed' => '会话历史同步失败，已有记录已保留，请重试',
          _ => decoded['message']?.toString() ?? '未知错误',
        };
        flushStreamTextBatch();
        setState(() {
          running = false;
          stopping = false;
          currentRunFailed = true;
          activeRunId = null;
          runStartedAt = null;
          removeDisconnectedRunNotice();
          activePermissionMode = selectedPermissionMode;
          pendingPermissions.clear();
          respondingPermissionIds.clear();
          finishRunningActivities(messages, ActivityState.error);
          messages.add(TranscriptMessage.system('错误：$errorMessage'));
        });
        showBackgroundNotification(
          key: 'error-${activeSessionId ?? 'current'}',
          title: '任务执行失败',
          detail: errorMessage,
        );
        persistTranscriptSnapshotNow();
        unawaited(refreshWorkspaceChangeEcho());
        releaseQueuedPromptAfterTurn('error');
    }
  }

  void applyRemoteTranscriptSnapshot(
    String sessionId,
    RemoteTranscriptSnapshot snapshot,
  ) {
    if (!shouldApplyRemoteTranscriptSnapshot(
      snapshot: snapshot,
      currentRevision: remoteTranscriptRevision,
      hasLocalMessages: messages.isNotEmpty,
    )) {
      return;
    }
    final wasRunning = running;
    clearStreamTextBatch(apply: false);
    final completingSelection =
        selectionCatalogReceived && selectingSessionId == sessionId;
    setState(() {
      remoteTranscriptRevision = snapshot.revision;
      transcriptMotion.reset(preserveCompletedRun: true);
      running = snapshot.running;
      stopping = snapshot.running && snapshot.stopping;
      activeRunId = snapshot.running ? snapshot.runId ?? activeRunId : null;
      runStartedAt = snapshot.running ? snapshot.startedAt : null;
      removeDisconnectedRunNotice();
      messages
        ..clear()
        ..addAll(snapshot.messages);
      setSessionInfo(
        modelName: snapshot.modelName,
        contextWindow: snapshot.contextWindow,
        remainingContext: snapshot.remainingContext,
      );
      activePermissionMode = snapshot.permissionMode;
      selectedPermissionMode = snapshot.permissionMode;
      activeCodexSandboxMode = snapshot.codexSandboxMode;
      selectedCodexSandboxMode =
          codexSandboxModes.contains(snapshot.codexSandboxMode)
          ? snapshot.codexSandboxMode
          : codexSandboxModes.first;
      pendingPermissions
        ..clear()
        ..addAll(snapshot.pendingPermissions);
      respondingPermissionIds.removeWhere(
        (requestId) => !pendingPermissions.any(
          (request) => request.requestId == requestId,
        ),
      );
      if (completingSelection) {
        final jump = transcriptJumpRequest;
        // Keep the catalog guard until WebSocket confirms the selection.
        selectingSessionId = null;
        resetSessionOnlyEffort();
        sessionSelectionGeneration++;
        clearSessionPeek();
        transcriptJumpRequest = jump;
      }
      if (viewingSessionId != null && pendingPermissions.isNotEmpty) {
        clearSessionPeek();
      }
    });
    if (completingSelection) {
      sessionSelectionAcknowledged?.complete();
      sessionSelectionAcknowledged = null;
    }
    persistTranscriptSnapshotLater();
    reconcileIdleRun(wasRunning);
  }

  Future<void> recoverUnauthorizedSession() async {
    if (_recoveringUnauthorizedSession) return;
    _recoveringUnauthorizedSession = true;
    try {
      connectionRefreshGeneration += 1;
      refreshConnectionInFlight = null;
      refreshConnectionForcesReconnect = false;
      closeWs();
      await tokenStore.clear();
      await clearTranscriptStore();
      if (!mounted) return;
      setState(() {
        session = null;
        route = ShellRoute.pair;
        pairError = '无法恢复连接，请重新扫码';
        remoteOffline = false;
        running = false;
        stopping = false;
        clearStreamTextBatch(apply: false);
        clearWorkspaceChangeEcho();
        clearSessionPeek();
        queuedPrompt = null;

        messages.clear();
        commands.clear();
        commandEntries.clear();
        resetCommandCatalog();
        projects.clear();
        remoteSessions.clear();
        activeProjectId = null;
        changeActiveSession(null);
        activeRunId = null;
        runStartedAt = null;
        remoteTranscriptRevision = 0;
        allowBypassPermissions = false;
        selectedPermissionMode = PermissionMode.auto;
        activePermissionMode = PermissionMode.auto;
        pendingPermissions.clear();
        respondingPermissionIds.clear();
      });
    } finally {
      _recoveringUnauthorizedSession = false;
    }
  }

  void handleWsClosed(String _) {
    if (!mounted || route != ShellRoute.chat) return;
    flushStreamTextBatch();
    setState(() {
      wsReady = false;
      remoteOffline = true;
      respondingPermissionIds.clear();
      if (running) {
        if (!messages.any(
          (item) =>
              item.role == MessageRole.system &&
              item.text == disconnectedRunMessage,
        )) {
          messages.add(TranscriptMessage.system(disconnectedRunMessage));
        }
      }
    });
    persistTranscriptSnapshotNow();
  }

  void queueAssistantText(
    String text, {
    String? messageId,
    String? phase,
    bool replace = false,
  }) {
    if (replace) {
      clearStreamTextBatch(apply: true);
      appendAssistantText(
        text,
        messageId: messageId,
        phase: phase,
        replace: true,
        persist: false,
      );
      scheduleStreamPersist();
      return;
    }
    if (text.isEmpty) return;
    if (pendingAssistantMessageId != messageId ||
        pendingAssistantPhase != phase) {
      clearStreamTextBatch(apply: true);
    }
    pendingAssistantMessageId = messageId;
    pendingAssistantPhase = phase;
    // Keep whitespace deltas for streaming merge, but never start a blank bubble.
    pendingAssistantText += text;
    streamTextFlushTimer ??= Timer(
      streamTextBatchInterval,
      flushStreamTextBatch,
    );
  }

  void flushStreamTextBatch() {
    if (activityRefreshTimer != null) notifyTranscriptChanged();
    streamTextFlushTimer?.cancel();
    streamTextFlushTimer = null;
    final text = pendingAssistantText;
    if (text.isEmpty) return;
    // Hold a pure whitespace prefix until visible text arrives so indent is kept.
    if (text.trim().isEmpty) {
      final lastIsAssistant =
          messages.isNotEmpty &&
          messages.last.role == MessageRole.assistant &&
          messages.last.messageId == pendingAssistantMessageId;
      if (!lastIsAssistant) return;
    }
    pendingAssistantText = '';
    appendAssistantText(
      text,
      messageId: pendingAssistantMessageId,
      phase: pendingAssistantPhase,
      persist: false,
    );
    scheduleStreamPersist();
  }

  void clearStreamTextBatch({required bool apply}) {
    activityRefreshTimer?.cancel();
    activityRefreshTimer = null;
    streamTextFlushTimer?.cancel();
    streamTextFlushTimer = null;
    final text = pendingAssistantText;
    pendingAssistantText = '';
    if (apply && text.isNotEmpty) {
      appendAssistantText(
        text,
        messageId: pendingAssistantMessageId,
        phase: pendingAssistantPhase,
        persist: false,
      );
    }
    pendingAssistantMessageId = null;
    pendingAssistantPhase = null;
  }

  void scheduleStreamPersist() {
    final last = lastStreamPersistAt;
    final now = DateTime.now();
    if (last == null || now.difference(last) >= streamPersistInterval) {
      persistTranscriptSnapshotNow();
      return;
    }
    streamPersistTimer ??= Timer(streamPersistInterval, () {
      streamPersistTimer = null;
      persistTranscriptSnapshotNow();
    });
  }

  void persistTranscriptSnapshotNow() {
    streamPersistTimer?.cancel();
    streamPersistTimer = null;
    lastStreamPersistAt = DateTime.now();
    persistTranscriptSnapshotLater();
  }

  void appendAssistantText(
    String text, {
    bool persist = true,
    String? messageId,
    String? phase,
    bool replace = false,
  }) {
    if (text.isEmpty && !replace) return;
    if (!mounted) return;
    final start =
        messages.lastIndexWhere((message) => message.role == MessageRole.user) +
        1;
    final lastIndex = messageId == null
        ? messages.length - 1
        : messages.lastIndexWhere(
            (message) =>
                message.role == MessageRole.assistant &&
                message.messageId == messageId,
          );
    final lastIsAssistant =
        lastIndex >= start &&
        lastIndex >= 0 &&
        messages[lastIndex].role == MessageRole.assistant &&
        messages[lastIndex].messageId == messageId;
    // Prefix-only whitespace must not open a bubble or finish thinking yet.
    if (!lastIsAssistant && text.trim().isEmpty) {
      return;
    }
    if (lastIsAssistant) {
      final merged = replace ? text : messages[lastIndex].text + text;
      final previous = messages[lastIndex];
      final next = TranscriptMessage(
        MessageRole.assistant,
        merged,
        attachments: previous.attachments,
        messageId: messageId,
        phase: phase ?? previous.phase,
      );
      transcriptMotion.replaceMessage(previous, next);
      if (isBlankAssistantMessage(previous) && canAnimateLiveFeedback) {
        transcriptMotion.recordMessage(next);
      }
      messages[lastIndex] = next;
    } else {
      finishRunningActivities(
        messages,
        ActivityState.done,
        start: start,
        kind: ActivityKind.thinking,
      );
      final message = TranscriptMessage.assistant(
        text,
        messageId: messageId,
        phase: phase,
      );
      messages.add(message);
      if (canAnimateLiveFeedback) transcriptMotion.recordMessage(message);
    }
    notifyTranscriptChanged();
    if (persist) persistTranscriptSnapshotLater();
  }

  void notifyTranscriptChanged() {
    activityRefreshTimer?.cancel();
    activityRefreshTimer = null;
    if (mounted) transcriptRevision.value++;
  }

  Future<void> sendPrompt({TranscriptMessage? retryReply}) async {
    if (preparingPrompt ||
        uploadingAttachments ||
        viewingSessionId != null ||
        selectingSessionId != null) {
      return;
    }
    TranscriptMessage? retryPrompt;
    if (retryReply != null) {
      if (running ||
          stopping ||
          queuedPrompt != null ||
          (!widget.demoMode && (!wsReady || remoteOffline)) ||
          latestRetryTarget(messages) != retryReply) {
        return;
      }
      retryPrompt = messages
          .where((m) => m.role == MessageRole.user)
          .lastOrNull;
      if (retryPrompt == null ||
          messages.indexOf(retryPrompt) > messages.indexOf(retryReply)) {
        return;
      }
    }
    final draftText = promptController.text;
    final draftAttachments = List<AttachmentDraft>.of(pendingAttachments);
    final draftSessionId = activeSessionId;
    final draftConnection = session;
    final text = (retryPrompt?.text ?? draftText).trim();
    if (text.isEmpty &&
        (retryPrompt?.attachments.isEmpty ?? pendingAttachments.isEmpty)) {
      return;
    }
    preparingPrompt = true;
    WorkspaceSnapshot? workspaceBaseline;
    try {
      await Future.wait([
        modelPreferenceInitialization,
        effortPreferenceInitialization,
      ]);
      if (!running && draftConnection != null && (widget.demoMode || wsReady)) {
        workspaceBaseline = await readWorkspaceSnapshot(draftConnection);
      }
    } finally {
      preparingPrompt = false;
    }
    if (activeSessionId != draftSessionId ||
        session?.origin != draftConnection?.origin ||
        session?.token != draftConnection?.token ||
        (retryPrompt == null &&
            (promptController.text != draftText ||
                !listEquals(pendingAttachments, draftAttachments)))) {
      return;
    }
    if (!mounted || uploadingAttachments) return;
    if (viewingSessionId != null || selectingSessionId != null) return;
    if (retryReply != null &&
        (running ||
            stopping ||
            queuedPrompt != null ||
            (!widget.demoMode && (!wsReady || remoteOffline)) ||
            latestRetryTarget(messages) != retryReply ||
            messages.where((m) => m.role == MessageRole.user).lastOrNull !=
                retryPrompt)) {
      return;
    }
    if (running) {
      if (queuedPrompt != null) return;
      final sessionId = activeSessionId;
      if (sessionId == null) return;
      setState(() {
        queuedPrompt = QueuedPrompt(
          sessionId: sessionId,
          text: text,
          attachments: List<AttachmentDraft>.from(pendingAttachments),
          permissionMode: selectedPermissionMode,
          codexSandboxMode: selectedCodexSandboxMode,
        );
        promptController.clear();
        pendingAttachments.clear();
      });
      HapticFeedback.selectionClick();
      return;
    }

    final engine = activeSessionEngine;

    if (widget.demoMode) {
      setState(() {
        if (retryPrompt == null) {
          promptController.clear();
          pendingAttachments.clear();
        }
        running = false;
        stopping = false;
        clearWorkspaceChangeEcho();
        workspaceChangeBaseline = workspaceBaseline;
        messages
          ..add(
            TranscriptMessage.user(
              text,
              attachments: retryPrompt?.attachments ?? const [],
            ),
          )
          ..add(TranscriptMessage.assistant('演示模式：真实对话需要连接 daemon WebSocket。'));
        if (canAnimateLiveFeedback) {
          transcriptMotion.recordMessage(messages[messages.length - 2]);
          transcriptMotion.recordMessage(messages.last);
        }
      });
      persistTranscriptSnapshotLater();
      unawaited(refreshWorkspaceChangeEcho());
      return;
    }

    final channel = ws;
    final current = session;
    final currentSessionId = activeSessionId;
    if (!wsReady ||
        channel == null ||
        current == null ||
        currentSessionId == null) {
      if (current != null) refreshConnection();
      setState(() {
        running = false;
        stopping = false;
        messages.add(
          TranscriptMessage.system(
            remoteOffline ? '电脑端离线，请先重连' : '正在连接电脑端，请稍后再试',
          ),
        );
      });
      persistTranscriptSnapshotLater();
      return;
    }

    final drafts = retryPrompt == null
        ? List<AttachmentDraft>.from(pendingAttachments)
        : const <AttachmentDraft>[];
    if (engine == SessionEngine.codex &&
        drafts.any((attachment) => !attachment.isImage)) {
      showAttachmentError(const AttachmentException('codex_images_only'));
      return;
    }
    var uploaded = retryPrompt?.attachments ?? const <RemoteAttachment>[];
    if (drafts.isNotEmpty) {
      setState(() => uploadingAttachments = true);
      try {
        uploaded = await AttachmentUploader(client: apiClient.client).upload(
          origin: current.origin,
          token: current.token,
          sessionId: currentSessionId,
          files: drafts,
        );
      } catch (error) {
        if (!mounted || activeSessionId != currentSessionId) {
          return;
        }
        setState(() => uploadingAttachments = false);
        if (error is AttachmentException && error.code == 'unauthorized') {
          await recoverUnauthorizedSession();
          return;
        }
        showAttachmentError(error);
        return;
      }
      if (!mounted || activeSessionId != currentSessionId) {
        return;
      }
    }
    if (!wsReady || ws != channel) {
      setState(() => uploadingAttachments = false);
      showAttachmentError(const AttachmentException('upload_aborted'));
      return;
    }

    final permissionMode = selectedPermissionMode;
    final codexSandboxMode = selectedCodexSandboxMode;
    final sent = wsClient.sendPrompt(
      buildPromptMessage(
        promptId: createPromptId(),
        text: text,
        attachmentIds: uploaded.map((attachment) => attachment.id),
        permissionMode: permissionMode,
        sessionId: currentSessionId,
        model: selectedModel,
        codexModel: selectedCodexModel,
        codexSpeed: selectedCodexSpeed,
        effort: selectedEffort,
        engine: engine,
        codexSandboxMode: codexSandboxMode,
      ),
      expectedConnection: channel,
    );
    if (!sent) {
      setState(() {
        uploadingAttachments = false;
        messages.add(TranscriptMessage.system('发送失败，正在自动重连'));
      });
      persistTranscriptSnapshotLater();
      return;
    }
    setState(() {
      if (retryPrompt == null) {
        promptController.clear();
        pendingAttachments.clear();
      }
      uploadingAttachments = false;
      running = true;
      stopping = false;
      clearWorkspaceChangeEcho();
      workspaceChangeBaseline = workspaceBaseline;
      runStartedAt = DateTime.now();
      currentRunFailed = false;
      activePermissionMode = permissionMode;
      activeCodexSandboxMode = codexSandboxMode;
      beginPrompt(messages, text, attachments: uploaded);
      if (canAnimateLiveFeedback) {
        transcriptMotion.recordMessage(
          messages.lastWhere((message) => message.role == MessageRole.user),
        );
      }
    });
    persistTranscriptSnapshotLater();
  }

  Future<void> chooseAttachments() async {
    if (uploadingAttachments || queuedPrompt != null) return;

    if (pendingAttachments.length >= maxAttachmentsPerPrompt) {
      showAttachmentError(const AttachmentException('too_many_attachments'));
      return;
    }
    FocusScope.of(context).unfocus();
    final engine = activeSessionEngine;
    final source = await showAttachmentSourceSheet(
      context,
      imagesOnly: engine == SessionEngine.codex,
    );
    if (source == null || !mounted) return;
    try {
      if (source == AttachmentSource.camera) {
        final permission = await cameraPermissionService.request();
        if (permission != CameraPermissionState.granted) {
          if (mounted) showCameraPermissionMessage(permission);
          return;
        }
      }
      final picked = switch (source) {
        AttachmentSource.camera => await attachmentPicker.takePhoto(),
        AttachmentSource.photos => await attachmentPicker.pickPhotos(),
        AttachmentSource.files => await attachmentPicker.pickFiles(),
      };
      if (engine == SessionEngine.codex &&
          picked.any((attachment) => !attachment.isImage)) {
        throw const AttachmentException('codex_images_only');
      }
      if (!mounted || picked.isEmpty) return;
      final oversized = picked.where(
        (attachment) => attachment.size > maxAttachmentBytes,
      );
      if (oversized.isNotEmpty) {
        throw const AttachmentException('attachment_too_large');
      }
      final next = <AttachmentDraft>[...pendingAttachments];
      var wasTruncated = false;
      for (final attachment in picked) {
        if (next.any((existing) => existing.path == attachment.path)) continue;
        if (next.length >= maxAttachmentsPerPrompt) {
          wasTruncated = true;
          break;
        }
        next.add(attachment);
      }
      setState(() {
        pendingAttachments
          ..clear()
          ..addAll(next);
      });
      if (wasTruncated) {
        showAttachmentError(const AttachmentException('too_many_attachments'));
      }
    } catch (error) {
      if (mounted) showAttachmentError(error);
    }
  }

  void showCameraPermissionMessage(CameraPermissionState state) {
    final needsSettings =
        state == CameraPermissionState.permanentlyDenied ||
        state == CameraPermissionState.restricted;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(
            needsSettings ? '请在系统设置中允许 CC Remote 使用相机' : '需要相机权限才能拍照',
          ),
          action: needsSettings
              ? SnackBarAction(
                  label: '去设置',
                  onPressed: () =>
                      unawaited(cameraPermissionService.openSettings()),
                )
              : null,
        ),
      );
  }

  void removePendingAttachment(AttachmentDraft attachment) {
    if (uploadingAttachments || queuedPrompt != null) return;
    setState(() => pendingAttachments.remove(attachment));
  }

  void showAttachmentError(Object error) {
    final code = error is AttachmentException ? error.code : error.toString();
    final message = switch (code) {
      'too_many_attachments' => '一次最多发送 5 个附件',
      'attachment_too_large' => '单个附件不能超过 25MB',
      'attachment_empty' => '不能发送空文件',
      'upload_aborted' => '上传已中断，请重试',
      'codex_images_only' => 'Codex 会话只支持图片附件',
      _ => '附件上传失败，请重试',
    };
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  void selectPermissionMode(PermissionMode mode) {
    if (running ||
        (mode == PermissionMode.bypassPermissions && !allowBypassPermissions)) {
      return;
    }
    setState(() => selectedPermissionMode = mode);
  }

  void selectCodexSandboxMode(CodexSandboxMode mode) {
    if (running) return;
    setState(() => selectedCodexSandboxMode = mode);
  }

  void respondToPermission(RemotePermissionRequest request, String decision) {
    final channel = ws;
    if (channel == null ||
        !wsReady ||
        respondingPermissionIds.contains(request.requestId)) {
      return;
    }
    setState(() => respondingPermissionIds.add(request.requestId));
    final sent = wsClient.send({
      'type': 'permission_response',
      'requestId': request.requestId,
      'decision': decision,
      if (activeSessionId != null) 'sessionId': activeSessionId,
      if (activeRunId != null) 'runId': activeRunId,
    }, expectedConnection: channel);
    if (!sent) {
      setState(() {
        respondingPermissionIds.remove(request.requestId);
        messages.add(TranscriptMessage.system('审批发送失败，正在自动重连'));
      });
      persistTranscriptSnapshotLater();
    }
  }

  Future<void> stopRun() async {
    if (!running || stopping) return;

    final channel = ws;
    if (!widget.demoMode && (channel == null || !wsReady)) {
      setState(() {
        messages.add(TranscriptMessage.system('未连接，无法发送停止指令'));
      });
      persistTranscriptSnapshotLater();
      return;
    }

    if (!widget.demoMode) {
      final sent = wsClient.send({
        'type': 'stop',
        if (activeSessionId != null) 'sessionId': activeSessionId,
        if (activeRunId != null) 'runId': activeRunId,
      }, expectedConnection: channel!);
      if (!sent) {
        setState(() {
          messages.add(TranscriptMessage.system('停止指令发送失败，正在自动重连'));
        });
        persistTranscriptSnapshotLater();
        return;
      }
    }

    setState(() {
      stopping = true;
      messages.add(TranscriptMessage.system('正在停止'));
    });
    persistTranscriptSnapshotLater();

    if (widget.demoMode) {
      await Future<void>.delayed(AppMotion.feedback);
      if (!mounted || !stopping) return;
      setState(() {
        running = false;
        stopping = false;
        runStartedAt = null;
        messages.add(TranscriptMessage.system('已停止'));
      });
      persistTranscriptSnapshotLater();
      unawaited(refreshWorkspaceChangeEcho());
      releaseQueuedPromptAfterTurn('stopped');

      return;
    }

    final requestedSessionId = activeSessionId;
    await Future<void>.delayed(networkTimeout);
    if (!mounted || !stopping || activeSessionId != requestedSessionId) return;
    setState(() {
      stopping = false;
      messages.add(TranscriptMessage.system('停止请求未确认，任务仍在运行'));
    });
    persistTranscriptSnapshotLater();
  }

  Future<void> beginNewConversation() async {
    if (directorySwitchBlocked) return;
    var engine = SessionEngine.claude;
    if (!widget.demoMode) {
      final selected = await showSessionEnginePicker(
        context,
        selected: activeSessionEngine,
      );
      if (selected == null || !mounted) return;
      engine = selected;
      if (directorySwitchBlocked) return;
      if (activeProjectId case final String projectId when running) {
        await createRemoteSession(projectId, engine);
        return;
      }
    }

    if (widget.demoMode) {
      setState(() {
        cancelSessionSelection();
        resetSessionOnlyEffort();
        modelName = null;
        contextWindow = null;
        remainingContext = null;
        clearStreamTextBatch(apply: false);
        transcriptJumpRequest = null;
        clearWorkspaceChangeEcho();
        clearSessionPeek();
        queuedPrompt = null;

        messages
          ..clear()
          ..add(TranscriptMessage.system('已开启新对话'));
        pendingAttachments.clear();
        uploadingAttachments = false;
        selectedPermissionMode = PermissionMode.auto;
        activePermissionMode = PermissionMode.auto;
      });
      persistTranscriptSnapshotLater();
      return;
    }

    final current = session;
    if (current == null) return;

    try {
      final res = await apiClient.post(
        current.origin,
        '/api/new-conversation',
        token: current.token,
        body: jsonEncode({'engine': engine.wireName}),
        jsonBody: true,
        timeout: networkTimeout,
      );
      if (res.statusCode == 401) {
        if (!mounted || session != current) return;
        await tokenStore.clear();
        await clearTranscriptStore();
        await logoutDemoDevice();
        if (mounted) setState(() => pairError = '无法恢复连接，请重新扫码');
        return;
      }
      if (res.statusCode != 200) throw StateError('new_conversation_failed');
      if (!mounted || session != current) return;
      final body = jsonDecode(res.body);
      setState(() {
        cancelSessionSelection();
        resetSessionOnlyEffort();
        if (body is Map<String, dynamic> && body['sessionId'] is String) {
          changeActiveSession(body['sessionId'] as String);
        }
        remoteTranscriptRevision = 0;
        activeRunId = null;
        runStartedAt = null;
        modelName = null;
        contextWindow = null;
        remainingContext = null;
        clearStreamTextBatch(apply: false);
        transcriptJumpRequest = null;
        clearWorkspaceChangeEcho();
        clearSessionPeek();
        queuedPrompt = null;

        messages.clear();
        pendingAttachments.clear();
        uploadingAttachments = false;
        pendingPermissions.clear();
        respondingPermissionIds.clear();
        selectedPermissionMode = PermissionMode.auto;
        activePermissionMode = PermissionMode.auto;
      });
      persistTranscriptSnapshotLater();
    } catch (_) {
      if (!mounted || session != current) return;
      setState(() {
        messages.add(TranscriptMessage.system('开启新对话失败，请重试'));
      });
      persistTranscriptSnapshotLater();
    }
  }

  void fillPrompt(String text) {
    if (queuedPrompt != null || viewingSessionId != null) return;
    promptController.text = text;
    promptController.selection = TextSelection.collapsed(offset: text.length);
  }

  Future<void> logoutDemoDevice() async {
    closeWs();
    await clearTranscriptStore();
    if (!mounted) return;
    setState(() {
      session = null;
      route = ShellRoute.pair;
      running = false;
      stopping = false;
      wsReady = false;
      remoteOffline = false;
      multiDeviceSupported = false;
      parallelCodexSupported = false;
      pausedQrRaw = null;
      modelName = null;
      contextWindow = null;
      remainingContext = null;
      clearStreamTextBatch(apply: false);
      transcriptJumpRequest = null;
      clearWorkspaceChangeEcho();
      clearSessionPeek();
      queuedPrompt = null;

      messages.clear();
      commands.clear();
      commandEntries.clear();
      resetCommandCatalog();
      projects.clear();
      remoteSessions.clear();
      activeProjectId = null;
      changeActiveSession(null);
      activeRunId = null;
      runStartedAt = null;
      remoteTranscriptRevision = 0;
      allowBypassPermissions = false;
      selectedPermissionMode = PermissionMode.auto;
      activePermissionMode = PermissionMode.auto;
      pendingPermissions.clear();
      respondingPermissionIds.clear();
      promptController.clear();
      pendingAttachments.clear();
      uploadingAttachments = false;
    });
  }

  void resetScanner() {
    setState(() {
      pausedQrRaw = null;
      pairError = null;
    });
  }

  Future<void> logoutPairedDevice() async {
    final current = session;
    if (current != null && !widget.demoMode) {
      try {
        await apiClient.post(
          current.origin,
          '/api/logout',
          token: current.token,
          timeout: networkTimeout,
        );
      } catch (_) {
        // Local token is still cleared below.
      }
      await tokenStore.clear();
    }
    await logoutDemoDevice();
  }

  Future<RemoteStatus> fetchStatus(SavedSession saved) async {
    final res = await apiClient.get(
      saved.origin,
      '/api/status',
      token: saved.token,
      timeout: networkTimeout,
    );
    if (res.statusCode == 401) throw const UnauthorizedSession();
    if (res.statusCode != 200) throw StateError('status_failed');
    return RemoteStatus.fromJson(jsonDecode(res.body) as Map<String, dynamic>);
  }

  void openWorkspace() {
    openWorkspaceAt();
  }

  void openWorkspaceAt({int tab = 0, String? path}) {
    final current = session;
    if (current == null) return;
    showWorkspaceDrawer(
      context,
      origin: current.origin,
      token: current.token,
      workspaceName: current.workspaceName,
      demoMode: widget.demoMode,
      initialTab: tab,
      initialPath: path,
    );
  }

  void openWorkspacePath(String path) {
    openWorkspaceAt(path: path);
  }

  void openWorkspaceChanges(String? path) {
    openWorkspaceAt(tab: 1, path: path ?? workspaceChangeEcho?.focusPath);
  }

  void clearWorkspaceChangeEcho() {
    workspaceEchoGeneration += 1;
    workspaceChangeEcho = null;
    workspaceChangeBaseline = null;
  }

  Future<WorkspaceSnapshot?> readWorkspaceSnapshot(SavedSession current) async {
    final sessionId = activeSessionId;
    final generation = workspaceEchoGeneration;
    final api = WorkspaceApi(
      origin: current.origin,
      token: current.token,
      demoMode: widget.demoMode,
    );
    try {
      for (var attempt = 0; attempt < 2; attempt++) {
        if (!isCurrentConnection(current) ||
            activeSessionId != sessionId ||
            generation != workspaceEchoGeneration) {
          return null;
        }
        try {
          return await api.snapshot();
        } catch (_) {
          if (attempt == 0) {
            await Future<void>.delayed(const Duration(milliseconds: 300));
          }
        }
      }
      return null;
    } finally {
      api.close();
    }
  }

  Future<void> refreshWorkspaceChangeEcho() async {
    final current = session;
    final baseline = workspaceChangeBaseline;
    if (current == null || baseline == null) return;
    final generation = ++workspaceEchoGeneration;
    final snapshot = await readWorkspaceSnapshot(current);
    if (!mounted || generation != workspaceEchoGeneration || snapshot == null) {
      return;
    }
    final changes = snapshot.changedPathsSince(baseline);
    setState(() {
      workspaceChangeEcho = changes.isEmpty
          ? null
          : WorkspaceChangeEcho(
              changeCount: changes.length,
              paths: changes,
              branch: snapshot.branch,
            );
    });
  }

  void applyCatalog(RemoteProjectCatalog? catalog) {
    if (catalog == null) return;
    if (selectingSessionId != null &&
        catalog.activeSessionId != selectingSessionId) {
      return;
    }
    if (catalog.activeSessionId == selectingSessionId) {
      selectionCatalogReceived = true;
    }
    final changedSession =
        activeSessionId != catalog.activeSessionId &&
        (activeSessionId != null || messages.isNotEmpty);
    final clearEcho = workspaceEchoShouldClear(
      currentSessionId: activeSessionId,
      nextSessionId: catalog.activeSessionId,
      currentWorkspaceDir: session?.workspaceDir,
      nextWorkspaceDir: catalog.activeProject?.path,
    );
    if (changedSession && activeSessionId != null) {
      cacheSessionTranscript(activeSessionId!, messages);
    }
    activeProjectId = catalog.activeProjectId;
    changeActiveSession(catalog.activeSessionId);
    if (changedSession) {
      transcriptMotion.reset();
      // Match WS catalog handling so HTTP rename/archive/delete cannot leave
      // the previous session's transcript under the new activeSessionId.
      uploadingAttachments = false;
      running = catalog.sessions.any(
        (item) => item.id == catalog.activeSessionId && item.running,
      );
      stopping = false;
      currentRunFailed = false;
      activeRunId = null;
      runStartedAt = null;
      pendingAttachments.clear();
      remoteTranscriptRevision = 0;
      clearStreamTextBatch(apply: false);
      messages.clear();
      commands.clear();
      commandEntries.clear();
      resetCommandCatalog();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) handlePromptChanged();
      });
      pendingPermissions.clear();
      respondingPermissionIds.clear();
      setSessionInfo(
        modelName: null,
        contextWindow: null,
        remainingContext: null,
      );
      selectedPermissionMode = PermissionMode.auto;
      activePermissionMode = PermissionMode.auto;
      if (selectingSessionId == null) clearSessionPeek();
      queuedPrompt = null;
    }
    if (clearEcho) {
      clearWorkspaceChangeEcho();
    }
    projects
      ..clear()
      ..addAll(catalog.projects);
    remoteSessions
      ..clear()
      ..addAll(catalog.sessions);
    lastCodexQuestion.removeWhere(
      (id, _) => !remoteSessions.any((s) => s.id == id && s.running),
    );
    final project = catalog.activeProject;
    if (project != null && session != null) {
      session = session!.copyWith(workspaceDir: project.path);
    }
    sessionCatalog.value = catalog;
  }

  Future<void> openNativeSessionPicker() async {
    final current = session;
    if (current == null) return;
    final api = NativeSessionApi(
      client: apiClient,
      origin: current.origin,
      token: current.token,
    );
    Future<T> request<T>(Future<T> Function() operation) async {
      if (!isCurrentConnection(current)) {
        throw const NativeSessionException('connection_changed');
      }
      try {
        final result = await operation();
        if (!isCurrentConnection(current)) {
          throw const NativeSessionException('connection_changed');
        }
        return result;
      } on NativeSessionException catch (failure) {
        if (!mounted) rethrow;
        if (failure.statusCode == 401 && isCurrentConnection(current)) {
          Navigator.of(context).popUntil((route) => route.isFirst);
          await recoverUnauthorizedSession();
        }
        rethrow;
      }
    }

    directoryBusy.value = directorySwitchBlocked;
    await Navigator.of(context).push<void>(
      AppMaterialPageRoute<void>(
        reduceMotion: MediaQuery.disableAnimationsOf(context),
        builder: (_) => NativeSessionPickerPage(
          initialEngine: activeSessionEngine,
          busyListenable: directoryBusy,
          onList: (engine, cursor) => request(() => api.list(engine, cursor)),
          onSync: (target) async {
            if (directorySwitchBlocked ||
                running ||
                remoteSessions.any((item) => item.running)) {
              throw const NativeSessionException('claude_is_busy');
            }
            final previousSessionId = activeSessionId;
            final selectionGeneration = sessionSelectionGeneration;
            final result = await request(() => api.sync(target));
            if (selectionGeneration != sessionSelectionGeneration &&
                selectingSessionId != null) {
              throw const NativeSessionException('connection_changed');
            }
            if (activeSessionId != previousSessionId &&
                activeSessionId != result.catalog.activeSessionId) {
              throw const NativeSessionException('connection_changed');
            }
            setState(() {
              cancelSessionSelection();
              if (previousSessionId != result.catalog.activeSessionId) {
                resetSessionOnlyEffort();
              }
              clearSessionPeek();
              transcriptJumpRequest = null;
              applyCatalog(result.catalog);
            });
            handleWsMessage(result.transcript);
            if (session != null) await tokenStore.save(session!);
            persistTranscriptSnapshotLater();
          },
        ),
      ),
    );
  }

  Future<void> openDirectoryPicker({SessionEngine? initialEngine}) async {
    final current = session;
    if (current == null) return;
    final api = DirectoryApi(
      client: apiClient,
      origin: current.origin,
      token: current.token,
    );
    bool sameConnection() =>
        mounted &&
        session?.origin == current.origin &&
        session?.token == current.token;
    Future<T> request<T>(Future<T> Function() operation) async {
      if (!sameConnection()) {
        throw const DirectoryRequestException('connection_changed');
      }
      try {
        final result = await operation();
        if (!sameConnection()) {
          throw const DirectoryRequestException('connection_changed');
        }
        return result;
      } on DirectoryRequestException catch (failure) {
        if (!mounted) rethrow;
        if (failure.statusCode == 401 && sameConnection()) {
          Navigator.of(context).popUntil((route) => route.isFirst);
          await recoverUnauthorizedSession();
        }
        rethrow;
      }
    }

    directoryBusy.value = directorySwitchBlocked;
    await Navigator.of(context).push<void>(
      AppMaterialPageRoute<void>(
        reduceMotion: MediaQuery.disableAnimationsOf(context),
        builder: (_) => DirectoryPickerPage(
          currentPath: current.workspaceDir,
          recentProjects: List.of(projects),
          initialEngine: initialEngine ?? activeSessionEngine,
          busyListenable: directoryBusy,
          onBrowse: (path) => request(() => api.browse(path)),
          onCreate: (path, engine) async {
            if (directorySwitchBlocked) {
              throw const DirectoryRequestException('directory_busy');
            }
            final previousSessionId = activeSessionId;
            final selectionGeneration = sessionSelectionGeneration;
            final catalog = await request(
              () => api.createSession(path, engine),
            );
            if (selectionGeneration != sessionSelectionGeneration &&
                selectingSessionId != null) {
              throw const DirectoryRequestException('connection_changed');
            }
            if (activeSessionId != previousSessionId &&
                activeSessionId != catalog.activeSessionId) {
              throw const DirectoryRequestException('connection_changed');
            }
            setState(() {
              cancelSessionSelection();
              resetSessionOnlyEffort();
              clearSessionPeek();
              transcriptJumpRequest = null;
              applyCatalog(catalog);
            });
            final snapshot =
                cachedSessionTranscript(catalog.activeSessionId)?.snapshot;
            if (snapshot != null) {
              applyRemoteTranscriptSnapshot(catalog.activeSessionId, snapshot);
            }
            if (session != null) await tokenStore.save(session!);
            persistTranscriptSnapshotLater();
          },
        ),
      ),
    );
  }

  Widget buildSessionRail() {
    return SessionRail(
      onClose: () => setState(() => sessionRailVisible = false),
      projects: projects,
      sessions: remoteSessions,
      activeProjectId: activeProjectId,
      activeSessionId: activeSessionId,
      viewingSessionId: viewingSessionId,
      running: directorySwitchBlocked,
      catalogListenable: sessionCatalog,
      busyListenable: directoryBusy,
      onSelect: selectRemoteSession,
      onSyncDesktop: widget.demoMode
          ? null
          : () => unawaited(openNativeSessionPicker()),
      onOpenDirectory: widget.demoMode
          ? null
          : (engine) => unawaited(openDirectoryPicker(initialEngine: engine)),
      onSearchResult: openRemoteSearchResult,
      onCreate: (projectId, engine) =>
          createRemoteSession(projectId, engine, reportError: false),
      onRename: (id, title) =>
          renameRemoteSession(id, title, reportError: false),
      onArchive: (id) => archiveRemoteSession(id, reportError: false),
      onDelete: (id) => deleteRemoteSession(id, reportError: false),
      onRestore: (id) => updateSessionMetadata(id, 'restore'),
      onPin: (id, pinned) => updateSessionMetadata(id, 'pin', pinned: pinned),
      onSearch: searchRemoteSessions,
    );
  }

  void openSessions() {
    if (projects.isEmpty || ModalRoute.of(context)?.isCurrent == false) return;
    if (isExpandedWindow(context) && route == ShellRoute.chat) {
      setState(() => sessionRailVisible = !sessionRailVisible);
      return;
    }
    directoryBusy.value = directorySwitchBlocked;
    showSessionNavigator(
      context,
      projects: projects,
      sessions: remoteSessions,
      activeProjectId: activeProjectId,
      activeSessionId: activeSessionId,
      viewingSessionId: viewingSessionId,
      running: directorySwitchBlocked,
      catalogListenable: sessionCatalog,
      busyListenable: directoryBusy,
      onSelect: selectRemoteSession,
      onSyncDesktop: widget.demoMode
          ? null
          : () => unawaited(openNativeSessionPicker()),
      onOpenDirectory: widget.demoMode
          ? null
          : (engine) => unawaited(openDirectoryPicker(initialEngine: engine)),
      onSearchResult: openRemoteSearchResult,
      onCreate: (projectId, engine) =>
          createRemoteSession(projectId, engine, reportError: false),
      onRename: (id, title) =>
          renameRemoteSession(id, title, reportError: false),
      onArchive: (id) => archiveRemoteSession(id, reportError: false),
      onDelete: (id) => deleteRemoteSession(id, reportError: false),
      onRestore: (id) => updateSessionMetadata(id, 'restore'),
      onPin: (id, pinned) => updateSessionMetadata(id, 'pin', pinned: pinned),
      onSearch: searchRemoteSessions,
    );
  }

  Future<List<RemoteDevice>> fetchPairedDevices() async {
    final current = session;
    if (current == null) throw StateError('connection_changed');
    final res = await apiClient.get(
      current.origin,
      '/api/devices',
      token: current.token,
      timeout: networkTimeout,
    );
    if (res.statusCode == 401) {
      if (session == current) await recoverUnauthorizedSession();
      throw const UnauthorizedSession();
    }
    if (res.statusCode != 200) throw StateError('device_list_failed');
    final body = jsonDecode(res.body);
    if (body is! Map<String, dynamic> || body['devices'] is! List) {
      throw const FormatException('bad_device_list_response');
    }
    return (body['devices'] as List)
        .whereType<Map>()
        .map((item) => RemoteDevice.tryParse(Map<String, dynamic>.from(item)))
        .whereType<RemoteDevice>()
        .toList();
  }

  Future<bool> revokePairedDevice(String deviceId) async {
    final current = session;
    if (current == null) throw StateError('connection_changed');
    final res = await apiClient.post(
      current.origin,
      '/api/devices/${Uri.encodeComponent(deviceId)}/revoke',
      token: current.token,
      timeout: networkTimeout,
    );
    if (res.statusCode == 401) {
      if (session == current) await recoverUnauthorizedSession();
      throw const UnauthorizedSession();
    }
    if (res.statusCode == 404) return false;
    if (res.statusCode != 200) throw StateError('device_revoke_failed');
    devicesRevision.value += 1;
    return true;
  }

  Future<void> openDeviceManager() async {
    final current = session;
    if (current == null || !multiDeviceSupported) return;
    await showDeviceManagerSheet(
      context,
      revisionListenable: devicesRevision,
      fetchDevices: fetchPairedDevices,
      revokeDevice: revokePairedDevice,
      onSelfRevoked: () => unawaited(recoverUnauthorizedSession()),
    );
  }

  Future<List<RemoteSessionSearchResult>> searchRemoteSessions(
    String query, {
    String? projectId,
    SessionEngine? engine,
    bool? archived,
  }) async {
    if (widget.demoMode) return const [];
    final current = session;
    if (current == null) return const [];
    final encodedQuery = Uri(
      queryParameters: {
        'q': query,
        'limit': '50',
        'projectId': ?projectId,
        if (engine != null) 'engine': engine.wireName,
        if (archived != null) 'archived': '$archived',
      },
    ).query;
    final res = await apiClient.get(
      current.origin,
      '/api/search/sessions?$encodedQuery',
      token: current.token,
      timeout: networkTimeout,
    );
    if (!isCurrentConnection(current)) throw StateError('connection_changed');
    if (res.statusCode == 401) {
      if (session == current) await recoverUnauthorizedSession();
      throw const UnauthorizedSession();
    }
    if (res.statusCode != 200) throw StateError('session_search_failed');
    final body = jsonDecode(res.body);
    if (body is! Map<String, dynamic> || body['results'] is! List) {
      throw const FormatException('bad_session_search_response');
    }
    return (body['results'] as List)
        .whereType<Map>()
        .map(
          (item) => RemoteSessionSearchResult.tryParse(
            Map<String, dynamic>.from(item),
          ),
        )
        .whereType<RemoteSessionSearchResult>()
        .toList();
  }

  SessionPeekView? currentSessionPeek() {
    final sessionId = viewingSessionId;
    if (sessionId == null) return null;
    return SessionPeekView(
      sessionId: sessionId,
      title: peekTitle ?? '会话',
      messages: peekMessages,
      loading: peekLoading,
      failed: peekFailed,
      liveRunning: running,
      hasLiveUpdate: messages.length > liveMessageCountAtPeek,
      queuedPreview: queuedPrompt?.preview,
      switching: selectingSessionId == sessionId,
    );
  }

  void clearSessionPeek() {
    peekGeneration += 1;
    if (viewingSessionId != null &&
        transcriptJumpRequest?.sessionId == viewingSessionId) {
      transcriptJumpRequest = null;
    }
    viewingSessionId = null;
    peekTitle = null;
    peekMessages = [];
    peekLoading = false;
    peekFailed = false;
  }

  void restoreQueuedPrompt() {
    final queued = queuedPrompt;
    if (queued == null) return;
    queuedPrompt = null;
    if (promptController.text.trim().isEmpty && pendingAttachments.isEmpty) {
      promptController.text = queued.text;
      promptController.selection = TextSelection.collapsed(
        offset: queued.text.length,
      );
      pendingAttachments.addAll(queued.attachments);
      selectedPermissionMode = queued.permissionMode;
      selectedCodexSandboxMode = queued.codexSandboxMode;
    }
  }

  void releaseQueuedPromptIfTurnIdle() {
    if (queuedPrompt == null || running || uploadingAttachments) return;
    setState(restoreQueuedPrompt);
  }

  void reconcileIdleRun(bool wasRunning) {
    if (!wasRunning || running) return;
    unawaited(refreshWorkspaceChangeEcho());
    releaseQueuedPromptIfTurnIdle();
  }

  void releaseQueuedPromptAfterTurn(String endType) {
    if (queuedPrompt == null) return;
    if (queuedPromptReleaseForTurn(endType) == QueuedPromptRelease.send) {
      unawaited(flushQueuedPromptSend());
      return;
    }
    setState(restoreQueuedPrompt);
  }

  Future<void> flushQueuedPromptSend() async {
    final queued = queuedPrompt;
    if (queued == null) return;
    queuedPrompt = null;
    if (viewingSessionId != null) {
      setState(clearSessionPeek);
    }
    if (!mounted ||
        !shouldFlushQueuedPrompt(
          running: running,
          uploading: uploadingAttachments,
          queuedSessionId: queued.sessionId,
          activeSessionId: activeSessionId,
        )) {
      queuedPrompt = queued;
      return;
    }
    setState(() {
      promptController.text = queued.text;
      promptController.selection = TextSelection.collapsed(
        offset: queued.text.length,
      );
      pendingAttachments
        ..clear()
        ..addAll(queued.attachments);
      selectedPermissionMode = queued.permissionMode;
      selectedCodexSandboxMode = queued.codexSandboxMode;
    });
    await sendPrompt();
  }

  Future<void> openSessionPeek(
    RemoteSessionSummary target, {
    TranscriptJumpRequest? jump,
  }) async {
    sessionSelectionGeneration++;
    selectingSessionId = null;
    expectedSelectionCatalogId = null;
    final generation = ++peekGeneration;
    setState(() {
      viewingSessionId = target.id;
      peekTitle = target.title;
      peekMessages = cachedSessionTranscript(target.id)?.messages ?? [];
      peekLoading = cachedSessionTranscript(target.id) == null;
      peekFailed = false;
      liveMessageCountAtPeek = messages.length;
      transcriptJumpRequest = jump;
    });
    try {
      final payload = widget.demoMode
          ? SessionPeekPayload(
              sessionId: target.id,
              projectId: target.projectId,
              title: target.title,
              messages: demoSessionPeekMessages(target.id),
            )
          : await fetchSessionPeek(target.id);
      if (!mounted || generation != peekGeneration) return;
      if (payload == null) {
        setState(() {
          peekLoading = false;
          peekFailed = true;
        });
        return;
      }
      setState(() {
        cacheSessionTranscript(
          target.id,
          payload.messages,
          snapshot: payload.snapshot,
        );
        peekTitle = payload.title;
        peekMessages =
            cachedSessionTranscript(target.id)?.messages ?? payload.messages;
        peekLoading = false;
        peekFailed = false;
      });
    } catch (_) {
      if (!mounted || generation != peekGeneration) return;
      setState(() {
        peekLoading = false;
        peekFailed = true;
      });
    }
  }

  Future<SessionPeekPayload?> fetchSessionPeek(String sessionId, {String? before}) async {
    final current = session;
    if (current == null) return null;
    final res = await apiClient.get(
      current.origin,
      '/api/sessions/${Uri.encodeComponent(sessionId)}?cached=1'
          '${before == null ? '' : '&before=${Uri.encodeQueryComponent(before)}'}',
      token: current.token,
      timeout: networkTimeout,
    );
    if (!isCurrentConnection(current)) return null;
    if (res.statusCode == 409 && before != null) throw StateError('transcript_history_changed');
    if (res.statusCode == 401) {
      await recoverUnauthorizedSession();
      return null;
    }
    if (res.statusCode != 200) return null;
    final body = jsonDecode(res.body);
    if (body is! Map<String, dynamic>) return null;
    final payload = SessionPeekPayload.tryParse(body);
    return payload?.sessionId == sessionId ? payload : null;
  }

  void selectRemoteSession(String sessionId) {
    selectRemoteSessionWithJump(sessionId);
  }

  void openRemoteSearchResult(RemoteSessionSearchResult result) {
    final jump = result.messageIndex < 0
        ? null
        : TranscriptJumpRequest(
            generation: ++transcriptJumpGeneration,
            sessionId: result.sessionId,
            messageIndex: result.messageIndex,
            role: result.role,
            snippet: result.snippet,
          );
    if (result.sessionId == activeSessionId && jump == null) {
      if (viewingSessionId != null) {
        selectRemoteSessionWithJump(result.sessionId);
        return;
      }
      ScaffoldMessenger.maybeOf(
        context,
      )?.showSnackBar(const SnackBar(content: Text('当前已在这个会话')));
      return;
    }
    selectRemoteSessionWithJump(result.sessionId, jump: jump);
  }

  bool selectRemoteSessionWithJump(
    String sessionId, {
    TranscriptJumpRequest? jump,
  }) {
    if (sessionId == selectingSessionId && !peekFailed) return true;
    if (sessionId == activeSessionId && selectingSessionId == null) {
      final wasPeeking = viewingSessionId != null;
      if (!wasPeeking && jump == null) return false;
      setState(() {
        if (wasPeeking) clearSessionPeek();
        if (jump != null) transcriptJumpRequest = jump;
      });
      return true;
    }
    if (uploadingAttachments) return false;
    RemoteSessionSummary? target;
    for (final item in remoteSessions) {
      if (item.id == sessionId) {
        target = item;
        break;
      }
    }
    if (target == null) return false;
    if (target.archived) {
      if (pendingPermissions.isNotEmpty) return false;
      unawaited(openSessionPeek(target, jump: jump));
      return true;
    }
    final intent = sessionOpenIntent(
      targetSessionId: sessionId,
      activeSessionId: activeSessionId,
      running: runningBlocksSessionSwitch,
      uploading: uploadingAttachments,
      wsReady: wsReady,
      archived: target.archived,
    );
    if (intent == SessionOpenIntent.peek) {
      if (pendingPermissions.isNotEmpty) return false;
      unawaited(openSessionPeek(target, jump: jump));
      return true;
    }
    if (intent != SessionOpenIntent.switchActive &&
        intent != SessionOpenIntent.jumpInPlace) {
      return false;
    }
    if (widget.demoMode) {
      final selected = target;
      setState(() {
        clearSessionPeek();
        transcriptJumpRequest = jump;
        if (selectedEffort == ClaudeEffortPreference.max) {
          resetSessionOnlyEffort();
        }
        changeActiveSession(selected.id);
        activeProjectId = selected.projectId;
        queuedPrompt = null;
        pendingAttachments.clear();
        pendingPermissions.clear();
        respondingPermissionIds.clear();
        uploadingAttachments = false;
        stopping = false;
        remoteTranscriptRevision = 0;
        clearStreamTextBatch(apply: false);
        clearWorkspaceChangeEcho();
        messages
          ..clear()
          ..addAll(demoSessionPeekMessages(selected.id));
        for (final project in projects) {
          if (project.id == selected.projectId && session != null) {
            session = session!.copyWith(workspaceDir: project.path);
            break;
          }
        }
      });
      persistTranscriptSnapshotLater();
      return true;
    }
    final current = session;
    if (current == null) return false;
    if (activeSessionId != null) {
      cacheSessionTranscript(activeSessionId!, messages);
    }
    final generation = ++sessionSelectionGeneration;
    setState(() {
      clearSessionPeek();
      selectingSessionId = sessionId;
      expectedSelectionCatalogId = sessionId;
      selectionCatalogReceived = false;
      viewingSessionId = sessionId;
      peekTitle = target!.title;
      peekMessages = cachedSessionTranscript(sessionId)?.messages ?? [];
      peekLoading = cachedSessionTranscript(sessionId) == null;
      peekFailed = false;
      transcriptJumpRequest = jump;
    });
    // Reading the new view never waits behind an older activation request.
    if (peekLoading) {
      unawaited(readSelectedSession(sessionId, current, generation));
    }
    sessionSelectionOperation = sessionSelectionOperation.then((_) async {
      if (!isCurrentConnection(current) ||
          generation != sessionSelectionGeneration) {
        return;
      }
      final acknowledged = Completer<void>();
      sessionSelectionAcknowledged = acknowledged;
      Timer? fallbackTimer;
      try {
        if (wsReady &&
            wsClient.send({'type': 'select_session', 'sessionId': sessionId})) {
          final fallback = Completer<void>();
          fallbackTimer = Timer(const Duration(seconds: 2), fallback.complete);
          await Future.any([acknowledged.future, fallback.future]);
        }
        if (!isCurrentConnection(current) ||
            generation != sessionSelectionGeneration) {
          return;
        }
        await Future.any([
          requestSessionSelection(current, sessionId, generation),
          acknowledged.future,
        ]);
      } finally {
        fallbackTimer?.cancel();
        if (identical(sessionSelectionAcknowledged, acknowledged)) {
          sessionSelectionAcknowledged = null;
        }
      }
    });
    if (wsClient.isActive) unawaited(wsClient.ensureConnected(retryNow: true));
    return true;
  }

  ({int revision, List<TranscriptMessage> messages, RemoteTranscriptSnapshot? snapshot})?
  cachedSessionTranscript(String id) {
    final current = session;
    return current == null
        ? null
        : sessionTranscriptCache[(current.origin, current.token, id)];
  }

  Future<void> readSelectedSession(
    String id,
    SavedSession current,
    int generation,
  ) async {
    try {
      final payload = await fetchSessionPeek(id);
      if (!isCurrentConnection(current) ||
          generation != sessionSelectionGeneration ||
          payload == null) {
        return;
      }
      setState(() {
        cacheSessionTranscript(id, payload.messages, snapshot: payload.snapshot);
        peekMessages = cachedSessionTranscript(id)!.messages;
        peekTitle = payload.title;
        peekLoading = false;
      });
    } catch (_) {
      // Activation can still deliver the snapshot; its failure owns the retry.
    }
  }

  void cacheSessionTranscript(
    String id,
    List<TranscriptMessage> transcript, {
    RemoteTranscriptSnapshot? snapshot,
  }) {
    final current = session;
    if (current == null) return;
    final key = (current.origin, current.token, id);
    final previousSnapshot = sessionTranscriptCache[key]?.snapshot;
    snapshot = snapshot?.retainEarlier(previousSnapshot) ?? previousSnapshot?.withMessages(transcript);
    final nextRevision = snapshot?.revision ?? remoteTranscriptRevision;
    if ((sessionTranscriptCache[key]?.revision ?? -1) > nextRevision) return;
    sessionTranscriptCache.remove(key);
    sessionTranscriptCache[key] = (
      revision: nextRevision,
      messages: List<TranscriptMessage>.of(snapshot?.messages ?? transcript),
      snapshot: snapshot ?? previousSnapshot,
    );
    while (sessionTranscriptCache.length > 6) {
      sessionTranscriptCache.remove(sessionTranscriptCache.keys.first);
    }
  }

  Future<void> loadEarlierMessages(String id) async {
    final current = session;
    if (current == null) return;
    final key = (current.origin, current.token, id);
    final cursor = cachedSessionTranscript(id)?.snapshot?.olderCursor;
    if (cursor == null || historyReads.contains(key)) return;
    setState(() {
      historyReads.add(key);
      historyReadFailures.remove(key);
    });
    try {
      SessionPeekPayload? payload;
      var reset = false;
      try {
        payload = await fetchSessionPeek(id, before: cursor);
      } on StateError catch (error) {
        if (error.message != 'transcript_history_changed') rethrow;
        payload = await fetchSessionPeek(id);
        reset = true;
      }
      if (!isCurrentConnection(current)) return;
      if (payload?.snapshot == null) throw StateError('history_read_failed');
      if (id == activeSessionId) {
        clearStreamTextBatch(apply: true);
        cacheSessionTranscript(id, messages);
      }
      final previous = cachedSessionTranscript(id)?.snapshot;
      if (previous == null || previous.olderCursor != cursor) return;
      final merged = reset ? payload!.snapshot : previous.prepend(payload!.snapshot!);
      if (merged == null) throw StateError('history_read_failed');
      setState(() {
        sessionTranscriptCache.remove(key);
        cacheSessionTranscript(id, merged.messages, snapshot: merged);
        if (viewingSessionId == id) peekMessages = merged.messages;
        if (activeSessionId == id && selectingSessionId == null) {
          messages..clear()..addAll(merged.messages);
        }
      });
    } catch (_) {
      if (isCurrentConnection(current)) setState(() => historyReadFailures.add(key));
    } finally {
      if (mounted) setState(() => historyReads.remove(key));
    }
  }

  Future<void> requestSessionSelection(
    SavedSession current,
    String sessionId,
    int generation,
  ) async {
    bool isCurrent() =>
        isCurrentConnection(current) &&
        generation == sessionSelectionGeneration;
    try {
      final res = await apiClient.post(
        current.origin,
        '/api/sessions/${Uri.encodeComponent(sessionId)}/select',
        token: current.token,
        timeout: networkTimeout,
      );
      if (!isCurrent()) return;
      if (res.statusCode == 401) throw const UnauthorizedSession();
      if (res.statusCode != 200) throw StateError('select_session_failed');
      final body = jsonDecode(res.body) as Map<String, dynamic>;
      final catalog = RemoteProjectCatalog.tryParse(body);
      if (catalog == null || catalog.activeSessionId != sessionId) {
        throw const FormatException('bad_select_session_response');
      }
      var snapshot = body['transcript'];
      if (snapshot is! Map) {
        final history = await apiClient.get(
          current.origin,
          '/api/sessions/${Uri.encodeComponent(sessionId)}',
          token: current.token,
          timeout: networkTimeout,
        );
        if (!isCurrent()) return;
        if (history.statusCode == 401) throw const UnauthorizedSession();
        if (history.statusCode != 200) {
          throw StateError('select_session_failed');
        }
        snapshot = (jsonDecode(history.body) as Map)['transcript'];
      }
      if (snapshot is! Map) {
        throw const FormatException('bad_select_session_transcript');
      }
      final snapshotMap = snapshot is Map<String, dynamic>
          ? snapshot
          : Map<String, dynamic>.from(snapshot);
      final parsedSnapshot = RemoteTranscriptSnapshot.tryParse(snapshotMap);
      if (parsedSnapshot == null) {
        throw const FormatException('bad_select_session_transcript');
      }
      setState(() {
        resetSessionOnlyEffort();
        applyCatalog(catalog);
      });
      handleWsMessage(
        {
          ...snapshotMap,
          'type': 'transcript_snapshot',
          'sessionId': sessionId,
        },
        parsedSnapshot: parsedSnapshot,
      );
    } on UnauthorizedSession {
      if (isCurrent()) await recoverUnauthorizedSession();
    } catch (_) {
      if (!isCurrent()) return;
      setState(() {
        peekLoading = false;
        peekFailed = true;
      });
    }
  }

  void handleTranscriptJumpHandled(TranscriptJumpRequest request) {
    if (transcriptJumpRequest?.generation != request.generation) return;
    setState(() => transcriptJumpRequest = null);
  }

  bool isCurrentConnection(SavedSession saved) =>
      mounted &&
      session?.origin == saved.origin &&
      session?.token == saved.token;

  Future<void> createRemoteSession(
    String projectId,
    SessionEngine engine, {
    bool reportError = true,
  }) async {
    if (directorySwitchBlocked) {
      if (!reportError) throw StateError('claude_is_busy');
      return;
    }
    final current = session;
    if (current == null) {
      if (!reportError) throw StateError('connection_changed');
      return;
    }
    final selectionGeneration = sessionSelectionGeneration;
    try {
      final res = await apiClient.post(
        current.origin,
        '/api/projects/$projectId/sessions',
        token: current.token,
        body: jsonEncode({'engine': engine.wireName}),
        jsonBody: true,
        timeout: networkTimeout,
      );
      if (!isCurrentConnection(current)) return;
      if (res.statusCode == 401) throw const UnauthorizedSession();
      if (res.statusCode != 201) throw StateError('create_session_failed');
      if (!mounted || session != current) return;
      if (selectionGeneration != sessionSelectionGeneration &&
          selectingSessionId != null) {
        return;
      }
      final body = jsonDecode(res.body);
      final rawCatalog = body is Map<String, dynamic> ? body['catalog'] : null;
      final catalog = rawCatalog is Map<String, dynamic>
          ? RemoteProjectCatalog.tryParse(rawCatalog)
          : null;
      if (catalog == null) {
        throw const FormatException('bad_create_session_response');
      }
      setState(() {
        cancelSessionSelection();
        resetSessionOnlyEffort();
        applyCatalog(catalog);
      });
      final snapshot = cachedSessionTranscript(catalog.activeSessionId)?.snapshot;
      if (snapshot != null) {
        applyRemoteTranscriptSnapshot(catalog.activeSessionId, snapshot);
      }
      if (session != null) await tokenStore.save(session!);
      persistTranscriptSnapshotLater();
    } on UnauthorizedSession {
      if (isCurrentConnection(current)) await recoverUnauthorizedSession();
      if (!reportError) rethrow;
    } catch (_) {
      if (!mounted || session != current) return;
      if (!reportError) rethrow;
      setState(() => messages.add(TranscriptMessage.system('新建会话失败，请重试')));
    }
  }

  Future<void> renameRemoteSession(
    String sessionId,
    String title, {
    bool reportError = true,
  }) async {
    if (running || uploadingAttachments) return;
    final current = session;
    if (current == null) return;
    try {
      final res = await apiClient.post(
        current.origin,
        '/api/sessions/$sessionId/title',
        token: current.token,
        jsonBody: true,
        body: jsonEncode({'title': title}),
        timeout: networkTimeout,
      );
      if (!isCurrentConnection(current)) return;
      if (res.statusCode == 401) throw const UnauthorizedSession();
      if (res.statusCode != 200) throw StateError('rename_session_failed');
      final body = jsonDecode(res.body);
      if (body is Map<String, dynamic>) {
        final catalog = RemoteProjectCatalog.tryParse(body);
        if (catalog != null && session == current) {
          setState(() => applyCatalog(catalog));
        }
      }
    } on UnauthorizedSession {
      if (isCurrentConnection(current)) await recoverUnauthorizedSession();
      if (!reportError) rethrow;
    } catch (_) {
      if (!mounted || session != current) return;
      if (!reportError) rethrow;
      setState(() => messages.add(TranscriptMessage.system('重命名会话失败，请重试')));
    }
  }

  Future<void> archiveRemoteSession(
    String sessionId, {
    bool reportError = true,
  }) async {
    if (running || uploadingAttachments) return;
    final current = session;
    if (current == null) return;
    try {
      final res = await apiClient.post(
        current.origin,
        '/api/sessions/$sessionId/archive',
        token: current.token,
        timeout: networkTimeout,
      );
      if (!isCurrentConnection(current)) return;
      if (res.statusCode == 401) throw const UnauthorizedSession();
      if (res.statusCode != 200) {
        final error = jsonDecode(res.body);
        throw StateError(
          error is Map && error['error'] == 'last_session'
              ? 'last_session'
              : 'archive_session_failed',
        );
      }
      final body = jsonDecode(res.body);
      if (body is Map<String, dynamic>) {
        final catalog = RemoteProjectCatalog.tryParse(body);
        if (catalog != null && session == current) {
          setState(() => applyCatalog(catalog));
        }
      }
    } on UnauthorizedSession {
      if (isCurrentConnection(current)) await recoverUnauthorizedSession();
      if (!reportError) rethrow;
    } catch (_) {
      if (!mounted || session != current) return;
      if (!reportError) rethrow;
      setState(() => messages.add(TranscriptMessage.system('归档会话失败，请重试')));
    }
  }

  Future<void> deleteRemoteSession(
    String sessionId, {
    bool reportError = true,
  }) async {
    if (running || uploadingAttachments) return;
    final current = session;
    if (current == null) return;
    try {
      final res = await apiClient.delete(
        current.origin,
        '/api/sessions/$sessionId',
        token: current.token,
        timeout: networkTimeout,
      );
      if (!isCurrentConnection(current)) return;
      if (res.statusCode == 401) throw const UnauthorizedSession();
      if (res.statusCode != 200) throw StateError('delete_session_failed');
      final body = jsonDecode(res.body);
      if (body is Map<String, dynamic>) {
        final catalog = RemoteProjectCatalog.tryParse(body);
        if (catalog != null && session == current) {
          setState(() => applyCatalog(catalog));
        }
      }
      sessionMemoryStore.forget(sessionId);
    } on UnauthorizedSession {
      if (isCurrentConnection(current)) await recoverUnauthorizedSession();
      if (!reportError) rethrow;
    } catch (_) {
      if (!mounted || session != current) return;
      if (!reportError) rethrow;
      setState(() => messages.add(TranscriptMessage.system('删除会话失败，请重试')));
    }
  }

  Future<void> updateSessionMetadata(
    String sessionId,
    String action, {
    bool? pinned,
  }) async {
    if (running || uploadingAttachments) throw StateError('claude_is_busy');
    final current = session;
    if (current == null) throw StateError('connection_changed');
    final res = await apiClient.post(
      current.origin,
      '/api/sessions/${Uri.encodeComponent(sessionId)}/$action',
      token: current.token,
      jsonBody: pinned != null,
      body: pinned == null ? null : jsonEncode({'pinned': pinned}),
      timeout: networkTimeout,
    );
    if (!isCurrentConnection(current)) throw StateError('connection_changed');
    if (res.statusCode == 401) {
      if (session == current) await recoverUnauthorizedSession();
      throw const UnauthorizedSession();
    }
    if (res.statusCode != 200) throw StateError('session_update_failed');
    final body = jsonDecode(res.body);
    final catalog = body is Map<String, dynamic>
        ? RemoteProjectCatalog.tryParse(body)
        : null;
    if (catalog == null) throw const FormatException('bad_session_response');
    if (session == current) setState(() => applyCatalog(catalog));
  }

  Future<void> handleQr(String raw) async {
    if (handlingQr || pairing || raw == pausedQrRaw) return;
    setState(() {
      handlingQr = true;
      pausedQrRaw = raw;
      pairError = null;
    });

    try {
      final payload = PairingPayload.parse(raw);
      final confirmed = await showPairReviewSheet(context, payload);
      if (confirmed == true && mounted) await pairWithPayload(payload);
    } catch (err) {
      if (mounted) setState(() => pairError = errorText(err));
    } finally {
      if (mounted) setState(() => handlingQr = false);
    }
  }

  Future<void> pairWithPayload(PairingPayload payload) => pairWithCredential(
    payload.origin,
    {'nonce': payload.nonce},
    payload.deviceName,
  );

  Future<void> pairWithCode(Uri origin, String code) =>
      pairWithCredential(origin, {'code': code}, '电脑');

  Future<void> pairWithCredential(
    Uri origin,
    Map<String, String> credential,
    String deviceName,
  ) async {
    if (pairing) return;
    setState(() {
      pairing = true;
      pairError = null;
    });
    try {
      final res = await apiClient.post(
        origin,
        '/api/pair',
        jsonBody: true,
        body: jsonEncode({
          ...credential,
          'deviceName': await currentDeviceName(),
        }),
        timeout: networkTimeout,
      );
      if (res.statusCode == 429) throw StateError('pairing_code_locked');
      if (res.statusCode == 409) throw StateError('device_limit');
      if (res.statusCode == 401) throw StateError('invalid_pairing_code');
      if (res.statusCode != 200) throw StateError('pair_failed');
      final body = jsonDecode(res.body) as Map<String, dynamic>;
      final token = body['token'];
      if (token is! String || token.isEmpty) {
        throw StateError('bad_pair_response');
      }
      final saved = SavedSession(
        origin: origin,
        token: token,
        deviceName: body['deviceName'] as String? ?? deviceName,
        deviceId: body['deviceId'] as String?,
      );
      await tokenStore.save(saved);
      await clearTranscriptStore();
      if (!mounted) return;
      setState(() {
        session = saved;
        route = ShellRoute.chat;
        running = false;
        stopping = false;
        activeRunId = null;
        runStartedAt = null;
        remoteOffline = false;
        pausedQrRaw = null;
        pairError = null;
        modelName = null;
        contextWindow = null;
        remainingContext = null;
        messages.clear();
        commands.clear();
        commandEntries.clear();
        resetCommandCatalog();
        remoteTranscriptRevision = 0;
        allowBypassPermissions = false;
        selectedPermissionMode = PermissionMode.auto;
        activePermissionMode = PermissionMode.auto;
        pendingPermissions.clear();
        respondingPermissionIds.clear();
      });
      connectWs(saved);
    } catch (err) {
      if (mounted) {
        setState(() => pairError = err is FormatException
            ? '服务未返回有效的配对信息，请检查服务地址'
            : errorText(err));
      }
    } finally {
      if (mounted) setState(() => pairing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (directoryBusy.value != directorySwitchBlocked) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) directoryBusy.value = directorySwitchBlocked;
      });
    }
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final displayedSessionId = viewingSessionId ?? activeSessionId;
    final history = displayedSessionId == null ? null : cachedSessionTranscript(displayedSessionId)?.snapshot;
    final historyKey = session == null || displayedSessionId == null
        ? null : (session!.origin, session!.token, displayedSessionId);
    final screen = switch (route) {
      ShellRoute.boot => BootstrapScreen(phase: bootstrapPhase),
      ShellRoute.pair => PairScreen(
        enableCamera: widget.enableCamera,
        cameraPermissionService: cameraPermissionService,
        pairing: pairing,
        canResetScan: pausedQrRaw != null,
        error: pairError,
        onQr: handleQr,
        onCode: pairWithCode,
        onClearError: resetScanner,
        onDemoConnect: widget.demoMode ? connectDemoDevice : null,
      ),
      ShellRoute.chat => ChatScreen(
        messageStart: history?.messageStart ?? 0,
        onLoadEarlier: history?.olderCursor == null ? null
            : () => unawaited(loadEarlierMessages(displayedSessionId!)),
        historyLoading: historyReads.contains(historyKey),
        historyFailed: historyReadFailures.contains(historyKey),
        session: session,
        activeSessionId: activeSessionId,
        sessionMemoryStore: sessionMemoryStore,
        running: running,
        stopping: stopping,
        runStartedAt: runStartedAt,
        uploadingAttachments: uploadingAttachments,
        connected: wsReady,
        offline: remoteOffline,
        reconnectSnapshot: reconnectSnapshot,
        modelName: modelName,
        selectedModel: selectedModel,
        selectedCodexModel: selectedCodexModel,
        selectedCodexSpeed: selectedCodexSpeed,
        engine: activeSessionEngine,
        selectedEffort: selectedEffort,
        contextWindow: contextWindow,
        remainingContext: remainingContext,
        messages: messages,
        transcriptMotion: transcriptMotion,
        completionEvent: transcriptMotion.completionEvent,
        transcriptRevisionListenable: transcriptRevision,
        sessionInfoListenable: sessionInfo,
        transcriptJumpRequest: transcriptJumpRequest,
        readingFontScaleListenable: widget.readingFontScaleListenable,
        commands: commands,
        commandEntries: commandEntries,
        commandsLoading: commandsLoading,
        commandsFailed: commandsFailed,
        onRefreshCommands: () => unawaited(refreshCommandCatalog()),
        permissionMode: running ? activePermissionMode : selectedPermissionMode,
        allowBypassPermissions: allowBypassPermissions,
        codexSandboxModes: codexSandboxModes,
        codexSandboxMode: running
            ? activeCodexSandboxMode
            : selectedCodexSandboxMode,
        pendingPermissions: pendingPermissions,
        respondingPermissionIds: respondingPermissionIds,
        promptController: promptController,
        pendingAttachments: pendingAttachments,
        onFillPrompt: fillPrompt,
        onReconnect: reconnectNow,
        onOpenSettings: () => showSettingsSheet(
          context,
          session,
          notificationsEnabled,
          activeSessionEngine == SessionEngine.claude ? modelName : null,
          selectedModel,
          widget.readingFontScaleListenable.value,
          refreshConnection,
          setNotificationsEnabled,
          setModelPreference,
          widget.onReadingFontScaleChanged,
          logoutPairedDevice,
          onOpenDevices: multiDeviceSupported ? openDeviceManager : null,
          connectionTransport: wsClient.isAuthenticated
              ? reconnectSnapshot.transport
              : 'offline',
        ),
        onOpenModelPicker: openModelPicker,
        onEffortSelected: (effort) => unawaited(setEffortPreference(effort)),
        onNewConversation: directorySwitchBlocked ? null : beginNewConversation,
        onOpenSessions: openSessions,
        onOpenWorkspace: openWorkspace,
        onOpenWorkspaceChanges: openWorkspaceChanges,
        onOpenWorkspacePath: openWorkspacePath,
        workspaceChangeEcho: workspaceChangeEcho,
        onTranscriptJumpHandled: handleTranscriptJumpHandled,
        onPermissionModeSelected: selectPermissionMode,
        onCodexSandboxModeSelected: selectCodexSandboxMode,
        onPermissionAllow: (request) => respondToPermission(request, 'allow'),
        onPermissionDeny: (request) => respondToPermission(request, 'deny'),
        onAddAttachment: chooseAttachments,
        onRemoveAttachment: removePendingAttachment,
        onSend: sendPrompt,
        onRetryReply: (reply) => sendPrompt(retryReply: reply),
        onStop: stopRun,
        peek: currentSessionPeek(),
        onExitPeek: () {
          if (selectingSessionId != null && activeSessionId != null) {
            selectRemoteSessionWithJump(activeSessionId!);
          } else {
            setState(clearSessionPeek);
          }
        },
        onRetryPeek: () {
          final target = viewingSessionId;
          if (target != null) selectRemoteSessionWithJump(target);
        },
        queuedPreview: queuedPrompt?.preview,
        onCancelQueue: () => setState(restoreQueuedPrompt),
      ),
    };
    // Expanded windows (tablets, landscape desktops) keep the session list
    // mounted as a rail beside the chat instead of a modal sidebar.
    final showSessionRail = route == ShellRoute.chat &&
        sessionRailVisible &&
        projects.isNotEmpty &&
        isExpandedWindow(context);
    final shellChild = showSessionRail
        ? Row(
            key: const ValueKey('chat-session-rail'),
            children: [
              SafeArea(
                bottom: false,
                right: false,
                child: buildSessionRail(),
              ),
              Expanded(child: screen),
            ],
          )
        : screen;
    final colors = AppPalette.of(context);
    final dark = Theme.of(context).brightness == Brightness.dark;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        statusBarIconBrightness: dark ? Brightness.light : Brightness.dark,
        statusBarBrightness: dark ? Brightness.dark : Brightness.light,
        systemNavigationBarColor: colors.paper,
        systemNavigationBarIconBrightness: dark
            ? Brightness.light
            : Brightness.dark,
        systemNavigationBarDividerColor: Colors.transparent,
      ),
      child: AppBackground(
        customWallpaper: route == ShellRoute.chat,
        child: AnimatedSwitcher(
          key: const ValueKey('shell-route-switcher'),
          duration: reduceMotion ? Duration.zero : AppMotion.standard,
          reverseDuration: reduceMotion ? Duration.zero : AppMotion.fast,
          switchInCurve: AppMotion.enter,
          switchOutCurve: AppMotion.exit,
          transitionBuilder: (child, animation) {
            if (reduceMotion) return child;
            final offset = Tween<Offset>(
              begin: const Offset(0.035, 0),
              end: Offset.zero,
            ).animate(animation);
            // Fade+slide over a boundary: shell rasters are cached and each
            // transition frame only re-composites them.
            return FadeTransition(
              opacity: animation,
              child: SlideTransition(
                position: offset,
                child: SnapshotWhileAnimating(
                  animation: animation,
                  child: RepaintBoundary(child: child),
                ),
              ),
            );
          },
          child: KeyedSubtree(key: ValueKey(route), child: shellChild),
        ),
      ),
    );
  }
}

enum ShellRoute { boot, pair, chat }

enum BootstrapPhase {
  readingConnection('正在读取连接信息'),
  preparingPairing('正在准备配对'),
  restoringSession('正在恢复上次会话'),
  contactingHost('正在检查桌面主机');

  const BootstrapPhase(this.label);
  final String label;
}

class BootstrapScreen extends StatelessWidget {
  const BootstrapScreen({
    super.key,
    this.phase = BootstrapPhase.readingConnection,
  });

  final BootstrapPhase phase;

  @override
  Widget build(BuildContext context) {
    final colors = AppPalette.of(context);
    return ColoredBox(
      key: const ValueKey('boot'),
      color: colors.paper,
      child: SafeArea(
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                SmartIcon(
                  LucideIcons.monitorSmartphone,
                  size: AppIconSizes.hero,
                  color: colors.ink,
                ),
                const SizedBox(height: 20),
                Text(
                  'CC Remote',
                  style: Theme.of(context).textTheme.headlineSmall,
                ),
                const SizedBox(height: 12),
                Semantics(
                  liveRegion: true,
                  child: Text(
                    phase.label,
                    style: TextStyle(color: colors.muted),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class PairScreen extends StatefulWidget {
  const PairScreen({
    super.key,
    required this.enableCamera,
    this.cameraPermissionService,
    required this.pairing,
    required this.canResetScan,
    required this.onQr,
    this.onCode,
    required this.onClearError,
    this.error,
    this.onDemoConnect,
  });

  final bool enableCamera;
  final CameraPermissionService? cameraPermissionService;
  final bool pairing;
  final bool canResetScan;
  final String? error;
  final ValueChanged<String> onQr;
  final void Function(Uri origin, String code)? onCode;
  final VoidCallback onClearError;
  final VoidCallback? onDemoConnect;

  @override
  State<PairScreen> createState() => _PairScreenState();
}

class _PairScreenState extends State<PairScreen> with WidgetsBindingObserver {
  late final CameraPermissionService cameraPermissionService =
      widget.cameraPermissionService ?? const SystemCameraPermissionService();
  late final MobileScannerController scannerController =
      MobileScannerController(autoStart: false);
  CameraPermissionState cameraPermission = CameraPermissionState.denied;
  bool checkingCamera = false;
  bool codeMode = false;

  Future<void> changePairMethod(bool useCode) async {
    if (widget.pairing) return;
    widget.onClearError();
    setState(() => codeMode = useCode);
    if (!widget.enableCamera) return;
    if (useCode) {
      try {
        await scannerController.stop();
      } catch (_) {
        // The scanner may not have started when switching away.
      }
    } else {
      await checkCameraPermission();
    }
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (widget.enableCamera) unawaited(checkCameraPermission());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    unawaited(scannerController.dispose());
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && widget.enableCamera && !codeMode) {
      unawaited(checkCameraPermission());
    }
  }

  Future<void> checkCameraPermission({bool request = false}) async {
    if (checkingCamera) return;
    if (!mounted) return;
    setState(() => checkingCamera = true);
    try {
      final next = request
          ? await cameraPermissionService.request()
          : await cameraPermissionService.status();
      if (!mounted) return;
      setState(() => cameraPermission = next);
      if (next == CameraPermissionState.granted && !codeMode) {
        await WidgetsBinding.instance.endOfFrame;
        if (!mounted || codeMode) return;
        await scannerController.start();
      } else {
        await scannerController.stop();
      }
    } catch (_) {
      if (mounted) {
        setState(() => cameraPermission = CameraPermissionState.denied);
      }
    } finally {
      if (mounted) setState(() => checkingCamera = false);
    }
  }

  Future<void> openCameraSettings() async {
    await cameraPermissionService.openSettings();
  }

  Widget buildScanner({bool compact = false}) {
    if (!widget.enableCamera) return ScanPlaceholder(compact: compact);
    if (cameraPermission != CameraPermissionState.granted) {
      final needsSettings =
          cameraPermission == CameraPermissionState.permanentlyDenied ||
          cameraPermission == CameraPermissionState.restricted;
      return CameraPermissionPlaceholder(
        compact: compact,
        checking: checkingCamera,
        needsSettings: needsSettings,
        onPressed: needsSettings
            ? openCameraSettings
            : () => checkCameraPermission(request: true),
      );
    }
    return ClipRRect(
      borderRadius: BorderRadius.circular(compact ? 20 : 28),
      child: MobileScanner(
        controller: scannerController,
        placeholderBuilder: (context) =>
            ColoredBox(color: AppPalette.of(context).control),
        errorBuilder: (context, error) => CameraPermissionPlaceholder(
          compact: compact,
          onPressed: () => checkCameraPermission(request: true),
        ),
        onDetect: (capture) {
          if (codeMode || widget.pairing) return;
          for (final barcode in capture.barcodes) {
            final value = barcode.rawValue;
            if (value != null && value.isNotEmpty) {
              widget.onQr(value);
              break;
            }
          }
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (codeMode && widget.onCode != null) {
      return PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, result) {
          if (!didPop && !widget.pairing) unawaited(changePairMethod(false));
        },
        child: PairingCodeForm(
          pairing: widget.pairing,
          error: widget.error,
          onSubmit: widget.onCode!,
          onScan: () => changePairMethod(false),
        ),
      );
    }
    return SafeArea(
      key: const ValueKey('pair'),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final compact = constraints.maxHeight < 520;
          final content = Padding(
            padding: EdgeInsets.fromLTRB(18, compact ? 8 : 14, 18, 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              SmartIcon(
                                LucideIcons.smartphone,
                                size: AppIconSizes.control,
                                color: AppPalette.of(context).accentStrong,
                              ),
                              SizedBox(width: 7),
                              Text(
                                '首次连接',
                                style: TextStyle(
                                  color: AppPalette.of(context).muted,
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ],
                          ),
                          SizedBox(height: compact ? 7 : 10),
                          Text(
                            '让手机找到电脑',
                            style: TextStyle(
                              fontSize: compact ? 24 : 28,
                              height: 1.12,
                              fontWeight: FontWeight.w700,
                              letterSpacing: -0.56,
                            ),
                          ),
                          const SizedBox(height: 5),
                          Text(
                            '扫描电脑启动器或终端里的二维码',
                            style: TextStyle(
                              color: AppPalette.of(context).muted,
                              fontSize: 14,
                            ),
                          ),
                        ],
                      ),
                    ),
                    SizedBox(width: compact ? 10 : 14),
                    Container(
                      width: compact ? 52 : 60,
                      height: compact ? 52 : 60,
                      decoration: BoxDecoration(
                        color: AppPalette.of(context).surface,
                        borderRadius: BorderRadius.circular(AppRadii.surface),
                        border: Border.all(color: AppPalette.of(context).line),
                      ),
                      alignment: Alignment.center,
                      child: SmartIcon(
                        LucideIcons.monitor,
                        size: AppIconSizes.primary,
                        color: AppPalette.of(context).accentStrong,
                      ),
                    ),
                  ],
                ),
                SizedBox(height: compact ? 12 : 16),
                if (compact)
                  SizedBox(
                    height: 126,
                    child: Center(
                      child: AspectRatio(
                        aspectRatio: 1.68,
                        child: ScanFrame(
                          compact: true,
                          child: buildScanner(compact: true),
                        ),
                      ),
                    ),
                  )
                else
                  Expanded(
                    child: Center(
                      child: AspectRatio(
                        aspectRatio: 0.94,
                        child: ScanFrame(child: buildScanner()),
                      ),
                    ),
                  ),
                SizedBox(height: compact ? 12 : 16),
                Container(
                  key: const ValueKey('pair-status-panel'),
                  padding: const EdgeInsets.all(AppSpacing.md),
                  decoration: BoxDecoration(
                    color: AppPalette.of(context).surface,
                    borderRadius: BorderRadius.circular(AppRadii.surface),
                    border: Border.all(color: AppPalette.of(context).line),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Container(
                            width: AppSizes.iconControl,
                            height: AppSizes.iconControl,
                            decoration: BoxDecoration(
                              color: AppPalette.of(context).control,
                              borderRadius: BorderRadius.circular(
                                AppRadii.control,
                              ),
                            ),
                            alignment: Alignment.center,
                            child: SmartIcon(
                              LucideIcons.scanLine,
                              size: AppIconSizes.control,
                              color: AppPalette.of(context).accentStrong,
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  widget.pairing ? '正在连接电脑' : '等待配对二维码',
                                  style: const TextStyle(
                                    fontSize: 16,
                                    fontWeight: FontWeight.w700,
                                    letterSpacing: -0.2,
                                  ),
                                ),
                                const SizedBox(height: 3),
                                Text(
                                  widget.error ??
                                      (cameraPermission !=
                                                  CameraPermissionState
                                                      .granted &&
                                              widget.enableCamera
                                          ? '允许访问相机后即可扫描配对二维码'
                                          : widget.canResetScan
                                          ? '已暂停扫描，点重新扫描可继续'
                                          : '扫到后会确认设备信息再连接'),
                                  style: TextStyle(
                                    color: widget.error == null
                                        ? AppPalette.of(context).muted
                                        : AppPalette.of(context).danger,
                                    fontSize: 12,
                                    height: 1.35,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 10),
                          StatusLabel(
                            icon: widget.pairing
                                ? LucideIcons.refreshCw
                                : widget.error != null
                                ? LucideIcons.circleAlert
                                : cameraPermission !=
                                          CameraPermissionState.granted &&
                                      widget.enableCamera
                                ? LucideIcons.camera
                                : widget.canResetScan
                                ? LucideIcons.pause
                                : LucideIcons.camera,
                            label: widget.pairing
                                ? '配对中'
                                : widget.error == null
                                ? cameraPermission !=
                                              CameraPermissionState.granted &&
                                          widget.enableCamera
                                      ? '等待相机权限'
                                      : widget.canResetScan
                                      ? '等待确认'
                                      : '相机已就绪'
                                : '需要重试',
                            color: widget.error == null
                                ? AppPalette.of(context).muted
                                : AppPalette.of(context).danger,
                          ),
                        ],
                      ),
                      if (widget.pairing) ...[
                        const SizedBox(height: 14),
                        ClipRRect(
                          borderRadius: BorderRadius.circular(AppRadii.pill),
                          child: LinearProgressIndicator(
                            minHeight: 2,
                            color: AppPalette.of(context).accent,
                            backgroundColor: AppPalette.of(context).line,
                          ),
                        ),
                      ],
                      if (widget.onDemoConnect != null) ...[
                        const SizedBox(height: 14),
                        SizedBox(
                          width: double.infinity,
                          child: SignalPressEffect(
                            scaleOnPress: false,
                            child: FilledButton.icon(
                              onPressed: widget.onDemoConnect,
                              icon: const SmartIcon(LucideIcons.link),
                              label: const Text('连接这台电脑'),
                              style: FilledButton.styleFrom(
                                backgroundColor: AppPalette.of(context).cta,
                                foregroundColor: AppPalette.of(context).onCta,
                                minimumSize: const Size.fromHeight(52),
                              ),
                            ),
                          ),
                        ),
                      ] else if (!widget.pairing &&
                          widget.error == null &&
                          !widget.canResetScan) ...[
                        const SizedBox(height: 14),
                        Row(
                          children: [
                            SmartIcon(
                              LucideIcons.scan,
                              size: AppIconSizes.control,
                              color: AppPalette.of(context).muted,
                            ),
                            SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                '保持二维码完整可见，识别后会先确认设备信息',
                                style: TextStyle(
                                  color: AppPalette.of(context).muted,
                                  fontSize: 12,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                      if (widget.canResetScan || widget.error != null) ...[
                        const SizedBox(height: 10),
                        SizedBox(
                          width: double.infinity,
                          child: OutlinedButton.icon(
                            onPressed: widget.onClearError,
                            icon: const SmartIcon(
                              LucideIcons.refreshCw,
                              size: AppIconSizes.control,
                            ),
                            label: const Text('重新扫描'),
                            style: OutlinedButton.styleFrom(
                              foregroundColor: AppPalette.of(context).ink,
                              backgroundColor: AppPalette.of(
                                context,
                              ).surfaceElevated,
                              minimumSize: const Size.fromHeight(48),
                            ),
                          ),
                        ),
                      ],
                      if (widget.onCode != null) ...[
                        const SizedBox(height: 8),
                        SizedBox(
                          width: double.infinity,
                          child: TextButton.icon(
                            onPressed: widget.pairing
                                ? null
                                : () => changePairMethod(true),
                            icon: SmartIcon(
                              LucideIcons.keyboard,
                              color: AppPalette.of(context).accentStrong,
                            ),
                            label: const Text('使用配对码连接'),
                            style: TextButton.styleFrom(
                              minimumSize: const Size.fromHeight(48),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          );
          final capped = Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 560),
              child: content,
            ),
          );
          return compact ? SingleChildScrollView(child: capped) : capped;
        },
      ),
    );
  }
}

class CameraPermissionPlaceholder extends StatelessWidget {
  const CameraPermissionPlaceholder({
    super.key,
    required this.onPressed,
    this.compact = false,
    this.checking = false,
    this.needsSettings = false,
  });

  final Future<void> Function() onPressed;
  final bool compact;
  final bool checking;
  final bool needsSettings;

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: AppPalette.of(context).surface,
      child: Center(
        child: Padding(
          padding: EdgeInsets.all(compact ? 10 : 18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SmartIcon(
                LucideIcons.camera,
                size: compact ? 26 : 34,
                color: AppPalette.of(context).accentStrong,
              ),
              SizedBox(height: compact ? 6 : 10),
              Text(
                needsSettings ? '相机权限已关闭' : '需要相机权限',
                style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                ),
              ),
              if (!compact) ...[
                const SizedBox(height: 4),
                Text(
                  needsSettings ? '请在系统设置中允许后返回' : '用于扫描电脑端的配对二维码',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: AppPalette.of(context).muted,
                    fontSize: 12,
                  ),
                ),
              ],
              SizedBox(height: compact ? 6 : 12),
              FilledButton.tonalIcon(
                key: const ValueKey('camera-permission-action'),
                onPressed: checking ? null : () => unawaited(onPressed()),
                icon: checking
                    ? const SizedBox.square(
                        dimension: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : SmartIcon(
                        needsSettings
                            ? LucideIcons.settings
                            : LucideIcons.camera,
                      ),
                label: Text(needsSettings ? '打开设置' : '允许使用相机'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class ScanPlaceholder extends StatelessWidget {
  const ScanPlaceholder({super.key, this.compact = false});

  final bool compact;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Container(
          width: compact ? 46 : 68,
          height: compact ? 46 : 68,
          decoration: BoxDecoration(
            color: AppPalette.of(context).control,
            borderRadius: BorderRadius.circular(AppRadii.surface),
            border: Border.all(color: AppPalette.of(context).line),
          ),
          child: SmartIcon(
            LucideIcons.qrCode,
            size: compact ? 28 : 42,
            color: AppPalette.of(context).accentStrong,
          ),
        ),
        SizedBox(height: compact ? 6 : 14),
        Text(
          '把二维码放进取景框',
          style: TextStyle(
            color: AppPalette.of(context).ink,
            fontWeight: FontWeight.w600,
          ),
        ),
        if (!compact) ...[
          const SizedBox(height: 4),
          Text(
            '识别后会先显示电脑信息',
            style: TextStyle(color: AppPalette.of(context).muted, fontSize: 12),
          ),
        ],
      ],
    );
  }
}

Future<bool?> showPairReviewSheet(
  BuildContext context,
  PairingPayload payload,
) {
  return showModalBottomSheet<bool>(
    context: context,
    sheetAnimationStyle: appOverlayAnimationStyle(context),
    backgroundColor: Colors.transparent,
    builder: (context) => PairReviewSheet(payload: payload),
  );
}

class PairReviewSheet extends StatelessWidget {
  const PairReviewSheet({super.key, required this.payload});

  final PairingPayload payload;

  @override
  Widget build(BuildContext context) {
    final expired = payload.expiresAt.isBefore(DateTime.now());
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
        child: AppSheetSurface(
          padding: const EdgeInsets.fromLTRB(18, 16, 18, 18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: AppSizes.iconControl,
                    height: AppSizes.iconControl,
                    decoration: BoxDecoration(
                      color: AppPalette.of(context).control,
                      borderRadius: BorderRadius.circular(AppRadii.control),
                    ),
                    alignment: Alignment.center,
                    child: SmartIcon(
                      LucideIcons.monitor,
                      size: AppIconSizes.control,
                      color: AppPalette.of(context).accentStrong,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          payload.deviceName,
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          payload.origin.toString(),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: AppPalette.of(context).muted,
                            fontFamily: AppTypography.codeFontFamily,
                            fontFamilyFallback:
                                AppTypography.codeFontFamilyFallback,
                            fontSize: 12,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              StatusLabel(
                icon: expired ? LucideIcons.calendarX : LucideIcons.badgeCheck,
                label: expired ? '二维码已过期' : '二维码有效',
                color: expired
                    ? AppPalette.of(context).danger
                    : AppPalette.of(context).muted,
              ),
              const SizedBox(height: 16),
              SizedBox(
                width: double.infinity,
                child: SignalPressEffect(
                  enabled: !expired,
                  scaleOnPress: false,
                  child: FilledButton(
                    onPressed: expired
                        ? null
                        : () {
                            // The scan's emotional peak needs a physical
                            // confirmation; the sheet's exit animation is
                            // too quiet to carry it alone.
                            HapticFeedback.mediumImpact();
                            Navigator.pop(context, true);
                          },
                    style: FilledButton.styleFrom(
                      backgroundColor: AppPalette.of(context).cta,
                      foregroundColor: AppPalette.of(context).onCta,
                      minimumSize: const Size.fromHeight(52),
                    ),
                    child: const Text('连接这台电脑'),
                  ),
                ),
              ),
              const SizedBox(height: 8),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton(
                  onPressed: () => Navigator.pop(context, false),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AppPalette.of(context).ink,
                    backgroundColor: AppPalette.of(context).surface,
                    minimumSize: const Size.fromHeight(48),
                  ),
                  child: const Text('重新扫描'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

enum ConsolePhase {
  connecting,
  connected,
  uploading,
  running,
  awaitingPermission,
  stopping,
  stopTimedOut,
  stopped,
  failed,
  offline,
}

enum ConsoleTone { neutral, active, warning, danger }

@immutable
class ConsolePresentation {
  const ConsolePresentation(this.phase, {this.engine = SessionEngine.claude});

  final ConsolePhase phase;
  final SessionEngine engine;

  static ConsolePresentation resolve({
    required bool connected,
    required bool offline,
    required bool running,
    required bool stopping,
    required bool uploading,
    bool awaitingPermission = false,
    bool stopTimedOut = false,
    bool stopped = false,
    bool failed = false,
    SessionEngine engine = SessionEngine.claude,
  }) {
    if (offline) {
      return ConsolePresentation(ConsolePhase.offline, engine: engine);
    }
    if (running && stopping) {
      return ConsolePresentation(ConsolePhase.stopping, engine: engine);
    }
    if (running && stopTimedOut) {
      return ConsolePresentation(ConsolePhase.stopTimedOut, engine: engine);
    }
    if (running && awaitingPermission) {
      return ConsolePresentation(
        ConsolePhase.awaitingPermission,
        engine: engine,
      );
    }
    if (running) {
      return ConsolePresentation(ConsolePhase.running, engine: engine);
    }
    if (uploading) {
      return ConsolePresentation(ConsolePhase.uploading, engine: engine);
    }
    if (!connected) {
      return ConsolePresentation(ConsolePhase.connecting, engine: engine);
    }
    if (failed) return ConsolePresentation(ConsolePhase.failed, engine: engine);
    if (stopped) {
      return ConsolePresentation(ConsolePhase.stopped, engine: engine);
    }
    return ConsolePresentation(ConsolePhase.connected, engine: engine);
  }

  String get statusLabel => switch (phase) {
    ConsolePhase.connecting => '正在连接',
    ConsolePhase.connected => '已连接',
    ConsolePhase.uploading => '上传中',
    ConsolePhase.running => '运行中',
    ConsolePhase.awaitingPermission => '等待审批',
    ConsolePhase.stopping => '正在停止',
    ConsolePhase.stopTimedOut => '停止未确认',
    ConsolePhase.stopped => '已停止',
    ConsolePhase.failed => '执行失败',
    ConsolePhase.offline => '连接已断开',
  };

  String get inputHint => switch (phase) {
    ConsolePhase.connecting => '连接后可以继续输入',
    ConsolePhase.connected ||
    ConsolePhase.stopped ||
    ConsolePhase.failed => '输入要发给 ${engine.displayName} 的内容',
    ConsolePhase.uploading => '正在上传附件…',
    ConsolePhase.running => '下一句可以先写着，点排队发送',

    ConsolePhase.awaitingPermission => '请先处理权限请求',
    ConsolePhase.stopping => '等待主机确认停止',
    ConsolePhase.stopTimedOut => '主机未确认停止，可再次尝试',
    ConsolePhase.offline => '重新连接后继续',
  };

  ConsoleTone get tone => switch (phase) {
    ConsolePhase.running ||
    ConsolePhase.awaitingPermission ||
    ConsolePhase.uploading => ConsoleTone.active,
    // Unconfirmed stop and a host that is gone but retrying are "degraded
    // but alive": amber, not red — red is reserved for finished failures.
    ConsolePhase.stopping || ConsolePhase.stopTimedOut => ConsoleTone.warning,
    ConsolePhase.failed || ConsolePhase.offline => ConsoleTone.danger,
    _ => ConsoleTone.neutral,
  };

  bool get canCompose => switch (phase) {
    ConsolePhase.connected ||
    ConsolePhase.stopped ||
    ConsolePhase.failed => true,
    _ => false,
  };

  bool get canDraft => switch (phase) {
    ConsolePhase.connected ||
    ConsolePhase.stopped ||
    ConsolePhase.failed ||
    ConsolePhase.running ||
    ConsolePhase.awaitingPermission ||
    ConsolePhase.stopTimedOut => true,
    _ => false,
  };

  bool get canQueue => switch (phase) {
    ConsolePhase.running ||
    ConsolePhase.awaitingPermission ||
    ConsolePhase.stopTimedOut => true,
    _ => false,
  };

  bool get showsReconnect => phase == ConsolePhase.offline;

  bool get showsStop => switch (phase) {
    ConsolePhase.running ||
    ConsolePhase.awaitingPermission ||
    ConsolePhase.stopping ||
    ConsolePhase.stopTimedOut => true,
    _ => false,
  };

  bool get canStop => switch (phase) {
    ConsolePhase.running ||
    ConsolePhase.awaitingPermission ||
    ConsolePhase.stopTimedOut => true,
    _ => false,
  };

  String get stopTooltip => switch (phase) {
    ConsolePhase.stopping => '等待主机确认停止',
    ConsolePhase.stopTimedOut => '再次停止',
    _ => '停止',
  };
}

({
  bool stopTimedOut,
  bool stopped,
  bool failed,
  String? failureDetail,
  String? previousPrompt,
})
_currentTurnEvidence(List<TranscriptMessage> messages) {
  var stopTimedOut = false;
  var stopped = false;
  var failed = false;
  var foundFailureDetail = false;
  String? failureDetail;
  String? previousPrompt;
  var inCurrentTurn = true;

  for (final message in messages.reversed) {
    if (message.role == MessageRole.user) {
      inCurrentTurn = false;
      if (previousPrompt == null && message.text.trim().isNotEmpty) {
        previousPrompt = message.text;
        break;
      }
      continue;
    }
    if (!inCurrentTurn) continue;

    if (message.role == MessageRole.system) {
      stopTimedOut |= message.text == '停止请求未确认，任务仍在运行';
      stopped |= message.text == '已停止';
      if (message.text.startsWith('错误：')) {
        failed = true;
        if (!foundFailureDetail) {
          foundFailureDetail = true;
          final detail = message.text.substring('错误：'.length).trim();
          failureDetail = detail.isEmpty ? null : detail;
        }
      }
    }
    stopped |= message.activityState == ActivityState.stopped;
    // Tool errors remain in the transcript; only a terminal result fails the turn.
    failed |=
        message.activityKind == ActivityKind.summary &&
        message.activityState == ActivityState.error;
  }

  return (
    stopTimedOut: stopTimedOut,
    stopped: stopped,
    failed: failed,
    failureDetail: failureDetail,
    previousPrompt: previousPrompt,
  );
}

bool hasStopTimeoutEvidence(List<TranscriptMessage> messages) =>
    _currentTurnEvidence(messages).stopTimedOut;

bool hasConfirmedStopEvidence(List<TranscriptMessage> messages) =>
    _currentTurnEvidence(messages).stopped;

bool hasCurrentFailureEvidence(List<TranscriptMessage> messages) =>
    _currentTurnEvidence(messages).failed;

TranscriptMessage? latestRetryTarget(List<TranscriptMessage> messages) {
  final promptIndex = messages.lastIndexWhere(
    (m) => m.role == MessageRole.user,
  );
  if (promptIndex < 0) return null;
  final targetIndex = messages.lastIndexWhere(
    (m) =>
        m.role == MessageRole.assistant ||
        (m.role == MessageRole.system && m.text.startsWith('错误：')),
  );
  return targetIndex > promptIndex ? messages[targetIndex] : null;
}

String? currentFailureDetail(List<TranscriptMessage> messages) =>
    _currentTurnEvidence(messages).failureDetail;

String? lastUserPromptText(List<TranscriptMessage> messages) =>
    _currentTurnEvidence(messages).previousPrompt;

String? safeConnectionError(Object? error) {
  if (error == null) return null;
  final normalized = error.toString().toLowerCase();
  if (normalized.contains('timed out') || normalized.contains('timeout')) {
    return '连接电脑端超时';
  }
  if (normalized.contains('connection refused') ||
      normalized.contains('actively refused')) {
    return '电脑端拒绝连接';
  }
  if (normalized.contains('failed host lookup') ||
      normalized.contains('name or service not known')) {
    return '无法解析电脑端地址';
  }
  if (normalized.contains('handshake') || normalized.contains('certificate')) {
    return '安全连接握手失败';
  }
  if (normalized.contains('connection reset') ||
      normalized.contains('broken pipe') ||
      normalized.contains('closed before')) {
    return '网络连接被中断';
  }
  return '暂时无法建立网络连接';
}

String reconnectTimingLabel(DateTime? nextRetryAt) {
  if (nextRetryAt == null) return '即将再次尝试';
  final remaining = nextRetryAt.difference(DateTime.now()).inMilliseconds;
  final seconds = max(0, (remaining / 1000).ceil());
  return seconds == 0 ? '即将再次尝试' : '约 $seconds 秒后再次尝试';
}

String preservedConnectionEvidence({
  required bool hasTranscript,
  required bool hasDraft,
}) {
  if (hasTranscript && hasDraft) return '对话记录已保留，当前输入仍在编辑框中';
  if (hasTranscript) return '对话记录已保留';
  if (hasDraft) return '当前输入仍在编辑框中';
  return '连接恢复后会同步电脑端状态';
}

class SessionPeekDock extends StatelessWidget {
  const SessionPeekDock({
    super.key,
    required this.peek,
    required this.onReturn,
    this.onStop,
  });

  final SessionPeekView peek;
  final VoidCallback onReturn;
  final VoidCallback? onStop;

  @override
  Widget build(BuildContext context) {
    final title = peek.failed
        ? '读不到「${peek.title}」'
        : peek.loading
        ? '正在读取「${peek.title}」'
        : '只读查看「${peek.title}」';
    final subtitle = peek.hasLiveUpdate
        ? '原会话有新输出'
        : peek.liveRunning
        ? '原会话仍在运行'
        : '原会话已结束';
    final showStop = onStop != null && peek.liveRunning;
    return SignalLiquidGlass(
      key: const ValueKey('session-peek-dock'),
      blurSigma: 8,
      decoration: AppLiquidGlass.strong(
        context: context,
        borderRadius: BorderRadius.circular(AppRadii.composerFloat),
        elevated: true,
        backdrop: true,
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 10, 10),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (peek.loading)
              Padding(
                padding: EdgeInsets.only(bottom: 8),
                child: LinearProgressIndicator(
                  key: ValueKey('session-peek-loading'),
                  minHeight: 2,
                  color: AppPalette.of(context).accentStrong,
                ),
              ),
            Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: AppPalette.of(context).ink,
                fontSize: 14,
                fontWeight: FontWeight.w700,
                height: 1.3,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              subtitle,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: AppPalette.of(context).muted,
                fontSize: 12,
                height: 1.3,
              ),
            ),
            if (peek.queuedPreview != null) ...[
              const SizedBox(height: 6),
              Text(
                peek.queuedPreview!,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: AppPalette.of(context).accentStrong,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: FilledButton(
                    key: const ValueKey('session-peek-return'),
                    onPressed: onReturn,
                    style: FilledButton.styleFrom(
                      backgroundColor: AppPalette.of(context).cta,
                      foregroundColor: AppPalette.of(context).onCta,
                      minimumSize: const Size.fromHeight(44),
                    ),
                    child: Text(peek.liveRunning ? '返回运行中的会话' : '返回当前会话'),
                  ),
                ),
                if (showStop) ...[
                  const SizedBox(width: 8),
                  IconButton(
                    key: const ValueKey('session-peek-stop'),
                    tooltip: '停止',
                    onPressed: onStop,
                    style: IconButton.styleFrom(
                      backgroundColor: AppPalette.of(context).stop,
                      foregroundColor: AppPalette.of(context).onStop,
                      minimumSize: const Size.square(44),
                      side: BorderSide(
                        color: AppPalette.of(
                          context,
                        ).onStop.withValues(alpha: 0.28),
                        width: 0.8,
                      ),
                      shadowColor: Colors.transparent,
                      elevation: 3,
                    ),
                    icon: const SmartIcon(
                      PhosphorIconsFill.square,
                      size: AppIconSizes.inline,
                    ),
                  ),
                ],
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class ChatScreen extends StatelessWidget {
  const ChatScreen({
    super.key,
    required this.session,
    this.activeSessionId,
    this.messageStart = 0,
    this.onLoadEarlier,
    this.historyLoading = false,
    this.historyFailed = false,
    this.sessionMemoryStore,
    required this.running,
    this.stopping = false,
    this.runStartedAt,
    this.uploadingAttachments = false,
    required this.connected,
    required this.offline,
    this.reconnectSnapshot = const RemoteConnectionSnapshot.idle(),
    required this.modelName,
    this.selectedModel = ClaudeModelPreference.followComputer,
    this.selectedCodexModel,
    this.selectedCodexSpeed = CodexSpeedPreference.followComputer,
    this.engine = SessionEngine.claude,
    this.selectedEffort = ClaudeEffortPreference.automatic,
    required this.contextWindow,
    required this.remainingContext,
    required this.messages,
    this.transcriptMotion,
    this.completionEvent,
    this.transcriptRevisionListenable,
    this.sessionInfoListenable,
    this.transcriptJumpRequest,
    this.readingFontScaleListenable,
    required this.commands,
    this.commandEntries = const {},
    this.commandsLoading = false,
    this.commandsFailed = false,
    this.onRefreshCommands,
    required this.permissionMode,
    required this.allowBypassPermissions,
    this.codexSandboxMode = CodexSandboxMode.dangerFullAccess,
    this.codexSandboxModes = CodexSandboxMode.supportedModes,
    required this.pendingPermissions,
    required this.respondingPermissionIds,
    required this.promptController,
    this.pendingAttachments = const [],
    required this.onFillPrompt,
    required this.onReconnect,
    required this.onOpenSettings,
    required this.onOpenModelPicker,
    this.onEffortSelected,
    required this.onNewConversation,
    required this.onOpenSessions,
    required this.onOpenWorkspace,
    this.workspaceChangeEcho,
    this.onOpenWorkspaceChanges,
    this.onOpenWorkspacePath,
    this.onTranscriptJumpHandled,
    required this.onPermissionModeSelected,
    this.onCodexSandboxModeSelected,
    required this.onPermissionAllow,
    required this.onPermissionDeny,
    this.onAddAttachment,
    this.onRemoveAttachment,
    required this.onSend,
    this.onRetryReply,
    required this.onStop,
    this.peek,
    this.onExitPeek,
    this.onRetryPeek,
    this.queuedPreview,
    this.onCancelQueue,
  });

  final SavedSession? session;
  final String? activeSessionId;
  final int messageStart;
  final VoidCallback? onLoadEarlier;
  final bool historyLoading;
  final bool historyFailed;
  final SessionMemoryStore? sessionMemoryStore;
  final bool running;
  final bool stopping;
  final DateTime? runStartedAt;
  final bool uploadingAttachments;
  final bool connected;
  final bool offline;
  final RemoteConnectionSnapshot reconnectSnapshot;
  final String? modelName;
  final ClaudeModelPreference selectedModel;
  final String? selectedCodexModel;
  final CodexSpeedPreference selectedCodexSpeed;
  final SessionEngine engine;
  final ClaudeEffortPreference selectedEffort;
  final int? contextWindow;
  final int? remainingContext;
  final List<TranscriptMessage> messages;
  final TranscriptMotion? transcriptMotion;
  final Object? completionEvent;
  final ValueListenable<int>? transcriptRevisionListenable;
  final ValueListenable<ChatSessionInfo>? sessionInfoListenable;
  final ValueListenable<double>? readingFontScaleListenable;

  // ponytail: static fallback so tests without a listening shell skip wiring
  static final ValueNotifier<double> _unityReadingScale = ValueNotifier(1.0);
  final TranscriptJumpRequest? transcriptJumpRequest;
  final List<String> commands;
  final Map<String, CommandCatalogEntry> commandEntries;
  final bool commandsLoading;
  final bool commandsFailed;
  final VoidCallback? onRefreshCommands;
  final PermissionMode permissionMode;
  final bool allowBypassPermissions;
  final CodexSandboxMode codexSandboxMode;
  final List<CodexSandboxMode> codexSandboxModes;
  final List<RemotePermissionRequest> pendingPermissions;
  final Set<String> respondingPermissionIds;
  final TextEditingController promptController;
  final List<AttachmentDraft> pendingAttachments;
  final ValueChanged<String> onFillPrompt;
  final VoidCallback onReconnect;
  final VoidCallback onOpenSettings;
  final ValueChanged<BuildContext> onOpenModelPicker;
  final ValueChanged<ClaudeEffortPreference>? onEffortSelected;
  final VoidCallback? onNewConversation;
  final VoidCallback onOpenSessions;
  final VoidCallback onOpenWorkspace;
  final WorkspaceChangeEcho? workspaceChangeEcho;
  final ValueChanged<String?>? onOpenWorkspaceChanges;
  final ValueChanged<String>? onOpenWorkspacePath;
  final ValueChanged<TranscriptJumpRequest>? onTranscriptJumpHandled;
  final ValueChanged<PermissionMode> onPermissionModeSelected;
  final ValueChanged<CodexSandboxMode>? onCodexSandboxModeSelected;
  final ValueChanged<RemotePermissionRequest> onPermissionAllow;
  final ValueChanged<RemotePermissionRequest> onPermissionDeny;
  final VoidCallback? onAddAttachment;
  final ValueChanged<AttachmentDraft>? onRemoveAttachment;
  final VoidCallback onSend;
  final Future<void> Function(TranscriptMessage)? onRetryReply;
  final VoidCallback onStop;
  final SessionPeekView? peek;
  final VoidCallback? onExitPeek;
  final VoidCallback? onRetryPeek;
  final String? queuedPreview;
  final VoidCallback? onCancelQueue;

  @override
  Widget build(BuildContext context) {
    final peeking = peek != null;
    final switching = peek?.switching == true;
    final evidence = _currentTurnEvidence(messages);
    final presentation = ConsolePresentation.resolve(
      connected: connected,
      offline: offline,
      running: running,
      stopping: stopping,
      uploading: uploadingAttachments,
      awaitingPermission: pendingPermissions.isNotEmpty,
      stopTimedOut: evidence.stopTimedOut,
      stopped: evidence.stopped,
      failed: evidence.failed,
      engine: engine,
    );
    final previousPrompt = evidence.previousPrompt;
    final canRestorePreviousPrompt =
        presentation.phase == ConsolePhase.failed &&
        previousPrompt != null &&
        promptController.text.trim().isEmpty;
    final topPaddingInset = MediaQuery.paddingOf(context).top;
    final baseTextScaler = MediaQuery.textScalerOf(context);

    Widget withSessionInfo(Widget Function(ChatSessionInfo) builder) {
      final listenable = sessionInfoListenable;
      return listenable == null
          ? builder((
              modelName: modelName,
              contextWindow: contextWindow,
              remainingContext: remainingContext,
            ))
          : ValueListenableBuilder<ChatSessionInfo>(
              valueListenable: listenable,
              builder: (_, info, _) => builder(info),
            );
    }

    final headerNotification = switching
        ? Semantics(
            liveRegion: true,
            label: peek!.failed
                ? '切换「${peek!.title}」失败'
                : '正在同步「${peek!.title}」',
            child: Row(
              children: [
                Expanded(
                  child: peek!.failed
                      ? TextButton.icon(
                          onPressed: onRetryPeek,
                          icon: SmartIcon(
                            LucideIcons.rotateCcw,
                            size: AppIconSizes.inline,
                          ),
                          label: const Text('重试'),
                        )
                      : const SizedBox.shrink(),
                ),
                IconButton(
                  key: const ValueKey('session-switch-return'),
                  tooltip: '返回当前会话',
                  onPressed: onExitPeek,
                  icon: const SmartIcon(LucideIcons.x, size: 18),
                ),
              ],
            ),
          )
        : peeking
        ? null
        : RecoveryStatePanel(
            key: ValueKey(activeSessionId),
            presentation: presentation,
            completionEvent: completionEvent,
            hostLabel: session?.deviceName,
            failureDetail: evidence.failureDetail,
            failureKey: (
              activeSessionId,
              messages.lastIndexWhere(
                (message) => message.role == MessageRole.user,
              ),
            ),
            reconnectSnapshot: reconnectSnapshot,
            hasTranscript: messages.isNotEmpty,
            hasDraft:
                promptController.text.trim().isNotEmpty ||
                pendingAttachments.isNotEmpty,
            onReconnect: onReconnect,
            onStop: onStop,
            onOpenWorkspace: onOpenWorkspace,
            onEditPreviousPrompt: canRestorePreviousPrompt
                ? () => onFillPrompt(previousPrompt)
                : null,
          );

    Widget buildHeader(String? activeModelName, Widget? notification) =>
        ConnectionHeader(
          session: session,
          running: running,
          stopping: stopping,
          uploadingAttachments: uploadingAttachments,
          connected: connected,
          offline: offline,
          modelName: activeModelName,
          contextWindow: contextWindow,
          remainingContext: remainingContext,
          connectionTransport: connected ? reconnectSnapshot.transport : null,
          presentation: presentation,
          notification: notification,
          onReconnect: onReconnect,
          onOpenSettings: onOpenSettings,
          onNewConversation: onNewConversation,
          onOpenSessions: onOpenSessions,
          onOpenWorkspace: onOpenWorkspace,
        );

    final header = RepaintBoundary(
      child: sessionInfoListenable == null
          ? buildHeader(modelName, headerNotification)
          : _ValueListenableSelector<ChatSessionInfo, String?>(
              valueListenable: sessionInfoListenable!,
              selector: (info) => info.modelName,
              child: headerNotification,
              builder: (_, activeModelName, notification) =>
                  buildHeader(activeModelName, notification),
            ),
    );
    Widget buildTranscriptView(
      double topPadding,
      ValueListenable<double> railBottomPadding,
      ValueNotifier<VoidCallback?> returnToLatestAction, {
      bool tailOnlyUpdate = false,
    }) => TranscriptView(
      messageStart: messageStart,
      onLoadEarlier: onLoadEarlier,
      historyLoading: historyLoading,
      historyFailed: historyFailed,
      topPadding: topPadding,
      contentPadding: AppSpacing.lg,
      railBottomPadding: railBottomPadding,
      returnToLatestAction: returnToLatestAction,
      messages: peeking ? peek!.messages : messages,
      tailOnlyUpdate: tailOnlyUpdate,
      motion: peeking ? null : transcriptMotion,
      jumpRequest: transcriptJumpRequest,
      session: session,
      activeSessionId: peeking ? peek!.sessionId : activeSessionId,
      sessionMemoryStore: sessionMemoryStore,
      loading: peeking && (peek!.loading || peek!.failed),
      running: peeking ? false : running,
      runStartedAt: peeking ? null : runStartedAt,
      pendingPermissions: peeking
          ? const <RemotePermissionRequest>[]
          : pendingPermissions,
      respondingPermissionIds: respondingPermissionIds,
      connected: connected,
      offline: offline,
      workspaceChangeEcho: peeking ? null : workspaceChangeEcho,
      onFillPrompt: onFillPrompt,
      onReconnect: onReconnect,
      onPermissionAllow: onPermissionAllow,
      onPermissionDeny: onPermissionDeny,
      onJumpHandled: onTranscriptJumpHandled,
      onOpenWorkspaceChanges: peeking ? null : onOpenWorkspaceChanges,
      onRetryReply:
          peeking ||
              running ||
              stopping ||
              uploadingAttachments ||
              !connected ||
              offline ||
              queuedPreview != null
          ? null
          : onRetryReply,
    );
    Widget buildTranscript(
      double topPadding,
      ValueListenable<double> railBottomPadding,
      ValueNotifier<VoidCallback?> returnToLatestAction,
    ) {
      // Stream notifications change only the current turn.
      final initialRevision = transcriptRevisionListenable?.value;
      return RepaintBoundary(
        child: WorkspacePortal(
          workspaceDir: peeking ? null : session?.workspaceDir,
          onOpenPath: peeking ? null : onOpenWorkspacePath,
          child: transcriptRevisionListenable == null
              ? buildTranscriptView(
                  topPadding,
                  railBottomPadding,
                  returnToLatestAction,
                )
              : ValueListenableBuilder<int>(
                  valueListenable: transcriptRevisionListenable!,
                  child: peeking
                      ? buildTranscriptView(
                          topPadding,
                          railBottomPadding,
                          returnToLatestAction,
                        )
                      : null,
                  builder: (context, revision, child) => peeking
                      ? child!
                      : buildTranscriptView(
                          topPadding,
                          railBottomPadding,
                          returnToLatestAction,
                          tailOnlyUpdate: revision != initialRevision,
                        ),
                ),
        ),
      );
    }

    final showComposer =
        peeking || !(offline && messages.isEmpty && pendingPermissions.isEmpty);

    // Edge-to-edge: use viewPadding so the float clears the home indicator
    // even when MediaQuery.padding.bottom is 0.
    final keyboardVisible = MediaQuery.viewInsetsOf(context).bottom > 0;
    final bottomInset = MediaQuery.viewPaddingOf(context).bottom;
    final composerBottomGap = keyboardVisible
        ? 0.0
        : (bottomInset > 0 ? bottomInset : 8.0);
    return SafeArea(
      key: const ValueKey('chat'),
      top: false,
      bottom: false,
      child: ValueListenableBuilder<double>(
        valueListenable: readingFontScaleListenable ?? _unityReadingScale,
        builder: (context, scale, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            textScaler: multiplyReadingTextScaler(baseTextScaler, scale),
          ),
          child: child!,
        ),
        child: _ChatOverlayLayout(
          initialTopExtent: topPaddingInset + AppSizes.sessionHeader + 20,
          topOverlay: Builder(
            builder: (context) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: baseTextScaler),
              child: SafeArea(
                bottom: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(8, 8, 8, 12),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      header,
                      if (!peeking &&
                          ConsoleStatusStrip.shouldShow(presentation)) ...[
                        const SizedBox(height: 8),
                        ConsoleStatusStrip(
                          presentation: presentation,
                          hostLabel: session?.deviceName,
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
          showReturnToLatest: !switching,
          bodyBuilder: (topPadding, railBottomPadding, returnToLatestAction) =>
              _SessionListSwipe(
                direction: AxisDirection.right,
                onSwipe: isExpandedWindow(context) ? null : onOpenSessions,
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 760),
                    child: buildTranscript(
                      topPadding,
                      railBottomPadding,
                      returnToLatestAction,
                    ),
                  ),
                ),
              ),
          composerBottomGap: composerBottomGap,
          composer: !showComposer
              ? null
              : peeking && !switching
              ? SessionPeekDock(
                  peek: peek!,
                  onReturn: onExitPeek ?? () {},
                  onStop: peek!.liveRunning ? onStop : null,
                )
              : IgnorePointer(
                  ignoring: switching,
                  child: ExcludeFocus(
                    excluding: switching,
                    child: ExcludeSemantics(
                      excluding: switching,
                      child: Opacity(
                        opacity: switching ? 0.45 : 1,
                        child: withSessionInfo(
                          (info) => PromptBar(
                            controller: promptController,
                            attachments: pendingAttachments,
                            commands: commands,
                            commandEntries: commandEntries,
                            commandsLoading: commandsLoading,
                            commandsFailed: commandsFailed,
                            onRefreshCommands: onRefreshCommands,
                            running: running,
                            stopping: stopping,
                            uploading: uploadingAttachments,
                            connected: connected,
                            offline: offline,
                            permissionMode: permissionMode,
                            allowBypassPermissions: allowBypassPermissions,
                            modelName: info.modelName,
                            contextWindow: info.contextWindow,
                            remainingContext: info.remainingContext,
                            engine: engine,
                            selectedModel: selectedModel,
                            selectedCodexModel: selectedCodexModel,
                            selectedCodexSpeed: selectedCodexSpeed,
                            selectedEffort: selectedEffort,
                            codexSandboxMode: codexSandboxMode,
                            presentation: presentation,
                            queuedPreview: queuedPreview,
                            onCancelQueue: onCancelQueue,
                            onPermissionModeSelected: onPermissionModeSelected,
                            onCodexSandboxModeSelected:
                                onCodexSandboxModeSelected,
                            onCommandSelected: (command) =>
                                onFillPrompt('/$command '),
                            onAddAttachment: onAddAttachment,
                            onRemoveAttachment: onRemoveAttachment,
                            onModelPressed: onOpenModelPicker,
                            onEffortSelected: onEffortSelected,
                            onReconnect: onReconnect,
                            onSend: onSend,
                            onStop: onStop,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
        ),
      ),
    );
  }
}

class _ChatOverlayLayout extends StatefulWidget {
  const _ChatOverlayLayout({
    required this.initialTopExtent,
    required this.topOverlay,
    required this.bodyBuilder,
    required this.showReturnToLatest,
    required this.composerBottomGap,
    required this.composer,
  });

  final double initialTopExtent;
  final Widget topOverlay;
  final Widget Function(
    double topPadding,
    ValueListenable<double> railBottomPadding,
    ValueNotifier<VoidCallback?> returnToLatestAction,
  ) bodyBuilder;
  final bool showReturnToLatest;
  final double composerBottomGap;
  final Widget? composer;

  @override
  State<_ChatOverlayLayout> createState() => _ChatOverlayLayoutState();
}

class _ChatOverlayLayoutState extends State<_ChatOverlayLayout> {
  static const _scrollIdleDelay = Duration(milliseconds: 120);
  final _topOverlayKey = GlobalKey();
  final _composerKey = GlobalKey();
  final _composerLink = LayerLink();
  final _railBottomPadding = ValueNotifier(188.0 + AppSizes.touchTarget);
  final _returnToLatestAction = ValueNotifier<VoidCallback?>(null);
  Widget? _body;
  double? _topExtent;
  bool _measurementScheduled = false;
  bool _scrolling = false;
  bool _scrollingUpdateScheduled = false;
  bool? _pendingScrolling;
  Timer? _scrollIdleTimer;

  @override
  void initState() {
    super.initState();
    _scheduleMeasurement();
  }

  @override
  void didUpdateWidget(covariant _ChatOverlayLayout oldWidget) {
    super.didUpdateWidget(oldWidget);
    _body = null;
    _scheduleMeasurement();
  }

  @override
  void dispose() {
    _scrollIdleTimer?.cancel();
    _railBottomPadding.dispose();
    _returnToLatestAction.dispose();
    super.dispose();
  }

  void _scheduleMeasurement() {
    if (_measurementScheduled) return;
    _measurementScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _measurementScheduled = false;
      if (!mounted) return;
      final box = _topOverlayKey.currentContext?.findRenderObject();
      if (box is! RenderBox || !box.hasSize) return;
      final nextExtent = box.size.height;
      final composer = _composerKey.currentContext?.findRenderObject();
      _railBottomPadding.value = composer is RenderBox && composer.hasSize
          ? composer.size.height + AppSizes.touchTarget
          : MediaQuery.viewPaddingOf(context).bottom + 8;
      final currentExtent = _topExtent ?? widget.initialTopExtent;
      if ((nextExtent - currentExtent).abs() < 0.5) return;
      setState(() {
        _topExtent = nextExtent;
        _body = null;
      });
    });
  }

  bool _handleScrollNotification(ScrollNotification notification) {
    final next = switch (notification) {
      ScrollStartNotification() => true,
      ScrollEndNotification() => false,
      _ => null,
    };
    if (next == null) return false;
    _scrollIdleTimer?.cancel();
    if (!next && defaultTargetPlatform == TargetPlatform.android) {
      _scrollIdleTimer = Timer(_scrollIdleDelay, () => _updateScrolling(false));
    } else {
      _updateScrolling(next);
    }
    return false;
  }

  void _updateScrolling(bool next) {
    if (next == _scrolling && _pendingScrolling == null) return;
    _pendingScrolling = next;
    if (_scrollingUpdateScheduled) return;
    _scrollingUpdateScheduled = true;
    final binding = WidgetsBinding.instance;
    binding.addPostFrameCallback((_) {
      _scrollingUpdateScheduled = false;
      final pending = _pendingScrolling;
      _pendingScrolling = null;
      if (!mounted || pending == null || pending == _scrolling) return;
      setState(() => _scrolling = pending);
    });
    binding.ensureVisualUpdate();
  }

  @override
  Widget build(BuildContext context) {
    final topExtent = _topExtent ?? widget.initialTopExtent;
    final fadeExtent = max(0.0, topExtent / 2 + 14);
    final palette = AppPalette.of(context);
    final body = NotificationListener<ScrollNotification>(
      onNotification: _handleScrollNotification,
      // Glass changes at scroll boundaries must not rebuild the transcript.
      child: _body ??= widget.bodyBuilder(
        topExtent + 8,
        _railBottomPadding,
        _returnToLatestAction,
      ),
    );
    return Stack(
      key: const ValueKey('chat-overlay-layout'),
      clipBehavior: Clip.none,
      children: [
        Positioned.fill(child: body),
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          height: fadeExtent,
          child: const RepaintBoundary(child: _ChatTopFade()),
        ),
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          child: NotificationListener<SizeChangedLayoutNotification>(
            onNotification: (_) {
              _scheduleMeasurement();
              return true;
            },
            child: SizeChangedLayoutNotifier(
              key: _topOverlayKey,
              child: SignalScrollBlurState(
                scrolling: _scrolling,
                child: widget.topOverlay,
              ),
            ),
          ),
        ),
        if (widget.composer != null)
          Align(
            alignment: Alignment.bottomCenter,
            child: SignalScrollBlurState(
              scrolling: _scrolling,
              child: RepaintBoundary(
                child: ChatBackdrop(
                  key: const ValueKey('chat-composer-backdrop'),
                  veil: true,
                  child: NotificationListener<SizeChangedLayoutNotification>(
                    onNotification: (_) {
                      _scheduleMeasurement();
                      return true;
                    },
                    child: SizeChangedLayoutNotifier(
                      key: _composerKey,
                      child: Padding(
                        padding: EdgeInsets.fromLTRB(
                          12,
                          0,
                          12,
                          widget.composerBottomGap,
                        ),
                        child: RepaintBoundary(
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 760),
                            child: CompositedTransformTarget(
                              link: _composerLink,
                              child: widget.composer!,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        if (widget.composer != null && widget.showReturnToLatest)
          Positioned.fill(
            child: Align(
              alignment: Alignment.topLeft,
              child: ValueListenableBuilder<VoidCallback?>(
                valueListenable: _returnToLatestAction,
                builder: (context, action, child) {
                  if (action == null) return const SizedBox.shrink();
                  return CompositedTransformFollower(
                    link: _composerLink,
                    showWhenUnlinked: false,
                    targetAnchor: Alignment.topRight,
                    followerAnchor: Alignment.bottomRight,
                    offset: const Offset(-2, -2),
                    child: TextFieldTapRegion(
                      child: IconButton.outlined(
                        onPressed: action,
                        tooltip: '回到最新',
                        icon: const Icon(LucideIcons.arrowDown),
                        style: IconButton.styleFrom(
                          iconSize: 18,
                          minimumSize: const Size.square(36),
                          fixedSize: const Size.square(36),
                          padding: EdgeInsets.zero,
                          visualDensity: VisualDensity.standard,
                          tapTargetSize: MaterialTapTargetSize.padded,
                          backgroundColor: palette.surface,
                          foregroundColor: palette.ink,
                          side: BorderSide(color: palette.line),
                          shape: const CircleBorder(),
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
      ],
    );
  }
}

class _ChatTopFade extends StatelessWidget {
  const _ChatTopFade();

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final tint = palette.bgTop.withValues(
      alpha: palette.brightness == Brightness.dark ? 0.24 : 0.18,
    );
    return IgnorePointer(
      child: DecoratedBox(
        key: const ValueKey('chat-top-fade'),
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [tint, tint, tint.withAlpha(0)],
            stops: const [0, 0.5, 1],
          ),
        ),
      ),
    );
  }
}

class ConnectionHeader extends StatelessWidget {
  const ConnectionHeader({
    super.key,
    required this.session,
    required this.running,
    this.stopping = false,
    required this.uploadingAttachments,
    required this.connected,
    required this.offline,
    required this.modelName,
    required this.contextWindow,
    required this.remainingContext,
    this.connectionTransport,
    this.presentation,
    this.notification,
    required this.onReconnect,
    required this.onOpenSettings,
    required this.onNewConversation,
    required this.onOpenSessions,
    required this.onOpenWorkspace,
  });

  final SavedSession? session;
  final bool running;
  final bool stopping;
  final bool uploadingAttachments;
  final bool connected;
  final bool offline;
  final String? modelName;
  final int? contextWindow;
  final int? remainingContext;
  final String? connectionTransport;
  final ConsolePresentation? presentation;
  final Widget? notification;
  final VoidCallback onReconnect;
  final VoidCallback onOpenSettings;
  final VoidCallback? onNewConversation;
  final VoidCallback onOpenSessions;
  final VoidCallback onOpenWorkspace;

  @override
  Widget build(BuildContext context) {
    final console =
        presentation ??
        ConsolePresentation.resolve(
          connected: connected,
          offline: offline,
          running: running,
          stopping: stopping,
          uploading: uploadingAttachments,
        );
    final showActivePill =
        console.phase == ConsolePhase.running ||
        console.phase == ConsolePhase.stopping ||
        console.phase == ConsolePhase.stopTimedOut ||
        console.phase == ConsolePhase.uploading ||
        console.phase == ConsolePhase.awaitingPermission;
    final headerFillOpacity =
        AppPalette.of(context).brightness == Brightness.dark ? 0.34 : 0.42;

    return ConstrainedBox(
      key: const ValueKey('session-header'),
      constraints: const BoxConstraints(minHeight: AppSizes.sessionHeader),
      child: Row(
        children: [
          SignalPressEffect(
            builder: (context, pressed, child) => SignalAnimatedSurface(
              key: const ValueKey('session-menu-surface'),
              duration: appPressAnimationDuration(context, pressed),
              decoration: BoxDecoration(
                color: pressed
                    ? AppPalette.of(context).composerControlPressed
                    : Colors.transparent,
                shape: BoxShape.circle,
              ),
              child: ChatGlass(
                shape: const CircleBorder(),
                blurWhileScrolling: true,
                fillOpacity: headerFillOpacity,
                material: ChatGlassMaterial.clearRimReducedBlur,
                child: child,
              ),
            ),
            child: _HeaderIconButton(
              tooltip: '项目与会话',
              icon: LucideIcons.menu,
              onPressed: onOpenSessions,
            ),
          ),
          const SizedBox(width: AppSpacing.xs),
          Expanded(
            child: Center(
              child:
                  notification ??
                  (showActivePill
                      ? _HeaderActivityPill(
                          key: const ValueKey('session-activity-pill'),
                          presentation: console,
                          onTap: onOpenWorkspace,
                        )
                      : const SizedBox.shrink()),
            ),
          ),
          const SizedBox(width: AppSpacing.xs),
          SignalPressEffect(
            builder: (context, pressed, child) => SignalAnimatedSurface(
              key: const ValueKey('session-actions-surface'),
              duration: appPressAnimationDuration(context, pressed),
              decoration: BoxDecoration(
                color: pressed
                    ? AppPalette.of(context).composerControlPressed
                    : Colors.transparent,
                borderRadius: BorderRadius.circular(AppRadii.pill),
              ),
              child: ChatGlass(
                shape: const StadiumBorder(),
                blurWhileScrolling: true,
                fillOpacity: headerFillOpacity,
                material: ChatGlassMaterial.clearRimReducedBlur,
                child: child,
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                _HeaderIconButton(
                  key: const ValueKey('session-new-button'),
                  tooltip: '新对话',
                  icon: LucideIcons.plus,
                  onPressed: console.canDraft ? onNewConversation : null,
                ),
                SessionMoreButton(
                  connected: connected,
                  offline: console.showsReconnect,
                  connectionTransport: connectionTransport,
                  modelName: modelName,
                  workspaceName: session?.workspaceName,
                  onReconnect: onReconnect,
                  onOpenWorkspace: onOpenWorkspace,
                  onOpenSettings: onOpenSettings,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _HeaderActivityPill extends StatelessWidget {
  const _HeaderActivityPill({
    super.key,
    required this.presentation,
    this.onTap,
  });

  final ConsolePresentation presentation;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final toneColor = presentation.phase == ConsolePhase.awaitingPermission
        ? palette.success
        : switch (presentation.tone) {
            ConsoleTone.active => AppPalette.of(context).accentStrong,
            ConsoleTone.warning => AppPalette.of(context).warning,
            ConsoleTone.danger => AppPalette.of(context).danger,
            ConsoleTone.neutral => AppPalette.of(context).muted,
          };

    final Widget indicator;
    if (presentation.phase == ConsolePhase.running) {
      indicator = SignalActivityIcon(color: toneColor);
    } else if (presentation.phase == ConsolePhase.uploading) {
      indicator = SmartIcon(
        LucideIcons.uploadCloud,
        size: AppIconSizes.badge,
        color: toneColor,
      );
    } else if (presentation.phase == ConsolePhase.stopping) {
      indicator = SmartIcon(
        LucideIcons.square,
        size: AppIconSizes.badge,
        color: toneColor,
      );
    } else if (presentation.phase == ConsolePhase.stopTimedOut) {
      indicator = SmartIcon(
        LucideIcons.circleAlert,
        size: AppIconSizes.badge,
        color: toneColor,
      );
    } else if (presentation.phase == ConsolePhase.awaitingPermission) {
      indicator = SmartIcon(
        LucideIcons.shield,
        size: AppIconSizes.badge,
        color: toneColor,
      );
    } else {
      indicator = SmartIcon(
        LucideIcons.activity,
        size: AppIconSizes.badge,
        color: toneColor,
      );
    }

    return _HeaderStatusPill(
      phase: presentation.phase.name,
      label: presentation.phase == ConsolePhase.stopping
          ? '等待停止确认'
          : presentation.statusLabel,
      color: toneColor,
      indicator: indicator,
      onTap: onTap,
      semanticsHint: '查看工作区',
    );
  }
}

class _HeaderStatusPill extends StatelessWidget {
  const _HeaderStatusPill({
    super.key,
    this.statusKey,
    required this.phase,
    required this.label,
    required this.color,
    required this.indicator,
    this.semanticsLabel,
    this.semanticsHint,
    this.onTap,
  });

  final Key? statusKey;
  final String phase;
  final String label;
  final Color color;
  final Widget indicator;
  final String? semanticsLabel;
  final String? semanticsHint;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final headerFillOpacity =
        AppPalette.of(context).brightness == Brightness.dark ? 0.34 : 0.42;
    final description = semanticsLabel ?? label;
    return Semantics(
      liveRegion: true,
      container: true,
      excludeSemantics: true,
      button: onTap != null,
      label: description,
      hint: onTap == null ? null : semanticsHint,
      onTap: onTap,
      child: Tooltip(
        message: onTap == null
            ? description
            : '$description，${semanticsHint ?? '查看详情'}',
        child: ConstrainedBox(
          key: statusKey,
          constraints: const BoxConstraints(maxWidth: 160),
          child: SizedBox(
            width: 136,
            child: SignalPressEffect(
              child: Material(
                color: Colors.transparent,
                child: InkWell(
                  onTap: onTap,
                  borderRadius: BorderRadius.circular(AppRadii.pill),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(
                      minHeight: AppSizes.touchTarget,
                    ),
                    child: Center(
                      heightFactor: 1,
                      child: ChatGlass(
                        shape: const StadiumBorder(),
                        blurWhileScrolling: true,
                        fillOpacity: headerFillOpacity,
                        material: ChatGlassMaterial.clearRim,
                        child: Container(
                          constraints: const BoxConstraints(
                            minHeight: AppSizes.touchTarget,
                          ),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 8,
                          ),
                          child: AnimatedSwitcher(
                            duration: reduceMotion
                                ? Duration.zero
                                : AppMotion.fast,
                            switchInCurve: AppMotion.enter,
                            switchOutCurve: AppMotion.enter,
                            child: Row(
                              key: ValueKey(phase),
                              children: [
                                ExcludeSemantics(
                                  child: SizedBox.square(
                                    dimension: 18,
                                    child: Center(child: indicator),
                                  ),
                                ),
                                const SizedBox(width: 6),
                                Expanded(
                                  child: Text(
                                    label,
                                    style: TextStyle(
                                      color: color,
                                      fontSize: 12,
                                      fontWeight: FontWeight.w600,
                                      height: 1.35,
                                    ),
                                  ),
                                ),
                                if (onTap != null &&
                                    MediaQuery.textScalerOf(context).scale(12) <=
                                        16) ...[
                                  const SizedBox(width: 4),
                                  SmartIcon(
                                    LucideIcons.chevronRight,
                                    size: 12,
                                    color: AppPalette.of(context).muted,
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Compact status row under the floating header (not inside the header chrome).
class ConsoleStatusStrip extends StatelessWidget {
  const ConsoleStatusStrip({
    super.key,
    required this.presentation,
    this.hostLabel,
  });

  final ConsolePresentation presentation;
  final String? hostLabel;

  static bool shouldShow(ConsolePresentation presentation) {
    return presentation.phase == ConsolePhase.awaitingPermission;
  }

  @override
  Widget build(BuildContext context) {
    final toneColor = switch (presentation.tone) {
      ConsoleTone.active => AppPalette.of(context).accentStrong,
      ConsoleTone.warning => AppPalette.of(context).warning,
      ConsoleTone.danger => AppPalette.of(context).danger,
      ConsoleTone.neutral => AppPalette.of(context).muted,
    };
    final icon = switch (presentation.phase) {
      ConsolePhase.offline => LucideIcons.unlink,
      ConsolePhase.running || ConsolePhase.uploading => LucideIcons.loader,
      ConsolePhase.awaitingPermission => LucideIcons.shield,
      ConsolePhase.stopping || ConsolePhase.stopTimedOut => LucideIcons.square,
      ConsolePhase.stopped => LucideIcons.circlePause,
      ConsolePhase.failed => LucideIcons.circleAlert,
      _ => LucideIcons.monitor,
    };
    final host = hostLabel?.trim();
    final showHost =
        host != null &&
        host.isNotEmpty &&
        (presentation.phase == ConsolePhase.offline ||
            presentation.phase == ConsolePhase.failed);
    final detail = showHost ? host : null;

    return Semantics(
      liveRegion: true,
      label: detail == null
          ? presentation.statusLabel
          : '${presentation.statusLabel}，$detail',
      child: Container(
        key: const ValueKey('console-status-strip'),
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: AppPalette.of(context).surface,
          borderRadius: BorderRadius.circular(AppRadii.control),
          border: Border.all(color: AppPalette.of(context).line),
        ),
        child: Row(
          children: [
            SmartIcon(icon, size: AppIconSizes.inline, color: toneColor),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                presentation.statusLabel,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: toneColor,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  height: 1.3,
                ),
              ),
            ),
            if (detail != null) ...[
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  detail,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.right,
                  style: TextStyle(
                    color: AppPalette.of(context).muted,
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                    height: 1.3,
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class RecoveryStatePanel extends StatefulWidget {
  const RecoveryStatePanel({
    super.key,
    required this.presentation,
    this.hostLabel,
    this.failureDetail,
    this.failureKey,
    this.completionEvent,
    this.reconnectSnapshot = const RemoteConnectionSnapshot.idle(),
    this.hasTranscript = false,
    this.hasDraft = false,
    required this.onReconnect,
    required this.onStop,
    required this.onOpenWorkspace,
    this.onEditPreviousPrompt,
  });

  final ConsolePresentation presentation;
  final String? hostLabel;
  final String? failureDetail;
  final Object? failureKey;
  final Object? completionEvent;
  final RemoteConnectionSnapshot reconnectSnapshot;
  final bool hasTranscript;
  final bool hasDraft;
  final VoidCallback onReconnect;
  final VoidCallback onStop;
  final VoidCallback onOpenWorkspace;
  final VoidCallback? onEditPreviousPrompt;

  static bool shouldShow(ConsolePresentation presentation) {
    return switch (presentation.phase) {
      ConsolePhase.connecting ||
      ConsolePhase.stopping ||
      ConsolePhase.stopTimedOut ||
      ConsolePhase.stopped ||
      ConsolePhase.failed ||
      ConsolePhase.offline => true,
      _ => false,
    };
  }

  @override
  State<RecoveryStatePanel> createState() => _RecoveryStatePanelState();
}

class _RecoveryStatePanelState extends State<RecoveryStatePanel> {
  Timer? completionTimer;
  Timer? stoppedTimer;
  ModalRoute<void>? detailsRoute;
  Timer? reconnectCountdownTimer;
  DateTime? reconnectCountdownTarget;
  int? reconnectSecondsRemaining;
  bool showCompletion = false;
  bool showStopped = false;
  bool failureDismissed = false;
  bool detailsOpen = false;
  bool detailsInvalidated = false;

  @override
  void initState() {
    super.initState();
    if (widget.presentation.phase == ConsolePhase.stopped) {
      startStoppedNotice();
    }
    syncReconnectCountdown();
  }

  @override
  void didUpdateWidget(covariant RecoveryStatePanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.presentation.phase != oldWidget.presentation.phase ||
        widget.failureKey != oldWidget.failureKey ||
        widget.failureDetail != oldWidget.failureDetail ||
        (widget.onEditPreviousPrompt == null) !=
            (oldWidget.onEditPreviousPrompt == null) ||
        widget.reconnectSnapshot.phase != oldWidget.reconnectSnapshot.phase ||
        widget.reconnectSnapshot.attempt !=
            oldWidget.reconnectSnapshot.attempt ||
        widget.reconnectSnapshot.nextRetryAt !=
            oldWidget.reconnectSnapshot.nextRetryAt ||
        widget.reconnectSnapshot.lastError !=
            oldWidget.reconnectSnapshot.lastError) {
      dismissDetails();
    }
    if (widget.presentation.phase != oldWidget.presentation.phase) {
      stoppedTimer?.cancel();
      showStopped = false;
      if (widget.presentation.phase == ConsolePhase.stopped) {
        startStoppedNotice();
      }
    }
    if (widget.presentation.phase != oldWidget.presentation.phase ||
        widget.failureKey != oldWidget.failureKey ||
        widget.failureDetail != oldWidget.failureDetail) {
      failureDismissed = false;
    }
    final completed =
        widget.completionEvent != null &&
        widget.completionEvent != oldWidget.completionEvent &&
        widget.presentation.phase == ConsolePhase.connected;
    if (completed) {
      showCompletion = true;
      // Only an explicit successful terminal event confirms completion.
      HapticFeedback.lightImpact();
      completionTimer?.cancel();
      completionTimer = Timer(AppMotion.signal, () {
        if (!mounted) return;
        setState(() => showCompletion = false);
      });
    } else if (widget.presentation.phase != ConsolePhase.connected &&
        showCompletion) {
      completionTimer?.cancel();
      showCompletion = false;
    }
    syncReconnectCountdown();
  }

  @override
  void dispose() {
    completionTimer?.cancel();
    stoppedTimer?.cancel();
    dismissDetails();
    reconnectCountdownTimer?.cancel();
    super.dispose();
  }

  void startStoppedNotice() {
    showStopped = true;
    stoppedTimer?.cancel();
    stoppedTimer = Timer(AppMotion.signal, () {
      if (!mounted) return;
      setState(() => showStopped = false);
    });
  }

  void dismissDetails() {
    if (detailsOpen) detailsInvalidated = true;
    final route = detailsRoute;
    if (route == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (route.isActive) route.navigator?.removeRoute(route);
    });
  }

  Future<void> showStatusDetails(_RecoveryPanelContent content) async {
    if (detailsOpen) return;
    detailsOpen = true;
    detailsInvalidated = false;
    FocusManager.instance.primaryFocus?.unfocus();
    final phase = widget.presentation.phase;
    final failureKey = widget.failureKey;
    final failureDetail = widget.failureDetail;
    try {
      await showAppOptionPicker<void>(
        context,
        requestFocus: false,
        builder: (sheetContext) {
          detailsRoute = ModalRoute.of(sheetContext);
          if (!mounted || detailsInvalidated) {
            dismissDetails();
            return const SizedBox.shrink();
          }
          void act(VoidCallback action) {
            if (!mounted ||
                widget.presentation.phase != phase ||
                widget.failureKey != failureKey ||
                widget.failureDetail != failureDetail) {
              return;
            }
            Navigator.pop(sheetContext);
            action();
          }

          final palette = AppPalette.of(sheetContext);
          return Column(
            key: const ValueKey('recovery-status-details'),
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (phase == ConsolePhase.failed)
                _FailureLogDetails(detail: content.detail)
              else ...[
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        content.title,
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    _HeaderIconButton(
                      tooltip: '关闭状态详情',
                      icon: LucideIcons.x,
                      onPressed: () => Navigator.pop(sheetContext),
                    ),
                  ],
                ),
                const SizedBox(height: AppSpacing.xs),
                SelectableText(
                  content.detail,
                  style: TextStyle(
                    color: palette.ink,
                    fontSize: 14,
                    height: 1.5,
                  ),
                ),
              ],
              const SizedBox(height: AppSpacing.sm),
              Text(
                content.evidence,
                style: TextStyle(
                  color: palette.muted,
                  fontSize: 12,
                  height: 1.4,
                ),
              ),
              if (content.action != null && content.actionLabel != null) ...[
                const SizedBox(height: AppSpacing.md),
                FilledButton.icon(
                  onPressed: () => act(content.action!),
                  style: FilledButton.styleFrom(
                    backgroundColor: content.danger
                        ? palette.danger
                        : palette.control,
                    foregroundColor: content.danger
                        ? palette.onStop
                        : palette.ink,
                    minimumSize: const Size.fromHeight(AppSizes.touchTarget),
                    padding: const EdgeInsets.all(AppSpacing.sm),
                  ),
                  icon: SmartIcon(content.actionIcon, size: AppIconSizes.control),
                  label: Text(content.actionLabel!),
                ),
              ],
              if (phase == ConsolePhase.failed) ...[
                const SizedBox(height: AppSpacing.xs),
                TextButton(
                  onPressed: () =>
                      act(() => setState(() => failureDismissed = true)),
                  style: TextButton.styleFrom(
                    minimumSize: const Size.fromHeight(AppSizes.touchTarget),
                  ),
                  child: const Text('收起失败提示'),
                ),
              ],
            ],
          );
        },
      );
    } finally {
      detailsRoute = null;
      detailsOpen = false;
    }
  }

  void syncReconnectCountdown() {
    final snapshot = widget.reconnectSnapshot;
    final target = snapshot.phase == RemoteConnectionPhase.retrying
        ? snapshot.nextRetryAt
        : null;
    if (target == reconnectCountdownTarget) return;
    reconnectCountdownTimer?.cancel();
    reconnectCountdownTimer = null;
    reconnectCountdownTarget = target;
    if (target == null) {
      reconnectSecondsRemaining = null;
      return;
    }
    final remaining = target.difference(DateTime.now()).inMilliseconds;
    reconnectSecondsRemaining = max(0, (remaining / 1000).ceil());
    if (reconnectSecondsRemaining == 0) return;
    reconnectCountdownTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      final current = reconnectSecondsRemaining ?? 0;
      if (!mounted || current <= 0) {
        reconnectCountdownTimer?.cancel();
        reconnectCountdownTimer = null;
        return;
      }
      setState(() => reconnectSecondsRemaining = current - 1);
      if (current == 1) {
        reconnectCountdownTimer?.cancel();
        reconnectCountdownTimer = null;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final host = widget.hostLabel?.trim();
    final hostName = host == null || host.isEmpty ? '电脑端' : host;
    final reconnectAttempt = widget.reconnectSnapshot.attempt;
    final reconnecting =
        widget.reconnectSnapshot.phase == RemoteConnectionPhase.retrying ||
        (widget.reconnectSnapshot.phase == RemoteConnectionPhase.connecting &&
            reconnectAttempt > 0);
    final connectionError = safeConnectionError(
      widget.reconnectSnapshot.lastError,
    );
    final preservation = preservedConnectionEvidence(
      hasTranscript: widget.hasTranscript,
      hasDraft: widget.hasDraft,
    );
    final reconnectTiming = switch (reconnectSecondsRemaining) {
      null => reconnectTimingLabel(widget.reconnectSnapshot.nextRetryAt),
      0 => '即将再次尝试',
      final seconds => '约 $seconds 秒后再次尝试',
    };
    final reconnectDetail = switch (widget.reconnectSnapshot.phase) {
      RemoteConnectionPhase.retrying =>
        '自动重连第 $reconnectAttempt 次，'
            '$reconnectTiming。',
      RemoteConnectionPhase.connecting when reconnectAttempt > 0 =>
        '自动重连第 $reconnectAttempt 次正在进行，等待 $hostName 响应。',
      _ => '暂时无法连接 $hostName。恢复后会继续同步电脑端状态。',
    };
    final reconnectDetailWithError = connectionError == null
        ? reconnectDetail
        : '$reconnectDetail\n最近状态：$connectionError';
    final content = showCompletion
        ? const _RecoveryPanelContent(
            title: '任务已完成',
            detail: '电脑端已确认完成，可以查看结果或继续输入。',
            evidence: '最新输出已保留在对话中',
            icon: LucideIcons.circleCheck,
          )
        : widget.presentation.phase == ConsolePhase.failed && failureDismissed
        ? null
        : switch (widget.presentation.phase) {
            ConsolePhase.connecting => _RecoveryPanelContent(
              title: '正在连接电脑端',
              detail: '正在获取最新会话状态，无需重复操作。',
              evidence: preservation,
              icon: LucideIcons.monitor,
              loading: true,
            ),
            ConsolePhase.offline => _RecoveryPanelContent(
              title: reconnectAttempt >= 6
                  ? '连接仍未恢复'
                  : reconnecting
                  ? '正在自动重连'
                  : '连接已断开',
              detail: reconnectDetailWithError,
              evidence: reconnectAttempt >= 6
                  ? '$preservation；请检查电脑端服务和网络'
                  : preservation,
              icon: LucideIcons.unlink,
              actionLabel: '立即重连',
              actionIcon: LucideIcons.refreshCw,
              action: widget.onReconnect,
            ),
            ConsolePhase.stopping => const _RecoveryPanelContent(
              title: '停止请求已发送',
              detail: '正在等待电脑端确认，请不要重复点击。',
              evidence: '确认前任务仍按运行中处理',
              icon: LucideIcons.square,
            ),
            ConsolePhase.stopTimedOut => _RecoveryPanelContent(
              title: '停止尚未确认',
              detail: '电脑端没有在预期时间内返回确认，任务可能仍在运行。',
              evidence: '对话记录和工作区状态已保留',
              icon: LucideIcons.square,
              actionLabel: '再次停止',
              actionIcon: PhosphorIconsFill.square,
              action: widget.onStop,
              danger: true,
            ),
            ConsolePhase.stopped when showStopped =>
              const _RecoveryPanelContent(
                title: '任务已停止',
                detail: '电脑端已确认停止。',
                evidence: '对话记录和工作区状态已保留',
                icon: LucideIcons.circlePause,
              ),
            ConsolePhase.failed => _RecoveryPanelContent(
              title: '任务执行失败',
              detail: widget.failureDetail?.trim().isNotEmpty == true
                  ? widget.failureDetail!.trim()
                  : '${widget.presentation.engine.displayName} 没有完成这次任务。请检查错误后重试。',
              evidence: '对话记录和工作区变更仍保留',
              icon: LucideIcons.circleAlert,
              actionLabel: widget.onEditPreviousPrompt == null
                  ? null
                  : '重新编辑上条指令',
              actionIcon: widget.onEditPreviousPrompt == null
                  ? null
                  : LucideIcons.pencil,
              action: widget.onEditPreviousPrompt,
            ),
            _ => null,
          };
    final toneColor = showCompletion
        ? AppPalette.of(context).success
        : widget.presentation.phase == ConsolePhase.offline && reconnecting
        ? AppPalette.of(context).warning
        : switch (widget.presentation.tone) {
            ConsoleTone.active => AppPalette.of(context).accentStrong,
            ConsoleTone.warning => AppPalette.of(context).warning,
            ConsoleTone.danger => AppPalette.of(context).danger,
            ConsoleTone.neutral => AppPalette.of(context).muted,
          };
    if (content == null) {
      return switch (widget.presentation.phase) {
        ConsolePhase.running ||
        ConsolePhase.uploading ||
        ConsolePhase.awaitingPermission => _HeaderActivityPill(
          key: const ValueKey('session-activity-pill'),
          presentation: widget.presentation,
          onTap: widget.onOpenWorkspace,
        ),
        _ => const SizedBox.shrink(),
      };
    }
    final phaseKey = showCompletion
        ? 'completed'
        : widget.presentation.phase.name;
    final summary = switch (widget.presentation.phase) {
      ConsolePhase.offline when reconnecting && reconnectAttempt < 6 =>
        switch (reconnectSecondsRemaining) {
          final int seconds when seconds > 0 => '重连 · $seconds 秒后',
          _ => '正在自动重连',
        },
      ConsolePhase.stopping => '等待停止确认',
      ConsolePhase.stopTimedOut => '停止未确认',
      _ => content.title,
    };
    final hasDetails =
        content.action != null ||
        widget.presentation.phase == ConsolePhase.failed;
    final VoidCallback? openDetails = hasDetails
        ? () => unawaited(showStatusDetails(content))
        : null;
    final semanticsLabel =
        widget.presentation.phase == ConsolePhase.stopTimedOut
        ? '停止尚未确认，任务可能仍在运行'
        : content.title;

    return _HeaderStatusPill(
      key: const ValueKey('recovery-state-panel'),
      statusKey: ValueKey('recovery-state-$phaseKey'),
      phase: phaseKey,
      label: summary,
      color: toneColor,
      semanticsLabel: semanticsLabel,
      semanticsHint: '查看详情和处理操作',
      onTap: openDetails,
      indicator: content.loading
          ? SignalActivityIcon(color: toneColor)
          : showCompletion
          ? SignalCompletionIcon(
              key: ValueKey(widget.completionEvent),
              color: toneColor,
              size: AppIconSizes.inline,
            )
          : SmartIcon(
              content.icon,
              size: AppIconSizes.inline,
              color: toneColor,
            ),
    );
  }
}

class _RecoveryPanelContent {
  const _RecoveryPanelContent({
    required this.title,
    required this.detail,
    required this.evidence,
    required this.icon,
    this.loading = false,
    this.actionLabel,
    this.actionIcon,
    this.action,
    this.danger = false,
  });

  final String title;
  final String detail;
  final String evidence;
  final IconData icon;
  final bool loading;
  final String? actionLabel;
  final IconData? actionIcon;
  final VoidCallback? action;
  final bool danger;
}

class _HeaderIconButton extends StatelessWidget {
  const _HeaderIconButton({
    super.key,
    required this.tooltip,
    required this.icon,
    required this.onPressed,
  });

  final String tooltip;
  final IconData icon;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    return SizedBox.square(
      dimension: AppSizes.touchTarget,
      child: IconButton(
        onPressed: onPressed,
        tooltip: tooltip,
        padding: EdgeInsets.zero,
        icon: SmartIcon(
          icon,
          size: 20,
          color: onPressed == null
              ? AppPalette.of(context).inactive
              : AppPalette.of(context).ink,
        ),
      ),
    );
  }
}

Future<void> showSettingsSheet(
  BuildContext context,
  SavedSession? session,
  bool notificationsEnabled,
  String? currentModel,
  ClaudeModelPreference selectedModel,
  double readingFontScale,
  VoidCallback onReconnect,
  Future<bool> Function(bool) onNotificationsChanged,
  Future<void> Function(ClaudeModelPreference) onModelChanged,
  Future<void> Function(double scale, {bool persist}) onReadingFontScaleChanged,
  VoidCallback onLogout, {
  VoidCallback? onOpenDevices,
  String? connectionTransport,
}) async {
  FocusManager.instance.primaryFocus?.unfocus();
  await showModalBottomSheet<void>(
    context: context,
    sheetAnimationStyle: appOverlayAnimationStyle(context),
    backgroundColor: Colors.transparent,
    barrierColor: Colors.transparent,
    isScrollControlled: true,
    requestFocus: false,
    showDragHandle: false,
    builder: (context) => appModalSheetScaffold(
      SettingsSheet(
        session: session,
        notificationsEnabled: notificationsEnabled,
        currentModel: currentModel,
        selectedModel: selectedModel,
        readingFontScale: readingFontScale,
        onReconnect: onReconnect,
        onNotificationsChanged: onNotificationsChanged,
        onModelChanged: onModelChanged,
        onReadingFontScaleChanged: onReadingFontScaleChanged,
        onLogout: onLogout,
        onOpenDevices: onOpenDevices,
        connectionTransport: connectionTransport,
      ),
      barrierColor: AppPalette.of(context).scrim,
    ),
  );
  FocusManager.instance.primaryFocus?.unfocus();
}

Future<SessionEngine?> showSessionEnginePicker(
  BuildContext context, {
  SessionEngine selected = SessionEngine.claude,
}) async {
  FocusManager.instance.primaryFocus?.unfocus();
  final engine = await showAppOptionPicker<SessionEngine>(
    context,
    requestFocus: false,
    builder: (sheetContext) => Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const AppOptionSheetHeader(
          title: '选择会话引擎',
          detail: '每个会话独立保存引擎，创建后不可更改。',
        ),
        const SizedBox(height: 12),
        for (final engine in SessionEngine.values)
          AppOptionRow(
            key: ValueKey('session-engine-${engine.wireName}'),
            title: engine == SessionEngine.claude ? 'Claude Code' : 'Codex',
            description: engine == SessionEngine.claude
                ? '使用 Claude Code'
                : '使用 Codex CLI',
            selected: engine == selected,
            leading: Padding(
              key: ValueKey('session-engine-icon-${engine.wireName}'),
              padding: const EdgeInsets.all(8),
              child: Image.asset(
                engine == SessionEngine.claude
                    ? 'assets/brands/claude-mark.png'
                    : 'assets/brands/openai-mark.png',
                excludeFromSemantics: true,
                filterQuality: FilterQuality.high,
              ),
            ),
            onTap: () => Navigator.pop(sheetContext, engine),
          ),
      ],
    ),
  );
  FocusManager.instance.primaryFocus?.unfocus();
  return engine;
}

class _SettingsModalSurface extends StatelessWidget {
  const _SettingsModalSurface({required this.child, this.surfaceKey});

  final Widget child;
  final Key? surfaceKey;

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final palette = AppPalette.of(context);
    // Compact keeps the classic full-width bottom sheet; medium windows cap
    // the sheet width, and expanded windows present a centered dialog card.
    final widthClass = windowWidthClassOf(context);
    final expanded = widthClass == WindowWidthClass.expanded;
    final capped = widthClass != WindowWidthClass.compact;
    final height = min(
      media.size.height * (expanded ? 0.86 : 0.94),
      media.size.height - media.padding.top - 8,
    );
    final borderRadius = expanded
        ? BorderRadius.circular(28)
        : const BorderRadius.vertical(top: Radius.circular(28));
    final maxWidth = expanded ? 640.0 : 600.0;
    return Align(
      alignment: expanded ? Alignment.center : Alignment.bottomCenter,
      child: RepaintBoundary(
        child: Container(
          key: surfaceKey,
          height: height,
          width: capped ? min(maxWidth, media.size.width - 32) : null,
          margin: expanded ? const EdgeInsets.symmetric(horizontal: 24) : null,
          child: ChatGlass(
            translucent: false,
            shape: RoundedSuperellipseBorder(borderRadius: borderRadius),
            child: ColoredBox(
              color: palette.settingsCanvas,
              child: Padding(
                padding: EdgeInsets.only(
                  bottom: expanded ? 0 : media.padding.bottom,
                ),
                child: RepaintBoundary(child: child),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class SettingsSheet extends StatefulWidget {
  const SettingsSheet({
    super.key,
    required this.session,
    required this.notificationsEnabled,
    required this.currentModel,
    required this.selectedModel,
    required this.readingFontScale,
    required this.onReconnect,
    required this.onNotificationsChanged,
    required this.onModelChanged,
    required this.onReadingFontScaleChanged,
    required this.onLogout,
    this.onOpenDevices,
    this.connectionTransport,
  });

  final SavedSession? session;
  final bool notificationsEnabled;
  final String? currentModel;
  final ClaudeModelPreference selectedModel;
  final double readingFontScale;
  final VoidCallback onReconnect;
  final Future<bool> Function(bool) onNotificationsChanged;
  final Future<void> Function(ClaudeModelPreference) onModelChanged;
  final Future<void> Function(double scale, {bool persist})
  onReadingFontScaleChanged;
  final VoidCallback onLogout;
  final VoidCallback? onOpenDevices;
  final String? connectionTransport;

  @override
  State<SettingsSheet> createState() => _SettingsSheetState();
}

class _SettingsSheetState extends State<SettingsSheet> {
  late bool notificationsEnabled = widget.notificationsEnabled;
  late ClaudeModelPreference selectedModel = widget.selectedModel;
  late double readingFontScale = widget.readingFontScale;
  late double persistedReadingFontScale = widget.readingFontScale;
  bool changingNotifications = false;
  bool changingModel = false;
  bool savingReadingFontScale = false;
  bool changingAppearance = false;
  bool _showHostDetails = false;

  Future<void> changeNotifications(bool value) async {
    if (changingNotifications) return;
    final previous = notificationsEnabled;
    setState(() {
      changingNotifications = true;
      notificationsEnabled = value;
    });
    try {
      final accepted = await widget.onNotificationsChanged(value);
      if (mounted) setState(() => notificationsEnabled = accepted);
    } catch (_) {
      if (!mounted) return;
      setState(() => notificationsEnabled = previous);
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('通知设置保存失败，请重试')));
    } finally {
      if (mounted) setState(() => changingNotifications = false);
    }
  }

  Future<void> _selectAppearance(
    AppearanceController appearance,
    ThemeMode next,
  ) async {
    if (changingAppearance || appearance.value == next) return;
    setState(() => changingAppearance = true);
    try {
      await appearance.select(next);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('外观设置保存失败，请重试')));
      }
    } finally {
      if (mounted) setState(() => changingAppearance = false);
    }
  }

  Future<void> chooseModel() async {
    if (changingModel) return;
    final next = await showClaudeModelPicker(
      context,
      selected: selectedModel,
      currentModel: widget.currentModel,
    );
    if (next == null || next == selectedModel || !mounted) return;
    setState(() => changingModel = true);
    try {
      await widget.onModelChanged(next);
      if (mounted) setState(() => selectedModel = next);
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('模型设置保存失败，请重试')));
    } finally {
      if (mounted) setState(() => changingModel = false);
    }
  }

  void previewReadingFontScale(double value) {
    final snapped = snapReadingFontScale(value);
    if ((snapped - readingFontScale).abs() < 0.001) return;
    setState(() => readingFontScale = snapped);
    unawaited(widget.onReadingFontScaleChanged(snapped, persist: false));
  }

  Future<void> commitReadingFontScale(double value) async {
    final snapped = snapReadingFontScale(value);
    final previous = persistedReadingFontScale;
    setState(() {
      readingFontScale = snapped;
      savingReadingFontScale = true;
    });
    try {
      await widget.onReadingFontScaleChanged(snapped, persist: true);
      if (!mounted) return;
      setState(() => persistedReadingFontScale = snapped);
    } catch (_) {
      if (!mounted) return;
      setState(() => readingFontScale = previous);
      unawaited(widget.onReadingFontScaleChanged(previous, persist: false));
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('字体大小保存失败，请重试')));
    } finally {
      if (mounted) setState(() => savingReadingFontScale = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final dark = palette.brightness == Brightness.dark;
    final highContrast = MediaQuery.highContrastOf(context);
    final expanded = windowWidthClassOf(context) == WindowWidthClass.expanded;
    final appearance = AppearanceScope.maybeOf(context);
    final wallpaper = WallpaperScope.maybeOf(context);
    final activeModel = widget.currentModel?.trim();
    final modelValue = selectedModel != ClaudeModelPreference.followComputer
        ? selectedModel.label
        : (activeModel != null && activeModel.isNotEmpty
              ? formatModelName(activeModel)
              : '跟随电脑');
    final rawDir = widget.session?.workspaceDir?.trim();
    final rawWorkspace = widget.session?.workspaceName.trim();
    final hostSubtitle = (rawDir != null && rawDir.isNotEmpty)
        ? rawDir
        : (rawWorkspace != null && rawWorkspace.isNotEmpty)
        ? rawWorkspace
        : widget.session?.origin.toString() ?? '暂无工作区信息';
    final hasWallpaper = wallpaper?.value?.enabled == true;

    final settingsPage = Column(
      key: const ValueKey('settings-page'),
      children: [
        if (!expanded)
          Container(
            width: 34,
            height: 4,
            margin: const EdgeInsets.only(top: 8),
            decoration: BoxDecoration(
              color: palette.lineStrong.withValues(alpha: 0.48),
              borderRadius: BorderRadius.circular(AppRadii.pill),
            ),
          ),
        _SettingsPageHeader(title: '设置', onClose: () => Navigator.pop(context)),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 28),
            children: [
              _SettingsGroupCard(
                children: [
                  _SettingsHostHeroTile(
                    deviceName: widget.session?.deviceName ?? '未配对主机',
                    subtitle: hostSubtitle,
                    originUrl: widget.session?.origin.toString(),
                    connectionTransport: widget.connectionTransport,
                    showDetails: _showHostDetails,
                    onToggleDetails: widget.session?.origin == null
                        ? null
                        : () => setState(
                            () => _showHostDetails = !_showHostDetails,
                          ),
                    onReconnect: () {
                      Navigator.pop(context);
                      widget.onReconnect();
                    },
                  ),
                  if (widget.onOpenDevices != null) ...[
                    Container(
                      height: highContrast ? 1 : 0.5,
                      color: highContrast ? palette.lineStrong : palette.line,
                    ),
                    _SettingsNavRow(
                      key: const ValueKey('paired-devices-setting'),
                      icon: PhosphorIconsRegular.deviceMobile,
                      title: '已配对设备',
                      minHeight: AppSizes.touchTarget,
                      onTap: () {
                        Navigator.pop(context);
                        widget.onOpenDevices!();
                      },
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 18),
              const _SettingsSectionLabel('外观与阅读'),
              const SizedBox(height: 8),
              _SettingsGroupCard(
                children: [
                  if (appearance != null) ...[
                    Padding(
                      key: const ValueKey('appearance-setting'),
                      padding: const EdgeInsets.fromLTRB(14, 12, 14, 8),
                      child: Row(
                        children: [
                          const _SettingsRowIcon(
                            PhosphorIconsRegular.circleHalf,
                          ),
                          const SizedBox(width: 11),
                          Expanded(
                            child: Text(
                              '外观',
                              style: TextStyle(
                                color: palette.ink,
                                fontSize: 14.5,
                                fontWeight: FontWeight.w500,
                                height: 1.3,
                              ),
                            ),
                          ),
                          if (changingAppearance)
                            const SizedBox.square(
                              dimension: 16,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            ),
                        ],
                      ),
                    ),
                    _SettingsAppearanceSegmentedControl(
                      selected: appearance.value,
                      enabled: !changingAppearance,
                      onSelected: (mode) =>
                          unawaited(_selectAppearance(appearance, mode)),
                    ),
                    const _SettingsDivider(),
                  ],
                  if (wallpaper != null) ...[
                    _SettingsNavRow(
                      key: const ValueKey('wallpaper-setting'),
                      icon: PhosphorIconsRegular.image,
                      title: '聊天背景',
                      value: hasWallpaper ? '自定义' : '默认',
                      trailingLeading: hasWallpaper
                          ? _SettingsWallpaperSwatch(
                              wallpaper: wallpaper.value!,
                              store: wallpaper.store,
                            )
                          : null,
                      onTap: () => Navigator.of(context).push(
                        AppMaterialPageRoute<void>(
                          reduceMotion: MediaQuery.disableAnimationsOf(context),
                          builder: (_) =>
                              WallpaperSettingsPage(controller: wallpaper),
                        ),
                      ),
                    ),
                    const _SettingsDivider(),
                  ],
                  Padding(
                    key: const ValueKey('reading-font-size-setting'),
                    padding: const EdgeInsets.fromLTRB(14, 11, 14, 6),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            const _SettingsRowIcon(PhosphorIconsRegular.textT),
                            const SizedBox(width: 11),
                            Expanded(
                              child: Text(
                                '字体大小',
                                style: TextStyle(
                                  color: palette.ink,
                                  fontSize: 14.5,
                                  fontWeight: FontWeight.w500,
                                  height: 1.3,
                                ),
                              ),
                            ),
                            RollingNumber(
                              text: readingFontSizeLabel(readingFontScale),
                              value: readingFontScale,
                              reserve: '888%',
                              style: TextStyle(
                                color: palette.link,
                                fontFamily: AppTypography.codeFontFamily,
                                fontFamilyFallback:
                                    AppTypography.codeFontFamilyFallback,
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            if (savingReadingFontScale) ...[
                              const SizedBox(width: 8),
                              const SizedBox.square(
                                dimension: 14,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              ),
                            ],
                          ],
                        ),
                        const SizedBox(height: 2),
                        Row(
                          children: [
                            Text(
                              'A',
                              style: TextStyle(
                                fontSize: 11.5,
                                color: palette.muted,
                              ),
                            ),
                            const SizedBox(width: 4),
                            Expanded(
                              child: MergeSemantics(
                                child: Semantics(
                                  label: '字体大小',
                                  child: WakeSlider(
                                    sliderKey: const ValueKey(
                                      'reading-font-size-slider',
                                    ),
                                    value: readingFontScale.clamp(
                                      kReadingFontScaleMin,
                                      kReadingFontScaleMax,
                                    ),
                                    min: kReadingFontScaleMin,
                                    max: kReadingFontScaleMax,
                                    divisions: 20,
                                    bars: 29,
                                    label: readingFontSizeLabel(
                                      readingFontScale,
                                    ),
                                    onChanged: previewReadingFontScale,
                                    onChangeEnd: commitReadingFontScale,
                                    semanticFormatterCallback:
                                        readingFontSizeLabel,
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 4),
                            Text(
                              'A',
                              style: TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w600,
                                color: palette.ink,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 18),
              const _SettingsSectionLabel('对话与提醒'),
              const SizedBox(height: 8),
              _SettingsGroupCard(
                children: [
                  _SettingsNavRow(
                    key: const ValueKey('model-setting'),
                    icon: PhosphorIconsRegular.slidersHorizontal,
                    title: '默认模型',
                    value: modelValue,
                    loading: changingModel,
                    onTap: changingModel ? null : chooseModel,
                  ),
                  const _SettingsDivider(),
                  ListTileTheme(
                    data: const ListTileThemeData(
                      minLeadingWidth: 22,
                      horizontalTitleGap: 11,
                      minVerticalPadding: 8,
                    ),
                    child: Theme(
                      data: Theme.of(context).copyWith(
                        switchTheme: SwitchThemeData(
                          trackColor: WidgetStateProperty.resolveWith(
                            (states) => states.contains(WidgetState.selected)
                                ? palette.ink
                                : (dark
                                      ? const Color(0xFF3A3D45)
                                      : const Color(0xFFD5D8DE)),
                          ),
                          thumbColor: WidgetStateProperty.resolveWith(
                            (states) => states.contains(WidgetState.selected)
                                ? (dark
                                      ? const Color(0xFF141416)
                                      : Colors.white)
                                : Colors.white,
                          ),
                          trackOutlineColor: WidgetStatePropertyAll(
                            highContrast
                                ? palette.lineStrong
                                : Colors.transparent,
                          ),
                        ),
                      ),
                      child: SwitchListTile(
                        key: const ValueKey('background-notifications-toggle'),
                        contentPadding: const EdgeInsets.fromLTRB(
                          14,
                          2,
                          10,
                          2,
                        ),
                        value: notificationsEnabled,
                        onChanged: changingNotifications
                            ? null
                            : changeNotifications,
                        secondary: const _SettingsRowIcon(
                          PhosphorIconsRegular.bell,
                        ),
                        title: Text(
                          '后台通知',
                          style: TextStyle(
                            color: palette.ink,
                            fontSize: 14.5,
                            fontWeight: FontWeight.w500,
                            height: 1.3,
                          ),
                        ),
                        subtitle: Text(
                          'Codex 提问、权限确认及任务完成、失败或停止时提醒',
                          style: TextStyle(
                            color: palette.muted,
                            fontSize: 11.5,
                            height: 1.35,
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 18),
              _SettingsGroupCard(
                children: [
                  _SettingsActionRow(
                    icon: PhosphorIconsRegular.linkBreak,
                    label: '退出配对',
                    color: palette.danger,
                    onTap: () => confirmLogout(context, widget.onLogout),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10),
                child: Text(
                  '偏好只保存在这台手机；模型与阅读设置会用于之后发送的消息。',
                  style: TextStyle(
                    color: palette.muted,
                    fontSize: 11.5,
                    height: 1.45,
                  ),
                  textAlign: TextAlign.center,
                ),
              ),
            ],
          ),
        ),
      ],
    );
    return appModalSheetScaffold(
      _SettingsModalSurface(
        surfaceKey: const ValueKey('settings-surface'),
        child: settingsPage,
      ),
      barrierColor: AppPalette.of(context).scrim,
    );
  }
}

class _SettingsPageHeader extends StatelessWidget {
  const _SettingsPageHeader({required this.title, this.onClose});

  final String title;
  final VoidCallback? onClose;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 10, 12, 8),
      child: Row(
        children: [
          Expanded(
            child: Text(
              title,
              style: TextStyle(
                color: palette.ink,
                fontSize: 22,
                fontWeight: FontWeight.w600,
                letterSpacing: -0.3,
                height: 1.12,
              ),
            ),
          ),
          if (onClose != null)
            _SettingsIconButton(
              icon: PhosphorIconsRegular.x,
              tooltip: '关闭',
              onPressed: onClose!,
            ),
        ],
      ),
    );
  }
}

class _SettingsIconButton extends StatelessWidget {
  const _SettingsIconButton({
    required this.icon,
    required this.tooltip,
    required this.onPressed,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return SizedBox.square(
      dimension: AppSizes.touchTarget,
      child: IconButton(
        onPressed: onPressed,
        tooltip: tooltip,
        padding: EdgeInsets.zero,
        icon: DecoratedBox(
          decoration: BoxDecoration(
            color: palette.settingsControlFill,
            shape: BoxShape.circle,
          ),
          child: SizedBox.square(
            dimension: 32,
            child: Center(
              child: Icon(icon, size: 16, color: palette.muted),
            ),
          ),
        ),
      ),
    );
  }
}

class _SettingsSectionLabel extends StatelessWidget {
  const _SettingsSectionLabel(this.label);

  final String label;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(left: 6),
      child: Text(
        label,
        style: TextStyle(
          color: AppPalette.of(context).muted,
          fontSize: 12,
          fontWeight: FontWeight.w600,
          letterSpacing: 0.1,
        ),
      ),
    );
  }
}

class _SettingsRowIcon extends StatelessWidget {
  const _SettingsRowIcon(this.icon);

  final IconData icon;

  @override
  Widget build(BuildContext context) {
    return SizedBox.square(
      dimension: 22,
      child: Center(
        child: Icon(icon, size: 19, color: AppPalette.of(context).muted),
      ),
    );
  }
}

class _SettingsLeadingIcon extends StatelessWidget {
  const _SettingsLeadingIcon({required this.icon});

  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return Container(
      width: 36,
      height: 36,
      decoration: BoxDecoration(
        color: palette.settingsControlFill,
        borderRadius: BorderRadius.circular(10),
      ),
      alignment: Alignment.center,
      child: SmartIcon(icon, size: AppIconSizes.control, color: palette.ink),
    );
  }
}

class _SettingsStatusPill extends StatelessWidget {
  const _SettingsStatusPill({required this.transport});

  final String transport;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final (label, ok) = switch (transport) {
      'p2p' => ('P2P 直连', true),
      'turn' => ('TURN 中继', true),
      'webrtc' => ('WebRTC', true),
      'websocket' => ('已连接', true),
      _ => ('已断开', false),
    };
    final fg = ok ? palette.statusOk : palette.warning;
    final bg = ok ? palette.statusOkSoft : palette.statusWarnSoft;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(AppRadii.pill),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 5.5,
              height: 5.5,
              decoration: BoxDecoration(color: fg, shape: BoxShape.circle),
            ),
            const SizedBox(width: 4),
            Text(
              label,
              style: TextStyle(
                color: fg,
                fontSize: 11,
                fontWeight: FontWeight.w500,
                height: 1.2,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SettingsHostHeroTile extends StatelessWidget {
  const _SettingsHostHeroTile({
    required this.deviceName,
    required this.subtitle,
    required this.originUrl,
    required this.connectionTransport,
    required this.showDetails,
    required this.onToggleDetails,
    required this.onReconnect,
  });

  final String deviceName;
  final String subtitle;
  final String? originUrl;
  final String? connectionTransport;
  final bool showDetails;
  final VoidCallback? onToggleDetails;
  final VoidCallback onReconnect;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return SignalPressEffect(
      enabled: onToggleDetails != null,
      scaleOnPress: false,
      builder: (context, pressed, child) => SignalAnimatedSurface(
        duration: appPressAnimationDuration(context, pressed),
        decoration: BoxDecoration(
          color: pressed ? palette.control : Colors.transparent,
        ),
        child: child,
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onToggleDetails,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 8, 12),
            child: Row(
              children: [
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: palette.settingsControlFill,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  alignment: Alignment.center,
                  child: Icon(
                    PhosphorIconsRegular.desktop,
                    size: 20,
                    color: palette.ink,
                  ),
                ),
                const SizedBox(width: 11),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(
                        spacing: 7,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            deviceName,
                            style: TextStyle(
                              color: palette.ink,
                              fontSize: 15,
                              fontWeight: FontWeight.w600,
                              height: 1.3,
                            ),
                          ),
                          if (connectionTransport != null)
                            _SettingsStatusPill(
                              transport: connectionTransport!,
                            ),
                        ],
                      ),
                      const SizedBox(height: 2),
                      Text(
                        subtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: palette.muted,
                          fontFamily: AppTypography.codeFontFamily,
                          fontFamilyFallback:
                              AppTypography.codeFontFamilyFallback,
                          fontSize: 11.5,
                          height: 1.35,
                        ),
                      ),
                      if (showDetails && originUrl != null) ...[
                        const SizedBox(height: 4),
                        Text(
                          '服务  $originUrl',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: palette.muted,
                            fontFamily: AppTypography.codeFontFamily,
                            fontFamilyFallback:
                                AppTypography.codeFontFamilyFallback,
                            fontSize: 11,
                            height: 1.35,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(width: 4),
                SizedBox.square(
                  dimension: AppSizes.touchTarget,
                  child: IconButton(
                    key: const ValueKey('settings-reconnect-button'),
                    tooltip: '重新连接',
                    padding: EdgeInsets.zero,
                    onPressed: onReconnect,
                    icon: DecoratedBox(
                      decoration: BoxDecoration(
                        color: palette.settingsControlFill,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: palette.line, width: 0.5),
                      ),
                      child: SizedBox.square(
                        dimension: 34,
                        child: Center(
                          child: Icon(
                            PhosphorIconsRegular.arrowsClockwise,
                            size: 17,
                            color: palette.ink,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _SettingsAppearanceSegmentedControl extends StatelessWidget {
  const _SettingsAppearanceSegmentedControl({
    required this.selected,
    required this.enabled,
    required this.onSelected,
  });

  final ThemeMode selected;
  final bool enabled;
  final ValueChanged<ThemeMode> onSelected;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(14, 0, 14, 12),
    child: SegmentedPillControl(
      value: selected,
      onChanged: enabled ? onSelected : null,
      options: [
        for (final mode in ThemeMode.values)
          SegmentedPillOption(
            key: ValueKey('appearance-${mode.name}'),
            value: mode,
            label: appearanceLabel(mode),
          ),
      ],
    ),
  );
}

class _SettingsWallpaperSwatch extends StatefulWidget {
  const _SettingsWallpaperSwatch({required this.wallpaper, required this.store});

  final WallpaperPreference wallpaper;
  final WallpaperStore store;

  @override
  State<_SettingsWallpaperSwatch> createState() =>
      _SettingsWallpaperSwatchState();
}

class _SettingsWallpaperSwatchState extends State<_SettingsWallpaperSwatch> {
  late Future<File> _fileFuture = widget.store.fileFor(widget.wallpaper);

  @override
  void didUpdateWidget(_SettingsWallpaperSwatch oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.wallpaper.file != widget.wallpaper.file ||
        oldWidget.store != widget.store) {
      _fileFuture = widget.store.fileFor(widget.wallpaper);
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final dark = palette.brightness == Brightness.dark;
    final fallback = DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: dark
              ? const [Color(0xFF283044), Color(0xFF332A3E)]
              : const [Color(0xFFFAD0E0), Color(0xFFFDF2F5), Color(0xFFD9E9CE)],
        ),
      ),
    );
    return ExcludeSemantics(
      child: SizedBox.square(
        dimension: 20,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(6),
          child: DecoratedBox(
            position: DecorationPosition.foreground,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(6),
              border: Border.all(color: palette.chatGlassEdge, width: 0.5),
            ),
            child: FutureBuilder<File>(
              future: _fileFuture,
              builder: (context, snapshot) {
                final file = snapshot.data;
                if (file == null) return fallback;
                return Image.file(
                  file,
                  fit: BoxFit.cover,
                  cacheWidth: 64,
                  errorBuilder: (_, _, _) => fallback,
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

class _SettingsNavRow extends StatelessWidget {
  const _SettingsNavRow({
    super.key,
    required this.icon,
    required this.title,
    this.value,
    this.trailingLeading,
    this.loading = false,
    this.minHeight = 50,
    this.onTap,
  });

  final IconData icon;
  final String title;
  final String? value;
  final Widget? trailingLeading;
  final bool loading;
  final double minHeight;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return SignalPressEffect(
      enabled: onTap != null,
      scaleOnPress: false,
      builder: (context, pressed, child) => SignalAnimatedSurface(
        duration: appPressAnimationDuration(context, pressed),
        decoration: BoxDecoration(
          color: pressed ? palette.control : Colors.transparent,
        ),
        child: child,
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: minHeight),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              child: Row(
                children: [
                  _SettingsRowIcon(icon),
                  const SizedBox(width: 11),
                  Expanded(
                    child: Text(
                      title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: palette.ink,
                        fontSize: 14.5,
                        fontWeight: FontWeight.w500,
                        height: 1.3,
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  if (loading)
                    const SizedBox.square(
                      dimension: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  else ...[
                    if (trailingLeading != null) ...[
                      trailingLeading!,
                      const SizedBox(width: 6),
                    ],
                    if (value != null) ...[
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 148),
                        child: Text(
                          value!,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: palette.muted,
                            fontSize: 13.5,
                            height: 1.3,
                          ),
                        ),
                      ),
                      const SizedBox(width: 4),
                    ],
                    Icon(
                      PhosphorIconsRegular.caretRight,
                      size: 15,
                      color: palette.muted,
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _SettingsDivider extends StatelessWidget {
  const _SettingsDivider();

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final highContrast = MediaQuery.highContrastOf(context);
    return Divider(
      height: highContrast ? 1 : 0.5,
      thickness: highContrast ? 1 : 0.5,
      indent: 47,
      color: highContrast ? palette.lineStrong : palette.line,
    );
  }
}

class _SettingsGroupCard extends StatelessWidget {
  const _SettingsGroupCard({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final highContrast = MediaQuery.highContrastOf(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: palette.settingsCard,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: highContrast ? palette.lineStrong : palette.settingsCardBorder,
          width: highContrast ? 1.0 : 0.5,
        ),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(18),
        child: Column(mainAxisSize: MainAxisSize.min, children: children),
      ),
    );
  }
}

class _SettingsActionRow extends StatelessWidget {
  const _SettingsActionRow({
    required this.icon,
    required this.label,
    required this.onTap,
    this.color,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final color = this.color ?? AppPalette.of(context).ink;
    return SignalPressEffect(
      scaleOnPress: false,
      builder: (context, pressed, child) => SignalAnimatedSurface(
        duration: appPressAnimationDuration(context, pressed),
        decoration: BoxDecoration(
          color: pressed ? color.withValues(alpha: 0.08) : Colors.transparent,
        ),
        child: child,
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: AppSizes.touchTarget),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(icon, size: 17, color: color),
                  const SizedBox(width: 7),
                  Text(
                    label,
                    style: TextStyle(
                      color: color,
                      fontSize: 14,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

Future<ClaudeModelPreference?> showClaudeModelPicker(
  BuildContext context, {
  required ClaudeModelPreference selected,
  String? currentModel,
}) {
  return showAppOptionPicker<ClaudeModelPreference>(
    context,
    lens: true,
    scrollContent: false,
    builder: (sheetContext) => ConversationOptionSheet<ClaudeModelPreference>(
      title: '选择模型',
      detail: '作用于后续消息',
      selected: selected,
      options: [
        for (final preference in ClaudeModelPreference.values)
          ConversationPickerOption(
            value: preference,
            id: 'model-option-${preference.wireName ?? 'follow'}',
            title: preference.label,
            description: modelPreferenceOptionDescription(
              preference,
              currentModel: currentModel,
            ),
            separate: preference == ClaudeModelPreference.followComputer,
          ),
      ],
    ),
  );
}

Future<String?> showCodexModelPicker(
  BuildContext context, {
  required String? selected,
  required Future<List<CodexModelOption>> Function() loadModels,
  CodexSpeedPreference speed = CodexSpeedPreference.followComputer,
  Future<void> Function(CodexSpeedPreference)? onSpeedSelected,
}) {
  return showAppOptionPicker<String>(
    context,
    lens: true,
    scrollContent: false,
    builder: (_) => CodexModelPicker(
      selected: selected,
      loadModels: loadModels,
      speed: speed,
      onSpeedSelected: onSpeedSelected,
    ),
  );
}

Future<AttachmentSource?> showAttachmentSourceSheet(
  BuildContext context, {
  bool imagesOnly = false,
}) {
  return showAppOptionPicker<AttachmentSource>(
    context,
    builder: (context) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.only(bottom: 4),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const AppOptionSheetHeader(title: '添加附件'),
            const SizedBox(height: 12),
            AppOptionRow(
              selected: false,
              boxedLeading: false,
              leading: const SmartIcon(LucideIcons.camera),
              title: '拍照',
              description: '拍一张照片作为附件',
              onTap: () => Navigator.pop(context, AttachmentSource.camera),
            ),
            AppOptionRow(
              selected: false,
              boxedLeading: false,
              leading: const SmartIcon(LucideIcons.image),
              title: '选择图片',
              description: '从相册选择一张或多张图片',
              onTap: () => Navigator.pop(context, AttachmentSource.photos),
            ),
            if (!imagesOnly)
              AppOptionRow(
                selected: false,
                boxedLeading: false,
                leading: const SmartIcon(LucideIcons.folderOpen),
                title: '选择文件',
                description: '发送代码、日志、文档或压缩包',
                onTap: () => Navigator.pop(context, AttachmentSource.files),
              ),
          ],
        ),
      ),
    ),
  );
}

Future<void> confirmLogout(BuildContext context, VoidCallback onLogout) async {
  final shouldLogout = await showDialog<bool>(
    context: context,
    animationStyle: appOverlayAnimationStyle(context),
    builder: (context) => AppDialog(
      title: const Text('退出配对'),
      content: const Text('退出后这台手机需要重新扫码，其他已配对设备不受影响。'),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, true),
          style: FilledButton.styleFrom(
            backgroundColor: AppPalette.of(context).stop,
            foregroundColor: AppPalette.of(context).onStop,
          ),
          child: const Text('退出'),
        ),
      ],
    ),
  );
  if (shouldLogout != true || !context.mounted) return;
  Navigator.pop(context);
  onLogout();
}

class TranscriptView extends StatefulWidget {
  const TranscriptView({
    super.key,
    required this.messages,
    this.tailOnlyUpdate = false,
    this.jumpRequest,
    this.motion,
    this.session,
    this.activeSessionId,
    this.messageStart = 0,
    this.onLoadEarlier,
    this.historyLoading = false,
    this.historyFailed = false,
    this.sessionMemoryStore,
    this.loading = false,
    this.running = false,
    this.runStartedAt,
    required this.pendingPermissions,
    required this.respondingPermissionIds,
    required this.connected,
    this.offline = false,
    this.topPadding = 8,
    this.contentPadding = 0,
    this.railBottomPadding = const AlwaysStoppedAnimation(8.0),
    this.returnToLatestAction,
    this.workspaceChangeEcho,
    required this.onFillPrompt,
    required this.onReconnect,
    required this.onPermissionAllow,
    required this.onPermissionDeny,
    this.onJumpHandled,
    this.onOpenWorkspaceChanges,
    this.onRetryReply,
  });

  final List<TranscriptMessage> messages;
  final bool tailOnlyUpdate;
  final TranscriptJumpRequest? jumpRequest;
  final TranscriptMotion? motion;
  final SavedSession? session;
  final String? activeSessionId;
  final int messageStart;
  final VoidCallback? onLoadEarlier;
  final bool historyLoading;
  final bool historyFailed;
  final SessionMemoryStore? sessionMemoryStore;
  final bool loading;
  final bool running;
  final DateTime? runStartedAt;
  final List<RemotePermissionRequest> pendingPermissions;
  final Set<String> respondingPermissionIds;
  final bool connected;
  final bool offline;
  final double topPadding;
  final double contentPadding;
  final ValueListenable<double> railBottomPadding;
  final ValueNotifier<VoidCallback?>? returnToLatestAction;
  final WorkspaceChangeEcho? workspaceChangeEcho;
  final ValueChanged<String> onFillPrompt;
  final VoidCallback onReconnect;
  final ValueChanged<RemotePermissionRequest> onPermissionAllow;
  final ValueChanged<RemotePermissionRequest> onPermissionDeny;
  final ValueChanged<TranscriptJumpRequest>? onJumpHandled;
  final ValueChanged<String?>? onOpenWorkspaceChanges;
  final Future<void> Function(TranscriptMessage)? onRetryReply;

  @override
  State<TranscriptView> createState() => _TranscriptViewState();
}

class _VisibleTranscriptRow {
  const _VisibleTranscriptRow(this.rawIndex, this.message);

  final int rawIndex;
  final TranscriptMessage message;
}

class _ProcessGroupRow {
  const _ProcessGroupRow(this.rows, {required this.running});

  final List<_VisibleTranscriptRow> rows;
  final bool running;

  TranscriptMessage get message => rows.first.message;
  int get rawIndex => rows.first.rawIndex;
}

List<Object> _groupTranscriptRows(
  List<_VisibleTranscriptRow> rows, {
  required bool running,
  int? breakBefore,
}) {
  final items = <Object>[];
  final lastUserIndex =
      rows
          .where((row) => row.message.role == MessageRole.user)
          .lastOrNull
          ?.rawIndex ??
      -1;
  bool isProcessPart(TranscriptMessage message) =>
      message.role == MessageRole.assistant ||
      (message.role == MessageRole.activity &&
          (message.activityKind == ActivityKind.tool ||
              message.activityKind == ActivityKind.thinking));
  var index = 0;
  while (index < rows.length) {
    final row = rows[index];
    if (!isProcessPart(row.message)) {
      items.add(row);
      index++;
      continue;
    }
    final segment = <_VisibleTranscriptRow>[];
    while (index < rows.length &&
        isProcessPart(rows[index].message) &&
        (segment.isEmpty || rows[index].rawIndex != breakBefore)) {
      segment.add(rows[index++]);
    }
    final typed = segment.any((row) => row.message.phase != null);
    final lastActivity = segment.lastIndexWhere(
      (row) => row.message.role == MessageRole.activity,
    );
    var process = <_VisibleTranscriptRow>[];
    void flushProcess() {
      if (process.isEmpty) return;
      items.add(
        _ProcessGroupRow(
          process,
          running: running && process.first.rawIndex > lastUserIndex,
        ),
      );
      process = [];
    }

    for (var part = 0; part < segment.length; part++) {
      final row = segment[part];
      final message = row.message;
      // Preserve untyped reply blocks after tools in older conversations.
      final isProcess =
          message.role == MessageRole.activity ||
          message.phase == 'commentary' ||
          (!typed && part < lastActivity);
      if (isProcess) {
        process.add(row);
      } else {
        flushProcess();
        items.add(row);
      }
    }
    flushProcess();
  }
  return items;
}

class _TranscriptProcessBlock extends StatelessWidget {
  const _TranscriptProcessBlock({
    super.key,
    required this.group,
    required this.buildPart,
    this.revealRawIndex,
    this.expanded,
    this.onExpandedChanged,
    this.headerOnly = false,
  });

  final _ProcessGroupRow group;
  final Widget Function(_VisibleTranscriptRow) buildPart;
  final int? revealRawIndex;
  final bool? expanded;
  final ValueChanged<bool>? onExpandedChanged;
  final bool headerOnly;

  @override
  Widget build(BuildContext context) {
    final tools = group.rows
        .where((row) => row.message.activityKind == ActivityKind.tool)
        .map((row) => row.message)
        .toList();
    final reveal = group.rows.any((row) => row.rawIndex == revealRawIndex);
    final liveThought = group.running
        ? group.rows
              .where(
                (row) =>
                    row.message.activityKind == ActivityKind.thinking &&
                    row.message.activityState == ActivityState.running,
              )
              .lastOrNull
        : null;
    final historyRows = group.rows.where((row) => row != liveThought).toList();
    final narration = historyRows
        .where((row) => row.message.role == MessageRole.assistant)
        .lastOrNull;
    Widget buildParts(Widget Function(TranscriptMessage)? buildTool) => Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < historyRows.length; i++) ...[
          if (i > 0) const SizedBox(height: 2),
          if (historyRows[i].message.activityKind == ActivityKind.tool)
            buildTool!(historyRows[i].message)
          else
            buildPart(historyRows[i]),
        ],
      ],
    );
    final content = historyRows.isEmpty
        ? buildParts(null)
        : ActivityTimelineCard(
            activities: tools,
            running: group.running,
            expanded: reveal ? true : expanded,
            onExpandedChanged: onExpandedChanged,
            revealActivityId: reveal
                ? group.rows
                      .firstWhere((row) => row.rawIndex == revealRawIndex)
                      .message
                      .activityId
                : null,
            contentBuilder: (context, buildTool) => headerOnly
                ? const SizedBox.shrink()
                : buildParts(buildTool),
            headerOnly: headerOnly,
            preview: narration == null ? null : buildPart(narration),
          );
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        content,
        if (liveThought != null && !headerOnly) buildPart(liveThought),
      ],
    );
  }
}

class _TranscriptViewState extends State<TranscriptView>
    with WidgetsBindingObserver {
  static const highlightDuration = Duration(milliseconds: 1600);
  static const maxJumpAttempts = 48;
  static const bottomFollowThreshold = 72.0;

  final ScrollController scrollController = ScrollController(
    keepScrollOffset: false,
  );
  final Map<int, PageStorageBucket> activityStorage = {};
  final Map<(int, bool), bool> processExpansion = {};
  final Map<int, GlobalKey> rowKeys = {};
  final Map<int, GlobalKey> readingRowKeys = {};
  final activeTickAnchor = ValueNotifier<int?>(null);
  List<TickRailAnchor> tickAnchors = [];
  bool tickUpdateScheduled = false;
  double? _lastTickScrollPixels;
  Object? tickJump;
  final transcriptCenterKey = GlobalKey();
  int? transcriptCenterIndex;
  Map<int, TranscriptMessage> renderedMessages = {};
  List<_VisibleTranscriptRow> transcriptRows = [];
  List<Object> groupedRows = [];
  int rawMessageCount = 0;
  int lastUserIndex = -1;
  int lastAssistantIndex = -1;
  int lastHistoryAssistantIndex = -1;
  int currentTurnRowStart = 0;
  int currentTurnGroupStart = 0;
  SessionMemoryStore? readingMemoryStore;
  SessionMemory? readingMemory;
  String? readingSessionId;
  double readingTopPadding = 0;
  int readingMessageStart = 0;
  bool readingContentLoading = false;
  TranscriptReadingPosition? pendingReadingRestore;
  Timer? readingCaptureTimer;
  bool readingRestoreScheduled = false;
  bool readingRestoreInFlight = false;
  int readingGeneration = 0;
  Timer? highlightTimer;
  int? highlightedRawIndex;
  int? handledJumpGeneration;
  int? jumpInFlightGeneration;
  bool jumpScheduled = false;
  bool bottomJumpScheduled = false;
  bool didInitialBottomJump = false;
  bool followingBottom = true;
  bool returnToLatestUpdateScheduled = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    resetReadingMemory();
    widget.motion?.discardEntrances();
    scrollController.addListener(updateBottomFollowing);
    refreshTranscriptRows();
    scheduleJump();
  }

  @override
  void didUpdateWidget(covariant TranscriptView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.activeSessionId != widget.activeSessionId ||
        oldWidget.sessionMemoryStore != widget.sessionMemoryStore) {
      captureReadingPosition();
      unawaited(readingMemoryStore?.flush());
      readingCaptureTimer?.cancel();
      readingCaptureTimer = null;
      resetReadingMemory();
      tickJump = null;
      widget.motion?.discardEntrances();
      highlightTimer?.cancel();
      highlightedRawIndex = null;
      rowKeys.clear();
      readingRowKeys.clear();
      renderedMessages.clear();
      activityStorage.clear();
      processExpansion.clear();
      transcriptCenterIndex = null;
      didInitialBottomJump = false;
      bottomJumpScheduled = false;
      readingRestoreScheduled = false;
      readingRestoreInFlight = false;
      refreshTranscriptRows();
    } else {
      final prepended = oldWidget.messageStart > widget.messageStart;
      if (oldWidget.messageStart != widget.messageStart ||
          widget.jumpRequest != null) {
        tickJump = null;
      }
      if (prepended) {
        followingBottom = false;
        captureReadingPosition();
        final added = oldWidget.messageStart - widget.messageStart;
        void shiftIndices<T>(Map<int, T> values) {
          final shifted = {
            for (final entry in values.entries) entry.key + added: entry.value,
          };
          values
            ..clear()
            ..addAll(shifted);
        }

        shiftIndices(rowKeys);
        shiftIndices(readingRowKeys);
        shiftIndices(activityStorage);
        if (highlightedRawIndex != null) {
          highlightedRawIndex = highlightedRawIndex! + added;
        }
      }
      if (oldWidget.messageStart < widget.messageStart ||
          (transcriptCenterIndex != null &&
              transcriptCenterIndex! >=
                  widget.messageStart + widget.messages.length)) {
        transcriptCenterIndex = null;
      }
      refreshTranscriptRows(
        tailOnly: !prepended && widget.tailOnlyUpdate && oldWidget.running == widget.running,
      );
      if (!followingBottom || widget.jumpRequest != null) {
        widget.motion?.discardEntrances();
      }
    }
    readingMessageStart = widget.messageStart;
    scheduleJump();
    scheduleBottomJump(force: !didInitialBottomJump);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    captureReadingPosition();
    unawaited(readingMemoryStore?.flush());
    readingCaptureTimer?.cancel();
    highlightTimer?.cancel();
    activeTickAnchor.dispose();
    scrollController.removeListener(updateBottomFollowing);
    scrollController.dispose();
    super.dispose();
  }

  void updateBottomFollowing() {
    final notifier = widget.returnToLatestAction;
    if (notifier != null &&
        (canReturnToLatest != (notifier.value != null))) {
      scheduleReturnToLatestUpdate();
    }
    if (tickAnchors.length >= TickRail.minimumTurns) {
      final pixels = scrollController.hasClients
          ? scrollController.position.pixels
          : null;
      if (pixels == null ||
          _lastTickScrollPixels == null ||
          (pixels - _lastTickScrollPixels!).abs() >= 24.0) {
        scheduleTickUpdate();
      }
    }
    if (!scrollController.hasClients ||
        bottomJumpScheduled ||
        tickJump != null ||
        pendingReadingRestore != null ||
        readingRestoreInFlight ||
        widget.jumpRequest != null) {
      return;
    }
    followingBottom =
        scrollController.position.extentAfter <= bottomFollowThreshold;
  }

  int _findTickAnchorForReadingIndex(int readingIndex) {
    var low = 0;
    var high = tickAnchors.length - 1;
    var best = 0;
    while (low <= high) {
      final mid = (low + high) >>> 1;
      if (tickAnchors[mid].messageIndex <= readingIndex) {
        best = mid;
        low = mid + 1;
      } else {
        high = mid - 1;
      }
    }
    return tickAnchors[best].messageIndex;
  }

  void scheduleTickUpdate({bool fromBuild = false}) {
    if (tickAnchors.length < TickRail.minimumTurns || tickUpdateScheduled) {
      return;
    }
    tickUpdateScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      tickUpdateScheduled = false;
      if (!mounted || tickAnchors.isEmpty || !scrollController.hasClients) {
        return;
      }
      final position = scrollController.position;
      if (!position.hasContentDimensions) return;
      _lastTickScrollPixels = position.pixels;
      final readingLine = position.pixels + jumpInset(position);
      final bottom = position.pixels + position.viewportDimension;
      int? readingIndex;
      var rowTop = bottom;
      readingRowKeys.removeWhere((_, key) => key.currentContext == null);
      for (final entry in readingRowKeys.entries) {
        final object = entry.value.currentContext?.findRenderObject();
        if (object is! RenderBox || !object.attached || !object.hasSize) {
          continue;
        }
        final top = RenderAbstractViewport.of(
          object,
        ).getOffsetToReveal(object, 0).offset;
        if (top >= rowTop || top + object.size.height <= readingLine + 0.5) {
          continue;
        }
        rowTop = top;
        readingIndex = entry.key + widget.messageStart;
      }
      if (readingIndex == null) return;
      activeTickAnchor.value = _findTickAnchorForReadingIndex(readingIndex);
    });
    if (!fromBuild) WidgetsBinding.instance.ensureVisualUpdate();
  }

  Future<void> jumpToTick(int messageIndex) async {
    if (widget.jumpRequest != null) return;
    final rawIndex = messageIndex - widget.messageStart;
    final rows = visibleRows();
    final rowIndex = rows.indexWhere((row) => row.rawIndex == rawIndex);
    if (rowIndex < 0) return;
    final jump = Object();
    tickJump = jump;
    cancelReadingRestore();
    followingBottom = false;
    await scrollToRow(
      null,
      rows,
      rowIndex,
      rawIndex,
      isCurrent: () => identical(tickJump, jump),
    );
    if (!mounted || !identical(tickJump, jump)) return;
    tickJump = null;
    captureReadingPosition();
    scheduleTickUpdate();
    scheduleReturnToLatestUpdate();
  }

  double jumpInset(ScrollPosition position) =>
      max(widget.topPadding + 12, position.viewportDimension * 0.18);

  bool get canReturnToLatest =>
      didInitialBottomJump &&
      !bottomJumpScheduled &&
      !widget.loading &&
      widget.messages.isNotEmpty &&
      widget.jumpRequest == null &&
      pendingReadingRestore == null &&
      !readingRestoreInFlight &&
      scrollController.hasClients &&
      scrollController.position.hasContentDimensions &&
      scrollController.position.extentAfter > bottomFollowThreshold;

  void scheduleReturnToLatestUpdate({bool fromBuild = false}) {
    if (widget.returnToLatestAction == null || returnToLatestUpdateScheduled) {
      return;
    }
    returnToLatestUpdateScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      returnToLatestUpdateScheduled = false;
      if (!mounted) return;
      widget.returnToLatestAction?.value =
          canReturnToLatest ? returnToLatest : null;
    });
    if (!fromBuild) WidgetsBinding.instance.ensureVisualUpdate();
  }

  void returnToLatest() {
    if (!mounted || !canReturnToLatest) return;
    followingBottom = true;
    scheduleBottomJump(force: true);
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void scheduleReadingCapture() {
    if (readingMemory == null) return;
    readingCaptureTimer?.cancel();
    readingCaptureTimer = Timer(const Duration(milliseconds: 250), () {
      readingCaptureTimer = null;
      if (!scrollController.hasClients ||
          scrollController.position.isScrollingNotifier.value) {
        return;
      }
      captureReadingPosition();
    });
  }

  void resetReadingMemory() {
    readingGeneration++;
    readingMessageStart = widget.messageStart;
    readingSessionId = widget.activeSessionId;
    readingMemoryStore = widget.sessionMemoryStore;
    readingMemory = readingSessionId == null
        ? null
        : readingMemoryStore?.forSession(readingSessionId!);
    final saved = readingMemory?.readingPosition;
    followingBottom = saved?.followingBottom ?? true;
    pendingReadingRestore = followingBottom ? null : saved;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) return;
    captureReadingPosition();
    unawaited(readingMemoryStore?.flush());
  }

  void captureReadingPosition() {
    final memory = readingMemory;
    final sessionId = readingSessionId;
    if (memory == null ||
        sessionId == null ||
        readingMemoryStore?.contains(sessionId, memory) != true ||
        readingContentLoading ||
        !didInitialBottomJump ||
        tickJump != null ||
        pendingReadingRestore != null ||
        readingRestoreInFlight ||
        jumpInFlightGeneration != null ||
        !scrollController.hasClients) {
      return;
    }
    if (followingBottom && memory.readingPosition?.followingBottom == true) {
      return;
    }
    final position = scrollController.position;
    rowKeys.removeWhere((_, key) => key.currentContext == null);
    readingRowKeys.removeWhere((_, key) => key.currentContext == null);
    int? anchorIndex;
    double? anchorTop;
    if (!followingBottom) {
      final readingTop = position.pixels + readingTopPadding;
      final readingBottom = position.pixels + position.viewportDimension;
      for (final entry in readingRowKeys.entries) {
        final rowContext = entry.value.currentContext;
        final object = rowContext?.findRenderObject();
        if (object is! RenderBox || !object.hasSize || !object.attached) {
          continue;
        }
        final top = RenderAbstractViewport.of(
          object,
        ).getOffsetToReveal(object, 0).offset;
        if (top + object.size.height <= readingTop || top >= readingBottom) {
          continue;
        }
        if (anchorTop == null || top < anchorTop) {
          anchorIndex = entry.key;
          anchorTop = top;
        }
      }
    }
    if (!followingBottom &&
        anchorIndex == null &&
        memory.readingPosition != null) {
      return;
    }
    final message = renderedMessages[anchorIndex];
    final text = message?.text;
    memory.readingPosition = TranscriptReadingPosition(
      followingBottom: followingBottom,
      scrollOffset: position.pixels,
      rawIndex: anchorIndex == null ? null : anchorIndex + readingMessageStart,
      role: message?.role.name,
      textPrefix: text?.substring(0, min(96, text.length)),
      anchorOffset: anchorTop == null
          ? 0
          : anchorTop - position.pixels - readingTopPadding,
    );
    readingMemoryStore?.scheduleSave();
  }

  void cancelReadingRestore() {
    pendingReadingRestore = null;
    readingRestoreInFlight = false;
    didInitialBottomJump = true;
  }

  void scheduleReadingRestore() {
    if (widget.jumpRequest != null) {
      pendingReadingRestore = null;
      return;
    }
    if (pendingReadingRestore == null ||
        widget.loading ||
        widget.messages.isEmpty ||
        readingRestoreScheduled ||
        readingRestoreInFlight) {
      return;
    }
    if ((pendingReadingRestore?.rawIndex ?? widget.messageStart) < widget.messageStart &&
        widget.onLoadEarlier != null) {
      if (!widget.historyLoading && !widget.historyFailed) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) widget.onLoadEarlier?.call();
        });
      }
      return;
    }
    readingRestoreScheduled = true;
    final generation = readingGeneration;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || generation != readingGeneration) return;
      readingRestoreScheduled = false;
      unawaited(restoreReadingPosition());
    });
  }

  Future<void> restoreReadingPosition() async {
    final saved = pendingReadingRestore;
    if (saved == null || !scrollController.hasClients) return;
    final generation = readingGeneration;
    bool isCurrent() =>
        mounted &&
        generation == readingGeneration &&
        identical(pendingReadingRestore, saved) &&
        widget.jumpRequest == null;
    readingRestoreInFlight = true;
    followingBottom = false;
    didInitialBottomJump = true;
    final position = scrollController.position;
    scrollController.jumpTo(
      saved.scrollOffset
          .clamp(position.minScrollExtent, position.maxScrollExtent)
          .toDouble(),
    );
    await WidgetsBinding.instance.endOfFrame;
    if (!isCurrent()) return;
    final rows = visibleRows();
    if (saved.rawIndex != null && rows.isNotEmpty) {
      bool matches(_VisibleTranscriptRow row) =>
          row.message.role.name == saved.role &&
          row.message.text.startsWith(saved.textPrefix ?? '');
      final matchesByDistance = rows.where(matches).toList()
        ..sort(
          (a, b) => (a.rawIndex + widget.messageStart - saved.rawIndex!).abs().compareTo(
            (b.rawIndex + widget.messageStart - saved.rawIndex!).abs(),
          ),
        );
      var target = matchesByDistance.isNotEmpty
          ? matchesByDistance.first
          : rows.reduce(
              (a, b) =>
                  (a.rawIndex + widget.messageStart - saved.rawIndex!).abs() <=
                      (b.rawIndex + widget.messageStart - saved.rawIndex!).abs()
                  ? a
                  : b,
            );
      for (final item in groupedRows) {
        if (item is _ProcessGroupRow &&
            !usesLazyProcessRows(item) &&
            item.rows.any((row) => row.rawIndex == target.rawIndex)) {
          target = item.rows.first;
          break;
        }
      }
      await scrollToRow(
        null,
        rows,
        rows.indexOf(target),
        target.rawIndex,
        readingPosition: saved,
        isCurrent: isCurrent,
      );
    }
    if (!isCurrent()) return;
    pendingReadingRestore = null;
    readingRestoreInFlight = false;
    followingBottom = false;
    captureReadingPosition();
    scheduleReturnToLatestUpdate();
  }

  void scheduleBottomJump({required bool force}) {
    if (widget.messages.isEmpty ||
        widget.loading ||
        pendingReadingRestore != null ||
        readingRestoreInFlight ||
        widget.jumpRequest != null ||
        tickJump != null ||
        bottomJumpScheduled ||
        (!force && !followingBottom)) {
      return;
    }
    bottomJumpScheduled = true;
    final generation = readingGeneration;
    final scheduledOffset = scrollController.hasClients
        ? scrollController.offset
        : null;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || generation != readingGeneration) return;
      bottomJumpScheduled = false;
      if (!force &&
          scheduledOffset != null &&
          scrollController.hasClients &&
          (scrollController.offset - scheduledOffset).abs() > 0.5) {
        updateBottomFollowing();
        return;
      }
      if (!mounted ||
          widget.messages.isEmpty ||
          widget.loading ||
          pendingReadingRestore != null ||
          readingRestoreInFlight ||
          widget.jumpRequest != null ||
          tickJump != null ||
          !scrollController.hasClients ||
          (!force && !followingBottom)) {
        return;
      }
      final position = scrollController.position;
      final target = position.maxScrollExtent;
      if ((target - position.pixels).abs() > 0.5) {
        scrollController.jumpTo(target);
        // Recheck after lazy rows update the estimated scroll extent.
        scheduleBottomJump(force: false);
      }
      didInitialBottomJump = true;
      followingBottom = true;
      captureReadingPosition();
      scheduleReturnToLatestUpdate();
    });
  }

  List<_VisibleTranscriptRow> visibleRows() => transcriptRows;

  bool processExpanded(_ProcessGroupRow group, {int? revealRawIndex}) =>
      (revealRawIndex != null &&
          group.rows.any((row) => row.rawIndex == revealRawIndex)) ||
      processExpansion.putIfAbsent(
        (group.rawIndex + widget.messageStart, group.running),
        () =>
            group.running &&
            !group.rows.any((row) => row.message.role == MessageRole.assistant),
      );

  bool usesLazyProcessRows(_ProcessGroupRow group, {int? revealRawIndex}) =>
      group.rows.length > 24 &&
      processExpanded(group, revealRawIndex: revealRawIndex);

  void refreshTranscriptRows({bool tailOnly = false}) {
    if (tailOnly &&
        transcriptRows.isNotEmpty &&
        groupedRows.isNotEmpty &&
        rawMessageCount == widget.messages.length) {
      final rawIndex = rawMessageCount - 1;
      final message = widget.messages[rawIndex];
      final lastGroup = groupedRows.last;
      if (message.role == MessageRole.assistant &&
          !isBlankAssistantMessage(message) &&
          transcriptRows.last.rawIndex == rawIndex &&
          lastGroup is _VisibleTranscriptRow &&
          lastGroup.rawIndex == rawIndex &&
          lastGroup.message.phase == message.phase) {
        final row = _VisibleTranscriptRow(rawIndex, message);
        transcriptRows[transcriptRows.length - 1] = row;
        groupedRows[groupedRows.length - 1] = row;
        renderedMessages[rawIndex] = message;
        return;
      }
    }
    bool visible(TranscriptMessage message) =>
        !isBlankAssistantMessage(message) &&
        !(message.activityKind == ActivityKind.thinking &&
            message.activityState != ActivityState.running &&
            (message.activityDetail?.trim().isEmpty ?? true));
    if (tailOnly &&
        lastUserIndex >= 0 &&
        widget.messages.length > lastUserIndex &&
        identical(
          widget.messages[lastUserIndex],
          renderedMessages[lastUserIndex],
        )) {
      final rows = <_VisibleTranscriptRow>[];
      lastAssistantIndex = lastHistoryAssistantIndex;
      for (
        var index = lastUserIndex + 1;
        index < widget.messages.length;
        index++
      ) {
        final message = widget.messages[index];
        if (message.role == MessageRole.assistant) lastAssistantIndex = index;
        if (visible(message)) rows.add(_VisibleTranscriptRow(index, message));
      }
      transcriptRows.removeRange(currentTurnRowStart, transcriptRows.length);
      transcriptRows.addAll(rows);
      groupedRows.removeRange(currentTurnGroupStart, groupedRows.length);
      groupedRows.addAll(
        _groupTranscriptRows(
          rows,
          running: widget.running,
          breakBefore: transcriptCenterIndex == null
              ? null
              : transcriptCenterIndex! - widget.messageStart,
        ),
      );
      for (var index = lastUserIndex + 1; index < rawMessageCount; index++) {
        renderedMessages.remove(index);
      }
      for (final row in rows) {
        renderedMessages[row.rawIndex] = row.message;
      }
      for (
        var index = lastUserIndex + 1;
        index < max(rawMessageCount, widget.messages.length);
        index++
      ) {
        if (!renderedMessages.containsKey(index)) {
          rowKeys.remove(index);
          readingRowKeys.remove(index);
        }
      }
      rawMessageCount = widget.messages.length;
      return;
    }
    final rows = <_VisibleTranscriptRow>[];
    lastUserIndex = -1;
    lastAssistantIndex = -1;
    lastHistoryAssistantIndex = -1;
    currentTurnRowStart = 0;
    for (var index = 0; index < widget.messages.length; index++) {
      final message = widget.messages[index];
      if (message.role == MessageRole.user) {
        lastUserIndex = index;
        lastHistoryAssistantIndex = lastAssistantIndex;
        currentTurnRowStart = rows.length + 1;
      }
      if (message.role == MessageRole.assistant) lastAssistantIndex = index;
      if (!visible(message)) continue;
      rows.add(_VisibleTranscriptRow(index, message));
    }
    rawMessageCount = widget.messages.length;
    transcriptRows = rows;
    tickAnchors = [
      for (final row in rows)
        if (row.message.role == MessageRole.user)
          (
            messageIndex: widget.messageStart + row.rawIndex,
            text: row.message.text,
          ),
    ];
    if (rows.isNotEmpty) {
      transcriptCenterIndex ??= widget.messageStart + rows.first.rawIndex;
    }
    groupedRows = _groupTranscriptRows(
      rows,
      running: widget.running,
      breakBefore: transcriptCenterIndex == null
          ? null
          : transcriptCenterIndex! - widget.messageStart,
    );
    currentTurnGroupStart =
        groupedRows.lastIndexWhere(
          (item) =>
              item is _VisibleTranscriptRow && item.rawIndex == lastUserIndex,
        ) +
        1;
    renderedMessages = {for (final row in rows) row.rawIndex: row.message};
    rowKeys.removeWhere(
      (rawIndex, _) => !renderedMessages.containsKey(rawIndex),
    );
    readingRowKeys.removeWhere(
      (rawIndex, _) => !renderedMessages.containsKey(rawIndex),
    );
  }

  Widget messageEntrance(
    TranscriptMessage message,
    int rawIndex,
    Widget child,
  ) {
    final fresh = widget.motion?.takeMessage(message) ?? false;
    return SignalEntrance(
      key: ValueKey('message-entrance-${rawIndex + widget.messageStart}'),
      animate:
          fresh &&
          followingBottom &&
          widget.jumpRequest == null &&
          widget.connected,
      distance: 6,
      child: child,
    );
  }

  void scheduleJump() {
    final request = widget.jumpRequest;
    if (request == null ||
        request.sessionId != widget.activeSessionId ||
        request.generation == handledJumpGeneration ||
        request.generation == jumpInFlightGeneration ||
        jumpScheduled) {
      return;
    }
    pendingReadingRestore = null;
    readingRestoreInFlight = false;
    jumpScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      jumpScheduled = false;
      if (!mounted) return;
      unawaited(performJump());
    });
  }

  Future<void> performJump() async {
    final request = widget.jumpRequest;
    if (request == null ||
        request.sessionId != widget.activeSessionId ||
        request.generation == handledJumpGeneration ||
        request.generation == jumpInFlightGeneration ||
        widget.messages.isEmpty) {
      return;
    }

    if (request.messageIndex < widget.messageStart && widget.onLoadEarlier != null) {
      if (!widget.historyLoading && !widget.historyFailed) widget.onLoadEarlier?.call();
      return;
    }
    final targetRawIndex = resolveTargetRawIndex(request);
    if (targetRawIndex == null) {
      finishJump(request, found: false);
      return;
    }
    final rows = visibleRows();
    final targetRowIndex = rows.indexWhere(
      (row) => row.rawIndex == targetRawIndex,
    );
    if (targetRowIndex < 0) {
      finishJump(request, found: false);
      return;
    }

    jumpInFlightGeneration = request.generation;
    final found = await scrollToRow(
      request,
      rows,
      targetRowIndex,
      targetRawIndex,
    );
    if (!mounted || widget.jumpRequest?.generation != request.generation) {
      jumpInFlightGeneration = null;
      return;
    }
    finishJump(request, found: found, rawIndex: targetRawIndex);
  }

  int? resolveTargetRawIndex(TranscriptJumpRequest request) {
    final expectedRole = switch (request.role) {
      RemoteSessionSearchRole.user => MessageRole.user,
      RemoteSessionSearchRole.assistant => MessageRole.assistant,
      RemoteSessionSearchRole.title => null,
    };
    if (expectedRole == null) return null;
    final normalizedSnippet = request.snippet
        .replaceFirst(RegExp(r'^…\s*'), '')
        .replaceFirst(RegExp(r'\s*…$'), '')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();

    bool matches(int index) {
      if (index < 0 || index >= widget.messages.length) return false;
      final message = widget.messages[index];
      if (message.role != expectedRole) return false;
      if (normalizedSnippet.isEmpty) return true;
      final normalizedText = message.text
          .replaceAll(RegExp(r'\s+'), ' ')
          .trim();
      return normalizedText.contains(normalizedSnippet);
    }

    final localIndex = request.messageIndex - widget.messageStart;
    if (matches(localIndex)) return localIndex;

    int? closest;
    var closestDistance = 1 << 30;
    for (var index = 0; index < widget.messages.length; index++) {
      if (!matches(index)) continue;
      final distance = (index + widget.messageStart - request.messageIndex).abs();
      if (distance < closestDistance) {
        closest = index;
        closestDistance = distance;
      }
    }
    return closest;
  }

  Future<bool> scrollToRow(
    TranscriptJumpRequest? request,
    List<_VisibleTranscriptRow> rows,
    int targetRowIndex,
    int targetRawIndex, {
    TranscriptReadingPosition? readingPosition,
    bool Function()? isCurrent,
  }) async {
    final reduceMotion =
        readingPosition != null ||
        MediaQuery.disableAnimationsOf(context) ||
        !TickerMode.of(context);
    final targetKeys = readingPosition == null ? rowKeys : readingRowKeys;
    for (var attempt = 0; attempt < maxJumpAttempts; attempt++) {
      if (!mounted ||
          (isCurrent != null && !isCurrent()) ||
          (request != null &&
              widget.jumpRequest?.generation != request.generation)) {
        return false;
      }
      final targetContext = targetKeys[targetRawIndex]?.currentContext;
      final targetObject = targetContext?.findRenderObject();
      if (targetContext != null &&
          targetContext.mounted &&
          targetObject != null &&
          scrollController.hasClients) {
        final position = scrollController.position;
        final inset = readingPosition == null
            ? jumpInset(position)
            : widget.topPadding + readingPosition.anchorOffset;
        final revealOffset = RenderAbstractViewport.of(
          targetObject,
        ).getOffsetToReveal(targetObject, 0).offset;
        final targetOffset = (revealOffset - inset)
            .clamp(position.minScrollExtent, position.maxScrollExtent)
            .toDouble();
        if (reduceMotion) {
          final needsLayout = (position.pixels - targetOffset).abs() > 0.5;
          scrollController.jumpTo(targetOffset);
          if (readingPosition != null && needsLayout) {
            await WidgetsBinding.instance.endOfFrame;
            continue;
          }
        } else {
          await scrollController.animateTo(
            targetOffset,
            duration: AppMotion.standard,
            curve: AppMotion.enter,
          );
        }
        return true;
      }

      if (!scrollController.hasClients) {
        await WidgetsBinding.instance.endOfFrame;
        continue;
      }

      final position = scrollController.position;
      final builtRows = <({int index, double height})>[];
      for (var index = 0; index < rows.length; index++) {
        final rowContext = targetKeys[rows[index].rawIndex]?.currentContext;
        final renderObject = rowContext?.findRenderObject();
        if (renderObject is RenderBox && renderObject.hasSize) {
          builtRows.add((index: index, height: renderObject.size.height));
        }
      }

      double nextOffset;
      if (builtRows.isEmpty) {
        final fraction = rows.length <= 1
            ? 0.0
            : targetRowIndex / (rows.length - 1);
        nextOffset =
            position.minScrollExtent +
            (position.maxScrollExtent - position.minScrollExtent) * fraction;
      } else {
        final firstIndex = builtRows.first.index;
        final lastIndex = builtRows.last.index;
        final averageHeight =
            builtRows.fold<double>(0, (sum, row) => sum + row.height) /
            builtRows.length;
        if (targetRowIndex < firstIndex) {
          nextOffset =
              position.pixels - (firstIndex - targetRowIndex) * averageHeight;
        } else if (targetRowIndex > lastIndex) {
          nextOffset =
              position.pixels + (targetRowIndex - lastIndex) * averageHeight;
        } else {
          final fraction = rows.length <= 1
              ? 0.0
              : targetRowIndex / (rows.length - 1);
          nextOffset =
              position.minScrollExtent +
              (position.maxScrollExtent - position.minScrollExtent) * fraction;
        }
      }

      nextOffset = nextOffset
          .clamp(position.minScrollExtent, position.maxScrollExtent)
          .toDouble();
      if ((nextOffset - position.pixels).abs() < 1 &&
          position.maxScrollExtent > position.minScrollExtent) {
        final direction =
            builtRows.isNotEmpty && targetRowIndex < builtRows.first.index
            ? -1.0
            : 1.0;
        nextOffset =
            (position.pixels + direction * position.viewportDimension * 0.8)
                .clamp(position.minScrollExtent, position.maxScrollExtent)
                .toDouble();
      }
      scrollController.jumpTo(nextOffset);
      await WidgetsBinding.instance.endOfFrame;
    }
    return targetKeys[targetRawIndex]?.currentContext != null;
  }

  void finishJump(
    TranscriptJumpRequest request, {
    required bool found,
    int? rawIndex,
  }) {
    jumpInFlightGeneration = null;
    handledJumpGeneration = request.generation;
    didInitialBottomJump = true;
    followingBottom = false;
    captureReadingPosition();
    if (found && rawIndex != null) {
      highlightTimer?.cancel();
      setState(() => highlightedRawIndex = rawIndex);
      highlightTimer = Timer(highlightDuration, () {
        if (!mounted || highlightedRawIndex != rawIndex) return;
        setState(() => highlightedRawIndex = null);
      });
    } else {
      ScaffoldMessenger.maybeOf(
        context,
      )?.showSnackBar(const SnackBar(content: Text('原消息可能已变化，已打开对应会话')));
    }
    widget.onJumpHandled?.call(request);
  }
  @override
  Widget build(BuildContext context) {
    scheduleReturnToLatestUpdate(fromBuild: true);
    scheduleTickUpdate(fromBuild: true);
    if (widget.messages.isEmpty && widget.pendingPermissions.isEmpty) {
      scheduleJump();
      if (!widget.connected || widget.loading) return const SizedBox.expand();
      final workspaceName = widget.session?.workspaceName;
      return LayoutBuilder(
        builder: (context, constraints) {
          return SingleChildScrollView(
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: constraints.maxHeight),
              child: Padding(
                // Extra bottom inset so empty-state chips clear the floating composer.
                padding: EdgeInsets.fromLTRB(
                  widget.contentPadding,
                  max(1.0, widget.topPadding - 7),
                  widget.contentPadding,
                  188,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.start,
                  children: [
                    Text(
                      workspaceName == null ? '下一件事' : '接着处理 $workspaceName',
                      style: const TextStyle(
                        fontSize: 21,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -0.4,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      workspaceName == null
                          ? '从下方输入，或先点一个快捷任务'
                          : '从下方输入指令，或先点一个快捷任务',
                      style: TextStyle(
                        color: AppPalette.of(context).muted,
                        fontSize: 14,
                      ),
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          flex: 7,
                          child: PromptChip(
                            icon: LucideIcons.scanSearch,
                            label: '检查项目',
                            caption: workspaceName == null
                                ? '看看哪里需要处理'
                                : '检查 $workspaceName',
                            onTap: () => widget.onFillPrompt(
                              workspaceName == null
                                  ? '检查这个项目'
                                  : '检查当前项目并总结需要处理的地方',
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          flex: 5,
                          child: PromptChip(
                            icon: LucideIcons.play,
                            label: '运行测试',
                            caption: '跑完告诉我结果',
                            onTap: () => widget.onFillPrompt('运行测试并总结结果'),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      );
    }

    readingTopPadding = widget.topPadding;
    readingContentLoading = widget.loading;
    scheduleJump();
    scheduleReadingRestore();
    scheduleBottomJump(force: !didInitialBottomJump);
    final echo = widget.onOpenWorkspaceChanges == null
        ? null
        : widget.workspaceChangeEcho;
    final streamingAssistantIndex =
        widget.running && lastAssistantIndex > lastUserIndex
        ? lastAssistantIndex
        : -1;
    final retryTarget = latestRetryTarget(widget.messages);
    final jump = widget.jumpRequest;
    final revealRawIndex =
        highlightedRawIndex ??
        (jump != null &&
                jump.sessionId == widget.activeSessionId &&
                jump.generation != handledJumpGeneration
            ? resolveTargetRawIndex(jump)
            : null);
    final displayRows = <Object>[];
    for (final item in groupedRows) {
      displayRows.add(item);
      if (item is _ProcessGroupRow &&
          usesLazyProcessRows(item, revealRawIndex: revealRawIndex)) {
        final liveThought = item.running
            ? item.rows
                  .where(
                    (row) =>
                        row.message.activityKind == ActivityKind.thinking &&
                        row.message.activityState == ActivityState.running,
                  )
                  .lastOrNull
            : null;
        for (final part in item.rows) {
          if (part != liveThought) displayRows.add((item, part));
        }
        if (liveThought != null) displayRows.add((item, liveThought));
      }
    }
    final itemCount =
        displayRows.length +
        widget.pendingPermissions.length +
        (echo == null ? 0 : 1);
    final earlierCount = displayRows.takeWhile((item) {
      final index = switch (item) {
        _ProcessGroupRow group => group.rawIndex,
        (_ProcessGroupRow group, _VisibleTranscriptRow _) => group.rawIndex,
        _ => (item as _VisibleTranscriptRow).rawIndex,
      };
      return index + widget.messageStart <
          (transcriptCenterIndex ?? widget.messageStart);
    }).length;
    Object itemAt(int index) {
      if (index < displayRows.length) return displayRows[index];
      final permissionIndex = index - displayRows.length;
      if (permissionIndex < widget.pendingPermissions.length) {
        return widget.pendingPermissions[permissionIndex];
      }
      return echo!;
    }

    final workspaceDir = widget.session?.workspaceDir;
    Widget buildRow(BuildContext context, int index) {
      final item = itemAt(index);
      Widget row;
      int? rawIndex;
      if (item is _VisibleTranscriptRow) {
        rawIndex = item.rawIndex;
        final highlighted = highlightedRawIndex == rawIndex;
        row = MessageBlock(
          key: ValueKey(
            transcriptRowKey(item.message, rawIndex + widget.messageStart),
          ),
          message: item.message,
          session: widget.session,
          activeSessionId: widget.activeSessionId,
          runStartedAt: widget.runStartedAt,
          searchHighlighted: highlighted,
          isStreaming: item.rawIndex == streamingAssistantIndex,
          showRetry: item.message == retryTarget,
          onRetry:
              !widget.running &&
                  widget.connected &&
                  !widget.offline &&
                  widget.onRetryReply != null && item.message == retryTarget
              ? () => widget.onRetryReply!(item.message)
              : null,
          followsProcess:
              index > 0 &&
              (itemAt(index - 1) is _ProcessGroupRow ||
                  itemAt(index - 1) is (_ProcessGroupRow, _VisibleTranscriptRow)),
        );
        row = messageEntrance(item.message, rawIndex, row);
        if (highlighted) {
          row = Semantics(
            key: ValueKey('transcript-search-hit-$rawIndex'),
            label: '搜索命中消息',
            child: row,
          );
        }
      } else if (item is _ProcessGroupRow) {
        row = _TranscriptProcessBlock(
          key: ValueKey(
            'transcript-process-${item.rawIndex + widget.messageStart}',
          ),
          group: item,
          revealRawIndex: revealRawIndex,
          expanded: processExpanded(item, revealRawIndex: revealRawIndex),
          headerOnly: usesLazyProcessRows(item, revealRawIndex: revealRawIndex),
          onExpandedChanged: (next) => setState(() {
            followingBottom = false;
            processExpansion[(item.rawIndex + widget.messageStart, item.running)] =
                next;
          }),
          buildPart: (part) {
            final highlighted = highlightedRawIndex == part.rawIndex;
            Widget child = MessageBlock(
              key: ValueKey(
                transcriptRowKey(
                  part.message,
                  part.rawIndex + widget.messageStart,
                ),
              ),
              message: part.message,
              session: widget.session,
              activeSessionId: widget.activeSessionId,
              runStartedAt: widget.runStartedAt,
              searchHighlighted: highlighted,
              isStreaming: part.rawIndex == streamingAssistantIndex,
              secondary: true,
            );
            child = messageEntrance(part.message, part.rawIndex, child);
            if (highlighted) {
              child = Semantics(
                key: ValueKey('transcript-search-hit-${part.rawIndex}'),
                label: '搜索命中消息',
                child: child,
              );
            }
            return SizedBox(
              key: rowKeys.putIfAbsent(part.rawIndex, GlobalKey.new),
              child: child,
            );
          },
        );
      } else if (item is (_ProcessGroupRow, _VisibleTranscriptRow)) {
        final (group, part) = item;
        rawIndex = part.rawIndex;
        final highlighted = highlightedRawIndex == rawIndex;
        final isLiveThought =
            group.running &&
            part.message.activityKind == ActivityKind.thinking &&
            part.message.activityState == ActivityState.running;
        row = part.message.activityKind == ActivityKind.tool
            ? _buildToolActivityRow(
                context,
                part.message,
                running: group.running,
                reveal: revealRawIndex == rawIndex,
              )
            : MessageBlock(
                key: ValueKey(
                  transcriptRowKey(part.message, rawIndex + widget.messageStart),
                ),
                message: part.message,
                session: widget.session,
                activeSessionId: widget.activeSessionId,
                runStartedAt: widget.runStartedAt,
                searchHighlighted: highlighted,
                isStreaming: rawIndex == streamingAssistantIndex,
                secondary: true,
              );
        if (!isLiveThought) {
          final palette = AppPalette.of(context);
          final railColor = group.running
              ? palette.activityThinking.withValues(alpha: 0.34)
              : palette.lineStrong.withValues(alpha: 0.72);
          row = ActivityRailScope(
            inRail: true,
            child: Container(
              width: double.infinity,
              margin: const EdgeInsetsDirectional.only(start: 17),
              padding: const EdgeInsetsDirectional.only(start: 12),
              decoration: BoxDecoration(
                border: BorderDirectional(
                  start: BorderSide(color: railColor, width: 1),
                ),
              ),
              child: row,
            ),
          );
        }
        row = messageEntrance(part.message, rawIndex, row);
        if (highlighted) {
          row = Semantics(
            key: ValueKey('transcript-search-hit-$rawIndex'),
            label: '搜索命中消息',
            child: row,
          );
        }
      } else if (item is WorkspaceChangeEcho) {
        row = WorkspaceChangeEchoChip(
          key: const ValueKey('workspace-change-echo'),
          echo: item,
          onTap: widget.onOpenWorkspaceChanges!,
        );
      } else {
        final request = item as RemotePermissionRequest;
        row = PermissionRequestCard(
          key: ValueKey('perm-${request.requestId}'),
          request: request,
          responding: widget.respondingPermissionIds.contains(
            request.requestId,
          ),
          connected: widget.connected,
          workspaceDir: workspaceDir,
          onAllow: () => widget.onPermissionAllow(request),
          onDeny: () => widget.onPermissionDeny(request),
        );
        final fresh = widget.motion?.takePermission(request.requestId) ?? false;
        row = SignalEntrance(
          key: ValueKey('permission-entrance-${request.requestId}'),
          animate:
              fresh &&
              followingBottom &&
              widget.jumpRequest == null &&
              widget.connected,
          distance: 4,
          child: row,
        );
      }
      final process = switch (item) {
        _ProcessGroupRow group => group,
        (_ProcessGroupRow group, _VisibleTranscriptRow _) => group,
        _ => null,
      };
      if (process != null) {
        row = PageStorage(
          key: ValueKey(widget.activeSessionId),
          bucket: activityStorage.putIfAbsent(
            process.rawIndex,
            PageStorageBucket.new,
          ),
          child: row,
        );
      }

      Object gapItem(Object value) {
        if (value is _VisibleTranscriptRow) {
          return value.message;
        }
        if (value is _ProcessGroupRow) {
          return value.message;
        }
        if (value is (_ProcessGroupRow, _VisibleTranscriptRow)) {
          return value.$1.message;
        }
        return value;
      }

      final nextItem = index + 1 < itemCount ? itemAt(index + 1) : null;
      final attachedReply =
          process != null &&
          nextItem is _VisibleTranscriptRow &&
          nextItem.message.role == MessageRole.assistant;
      final gap = nextItem == null || attachedReply
          ? 0.0
          : nextItem is (_ProcessGroupRow, _VisibleTranscriptRow) &&
              identical(process, nextItem.$1)
          ? 2.0
          : transcriptGapBetween(gapItem(item), gapItem(nextItem));
      // Spacing without ListView.separated (one less child per gap).
      final paddedRow = Padding(
        padding: EdgeInsets.only(bottom: gap),
        child: row,
      );
      final child = rawIndex == null
          ? paddedRow
          : SizedBox(
              key: rowKeys.putIfAbsent(rawIndex, GlobalKey.new),
              child: paddedRow,
            );
      final readingIndex = item is _ProcessGroupRow
          ? (usesLazyProcessRows(item, revealRawIndex: revealRawIndex)
                ? null
                : item.rawIndex)
          : rawIndex;
      if (readingIndex == null) return child;
      return SizedBox(
        key: readingRowKeys.putIfAbsent(readingIndex, GlobalKey.new),
        child: child,
      );
    }

    final showTickRail =
        !widget.loading && tickAnchors.length >= TickRail.minimumTurns;
    final gestureInset = showTickRail
        ? MediaQuery.systemGestureInsetsOf(context).right
        : 0.0;
    final contentRight = showTickRail
        ? max(widget.contentPadding, gestureInset + TickRail.pointerWidth)
        : widget.contentPadding;
    final slivers = <Widget>[
      // History grows above the center without moving existing rows.
      for (final earlier in [true, false])
        SliverPadding(
          key: earlier ? null : transcriptCenterKey,
          padding: EdgeInsets.fromLTRB(
            widget.contentPadding,
            earlier ? widget.topPadding : 0,
            contentRight,
            earlier ? 0 : 188,
          ),
          sliver: SliverList(
            delegate: SliverChildBuilderDelegate(
              (context, index) {
                if (earlier) {
                  if (index == earlierCount) {
                    return TextButton(
                      key: const ValueKey('transcript-load-earlier'),
                      onPressed: widget.historyLoading
                          ? null
                          : widget.onLoadEarlier,
                      child: Text(
                        widget.historyLoading
                            ? '正在读取更早消息'
                            : widget.historyFailed
                            ? '读取失败，点击重试'
                            : '查看更早消息',
                      ),
                    );
                  }
                  index = earlierCount - 1 - index;
                } else {
                  index += earlierCount;
                }
                return buildRow(context, index);
              },
              childCount: earlier
                  ? earlierCount + (widget.onLoadEarlier == null ? 0 : 1)
                  : itemCount - earlierCount,
              addAutomaticKeepAlives: false,
              addRepaintBoundaries: true,
              semanticIndexCallback: (_, index) => earlier
                  ? (index < earlierCount ? earlierCount - 1 - index : null)
                  : earlierCount + index,
            ),
          ),
        ),
    ];

    return Stack(
      children: [
        Positioned.fill(
          // Scroll relayout/repaint stops here: per-frame scrolling must not
          // re-record the composer, pill, or background display lists.
          child: RepaintBoundary(
            child: NotificationListener<Notification>(
              onNotification: (notification) {
                if (notification is ScrollMetricsNotification &&
                    notification.depth == 0) {
                  scheduleReturnToLatestUpdate();
                  scheduleTickUpdate();
                }
                if (notification is! ScrollNotification ||
                    notification.depth != 0) {
                  return false;
                }
                if (notification is ScrollEndNotification) {
                  scheduleReadingCapture();
                  scheduleTickUpdate();
                  scheduleReturnToLatestUpdate();
                }
                if (notification is UserScrollNotification &&
                    notification.direction != ScrollDirection.idle) {
                  tickJump = null;
                }
                final towardEarlier = switch (notification) {
                  UserScrollNotification(:final direction) =>
                    direction == ScrollDirection.forward,
                  ScrollUpdateNotification(:final scrollDelta) =>
                    (scrollDelta ?? 0) < 0,
                  OverscrollNotification(:final overscroll) => overscroll < 0,
                  _ => false,
                };
                if (towardEarlier &&
                    tickJump == null &&
                    scrollController.hasClients &&
                    scrollController.position.extentBefore <= widget.topPadding + 100 &&
                    !widget.historyLoading && !widget.historyFailed) {
                  widget.onLoadEarlier?.call();
                }
                if (notification is UserScrollNotification &&
                    notification.direction != ScrollDirection.idle &&
                    (pendingReadingRestore != null || readingRestoreInFlight)) {
                  cancelReadingRestore();
                  followingBottom = scrollController.position.extentAfter <=
                      bottomFollowThreshold;
                }
                return false;
              },
              child: LayoutBuilder(
                builder: (context, constraints) => CustomScrollView(
                  key: const ValueKey('transcript-list'),
                  controller: scrollController,
                  center: transcriptCenterKey,
                  semanticChildCount: itemCount,
                  anchor: constraints.maxHeight > 0
                      ? (widget.topPadding / constraints.maxHeight).clamp(
                          0.0,
                          1.0,
                        )
                      : 0,
                  physics: widget.onLoadEarlier == null
                      ? null
                      : const AlwaysScrollableScrollPhysics(),
                  // Keep prefetch small so long markdown rows are not all built at once.
                  cacheExtent: 180,
                  slivers: slivers,
                ),
              ),
            ),
          ),
        ),
        if (showTickRail)
          ValueListenableBuilder<double>(
            valueListenable: widget.railBottomPadding,
            builder: (context, bottom, child) => Positioned.fill(
              top: widget.topPadding,
              bottom: bottom,
              right: gestureInset,
              child: child!,
            ),
            child: ValueListenableBuilder<int?>(
              valueListenable: activeTickAnchor,
              builder: (context, current, _) => TickRail(
                key: ValueKey(widget.activeSessionId),
                anchors: tickAnchors,
                current: max(
                  0,
                  tickAnchors.indexWhere(
                    (anchor) => anchor.messageIndex == current,
                  ),
                ),
                onSelect: (messageIndex) => unawaited(jumpToTick(messageIndex)),
              ),
            ),
          ),
      ],
    );
  }
}

class PermissionRequestCard extends StatelessWidget {
  const PermissionRequestCard({
    super.key,
    required this.request,
    required this.responding,
    required this.connected,
    this.workspaceDir,
    required this.onAllow,
    required this.onDeny,
  });

  final RemotePermissionRequest request;
  final bool responding;
  final bool connected;
  final String? workspaceDir;
  final VoidCallback onAllow;
  final VoidCallback onDeny;

  String get _headline {
    final tool = (request.displayName ?? request.toolName).trim();
    final lower = request.toolName.toLowerCase();
    if (lower.contains('bash') || lower.contains('shell')) {
      return '允许 Claude 运行命令？';
    }
    if (lower.contains('write') || lower.contains('edit')) {
      return '允许 Claude 修改文件？';
    }
    if (tool.isEmpty) return '允许 Claude 使用工具？';
    return '允许 Claude 使用 $tool？';
  }

  String get _impactLabel {
    final tool = request.toolName.toLowerCase();
    if (tool.contains('write') || tool.contains('edit')) {
      return '可能写入或覆盖工作区文件';
    }
    if (tool.contains('bash') || tool.contains('shell')) {
      return '可能在桌面主机执行命令';
    }
    if (tool.contains('read') ||
        tool.contains('glob') ||
        tool.contains('grep')) {
      return '可能读取工作区内容';
    }
    return '按工具说明执行一次性操作';
  }

  @override
  Widget build(BuildContext context) {
    final enabled = connected && !responding;
    final riskTone = permissionRiskTone(
      request.toolName,
      AppPalette.of(context),
    );
    final summary = request.detail?.trim().isNotEmpty == true
        ? request.detail!.trim()
        : (request.description?.trim().isNotEmpty == true
              ? request.description!.trim()
              : (request.displayName ?? request.toolName));
    final reason = request.decisionReason?.trim();
    final description = request.description?.trim();

    return Container(
      key: ValueKey('permission-request-${request.requestId}'),
      width: double.infinity,
      decoration: BoxDecoration(
        color: AppPalette.of(context).surfaceElevated,
        borderRadius: BorderRadius.circular(AppRadii.surface),
        border: Border.all(color: AppPalette.of(context).line),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: AppSizes.iconControl,
                  height: AppSizes.iconControl,
                  decoration: BoxDecoration(
                    color: AppPalette.of(context).control,
                    borderRadius: BorderRadius.circular(AppRadii.control),
                  ),
                  alignment: Alignment.center,
                  child: SmartIcon(
                    LucideIcons.shield,
                    size: AppIconSizes.control,
                    color: riskTone,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    _headline,
                    style: TextStyle(
                      fontSize: 18,
                      height: 1.25,
                      fontWeight: FontWeight.w700,
                      letterSpacing: -0.28,
                      color: AppPalette.of(context).ink,
                    ),
                  ),
                ),
                if (responding)
                  const SizedBox.square(
                    dimension: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
              ],
            ),
            const SizedBox(height: 14),
            _PermissionSectionLabel('命令或工具'),
            const SizedBox(height: 6),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: AppPalette.of(context).control,
                borderRadius: BorderRadius.circular(AppRadii.compact),
                border: Border.all(color: AppPalette.of(context).line),
              ),
              child: WorkspacePathText(
                summary,
                selectable: false,
                style: TextStyle(
                  color: AppPalette.of(context).ink,
                  fontFamily: request.detail == null
                      ? AppTypography.fontFamily
                      : AppTypography.codeFontFamily,
                  fontFamilyFallback: request.detail == null
                      ? AppTypography.fontFamilyFallback
                      : AppTypography.codeFontFamilyFallback,
                  fontSize: request.detail == null ? 14 : 12,
                  height: 1.45,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
            if (description != null &&
                description.isNotEmpty &&
                description != summary) ...[
              const SizedBox(height: 10),
              Text(
                description,
                style: TextStyle(
                  color: AppPalette.of(context).muted,
                  fontSize: 13,
                  height: 1.45,
                ),
              ),
            ],
            const SizedBox(height: 14),
            _PermissionSectionLabel('工作目录'),
            const SizedBox(height: 6),
            Text(
              () {
                final path = workspaceDir?.trim();
                if (path != null && path.isNotEmpty) return path;
                return '以桌面主机当前工作区为准（路径暂不可用）';
              }(),
              style: TextStyle(
                color: workspaceDir?.trim().isNotEmpty == true
                    ? AppPalette.of(context).ink
                    : AppPalette.of(context).muted,
                fontFamily: workspaceDir?.trim().isNotEmpty == true
                    ? AppTypography.codeFontFamily
                    : AppTypography.fontFamily,
                fontFamilyFallback: workspaceDir?.trim().isNotEmpty == true
                    ? AppTypography.codeFontFamilyFallback
                    : AppTypography.fontFamilyFallback,
                fontSize: workspaceDir?.trim().isNotEmpty == true ? 12 : 13,
                height: 1.45,
              ),
            ),
            const SizedBox(height: 14),
            _PermissionSectionLabel('权限与影响'),
            const SizedBox(height: 6),
            Text(
              _impactLabel,
              style: TextStyle(
                color: riskTone,
                fontSize: 13,
                height: 1.45,
                fontWeight: FontWeight.w600,
              ),
            ),
            if (reason != null && reason.isNotEmpty) ...[
              const SizedBox(height: 6),
              Text(
                reason,
                style: TextStyle(
                  color: AppPalette.of(context).muted,
                  fontSize: 12,
                  height: 1.4,
                ),
              ),
            ],
            const SizedBox(height: 16),
            SizedBox(
              height: 52,
              child: SignalPressEffect(
                enabled: enabled,
                scaleOnPress: false,
                child: FilledButton(
                  onPressed: enabled ? onAllow : null,
                  style: FilledButton.styleFrom(
                    backgroundColor: AppPalette.of(context).cta,
                    foregroundColor: AppPalette.of(context).onCta,
                    disabledBackgroundColor: AppPalette.of(context).control,
                    disabledForegroundColor: AppPalette.of(context).inactive,
                    minimumSize: const Size.fromHeight(52),
                  ),
                  child: const Text('仅本次允许'),
                ),
              ),
            ),
            const SizedBox(height: 8),
            SizedBox(
              height: 48,
              child: SignalPressEffect(
                enabled: enabled,
                scaleOnPress: false,
                child: OutlinedButton(
                  onPressed: enabled ? onDeny : null,
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AppPalette.of(context).ink,
                    backgroundColor: AppPalette.of(context).surface,
                    side: BorderSide(color: AppPalette.of(context).lineStrong),
                    minimumSize: const Size.fromHeight(48),
                  ),
                  child: const Text('拒绝并返回'),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Shared risk semantics for permission requests. Command execution and
/// file mutation can change the desktop host, so they carry danger weight;
/// read-only tools stay calm. Matches the card's impact copy (_impactLabel).
Color permissionRiskTone(
  String toolName, [
  AppPalette colors = AppPalette.light,
]) {
  final tool = toolName.toLowerCase();
  final mutating =
      tool.contains('write') ||
      tool.contains('edit') ||
      tool.contains('bash') ||
      tool.contains('shell') ||
      tool.contains('command');
  if (mutating) return colors.danger;
  final reading =
      tool.contains('read') ||
      tool.contains('glob') ||
      tool.contains('grep') ||
      tool.contains('search') ||
      tool.contains('list');
  return reading ? colors.warning : colors.accentStrong;
}

class _PermissionSectionLabel extends StatelessWidget {
  const _PermissionSectionLabel(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      style: TextStyle(
        color: AppPalette.of(context).muted,
        fontSize: 12,
        fontWeight: FontWeight.w600,
        height: 1.3,
      ),
    );
  }
}

String transcriptRowKey(TranscriptMessage message, int index) {
  final activityId = message.activityId;
  if (activityId != null && activityId.isNotEmpty) {
    return 'act-$index-$activityId';
  }
  // Index + role keeps identity stable while streaming only mutates last row.
  return 'msg-$index-${message.role.name}';
}

Color transcriptSearchHighlightFill(
  Color base, {
  Color accent = AppColors.accent,
}) {
  return Color.alphaBlend(accent.withValues(alpha: 0.18), base);
}

double transcriptGapBetween(Object current, Object next) {
  if (current is! TranscriptMessage || next is! TranscriptMessage) return 10;
  if (current.role == MessageRole.system || next.role == MessageRole.system) {
    return 8;
  }
  // Two-tier rhythm: a new round breathes wide, work inside one turn binds tight.
  if (next.role == MessageRole.user) return 20;
  if (current.role == MessageRole.user) return 12;
  if (current.role == MessageRole.assistant &&
      next.role == MessageRole.activity) {
    return 12;
  }
  if (current.role == MessageRole.activity ||
      next.role == MessageRole.activity) {
    return 4;
  }
  return 6;
}

const TextStyle _kAssistantPlainStyle = TextStyle(
  fontFamily: AppTypography.assistantFontFamily,
  fontFamilyFallback: AppTypography.assistantFontFamilyFallback,
  height: AppTypography.assistantBodyHeight,
  leadingDistribution: TextLeadingDistribution.even,
  fontSize: AppTypography.assistantBodySize,
  letterSpacing: 0,
);

const TextStyle _kAssistantCodeStyle = TextStyle(
  fontFamily: AppTypography.assistantCodeFontFamily,
  fontFamilyFallback: AppTypography.codeFontFamilyFallback,
  fontSize: 13,
  height: 20 / 13,
  letterSpacing: 0,
);

/// Shared once — rebuilding MarkdownStyleSheet.fromTheme per bubble is costly
/// while scrolling long assistant transcripts.
/// Body-like roles must set fontSize explicitly: MarkdownBody still merges
/// Theme bodyMedium (14) / code (≈12) under the custom sheet.
final MarkdownStyleSheet kAssistantMarkdownStyleSheet = MarkdownStyleSheet(
  p: _kAssistantPlainStyle,
  pPadding: EdgeInsets.zero,
  a: TextStyle(
    color: AppPalette.light.messageLink,
    fontWeight: FontWeight.w400,
    decoration: TextDecoration.underline,
    decorationColor: AppPalette.light.messageLink.withValues(alpha: 0.38),
    decorationThickness: 1,
  ),
  code: _kAssistantCodeStyle.copyWith(
    fontSize: 13.5,
    fontWeight: FontWeight.w500,
    height: AppTypography.assistantBodyHeight,
  ),
  h1: const TextStyle(
    fontFamily: AppTypography.assistantFontFamily,
    fontFamilyFallback: AppTypography.assistantFontFamilyFallback,
    fontSize: 21,
    fontWeight: FontWeight.w600,
    height: 1.3,
    letterSpacing: -0.3,
    color: AppColors.ink,
  ),
  h1Padding: const EdgeInsets.only(top: 22, bottom: 8),
  h2: const TextStyle(
    fontFamily: AppTypography.assistantFontFamily,
    fontFamilyFallback: AppTypography.assistantFontFamilyFallback,
    fontSize: 18.5,
    fontWeight: FontWeight.w600,
    height: 1.35,
    letterSpacing: -0.2,
    color: AppColors.ink,
  ),
  h2Padding: const EdgeInsets.only(top: 20, bottom: 6),
  h3: _kAssistantPlainStyle.copyWith(
    fontSize: 16.5,
    fontWeight: FontWeight.w600,
    height: 1.4,
    letterSpacing: -0.1,
  ),
  h3Padding: const EdgeInsets.only(top: 16, bottom: 4),
  h4: _kAssistantPlainStyle.copyWith(fontWeight: FontWeight.w600, height: 1.45),
  h4Padding: const EdgeInsets.only(top: 14, bottom: 4),
  h5: _kAssistantPlainStyle.copyWith(
    fontSize: 15,
    fontWeight: FontWeight.w600,
    height: 1.45,
  ),
  h5Padding: const EdgeInsets.only(top: 14, bottom: 4),
  h6: _kAssistantPlainStyle.copyWith(
    fontSize: 14,
    fontWeight: FontWeight.w600,
    height: 20 / 14,
  ),
  h6Padding: const EdgeInsets.only(top: 12, bottom: 4),
  em: const TextStyle(fontStyle: FontStyle.italic),
  strong: const TextStyle(fontWeight: FontWeight.w600),
  del: const TextStyle(decoration: TextDecoration.lineThrough),
  blockquote: _kAssistantPlainStyle,
  img: _kAssistantPlainStyle,
  checkbox: _kAssistantPlainStyle,
  blockSpacing: 14,
  listIndent: 24,
  listBullet: _kAssistantPlainStyle.copyWith(fontWeight: FontWeight.w500),
  listBulletPadding: const EdgeInsets.only(right: 8),
  tableHead: _kAssistantPlainStyle.copyWith(
    fontSize: 14,
    height: 20 / 14,
    fontWeight: FontWeight.w600,
  ),
  tableBody: _kAssistantPlainStyle.copyWith(fontSize: 14, height: 20 / 14),
  // Intrinsic widths keep every column readable (no char-per-line squeezing);
  // flutter_markdown wraps wide tables in a horizontal scroll automatically.
  // Tables are rare and row-bounded, so intrinsic measurement cost is fine
  // here even though Flex would be cheaper.
  tableColumnWidth: const IntrinsicColumnWidth(),
  tableHeadAlign: TextAlign.left,
  tablePadding: EdgeInsets.zero,
  tableCellsPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
  blockquotePadding: const EdgeInsets.fromLTRB(13, 2, 2, 2),
  blockquoteDecoration: BoxDecoration(
    border: Border(
      left: BorderSide(
        color: AppPalette.light.messageMuted.withValues(alpha: 0.34),
        width: 2.5,
      ),
    ),
  ),
  codeblockPadding: EdgeInsets.zero,
  codeblockDecoration: const BoxDecoration(color: Colors.transparent),
  horizontalRuleDecoration: const BoxDecoration(
    border: Border(top: BorderSide(color: AppColors.line)),
  ),
);

final _assistantMarkdownThemes =
    <(Brightness, bool, bool), MarkdownStyleSheet>{};

MarkdownStyleSheet assistantMarkdownStyleSheet(
  BuildContext context, {
  bool secondary = false,
}) {
  final colors = AppPalette.of(context);
  return _assistantMarkdownThemes.putIfAbsent(
    (colors.brightness, colors.isWallpaper, secondary),
    () {
      if (secondary) {
        final base = assistantMarkdownStyleSheet(context);
        TextStyle? subdued(TextStyle? style) =>
            style?.apply(fontSizeFactor: 0.9, color: colors.messageMuted);
        return base.copyWith(
          p: subdued(base.p),
          h1: subdued(base.h1),
          h2: subdued(base.h2),
          h3: subdued(base.h3),
          h4: subdued(base.h4),
          h5: subdued(base.h5),
          h6: subdued(base.h6),
          blockquote: subdued(base.blockquote),
          listBullet: subdued(base.listBullet),
          tableHead: subdued(base.tableHead),
          tableBody: subdued(base.tableBody),
          code: base.code?.apply(fontSizeFactor: 0.9),
          blockSpacing: 8,
        );
      }
      final base = kAssistantMarkdownStyleSheet;
      final body = _kAssistantPlainStyle.copyWith(color: colors.messageInk);
      return base.copyWith(
        p: body,
        a: base.a!.copyWith(
          color: colors.messageLink,
          decorationColor: colors.messageLink.withValues(alpha: 0.38),
        ),
        code: base.code!.copyWith(
          color: colors.inlineCodeForeground,
          backgroundColor: colors.inlineCodeBackground,
        ),
        h1: base.h1!.copyWith(color: colors.messageInk),
        h2: base.h2!.copyWith(color: colors.messageInk),
        h3: base.h3!.copyWith(color: colors.messageInk),
        h4: base.h4!.copyWith(color: colors.messageInk),
        h5: base.h5!.copyWith(color: colors.messageInk),
        h6: base.h6!.copyWith(color: colors.messageInk),
        blockquote: body.copyWith(color: colors.messageMuted),
        img: body,
        checkbox: body,
        listBullet: base.listBullet!.copyWith(color: colors.messageMuted),
        tableHead: base.tableHead!.copyWith(color: colors.messageInk),
        tableBody: base.tableBody!.copyWith(color: colors.messageInk),
        tableBorder: TableBorder.all(
          color: colors.messageBorder,
          borderRadius: const BorderRadius.all(Radius.circular(12)),
        ),
        tableHeadCellsDecoration: BoxDecoration(color: colors.messageSecondary),
        tableCellsDecoration: const BoxDecoration(),
        blockquoteDecoration: BoxDecoration(
          border: Border(
            left: BorderSide(
              color: colors.messageMuted.withValues(alpha: 0.34),
              width: 2.5,
            ),
          ),
        ),
        horizontalRuleDecoration: BoxDecoration(
          border: Border(top: BorderSide(color: colors.messageBorder)),
        ),
      );
    },
  );
}

class _MarkdownPreGate {
  int depth = 0;
}

/// Renders fenced code with syntax colors, copy and full-screen controls.
class _CodeBlockBuilder extends MarkdownElementBuilder {
  _CodeBlockBuilder(this.preGate);

  final _MarkdownPreGate preGate;
  String? language;
  final StringBuffer _code = StringBuffer();

  @override
  void visitElementBefore(md.Element element) {
    preGate.depth += 1;
    language = null;
    _code.clear();
    final children = element.children;
    if (children != null && children.isNotEmpty) {
      final first = children.first;
      if (first is md.Element) {
        final cls = first.attributes['class'];
        if (cls != null && cls.startsWith('language-')) {
          language = cls.substring('language-'.length);
        }
      }
    }
  }

  @override
  Widget? visitText(md.Text text, TextStyle? preferredStyle) {
    _code.write(text.text);
    return const SizedBox.shrink();
  }

  @override
  Widget? visitElementAfterWithContext(
    BuildContext context,
    md.Element element,
    TextStyle? preferredStyle,
    TextStyle? parentStyle,
  ) {
    try {
      return _CodeBlockCard(
        language: language,
        code: trimCodeBlock(_code.toString()),
      );
    } finally {
      preGate.depth -= 1;
    }
  }

  static String trimCodeBlock(String raw) {
    var text = raw;
    if (text.endsWith('\n')) text = text.substring(0, text.length - 1);
    return text;
  }
}

class _WorkspacePathMarkdownBuilder extends MarkdownElementBuilder {
  _WorkspacePathMarkdownBuilder(this.preGate);

  final _MarkdownPreGate preGate;

  @override
  Widget? visitElementAfterWithContext(
    BuildContext context,
    md.Element element,
    TextStyle? preferredStyle,
    TextStyle? parentStyle,
  ) {
    if (element.tag == 'code') {
      if (preGate.depth > 0) return null;
      final cls = element.attributes['class'] ?? '';
      if (cls.startsWith('language-')) return null;
      if (element.textContent.contains('\n')) return null;
    } else if (element.children != null &&
        element.children!.any((node) => node is md.Element)) {
      return null;
    }
    final text = element.textContent;
    if (text.trim().isEmpty) return null;
    final portal = WorkspacePortal.of(context);
    if (portal?.onOpenPath == null) return null;
    final matches = findWorkspacePaths(
      text,
      workspaceDir: portal?.workspaceDir,
    );
    if (matches.isEmpty) {
      return null;
    }
    // Inline Markdown builders are inserted as WidgetSpans. A long path can
    // wrap inside that child and paint over the next Markdown line, so leave
    // long paths in the parent RichText's native layout.
    // ponytail: long inline Markdown paths lose the path tap affordance; use a
    // custom span renderer if that interaction becomes necessary.
    if (matches.any(
      (match) => text.substring(match.start, match.end).length > 20,
    )) {
      return null;
    }
    final baseStyle =
        parentStyle ??
        (element.tag == 'code' ? _kAssistantCodeStyle : _kAssistantPlainStyle);
    final style = baseStyle.merge(preferredStyle);
    return Text.rich(
      workspacePathInlineSpan(
        text,
        style: style,
        linkColor: AppPalette.of(context).link,
        workspaceDir: portal?.workspaceDir,
        matches: matches,
        onOpenPath: (path) => WorkspacePortal.openPath(context, path),
      ),
    );
  }
}

class _CodeBlockCard extends StatefulWidget {
  const _CodeBlockCard({
    this.language,
    required this.code,
    this.fullScreen = false,
  });

  final String? language;
  final String code;
  final bool fullScreen;

  @override
  State<_CodeBlockCard> createState() => _CodeBlockCardState();
}

class _CodeBlockCardState extends State<_CodeBlockCard> {
  Timer? copiedResetTimer;
  bool copied = false;
  int copyIconRevision = 0;
  bool wrapLines = false;
  double fontSize = _kAssistantCodeStyle.fontSize!;
  late final ScrollController verticalController = ScrollController();
  late final ScrollController horizontalController = ScrollController();

  @override
  void dispose() {
    copiedResetTimer?.cancel();
    if (widget.fullScreen) {
      verticalController.dispose();
      horizontalController.dispose();
    }
    super.dispose();
  }

  void openFullScreen() {
    FocusManager.instance.primaryFocus?.unfocus();
    Navigator.of(context).push(
      AppMaterialPageRoute<void>(
        reduceMotion: MediaQuery.disableAnimationsOf(context),
        builder: (_) => _CodeBlockCard(
          language: widget.language,
          code: widget.code,
          fullScreen: true,
        ),
      ),
    );
  }

  Widget buildCodeText() {
    return MessageCodeText(
      code: widget.code,
      language: widget.language,
      textKey: widget.fullScreen ? const ValueKey('code-reader-text') : null,
      softWrap: widget.fullScreen && wrapLines,
      style: _kAssistantCodeStyle.copyWith(
        color: AppPalette.of(context).messageInk,
        fontSize: widget.fullScreen ? fontSize : null,
      ),
    );
  }

  Widget buildFullScreen() {
    final palette = AppPalette.of(context);
    return Scaffold(
      key: const ValueKey('code-reader-page'),
      backgroundColor: palette.paper,
      appBar: AppBar(
        backgroundColor: palette.paper,
        surfaceTintColor: Colors.transparent,
        leading: IconButton(
          key: const ValueKey('code-reader-back'),
          tooltip: '返回对话',
          onPressed: () => Navigator.pop(context),
          icon: const SmartIcon(LucideIcons.arrowLeft),
        ),
        title: Text(
          widget.language ?? '代码',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        actions: [
          IconButton(
            key: const ValueKey('code-reader-wrap'),
            tooltip: '自动换行',
            isSelected: wrapLines,
            onPressed: () => setState(() => wrapLines = !wrapLines),
            icon: const SmartIcon(LucideIcons.arrowLeftRight),
            selectedIcon: const SmartIcon(LucideIcons.wrapText),
            style: IconButton.styleFrom(
              backgroundColor: wrapLines ? palette.accentSoft : null,
              foregroundColor: palette.ink,
            ),
          ),
          PopupMenuButton<double>(
            key: const ValueKey('code-reader-font-size'),
            tooltip: '代码字号',
            icon: const SmartIcon(LucideIcons.type),
            onSelected: (value) => setState(() => fontSize = value),
            itemBuilder: (_) => [
              for (final size in <double>{
                12,
                _kAssistantCodeStyle.fontSize!,
                16,
                18,
              }.toList()..sort())
                CheckedPopupMenuItem<double>(
                  key: ValueKey('code-reader-font-${size.toInt()}'),
                  value: size,
                  checked: fontSize == size,
                  child: Text('${size.toInt()} pt'),
                ),
            ],
          ),
          IconButton(
            key: const ValueKey('code-reader-copy'),
            tooltip: copied ? '已复制' : '复制代码',
            onPressed: copyCode,
            icon: SignalCopyIcon(copied: copied),
          ),
        ],
      ),
      body: SafeArea(
        child: SelectionArea(
          child: LayoutBuilder(
            builder: (context, constraints) => Scrollbar(
              controller: verticalController,
              child: SingleChildScrollView(
                key: const ValueKey('code-reader-vertical-scroll'),
                controller: verticalController,
                padding: const EdgeInsets.all(16),
                child: wrapLines
                    ? SizedBox(
                        width: constraints.maxWidth - 32,
                        child: buildCodeText(),
                      )
                    : Scrollbar(
                        controller: horizontalController,
                        notificationPredicate: (notification) =>
                            notification.depth == 0,
                        child: SingleChildScrollView(
                          key: const ValueKey('code-reader-horizontal-scroll'),
                          controller: horizontalController,
                          scrollDirection: Axis.horizontal,
                          child: ConstrainedBox(
                            constraints: BoxConstraints(
                              minWidth: constraints.maxWidth - 32,
                            ),
                            child: buildCodeText(),
                          ),
                        ),
                      ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> copyCode() async {
    try {
      await Clipboard.setData(ClipboardData(text: widget.code));
    } catch (_) {
      if (!mounted) return;
      copiedResetTimer?.cancel();
      setState(() {
        copied = false;
        copyIconRevision++;
      });
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('复制失败，请重试')));
      return;
    }
    if (!mounted) return;
    setState(() => copied = true);
    copiedResetTimer?.cancel();
    copiedResetTimer = Timer(const Duration(seconds: 2), () {
      if (mounted) setState(() => copied = false);
    });
  }

  @override
  Widget build(BuildContext context) {
    if (widget.fullScreen) return buildFullScreen();
    final palette = AppPalette.of(context);
    return Container(
      key: const ValueKey('code-block-card'),
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: palette.codeBlockBackground,
        borderRadius: BorderRadius.circular(AppRadii.control),
        border: Border.all(color: palette.messageBorder, width: 0.5),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            padding: const EdgeInsetsDirectional.only(start: 14, end: 4),
            decoration: BoxDecoration(
              border: Border(bottom: BorderSide(color: palette.messageBorder)),
            ),
            child: SelectionContainer.disabled(
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      widget.language ?? '代码',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: _kAssistantCodeStyle.copyWith(
                        fontSize: 12,
                        color: palette.messageMuted,
                      ),
                    ),
                  ),
                  Flexible(
                    child: Visibility(
                      visible: copied,
                      maintainState: true,
                      maintainAnimation: true,
                      maintainSize: true,
                      child: Text(
                        '已复制',
                        key: const ValueKey('code-copied-label'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 12, color: palette.success),
                      ),
                    ),
                  ),
                  IconButton(
                    key: const ValueKey('code-expand-button'),
                    tooltip: '全屏阅读代码',
                    onPressed: openFullScreen,
                    iconSize: AppIconSizes.inline,
                    color: palette.messageMuted,
                    icon: const SmartIcon(LucideIcons.maximize2),
                  ),
                  IconButton(
                    key: const ValueKey('code-copy-button'),
                    tooltip: copied ? '已复制' : '复制代码',
                    iconSize: AppIconSizes.inline,
                    color: palette.messageMuted,
                    onPressed: copyCode,
                    icon: MorphIcon.copyCheck(
                      key: ValueKey(copyIconRevision),
                      copied: copied,
                      size: AppIconSizes.inline,
                      activeColor: palette.success,
                    ),
                  ),
                ],
              ),
            ),
          ),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.fromLTRB(14, 8, 14, 12),
            child: buildCodeText(),
          ),
        ],
      ),
    );
  }
}

const TextStyle _kUserBubbleStyle = TextStyle(
  fontFamily: AppTypography.fontFamily,
  fontFamilyFallback: AppTypography.fontFamilyFallback,
  height: AppTypography.userBodyHeight,
  fontSize: AppTypography.userBodySize,
  fontWeight: FontWeight.w400,
);

final _assistantOrderedListMarker = RegExp(
  r'^[ \t]*\d{1,9}[.)][ \t]+',
  multiLine: true,
);

final _assistantRuleOrSetextMarker = RegExp(
  r'^[ \t]*(?:-+|=+)[ \t]*$',
  multiLine: true,
);

bool assistantTextLooksPlain(String text) {
  // Fast path: skip Markdown parser for plain replies (majority of short turns).
  return !text.contains('*') &&
      !text.contains('_') &&
      !text.contains('~') &&
      !text.contains('`') &&
      !text.contains('#') &&
      !text.contains('[') &&
      !text.contains('|') &&
      !text.contains('>') &&
      !text.contains('- ') &&
      !text.contains('+ ') &&
      !_assistantRuleOrSetextMarker.hasMatch(text) &&
      !_assistantOrderedListMarker.hasMatch(text) &&
      !text.contains('http');
}

bool _assistantTextLooksPlainOutsidePaths(String text, {String? workspaceDir}) {
  if (assistantTextLooksPlain(text)) return true;
  // Workspace path matches exclude these characters.
  if (text.contains('`') || text.contains('|') || text.contains('>')) {
    return false;
  }
  if (!text.contains(r':\') &&
      !text.contains(':/') &&
      (text.contains('*') ||
          text.contains('#') ||
          text.contains('[') ||
          text.contains('~') ||
          text.contains('://'))) {
    return false;
  }
  final paths = findWorkspacePaths(text, workspaceDir: workspaceDir);
  if (paths.isEmpty) return false;

  // Ignore filename punctuation when deciding whether prose needs Markdown.
  final prose = StringBuffer();
  var cursor = 0;
  for (final path in paths) {
    prose.write(text.substring(cursor, path.start));
    prose.write('file');
    cursor = path.end;
  }
  prose.write(text.substring(cursor));
  return assistantTextLooksPlain(prose.toString());
}

Uri? searchSourceUri(String? href) {
  final uri = href == null ? null : Uri.tryParse(href);
  if (uri == null ||
      (uri.scheme != 'http' && uri.scheme != 'https') ||
      uri.host.isEmpty) {
    return null;
  }
  return uri;
}

class MarkdownSourceLink {
  const MarkdownSourceLink({required this.uri, required this.label});

  final Uri uri;
  final String label;
}

final _markdownSourceMarker = RegExp(
  r'https?\\?:|&|www\.',
  caseSensitive: false,
);

const _maxCachedMarkdownSourceLinks = 64;
const _maxCachedMarkdownSourceLength = 65536;
final _markdownSourceLinksCache = <String, List<MarkdownSourceLink>>{};

List<MarkdownSourceLink> extractMarkdownSourceLinks(String data) {
  // Include escaped or encoded schemes and GFM's www autolinks.
  if (!_markdownSourceMarker.hasMatch(data)) return const [];
  final cached = _markdownSourceLinksCache.remove(data);
  if (cached != null) {
    _markdownSourceLinksCache[data] = cached;
    return cached;
  }
  final document = md.Document(
    extensionSet: md.ExtensionSet.gitHubFlavored,
    encodeHtml: false,
  );
  final sources = <Uri, MarkdownSourceLink>{};

  void visit(md.Node node) {
    if (node is! md.Element ||
        node.tag == 'pre' ||
        node.tag == 'code' ||
        node.tag == 'img') {
      return;
    }
    if (node.tag == 'a') {
      final uri = searchSourceUri(node.attributes['href']);
      final label = node.textContent.trim();
      if (uri != null && label.isNotEmpty) {
        sources.putIfAbsent(
          uri,
          () => MarkdownSourceLink(uri: uri, label: label),
        );
      }
      return;
    }
    for (final child in node.children ?? const <md.Node>[]) {
      visit(child);
    }
  }

  for (final node in document.parseLines(const LineSplitter().convert(data))) {
    visit(node);
  }
  final result = List<MarkdownSourceLink>.unmodifiable(sources.values);
  if (data.length <= _maxCachedMarkdownSourceLength) {
    _markdownSourceLinksCache[data] = result;
    while (_markdownSourceLinksCache.length > _maxCachedMarkdownSourceLinks) {
      _markdownSourceLinksCache.remove(_markdownSourceLinksCache.keys.first);
    }
  }
  return result;
}

Future<void> openSearchSource(BuildContext context, String? href) async {
  final uri = searchSourceUri(href);
  if (uri == null) return;

  var opened = false;
  try {
    opened = await launchUrl(uri, mode: LaunchMode.externalApplication);
  } catch (_) {}
  if (!opened && context.mounted) {
    ScaffoldMessenger.maybeOf(
      context,
    )?.showSnackBar(const SnackBar(content: Text('无法打开来源链接')));
  }
}

class _FailureNotice extends StatefulWidget {
  const _FailureNotice({
    required this.detail,
    this.showRetry = false,
    this.onRetry,
  });

  final String detail;
  final bool showRetry;
  final AsyncCallback? onRetry;

  @override
  State<_FailureNotice> createState() => _FailureNoticeState();
}

class _FailureNoticeState extends State<_FailureNotice> {
  bool retrying = false;

  Future<void> retry() async {
    final onRetry = widget.onRetry;
    if (retrying || onRetry == null) return;
    setState(() => retrying = true);
    try {
      await onRetry();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.maybeOf(
          context,
        )?.showSnackBar(const SnackBar(content: Text('重试未发送，请再试一次')));
      }
    } finally {
      if (mounted) setState(() => retrying = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final summary = failureSummary(widget.detail);
    final highContrast = MediaQuery.highContrastOf(context);
    final actionStyle = TextButton.styleFrom(
      foregroundColor: palette.danger,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      minimumSize: const Size(48, 48),
      textStyle: Theme.of(context).textTheme.bodySmall?.copyWith(fontSize: 13),
      shape: const StadiumBorder(),
    );
    return Semantics(
      container: true,
      liveRegion: widget.showRetry,
      child: Container(
        key: const ValueKey('transcript-error-card'),
        width: double.infinity,
        margin: const EdgeInsets.symmetric(vertical: 4),
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
        decoration: BoxDecoration(
          color: Color.alphaBlend(
            palette.danger.withValues(
              alpha: Theme.of(context).brightness == Brightness.dark
                  ? 0.10
                  : 0.06,
            ),
            palette.surface,
          ),
          borderRadius: BorderRadius.circular(AppRadii.surface),
          border: highContrast ? Border.all(color: palette.danger) : null,
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Icon(
                LucideIcons.circleAlert,
                size: 18,
                color: palette.danger,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    '任务执行失败',
                    style: TextStyle(
                      color: palette.danger,
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      height: 1.4,
                    ),
                  ),
                  if (summary != null) ...[
                    const SizedBox(height: 4),
                    Text(
                      summary,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: palette.muted,
                        fontSize: 13,
                        height: 1.5,
                      ),
                    ),
                  ],
                  const SizedBox(height: 4),
                  Wrap(
                    spacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      if (widget.showRetry)
                        TextButton.icon(
                          key: const ValueKey('failure-retry'),
                          onPressed: retrying || widget.onRetry == null
                              ? null
                              : retry,
                          style: actionStyle,
                          icon: retrying
                              ? SizedBox.square(
                                  dimension: 14,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 1.5,
                                    color: palette.muted,
                                    value:
                                        MediaQuery.disableAnimationsOf(context)
                                        ? 0.75
                                        : null,
                                  ),
                                )
                              : const Icon(LucideIcons.rotateCw, size: 14),
                          label: Text(retrying ? '正在重试' : '重试'),
                        ),
                      TextButton(
                        key: const ValueKey('failure-log-open'),
                        style: actionStyle.copyWith(
                          foregroundColor: WidgetStatePropertyAll(
                            palette.muted,
                          ),
                        ),
                        onPressed: () => showAppOptionPicker<void>(
                          context,
                          requestFocus: false,
                          builder: (_) =>
                              _FailureLogDetails(detail: widget.detail),
                        ),
                        child: const Text('查看日志'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _TranscriptNotice extends StatelessWidget {
  const _TranscriptNotice({
    super.key,
    required this.title,
    required this.icon,
    required this.tone,
    required this.detail,
  });

  final String title;
  final IconData icon;
  final Color tone;
  final Widget detail;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final highContrast = MediaQuery.highContrastOf(context);
    return Semantics(
      container: true,
      child: Container(
        width: double.infinity,
        margin: const EdgeInsets.symmetric(vertical: AppSpacing.xxs),
        padding: const EdgeInsets.all(AppSpacing.sm),
        decoration: BoxDecoration(
          color: palette.surface,
          borderRadius: BorderRadius.circular(AppRadii.surface),
          border: Border.all(
            color: highContrast ? palette.muted : palette.line,
            width: highContrast ? 1 : 0.5,
          ),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: AppSpacing.xxl,
              height: AppSpacing.xxl,
              decoration: BoxDecoration(
                color: tone.withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(AppRadii.compact),
              ),
              child: Icon(icon, size: AppIconSizes.control, color: tone),
            ),
            const SizedBox(width: AppSpacing.sm),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      color: palette.ink,
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      height: 1.4,
                    ),
                  ),
                  const SizedBox(height: AppSpacing.xxs),
                  DefaultTextStyle(
                    style: TextStyle(
                      color: palette.muted,
                      fontSize: 13,
                      height: 1.5,
                    ),
                    child: detail,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _FailureLogDetails extends StatefulWidget {
  const _FailureLogDetails({required this.detail});

  final String detail;

  @override
  State<_FailureLogDetails> createState() => _FailureLogDetailsState();
}

class _FailureLogDetailsState extends State<_FailureLogDetails> {
  final scrollController = ScrollController();
  Timer? copiedResetTimer;
  bool copied = false;

  Future<void> copyLog() async {
    try {
      await Clipboard.setData(
        ClipboardData(text: safeFailureLog(widget.detail)),
      );
    } on PlatformException {
      if (!mounted) return;
      copiedResetTimer?.cancel();
      setState(() => copied = false);
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('复制失败，请重试')));
      return;
    }
    if (!mounted) return;
    setState(() => copied = true);
    copiedResetTimer?.cancel();
    copiedResetTimer = Timer(const Duration(seconds: 2), () {
      if (mounted) setState(() => copied = false);
    });
  }

  @override
  void dispose() {
    scrollController.dispose();
    copiedResetTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final summary = failureSummary(widget.detail);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                '任务执行失败',
                style: TextStyle(
                  color: palette.danger,
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            _HeaderIconButton(
              tooltip: '关闭状态详情',
              icon: LucideIcons.x,
              onPressed: () => Navigator.pop(context),
            ),
          ],
        ),
        if (summary != null)
          Text(
            summary,
            style: TextStyle(color: palette.ink, fontSize: 14, height: 1.5),
          ),
        const SizedBox(height: AppSpacing.sm),
        Row(
          children: [
            Expanded(
              child: Text(
                '错误日志',
                style: TextStyle(color: palette.muted, fontSize: 12),
              ),
            ),
            TextButton.icon(
              key: const ValueKey('failure-log-copy'),
              onPressed: copyLog,
              style: TextButton.styleFrom(
                minimumSize: const Size(0, AppSizes.touchTarget),
              ),
              icon: SignalCopyIcon(copied: copied, size: AppIconSizes.inline),
              label: Text(copied ? '已复制' : '复制日志'),
            ),
          ],
        ),
        Container(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * 0.4,
          ),
          decoration: BoxDecoration(
            color: palette.codeBlockBackground,
            borderRadius: BorderRadius.circular(AppRadii.control),
          ),
          child: Scrollbar(
            controller: scrollController,
            child: SingleChildScrollView(
              key: const ValueKey('failure-log-scroll'),
              controller: scrollController,
              padding: const EdgeInsets.all(AppSpacing.sm),
              child: SelectableText(
                safeFailureLog(widget.detail),
                key: const ValueKey('failure-log-text'),
                textAlign: TextAlign.start,
                style: TextStyle(
                  fontFamily: AppTypography.codeFontFamily,
                  fontFamilyFallback: AppTypography.codeFontFamilyFallback,
                  color: palette.ink,
                  fontSize: AppTypography.activityBodySize,
                  height: 1.5,
                ),
              ),
            ),
          ),
        ),
        const SizedBox(height: AppSpacing.xs),
        Text(
          '常见凭据已隐藏，分享前请检查日志。',
          style: TextStyle(color: palette.muted, fontSize: 12, height: 1.4),
        ),
      ],
    );
  }
}

class _SystemNotice extends StatelessWidget {
  const _SystemNotice({
    required this.text,
    this.showRetry = false,
    this.onRetry,
  });

  final String text;
  final bool showRetry;
  final AsyncCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    if (text.startsWith('错误：')) {
      return _FailureNotice(
        detail: text.substring('错误：'.length),
        showRetry: showRetry,
        onRetry: onRetry,
      );
    }
    final palette = AppPalette.of(context);
    final (title, icon, tone) = switch (text) {
      '电脑端重启，任务已中断' => ('任务已中断', LucideIcons.circlePause, palette.warning),
      _DemoShellState.interruptedRunMessage => (
        '任务状态待确认',
        LucideIcons.circleAlert,
        palette.warning,
      ),
      _DemoShellState.disconnectedRunMessage => (
        '连接暂时断开',
        LucideIcons.wifiOff,
        palette.warning,
      ),
      '停止请求未确认，任务仍在运行' => ('停止尚未确认', LucideIcons.circleAlert, palette.warning),
      '电脑端离线，请先重连' ||
      '未连接，无法发送停止指令' => ('电脑端未连接', LucideIcons.wifiOff, palette.warning),
      '正在连接电脑端，请稍后再试' => ('正在连接电脑端', LucideIcons.refreshCw, palette.muted),
      '发送失败，正在自动重连' => ('消息未发送', LucideIcons.circleAlert, palette.warning),
      '审批发送失败，正在自动重连' => ('审批未发送', LucideIcons.circleAlert, palette.warning),
      '停止指令发送失败，正在自动重连' => (
        '停止指令未发送',
        LucideIcons.circleAlert,
        palette.warning,
      ),
      '本轮没有返回文本，请重试' => ('未收到回复', LucideIcons.circleAlert, palette.warning),
      '开启新对话失败，请重试' ||
      '新建会话失败，请重试' ||
      '重命名会话失败，请重试' ||
      '归档会话失败，请重试' ||
      '删除会话失败，请重试' => ('操作未完成', LucideIcons.circleAlert, palette.warning),
      _ => (null, LucideIcons.info, palette.muted),
    };
    if (title != null) {
      return _TranscriptNotice(
        key: const ValueKey('transcript-recovery-notice'),
        title: title,
        icon: icon,
        tone: tone,
        detail: SelectableText(
          text == '电脑端重启，任务已中断' ? '电脑端已重启。如需继续，请发送新指令。' : text,
          textAlign: TextAlign.start,
        ),
      );
    }
    final stopped = text == '已停止';
    return Padding(
      key: stopped ? const ValueKey('transcript-stopped-notice') : null,
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.xxs),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 1),
            child: Icon(
              stopped || text == '正在停止'
                  ? LucideIcons.circlePause
                  : LucideIcons.info,
              size: AppIconSizes.inline,
              color: palette.muted,
            ),
          ),
          const SizedBox(width: AppSpacing.xs),
          Flexible(
            child: SelectableText(
              text,
              textAlign: TextAlign.start,
              style: TextStyle(fontSize: 13, height: 1.4, color: palette.muted),
            ),
          ),
        ],
      ),
    );
  }
}

Future<void> _copyAssistantReply(String text) async {
  await Clipboard.setData(ClipboardData(text: text));
  await HapticFeedback.selectionClick();
}

class AssistantSelectionArea extends StatefulWidget {
  const AssistantSelectionArea({
    super.key,
    required this.text,
    required this.child,
  });

  final String text;
  final Widget child;

  @override
  State<AssistantSelectionArea> createState() => _AssistantSelectionAreaState();
}

class _AssistantSelectionAreaState extends State<AssistantSelectionArea> {
  bool hasSelection = false;

  @override
  Widget build(BuildContext context) {
    final swipe = context.findAncestorWidgetOfExactType<_SessionListSwipe>();
    return SelectionArea(
      onSelectionChanged: (selection) {
        final selected = selection?.plainText.isNotEmpty == true;
        if (selected != hasSelection) setState(() => hasSelection = selected);
      },
      contextMenuBuilder: (context, state) {
        return AdaptiveTextSelectionToolbar.buttonItems(
          anchors: state.contextMenuAnchors,
          buttonItems: [
            ContextMenuButtonItem(
              label: '复制全部',
              onPressed: () {
                ContextMenuController.removeAny();
                unawaited(_copyAssistantReply(widget.text));
              },
            ),
            ...state.contextMenuButtonItems,
          ],
        );
      },
      // 内层手势避开 Android 选字组件的横滑拦截；有选区时让选字优先。
      child: swipe == null
          ? widget.child
          : _SessionListSwipe(
              direction: swipe.direction,
              onSwipe: hasSelection ? null : swipe.onSwipe,
              child: widget.child,
            ),
    );
  }
}

class MessageBlock extends StatelessWidget {
  const MessageBlock({
    super.key,
    required this.message,
    this.session,
    this.activeSessionId,
    this.runStartedAt,
    this.searchHighlighted = false,
    this.isStreaming = false,
    this.followsProcess = false,
    this.secondary = false,
    this.showRetry = false,
    this.onRetry,
  });

  final TranscriptMessage message;
  final SavedSession? session;
  final String? activeSessionId;
  final DateTime? runStartedAt;
  final bool searchHighlighted;
  final bool isStreaming;
  final bool followsProcess;
  final bool secondary;
  final bool showRetry;
  final AsyncCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    if (message.role == MessageRole.system) {
      return _SystemNotice(
        text: message.text,
        showRetry: showRetry,
        onRetry: onRetry,
      );
    }

    if (message.role == MessageRole.activity) {
      return ActivityBlock(message: message, runStartedAt: runStartedAt);
    }

    final isUser = message.role == MessageRole.user;
    if (!isUser) {
      final text = normalizeAssistantCitations(
        message.text,
        isStreaming: isStreaming,
      );
      if (text.trim().isEmpty && message.attachments.isEmpty) {
        return const SizedBox.shrink();
      }
      final parts = splitAssistantVisualizations(
        text,
        isStreaming: isStreaming,
      );
      final plainText = parts.whereType<String>().join('\n\n');
      return Semantics(
        container: true,
        label: secondary ? '处理过程' : '助手回复',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            AssistantBubbleFrame(
              bubbleKey: const ValueKey('assistant-message'),
              searchHighlighted: searchHighlighted,
              compact: secondary,
              topPadding: followsProcess ? 4 : null,
              child: AssistantSelectionArea(
                text: plainText,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (final (index, part) in parts.indexed)
                      if (part is String && part.trim().isNotEmpty)
                        _CachedMarkdownBody(
                          data: part,
                          isStreaming: isStreaming,
                          attachments: message.attachments,
                          secondary: secondary,
                        )
                      else if (part is AssistantVisualization)
                        AssistantVisualizationCard(
                          key: ValueKey((activeSessionId, index, part.path)),
                          visualization: part,
                          attachment: message.attachments
                              .where(
                                (file) =>
                                    file.source == part.path &&
                                    file.mimeType == 'text/html',
                              )
                              .firstOrNull,
                          session: session,
                          sessionId: activeSessionId,
                          isStreaming: isStreaming,
                        ),
                    if (!isStreaming && message.attachments.isNotEmpty) ...[
                      if (text.trim().isNotEmpty) const SizedBox(height: 12),
                      DeliveryFileCard(
                        files: message.attachments,
                        session: session,
                        sessionId: activeSessionId,
                      ),
                    ],
                  ],
                ),
              ),
            ),
            if (!isStreaming && !secondary)
              _AssistantReplyActions(
                text: plainText,
                showRetry: showRetry,
                onRetry: onRetry,
              ),
          ],
        ),
      );
    }

    final maxWidth = MediaQuery.sizeOf(context).width * 0.84;
    final userText = message.text.trim().isEmpty
        ? ''
        : message.text.replaceAll(_userBubbleEdgeNewlines, '');
    return Semantics(
      container: true,
      label: '你',
      child: Align(
        alignment: Alignment.centerRight,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: maxWidth),
          child: DecoratedBox(
            key: const ValueKey('user-message'),
            decoration: BoxDecoration(
              color: searchHighlighted
                  ? transcriptSearchHighlightFill(
                      AppPalette.of(context).userBubble,
                      accent: AppPalette.of(context).accent,
                    )
                  : AppPalette.of(context).userBubble,
              borderRadius: BorderRadius.circular(22),
            ),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 11, 16, 11),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (message.attachments.isNotEmpty)
                    AttachmentMessageGrid(
                      attachments: message.attachments,
                      session: session,
                      activeSessionId: activeSessionId,
                    ),
                  if (message.attachments.isNotEmpty && userText.isNotEmpty)
                    const SizedBox(height: 8),
                  if (userText.isNotEmpty)
                    AssistantSelectionArea(
                      text: message.text,
                      child: Text(userText, style: _kUserBubbleStyle),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// Keep the renderer mounted across stream updates and completion. Reuse its
// widget subtree when WebSocket events leave the message text unchanged.
class _CachedMarkdownBody extends StatefulWidget {
  const _CachedMarkdownBody({
    required this.data,
    this.isStreaming = false,
    this.attachments = const [],
    this.secondary = false,
  });

  final String data;
  final bool isStreaming;
  final List<RemoteAttachment> attachments;
  final bool secondary;

  @override
  State<_CachedMarkdownBody> createState() => _CachedMarkdownBodyState();
}

final _assistantParagraphBreak = RegExp(r'\r?\n(?:[ \t]*\r?\n)+');

class _CachedMarkdownBodyState extends State<_CachedMarkdownBody> {
  Duration get streamRenderInterval =>
      Duration(milliseconds: widget.data.length >= 16000 ? 400 : 160);
  Widget? cached;
  List<WorkspacePathText> plainParagraphs = const [];
  Timer? streamRenderTimer;
  String? renderedMarkdownData;
  String? cachedWorkspaceDir;
  ValueChanged<String>? cachedOnOpenPath;

  @override
  void didUpdateWidget(covariant _CachedMarkdownBody oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.data != oldWidget.data ||
        widget.isStreaming != oldWidget.isStreaming ||
        widget.secondary != oldWidget.secondary ||
        widget.attachments != oldWidget.attachments) {
      if (widget.data != oldWidget.data &&
          widget.isStreaming &&
          oldWidget.isStreaming &&
          widget.secondary == oldWidget.secondary &&
          widget.attachments == oldWidget.attachments &&
          cached != null &&
          streamRenderTimer != null) {
        return;
      }
      invalidateCache();
    }
  }

  void invalidateCache() {
    streamRenderTimer?.cancel();
    streamRenderTimer = null;
    cached = null;
  }

  @override
  void dispose() {
    streamRenderTimer?.cancel();
    super.dispose();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    invalidateCache();
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context);
    final portal = WorkspacePortal.of(context);
    if (cachedWorkspaceDir != portal?.workspaceDir ||
        cachedOnOpenPath != portal?.onOpenPath) {
      cachedWorkspaceDir = portal?.workspaceDir;
      cachedOnOpenPath = portal?.onOpenPath;
      plainParagraphs = const [];
      invalidateCache();
    }
    if (cached != null) return cached!;
    final styles = assistantMarkdownStyleSheet(
      context,
      secondary: widget.secondary,
    );
    if (_assistantTextLooksPlainOutsidePaths(
      widget.data,
      workspaceDir: portal?.workspaceDir,
    )) {
      final paragraphs = widget.data.split(_assistantParagraphBreak);
      if (paragraphs.length == 1) {
        plainParagraphs = const [];
        return cached = WorkspacePathText(widget.data, style: styles.p);
      }
      final children = <WorkspacePathText>[];
      for (final paragraph in paragraphs) {
        if (paragraph.trim().isEmpty) continue;
        final index = children.length;
        final previous = index < plainParagraphs.length
            ? plainParagraphs[index]
            : null;
        children.add(
          previous != null &&
                  previous.text == paragraph &&
                  previous.style == styles.p
              ? previous
              : WorkspacePathText(paragraph, style: styles.p),
        );
      }
      plainParagraphs = children;
      return cached = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: styles.blockSpacing ?? AppSpacing.sm,
        children: children,
      );
    }
    plainParagraphs = const [];
    final preGate = _MarkdownPreGate();
    final pathBuilder = _WorkspacePathMarkdownBuilder(preGate);
    renderedMarkdownData = widget.data;
    if (widget.isStreaming) {
      streamRenderTimer ??= Timer(streamRenderInterval, () {
        streamRenderTimer = null;
        if (mounted && widget.data != renderedMarkdownData) {
          setState(invalidateCache);
        }
      });
    }
    final markdown = MessageMarkdownBody(
      key: const ValueKey('assistant-markdown-body'),
      data: widget.data,
      builderDependencies: (
        cachedWorkspaceDir,
        cachedOnOpenPath,
        widget.attachments,
      ),
      selectable: false, // Parent AssistantSelectionArea owns selection.
      softLineBreak: true,
      onTapLink: (_, href, _) => unawaited(openSearchSource(context, href)),
      styleSheet: styles,
      imageBuilder: widget.attachments.isEmpty
          ? null
          : (uri, title, alt) {
              if (widget.attachments.any(
                (attachment) =>
                    Uri.tryParse(attachment.source ?? '')?.toString() ==
                    uri.toString(),
              )) {
                return const SizedBox.shrink();
              }
              return MarkdownBody(
                data: '![${alt ?? ''}](<$uri>)',
                styleSheet: assistantMarkdownStyleSheet(context),
              );
            },
      builders: <String, MarkdownElementBuilder>{
        'pre': _CodeBlockBuilder(preGate),
        'code': pathBuilder,
        'strong': pathBuilder,
        'em': pathBuilder,
        'del': pathBuilder,
      },
    );
    return cached = markdown;
  }
}

class _AssistantReplyActions extends StatefulWidget {
  const _AssistantReplyActions({
    required this.text,
    required this.showRetry,
    this.onRetry,
  });

  final String text;
  final bool showRetry;
  final VoidCallback? onRetry;

  @override
  State<_AssistantReplyActions> createState() => _AssistantReplyActionsState();
}

class _AssistantReplyActionsState extends State<_AssistantReplyActions> {
  late List<MarkdownSourceLink> sources = extractMarkdownSourceLinks(
    widget.text,
  );
  bool copied = false;
  int copyIconRevision = 0;
  Timer? copiedResetTimer;

  @override
  void didUpdateWidget(covariant _AssistantReplyActions oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.text != oldWidget.text) {
      sources = extractMarkdownSourceLinks(widget.text);
      copiedResetTimer?.cancel();
      copied = false;
    }
  }

  @override
  void dispose() {
    copiedResetTimer?.cancel();
    super.dispose();
  }

  Future<void> copyReply() async {
    final text = widget.text;
    try {
      await Clipboard.setData(ClipboardData(text: text));
    } catch (_) {
      if (!mounted) return;
      copiedResetTimer?.cancel();
      setState(() {
        copied = false;
        copyIconRevision++;
      });
      ScaffoldMessenger.maybeOf(
        context,
      )?.showSnackBar(const SnackBar(content: Text('复制失败，请重试')));
      return;
    }
    if (!mounted || widget.text != text) return;
    setState(() => copied = true);
    copiedResetTimer?.cancel();
    copiedResetTimer = Timer(const Duration(seconds: 2), () {
      if (mounted) setState(() => copied = false);
    });
  }

  void showSources() {
    showAppOptionPicker<void>(
      context,
      requestFocus: false,
      builder: (sheetContext) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  '链接来源 · ${sources.length}',
                  style: Theme.of(sheetContext).textTheme.titleMedium,
                ),
              ),
              IconButton(
                tooltip: '关闭来源',
                onPressed: () => Navigator.pop(sheetContext),
                icon: const Icon(LucideIcons.x, size: 20),
              ),
            ],
          ),
          for (final (index, source) in sources.indexed)
            Tooltip(
              message: '${source.label}\n${source.uri}',
              child: AppOptionRow(
                key: ValueKey('markdown-source-$index'),
                title: source.label,
                description: source.uri.host,
                selected: false,
                boxedLeading: false,
                leading: _SourceSiteIcon(uri: source.uri),
                onTap: () => unawaited(
                  openSearchSource(sheetContext, source.uri.toString()),
                ),
              ),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final sites = sources
        .map((source) => source.uri.origin)
        .toSet()
        .take(3)
        .toList();
    final buttonStyle = IconButton.styleFrom(
      foregroundColor: palette.muted.withValues(alpha: 0.78),
      disabledForegroundColor: palette.inactive,
      minimumSize: const Size.square(AppSizes.touchTarget),
      maximumSize: const Size.square(AppSizes.touchTarget),
      padding: EdgeInsets.zero,
    );
    final flushOffset = Directionality.of(context) == TextDirection.rtl
        ? 14.0
        : -14.0;
    return SelectionContainer.disabled(
      child: Transform.translate(
        offset: Offset(flushOffset, 0),
        child: Wrap(
          key: const ValueKey('assistant-reply-actions'),
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            if (widget.text.trim().isNotEmpty)
              IconButton(
                key: const ValueKey('assistant-copy'),
                tooltip: copied ? '已复制' : '复制回复',
                style: buttonStyle,
                onPressed: copyReply,
                icon: MorphIcon.copyCheck(
                  key: ValueKey(copyIconRevision),
                  copied: copied,
                  size: AppIconSizes.inline,
                  activeColor: palette.success,
                ),
              ),
            if (widget.showRetry)
              IconButton(
                key: const ValueKey('assistant-retry'),
                tooltip: '重试回复',
                style: buttonStyle,
                onPressed: widget.onRetry,
                icon: const Icon(
                  LucideIcons.rotateCw,
                  size: AppIconSizes.inline,
                ),
              ),
            if (sources.isNotEmpty)
              TextButton(
                key: const ValueKey('markdown-sources-bar'),
                onPressed: showSources,
                style: TextButton.styleFrom(
                  foregroundColor: palette.muted,
                  minimumSize: const Size(0, AppSizes.touchTarget),
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  textStyle: Theme.of(context).textTheme.bodySmall?.copyWith(
                    fontSize: 13,
                    fontWeight: FontWeight.w400,
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    ExcludeSemantics(
                      child: SizedBox(
                        width: 22 + (sites.length - 1) * 15,
                        height: 22,
                        child: Stack(
                          children: [
                            for (final (index, site) in sites.indexed)
                              PositionedDirectional(
                                start: index * 15,
                                child: _SourceSiteIcon(uri: Uri.parse(site)),
                              ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text('${sources.length} 个来源'),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _SourceSiteIcon extends StatelessWidget {
  const _SourceSiteIcon({required this.uri});

  final Uri uri;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final host = uri.host.replaceFirst(RegExp(r'^www\.'), '');
    return Container(
      width: 22,
      height: 22,
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        color: palette.surface,
        shape: BoxShape.circle,
        border: Border.all(color: palette.paper, width: 1.5),
      ),
      child: ClipOval(
        child: Image.network(
          '${uri.origin}/favicon.ico',
          width: 16,
          height: 16,
          cacheWidth: 48,
          cacheHeight: 48,
          excludeFromSemantics: true,
          errorBuilder: (_, error, stackTrace) => Center(
            child: Text(
              host.substring(0, 1).toUpperCase(),
              textScaler: TextScaler.noScaling,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                fontSize: 10,
                fontWeight: FontWeight.w600,
                color: palette.muted,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class AttachmentMessageGrid extends StatelessWidget {
  const AttachmentMessageGrid({
    super.key,
    required this.attachments,
    required this.session,
    required this.activeSessionId,
    this.fullImages = false,
  });

  final List<RemoteAttachment> attachments;
  final SavedSession? session;
  final String? activeSessionId;
  final bool fullImages;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var index = 0; index < attachments.length; index++) ...[
          RemoteAttachmentTile(
            attachment: attachments[index],
            session: session,
            activeSessionId: activeSessionId,
            fullImage: fullImages,
          ),
          if (index != attachments.length - 1) const SizedBox(height: 7),
        ],
      ],
    );
  }
}

class RemoteAttachmentTile extends StatelessWidget {
  const RemoteAttachmentTile({
    super.key,
    required this.attachment,
    required this.session,
    required this.activeSessionId,
    this.fullImage = false,
  });

  final RemoteAttachment attachment;
  final SavedSession? session;
  final String? activeSessionId;
  final bool fullImage;

  @override
  Widget build(BuildContext context) {
    final saved = session;
    final sessionId = activeSessionId;
    if (attachment.isImage && saved != null && sessionId != null) {
      final image = Image(
        image: ResizeImage.resizeIfNeeded(
          720,
          null,
          remoteImageProvider(
            attachment.contentUri(saved.origin, sessionId),
            saved.token,
          ),
        ),
        fit: fullImage ? BoxFit.contain : BoxFit.cover,
        semanticLabel: attachment.name,
        frameBuilder: (context, child, frame, wasSynchronouslyLoaded) {
          if (frame == null && !wasSynchronouslyLoaded) return child;
          return DecoratedBox(
            position: DecorationPosition.foreground,
            decoration: BoxDecoration(
              border: Border.all(color: AppPalette.of(context).line),
            ),
            child: child,
          );
        },
        errorBuilder: (_, _, _) => AttachmentFileTile(
          name: attachment.name,
          size: attachment.size,
          mimeType: attachment.mimeType,
        ),
      );
      return ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: fullImage
            ? image
            : AspectRatio(aspectRatio: 4 / 3, child: image),
      );
    }
    return AttachmentFileTile(
      name: attachment.name,
      size: attachment.size,
      mimeType: attachment.mimeType,
    );
  }
}

class AttachmentFileTile extends StatelessWidget {
  const AttachmentFileTile({
    super.key,
    required this.name,
    required this.size,
    required this.mimeType,
  });

  final String name;
  final int size;
  final String mimeType;

  @override
  Widget build(BuildContext context) {
    return Container(
      constraints: const BoxConstraints(minHeight: 64),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: AppPalette.of(context).porcelainMuted,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: AppPalette.of(context).bubbleOutline,
          width: 0.5,
        ),
      ),
      child: Row(
        children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: AppPalette.of(context).surface,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(
                color: AppPalette.of(context).bubbleOutline,
                width: 0.5,
              ),
            ),
            child: SmartIcon(
              mimeType == 'application/pdf'
                  ? LucideIcons.fileText
                  : LucideIcons.file,
              size: AppIconSizes.control,
              color: AppPalette.of(context).ink,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  name,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  formatAttachmentSize(size),
                  style: TextStyle(
                    color: AppPalette.of(context).muted,
                    fontSize: 12,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class AssistantBubbleFrame extends StatelessWidget {
  const AssistantBubbleFrame({
    super.key,
    required this.child,
    this.bubbleKey,
    this.compact = false,
    this.searchHighlighted = false,
    this.topPadding,
  });

  final Widget child;
  final Key? bubbleKey;
  final bool compact;
  final bool searchHighlighted;
  final double? topPadding;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return Align(
      alignment: Alignment.centerLeft,
      child: DecoratedBox(
        key: bubbleKey,
        decoration: BoxDecoration(
          color: searchHighlighted
              ? transcriptSearchHighlightFill(
                  palette.paper,
                  accent: palette.accent,
                )
              : Colors.transparent,
          borderRadius: BorderRadius.circular(AppRadii.compact),
        ),
        child: Padding(
          padding: EdgeInsets.only(
            top: topPadding ?? (compact ? 4 : 6),
            bottom: compact ? 4 : 6,
          ),
          child: SizedBox(width: double.infinity, child: child),
        ),
      ),
    );
  }
}

Map<String, Object> buildPromptMessage({
  required String promptId,
  required String text,
  required Iterable<String> attachmentIds,
  required PermissionMode permissionMode,
  required String sessionId,
  required ClaudeModelPreference model,
  String? codexModel,
  CodexSpeedPreference codexSpeed = CodexSpeedPreference.followComputer,
  ClaudeEffortPreference effort = ClaudeEffortPreference.automatic,
  SessionEngine engine = SessionEngine.claude,
  CodexSandboxMode codexSandboxMode = CodexSandboxMode.dangerFullAccess,
}) {
  final attachments = attachmentIds.toList(growable: false);
  return {
    'type': 'prompt',
    'promptId': promptId,
    'text': text,
    if (attachments.isNotEmpty) 'attachmentIds': attachments,
    'engine': engine.wireName,
    if (engine == SessionEngine.claude)
      'permissionMode': permissionMode.wireName,
    if (engine == SessionEngine.codex) 'sandboxMode': codexSandboxMode.wireName,
    'sessionId': sessionId,
    if (engine == SessionEngine.claude && model.wireName != null)
      'model': model.wireName!,
    if (engine == SessionEngine.codex &&
        normalizeCodexModel(codexModel) != null)
      'model': normalizeCodexModel(codexModel)!,
    if (engine == SessionEngine.codex && codexSpeed.wireName != null)
      'serviceTier': codexSpeed.wireName!,
    'effort': effort.wireName,
  };
}

final Random _promptIdRandom = Random.secure();

String createPromptId() {
  final timestamp = DateTime.now().microsecondsSinceEpoch.toRadixString(36);
  final random = _promptIdRandom.nextInt(0x7fffffff).toRadixString(36);
  return '$timestamp-$random';
}

IconData activityToolIconData(String? toolName, {bool isSkill = false}) {
  return switch (toolName) {
    'Skill' => PhosphorIconsDuotone.puzzlePiece,
    'Bash' || 'Shell' => PhosphorIconsDuotone.terminalWindow,
    'Read' => PhosphorIconsDuotone.fileText,
    'Write' || 'Edit' || 'FileChange' => PhosphorIconsDuotone.pencilSimpleLine,
    'WebFetch' => PhosphorIconsDuotone.globeSimple,
    'WebSearch' || 'Grep' || 'Glob' => PhosphorIconsDuotone.magnifyingGlass,
    'Task' => PhosphorIconsDuotone.squaresFour,
    _ => (isSkill
        ? PhosphorIconsDuotone.puzzlePiece
        : PhosphorIconsDuotone.wrench),
  };
}

Widget buildActivityIcon(TranscriptMessage activity, BuildContext context) {
  final palette = AppPalette.of(context);
  final state = activity.activityState;
  final tool = activity.activityTool;
  final isSkill =
      tool == 'Skill' ||
      activity.text.contains('Skill') ||
      activity.text.contains('技能');
  final color = switch (state) {
    ActivityState.error => palette.danger,
    ActivityState.stopped => palette.warning,
    _ when isSkill => palette.activitySkill,
    _ => switch (tool) {
      'Read' || 'WebFetch' => palette.link,
      'Write' || 'Edit' || 'FileChange' => palette.success,
      'WebSearch' || 'Grep' || 'Glob' => palette.activitySearch,
      'Bash' || 'Shell' => palette.activityShell,
      _ => palette.iconAccent,
    },
  };

  return ActivityIconBadge(
    color: color,
    child: state == ActivityState.running
        ? ThinkingOrbIcon(size: 16, color: color)
        : ActivityDuotoneGlyph(
            switch (state) {
              ActivityState.error => PhosphorIconsDuotone.warningCircle,
              ActivityState.stopped => PhosphorIconsDuotone.stopCircle,
              _ => activityToolIconData(tool, isSkill: isSkill),
            },
            size: 16,
            color: color,
          ),
  );
}

Widget buildActivityTitle(TranscriptMessage activity, BuildContext context) {
  final isError = activity.activityState == ActivityState.error;
  final isSkill =
      activity.activityTool == 'Skill' ||
      activity.text.contains('Skill') ||
      activity.text.contains('技能');
  final skillName = isSkill ? activity.activityDetail : null;

  final displayText = activity.text == '已调用 Skill'
      ? '已调用技能'
      : (activity.text == '正在调用 Skill' ? '正在调用技能' : activity.text);

  return Row(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.center,
    children: [
      Flexible(
        child: Text(
          displayText,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            color: isError
                ? AppPalette.of(context).danger
                : AppPalette.of(context).muted,
            fontSize: AppTypography.activityBodySize,
            fontWeight: FontWeight.w400,
            height: 1.35,
          ),
        ),
      ),
      if (skillName != null && skillName.trim().isNotEmpty) ...[
        const SizedBox(width: 6),
        Flexible(
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
            decoration: BoxDecoration(
              color: AppPalette.of(context).accentSoft,
              borderRadius: BorderRadius.circular(AppRadii.compact),
              border: Border.all(
                color: AppPalette.of(context).accent.withValues(alpha: 0.25),
                width: 0.6,
              ),
            ),
            child: Text(
              skillName.trim(),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 11,
                fontFamily: AppTypography.codeFontFamily,
                fontFamilyFallback: AppTypography.codeFontFamilyFallback,
                fontWeight: FontWeight.w600,
                color: AppPalette.of(context).accentStrong,
              ),
            ),
          ),
        ),
      ],
    ],
  );
}

class ActivityBlock extends StatelessWidget {
  const ActivityBlock({super.key, required this.message, this.runStartedAt});

  final TranscriptMessage message;
  final DateTime? runStartedAt;

  @override
  Widget build(BuildContext context) {
    if (message.activityKind == ActivityKind.thinking) {
      return ThinkingHistoryBlock(
        key: const ValueKey('thinking-bubble'),
        message: message,
        initialElapsedSeconds: elapsedSecondsSince(runStartedAt),
      );
    }

    if (message.activityKind == ActivityKind.tool) {
      return ActivityTimelineCard(activities: [message]);
    }

    final railTone = switch (message.activityState) {
      ActivityState.running => AppPalette.of(context).accent,
      ActivityState.done => AppPalette.of(context).inactive,
      ActivityState.error => AppPalette.of(context).danger,
      ActivityState.stopped => AppPalette.of(context).muted,
      null => AppPalette.of(context).muted,
    };

    final detail = message.activityDetail;
    final title = buildActivityTitle(message, context);
    final icon = buildActivityIcon(message, context);

    if (message.activityKind == ActivityKind.summary) {
      return TaskRailFrame(
        color: railTone,
        active: message.activityState == ActivityState.running,
        child: Material(
          color: AppPalette.of(context).glassControl,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppRadii.control + 2),
            side: BorderSide(color: AppPalette.of(context).line, width: 0.8),
          ),
          clipBehavior: Clip.antiAlias,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 13, 10),
            child: Row(
              children: [
                icon,
                const SizedBox(width: 9),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      title,
                      if (detail != null && detail.isNotEmpty) ...[
                        const SizedBox(height: 3),
                        WorkspacePathText(
                          detail,
                          style: TextStyle(
                            color: AppPalette.of(context).muted,
                            fontSize: 12,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    if (detail == null || detail.isEmpty) {
      return TaskRailFrame(
        color: railTone,
        active: message.activityState == ActivityState.running,
        compact: true,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(4, 5, 5, 5),
          child: Row(
            children: [
              SizedBox(width: ActivityIconBadge.size, child: Center(child: icon)),
              const SizedBox(width: 6),
              Expanded(child: title),
            ],
          ),
        ),
      );
    }

    return TaskRailFrame(
      color: railTone,
      active: message.activityState == ActivityState.running,
      child: Theme(
        data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
        child: Material(
          color: AppPalette.of(context).glassControl,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppRadii.control + 2),
            side: BorderSide(color: AppPalette.of(context).line, width: 0.8),
          ),
          clipBehavior: Clip.antiAlias,
          child: ExpansionTile(
            dense: true,
            visualDensity: VisualDensity.compact,
            tilePadding: const EdgeInsets.symmetric(horizontal: 12),
            childrenPadding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
            leading: SizedBox(
              width: ActivityIconBadge.size,
              child: Center(child: icon),
            ),
            title: title,
            subtitle: Text(
              detail,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: AppPalette.of(context).muted,
                fontSize: 12,
              ),
            ),
            shape: const Border(),
            collapsedShape: const Border(),
            children: [
              Align(
                alignment: Alignment.centerLeft,
                child: Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 7,
                  ),
                  decoration: BoxDecoration(
                    color: AppPalette.of(context).control,
                    borderRadius: BorderRadius.circular(AppRadii.compact),
                    border: Border.all(
                      color: AppPalette.of(context).line,
                      width: 0.6,
                    ),
                  ),
                  child: WorkspacePathText(
                    detail,
                    style: TextStyle(
                      color: AppPalette.of(context).ink,
                      fontFamily: AppTypography.codeFontFamily,
                      fontFamilyFallback: AppTypography.codeFontFamilyFallback,
                      fontSize: 11.5,
                      height: 1.45,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

Widget _buildToolActivityRow(
  BuildContext context,
  TranscriptMessage activity, {
  required bool running,
  bool reveal = false,
}) => ToolActivityDetail(
  key: ValueKey('tool-inline-${activity.activityId}'),
  activity: activity,
  title: activityToolTitle(activity),
  titleWidget: buildActivityTitle(activity, context),
  leading: buildActivityIcon(activity, context),
  reveal: reveal,
  running: running && activity.activityState == ActivityState.running,
);

class ActivityTimelineCard extends StatefulWidget {
  const ActivityTimelineCard({
    super.key,
    required this.activities,
    this.running,
    this.thinking = false,
    this.expanded,
    this.onExpandedChanged,
    this.revealActivityId,
    this.contentBuilder,
    this.headerOnly = false,
    this.preview,
  });

  final List<TranscriptMessage> activities;
  final bool? running;
  final bool thinking;
  final bool? expanded;
  final ValueChanged<bool>? onExpandedChanged;
  final String? revealActivityId;
  final Widget Function(BuildContext, Widget Function(TranscriptMessage))?
  contentBuilder;
  final bool headerOnly;
  final Widget? preview;

  @override
  State<ActivityTimelineCard> createState() => _ActivityTimelineCardState();
}

String activityToolTitle(TranscriptMessage activity) {
  return switch (activity.activityTool) {
    'Read' => '读取文件',
    'Write' => '写入文件',
    'Edit' => '编辑文件',
    'FileChange' => '文件变更',
    'Grep' => '搜索代码',
    'Glob' => '查找文件',
    'Bash' || 'Shell' => '运行命令',
    'WebSearch' => '搜索网页',
    'WebFetch' => '读取网页',
    'Task' => '委派任务',
    'Skill' =>
      (activity.activityDetail?.trim().isNotEmpty ?? false)
          ? '使用技能 · ${activity.activityDetail!.trim()}'
          : '使用技能',
    final tool? when tool.trim().isNotEmpty => tool.trim(),
    _ => activity.text,
  };
}

class _ActivityTimelineCardState extends State<ActivityTimelineCard> {
  late bool expanded;
  late String displayedTitle;
  DateTime titleChangedAt = DateTime.now();
  Timer? titleTimer;

  bool isRunning(ActivityTimelineCard card) =>
      card.running ??
      card.activities.any(
        (activity) => activity.activityState == ActivityState.running,
      );

  Object get expansionStorageId => (
    'activity-timeline-expanded',
    widget.contentBuilder == null ? widget.activities.firstOrNull?.activityId : null,
  );

  void restoreExpansion() {
    expanded =
        PageStorage.maybeOf(
              context,
            )?.readState(context, identifier: expansionStorageId)
            as bool? ??
        (isRunning(widget) && widget.preview == null);
  }

  String groupTitle(List<TranscriptMessage> activities) {
    if (widget.contentBuilder != null && !isRunning(widget)) {
      return '查看过程';
    }
    if (activities.isEmpty) return isRunning(widget) ? '正在处理' : '查看过程';
    if (widget.thinking && widget.running != false) return '思考中';
    if (widget.running != false) {
      for (final activity in activities.reversed) {
        if (activity.activityState == ActivityState.running) {
          return activityToolTitle(activity);
        }
      }
    }
    if (widget.running == true) return '正在使用工具';
    final titles = activities.map(activityToolTitle).toSet().toList();
    return switch (titles.length) {
      1 => titles.first,
      2 => '${titles[0]}与${titles[1]}',
      _ => '工具操作',
    };
  }

  @override
  void initState() {
    super.initState();
    displayedTitle = groupTitle(widget.activities);
    restoreExpansion();
  }

  @override
  void didUpdateWidget(covariant ActivityTimelineCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    final changedGroup =
        oldWidget.activities.isNotEmpty &&
        widget.activities.isNotEmpty &&
        oldWidget.activities.first.activityId !=
            widget.activities.first.activityId;
    if (changedGroup || isRunning(oldWidget) != isRunning(widget)) {
      restoreExpansion();
    }
    titleTimer?.cancel();
    titleTimer = null;
    final nextTitle = groupTitle(widget.activities);
    if (nextTitle != displayedTitle) {
      final running =
          widget.running ??
          widget.activities.any(
            (activity) => activity.activityState == ActivityState.running,
          );
      final urgent = widget.activities.any(
        (activity) =>
            activity.activityState == ActivityState.error ||
            activity.activityState == ActivityState.stopped,
      );
      final remaining =
          1200 - DateTime.now().difference(titleChangedAt).inMilliseconds;
      if (running && !urgent && !changedGroup && remaining > 0) {
        titleTimer = Timer(Duration(milliseconds: remaining), () {
          if (!mounted) return;
          setState(() {
            displayedTitle = nextTitle;
            titleChangedAt = DateTime.now();
            titleTimer = null;
          });
        });
      } else {
        displayedTitle = nextTitle;
        titleChangedAt = DateTime.now();
      }
    }
  }

  @override
  void dispose() {
    titleTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final activities = widget.activities;
    if (activities.isEmpty && widget.contentBuilder == null) {
      return const SizedBox.shrink();
    }
    final running =
        widget.running ??
        activities.any(
          (activity) => activity.activityState == ActivityState.running,
        );
    final isExpanded = widget.expanded ?? expanded;
    Widget buildToolRow(TranscriptMessage activity) => _buildToolActivityRow(
      context,
      activity,
      reveal:
          activity.activityId == widget.revealActivityId &&
          widget.revealActivityId != null,
      running: running,
    );
    final palette = AppPalette.of(context);
    final pillLeading = ActivityIconBadge(
      color: palette.activityThinking,
      child: running
          ? ThinkingOrbIcon(size: 17, color: palette.activityThinking)
          : ActivityDuotoneGlyph(
              PhosphorIconsDuotone.sparkle,
              size: 16,
              color: palette.activityThinking,
            ),
    );
    final countLabel = activities.isEmpty ? null : '${activities.length} 次调用';

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ActivityDisclosure(
            expanded: isExpanded,
            title: displayedTitle,
            leading: pillLeading,
            statusText: countLabel,
            compact: true,
            pill: true,
            rail: !widget.headerOnly,
            running: running,
            toggleKey: const ValueKey('activity-process-toggle'),
            semanticLabel:
                '$displayedTitle${activities.isEmpty ? '' : '，${activities.length} 次操作'}',
            onToggle: () {
              final next = !isExpanded;
              setState(() => expanded = next);
              PageStorage.maybeOf(
                context,
              )?.writeState(context, next, identifier: expansionStorageId);
              widget.onExpandedChanged?.call(next);
            },
            child: isExpanded
                ? widget.contentBuilder?.call(context, buildToolRow) ??
                      Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          for (final activity in activities)
                            buildToolRow(activity),
                        ],
                      )
                : const SizedBox.shrink(),
          ),
          if (running && !isExpanded)
            ActivityRailScope(
              inRail: true,
              child: Container(
                margin: const EdgeInsetsDirectional.only(
                  start: 17,
                  top: 6,
                  bottom: 2,
                ),
                padding: const EdgeInsetsDirectional.only(start: 12),
                decoration: BoxDecoration(
                  border: BorderDirectional(
                    start: BorderSide(
                      color: palette.activityThinking.withValues(alpha: 0.34),
                      width: 1,
                    ),
                  ),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final activity in activities.skip(
                      max(0, activities.length - 2),
                    ))
                      buildToolRow(activity),
                    if (widget.preview != null) widget.preview!,
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

int elapsedSecondsSince(DateTime? startedAt) {
  if (startedAt == null) return 0;
  final seconds = DateTime.now().difference(startedAt).inSeconds;
  return seconds < 0 ? 0 : seconds;
}

class PromptBar extends StatelessWidget {
  const PromptBar({
    super.key,
    required this.controller,
    this.attachments = const [],
    required this.commands,
    this.commandEntries = const {},
    this.commandsLoading = false,
    this.commandsFailed = false,
    this.onRefreshCommands,
    required this.running,
    this.stopping = false,
    this.uploading = false,
    required this.connected,
    required this.offline,
    required this.permissionMode,
    required this.allowBypassPermissions,
    this.modelName,
    this.contextWindow,
    this.remainingContext,
    this.engine = SessionEngine.claude,
    this.codexSandboxMode = CodexSandboxMode.dangerFullAccess,
    this.codexSandboxModes = CodexSandboxMode.supportedModes,
    this.selectedModel = ClaudeModelPreference.followComputer,
    this.selectedCodexModel,
    this.selectedCodexSpeed = CodexSpeedPreference.followComputer,
    this.selectedEffort = ClaudeEffortPreference.automatic,
    this.presentation,
    this.suggestionMaxHeight = 328,
    required this.onPermissionModeSelected,
    this.onCodexSandboxModeSelected,
    required this.onCommandSelected,
    this.onAddAttachment,
    this.onRemoveAttachment,
    this.onModelPressed,
    this.onEffortSelected,
    required this.onReconnect,
    required this.onSend,
    required this.onStop,

    this.queuedPreview,
    this.onCancelQueue,
  });

  final TextEditingController controller;
  final List<AttachmentDraft> attachments;
  final List<String> commands;
  final Map<String, CommandCatalogEntry> commandEntries;
  final bool commandsLoading;
  final bool commandsFailed;
  final VoidCallback? onRefreshCommands;
  final bool running;
  final bool stopping;
  final bool uploading;
  final bool connected;
  final bool offline;
  final PermissionMode permissionMode;
  final bool allowBypassPermissions;
  final String? modelName;
  final int? contextWindow;
  final int? remainingContext;
  final SessionEngine engine;
  final CodexSandboxMode codexSandboxMode;
  final List<CodexSandboxMode> codexSandboxModes;
  final ClaudeModelPreference selectedModel;
  final String? selectedCodexModel;
  final CodexSpeedPreference selectedCodexSpeed;
  final ClaudeEffortPreference selectedEffort;
  final ConsolePresentation? presentation;
  final double suggestionMaxHeight;
  final ValueChanged<PermissionMode> onPermissionModeSelected;
  final ValueChanged<CodexSandboxMode>? onCodexSandboxModeSelected;
  final ValueChanged<String> onCommandSelected;
  final VoidCallback? onAddAttachment;
  final ValueChanged<AttachmentDraft>? onRemoveAttachment;
  final ValueChanged<BuildContext>? onModelPressed;
  final ValueChanged<ClaudeEffortPreference>? onEffortSelected;
  final VoidCallback onReconnect;
  final VoidCallback onSend;
  final VoidCallback onStop;
  final String? queuedPreview;
  final VoidCallback? onCancelQueue;

  @override
  Widget build(BuildContext context) {
    final keyboardVisible = MediaQuery.viewInsetsOf(context).bottom > 0;
    final composerRadius = BorderRadius.vertical(
      top: const Radius.circular(AppRadii.composerFloat),
      bottom: Radius.circular(keyboardVisible ? 0 : AppRadii.composerFloat),
    );
    final composerElevated = !keyboardVisible;
    final composerFillOpacity =
        AppPalette.of(context).brightness == Brightness.dark ? 0.38 : 0.46;
    final console =
        presentation ??
        ConsolePresentation.resolve(
          connected: connected,
          offline: offline,
          running: running,
          stopping: stopping,
          uploading: uploading,
          engine: engine,
        );
    if (console.showsReconnect) {
      return Semantics(
        button: true,
        label: '重新连接电脑',
        child: ChatGlass(
          key: const ValueKey('composer'),
          shape: RoundedSuperellipseBorder(borderRadius: composerRadius),
          elevated: composerElevated,
          blurWhileScrolling: true,
          fillOpacity: composerFillOpacity,
          material: ChatGlassMaterial.clearRim,
          child: Material(
            color: Colors.transparent,
            child: InkWell(
              onTap: onReconnect,
              borderRadius: composerRadius,
              child: Ink(
                width: double.infinity,
                height: 64,
                padding: const EdgeInsets.symmetric(horizontal: 10),
                child: Row(
                  children: [
                    Container(
                      width: AppSizes.iconControl,
                      height: AppSizes.iconControl,
                      decoration: BoxDecoration(
                        color: AppPalette.of(context).glassControl,
                        borderRadius: BorderRadius.circular(AppRadii.control),
                      ),
                      alignment: Alignment.center,
                      child: SmartIcon(
                        LucideIcons.refreshCw,
                        size: AppIconSizes.control,
                        color: AppPalette.of(context).ink,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        '重新连接',
                        style: TextStyle(
                          color: AppPalette.of(context).ink,
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    SmartIcon(
                      LucideIcons.chevronRight,
                      size: AppIconSizes.control,
                      color: AppPalette.of(context).muted,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    }

    return MediaQuery(
      data: MediaQuery.of(context).copyWith(
        // Keep composer from exploding on huge a11y scales, but honor small reading size.
        textScaler: MediaQuery.textScalerOf(
          context,
        ).clamp(minScaleFactor: 0.85, maxScaleFactor: 2.0),
      ),
      child: Focus(
        canRequestFocus: false,
        includeSemantics: false,
        child: Builder(
          builder: (context) {
            final composerFocused = Focus.of(context).hasFocus;
            final reduceMotion = MediaQuery.disableAnimationsOf(context);
            final waiting =
                console.phase == ConsolePhase.uploading ||
                console.phase == ConsolePhase.stopping;
            final stoppingAction = console.showsStop && !waiting;
            final primaryTooltip = waiting
                ? console.phase == ConsolePhase.uploading
                      ? '正在上传附件'
                      : '等待主机确认停止'
                : stoppingAction
                ? console.stopTooltip
                : '发送';
            return Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(
                  child: ValueListenableBuilder<TextEditingValue>(
                    valueListenable: controller,
                    builder: (context, value, _) {
                      final query = commandQuery(value.text);
                      if (query == null ||
                          !console.canDraft ||
                          queuedPreview != null) {
                        return const SizedBox.shrink();
                      }
                      return Padding(
                        padding: const EdgeInsets.only(bottom: AppSpacing.xs),
                        child: TextFieldTapRegion(
                          child: CommandSuggestions(
                            commands: filterCommands(commands, query),
                            commandEntries: commandEntries,
                            engine: engine,
                            query: query,
                            loading: commandsLoading,
                            failed: commandsFailed,
                            onRefresh: onRefreshCommands,
                            maxHeight: suggestionMaxHeight,
                            onSelected: onCommandSelected,
                          ),
                        ),
                      );
                    },
                  ),
                ),
                ChatGlass(
                  key: const ValueKey('composer'),
                  shape: RoundedSuperellipseBorder(
                    borderRadius: composerRadius,
                  ),
                  focused: composerFocused,
                  elevated: composerElevated,
                  blurWhileScrolling: true,
                  fillOpacity: composerFillOpacity,
                  material: ChatGlassMaterial.clearRim,
                  child: Container(
                    constraints: const BoxConstraints(
                      minHeight: AppSizes.composer,
                    ),
                    padding: const EdgeInsets.fromLTRB(6, 12, 6, 4),
                    // Pin content to the box edges: text up top, tools on the floor.
                    alignment: Alignment.bottomCenter,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (attachments.isNotEmpty) ...[
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 6),
                            child: PendingAttachmentStrip(
                              attachments: attachments,
                              uploading: uploading,
                              onRemove: (attachment) =>
                                  onRemoveAttachment?.call(attachment),
                            ),
                          ),
                          const SizedBox(height: 8),
                        ],
                        if (queuedPreview != null) ...[
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 6),
                            child: _QueuedPromptChip(
                              preview: queuedPreview!,
                              onCancel: onCancelQueue,
                            ),
                          ),
                          const SizedBox(height: 8),
                        ],
                        TextField(
                          controller: controller,
                          enabled: console.canDraft && queuedPreview == null,

                          onTapOutside: (_) =>
                              FocusManager.instance.primaryFocus?.unfocus(),
                          cursorColor: AppPalette.of(context).accent,
                          style: TextStyle(
                            color: AppPalette.of(context).ink,
                            fontSize: 16,
                            height: 1.45,
                            fontWeight: FontWeight.w400,
                          ),
                          minLines: 1,
                          maxLines: 3,
                          decoration: InputDecoration(
                            filled: false,
                            hintText: console.inputHint,
                            hintStyle: TextStyle(
                              color: AppPalette.of(context).muted,
                              fontSize: 16,
                            ),
                            border: InputBorder.none,
                            enabledBorder: InputBorder.none,
                            focusedBorder: InputBorder.none,
                            isDense: true,
                            contentPadding: const EdgeInsets.fromLTRB(
                              8,
                              0,
                              8,
                              8,
                            ),
                          ),
                        ),
                        LayoutBuilder(
                          builder: (context, floorConstraints) {
                            final textScale = MediaQuery.textScalerOf(
                              context,
                            ).scale(1);
                            final compactFloor =
                                floorConstraints.maxWidth < 332 ||
                                textScale > 1.3;
                            final compactFastModel =
                                compactFloor &&
                                engine == SessionEngine.codex &&
                                selectedCodexSpeed == CodexSpeedPreference.fast;
                            final showContextWhileQueueing =
                                floorConstraints.maxWidth >= 340 &&
                                textScale <= 1.25;
                            final highContrast = MediaQuery.highContrastOf(
                              context,
                            );
                            return Row(
                              children: [
                                Expanded(
                                  child: Align(
                                    alignment: Alignment.centerLeft,
                                    child: DecoratedBox(
                                      key: const ValueKey(
                                        'composer-control-rail',
                                      ),
                                      decoration: BoxDecoration(
                                        color: Colors.transparent,
                                        borderRadius: BorderRadius.circular(
                                          AppRadii.pill,
                                        ),
                                      ),
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          _ComposerIconButton(
                                            key: const ValueKey(
                                              'composer-expand-button',
                                            ),
                                            tooltip: '添加附件',
                                            icon: PhosphorIconsRegular.plus,
                                            onPressed:
                                                console.canDraft &&
                                                    queuedPreview == null
                                                ? onAddAttachment
                                                : null,
                                          ),
                                          Flexible(
                                            child: _ComposerModelButton(
                                              engine: engine,
                                              modelName: modelName,
                                              selectedModel: selectedModel,
                                              selectedCodexModel:
                                                  selectedCodexModel,
                                              selectedCodexSpeed:
                                                  selectedCodexSpeed,
                                              compact: compactFloor,
                                              onPressed: onModelPressed,
                                            ),
                                          ),
                                          _ComposerEffortButton(
                                            effort: selectedEffort,
                                            enabled:
                                                console.canCompose &&
                                                onEffortSelected != null,
                                            onPressed: () =>
                                                showEffortGaugeOverlay(
                                                  context,
                                                  selected: selectedEffort,
                                                  onSelected: onEffortSelected!,
                                                ),
                                          ),
                                          if (engine == SessionEngine.codex)
                                            _ComposerPermissionButton(
                                              sandboxMode: codexSandboxMode,
                                              compact: compactFloor,
                                              enabled:
                                                  console.canCompose &&
                                                  onCodexSandboxModeSelected !=
                                                      null,
                                              onPressed: (anchorContext) =>
                                                  showCodexSandboxModePicker(
                                                    anchorContext,
                                                    selected: codexSandboxMode,
                                                    modes: codexSandboxModes,
                                                    onSelected:
                                                        onCodexSandboxModeSelected!,
                                                  ),
                                            )
                                          else
                                            _ComposerPermissionButton(
                                              mode: permissionMode,
                                              compact: compactFloor,
                                              enabled: console.canCompose,
                                              onPressed: (anchorContext) =>
                                                  showPermissionModePicker(
                                                    anchorContext,
                                                    selected: permissionMode,
                                                    allowBypassPermissions:
                                                        allowBypassPermissions,
                                                    onSelected:
                                                        onPermissionModeSelected,
                                                  ),
                                            ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                                _ValueListenableSelector<TextEditingValue, bool>(
                                  valueListenable: controller,
                                  selector: (value) =>
                                      value.text.trim().isNotEmpty,
                                  builder: (context, hasText, _) {
                                    final palette = AppPalette.of(context);
                                    final hasContent =
                                        hasText || attachments.isNotEmpty;
                                    final canSend =
                                        hasContent && console.canCompose;
                                    final canQueueSend =
                                        hasContent &&
                                        console.canQueue &&
                                        queuedPreview == null;
                                    final isStoppingActive =
                                        stoppingAction && console.canStop;
                                    final primaryAction = waiting
                                        ? null
                                        : stoppingAction
                                        ? (console.canStop ? onStop : null)
                                        : (canSend ? onSend : null);

                                    final primaryColor = waiting
                                        ? palette.composerDisabledFill
                                        : stoppingAction
                                        ? (console.canStop
                                              ? palette.stop
                                              : palette.composerDisabledFill)
                                        : (canSend
                                              ? palette.cta
                                              : palette.control);
                                    final primaryIcon = waiting
                                        ? SizedBox.square(
                                            key: const ValueKey(
                                              'composer-primary-waiting',
                                            ),
                                            dimension: 18,
                                            child:
                                                reduceMotion ||
                                                    !TickerMode.of(context)
                                                ? SmartIcon(
                                                    LucideIcons.loader,
                                                    size: 18,
                                                    color: palette.accentStrong,
                                                  )
                                                : CircularProgressIndicator(
                                                    strokeWidth: 2.2,
                                                    color: palette.accentStrong,
                                                  ),
                                          )
                                        : MorphIcon.sendStop(
                                            visualKey: ValueKey(
                                              stoppingAction
                                                  ? 'composer-primary-stop'
                                                  : 'composer-primary-send',
                                            ),
                                            stopping: stoppingAction,
                                            size: 18,
                                            color: stoppingAction
                                                ? console.canStop
                                                      ? palette.onStop
                                                      : palette.inactive
                                                : canSend
                                                ? palette.onCta
                                                : palette.inactive,
                                          );
                                    final showContext =
                                        remainingContext != null &&
                                        (!canQueueSend ||
                                            showContextWhileQueueing);
                                    return Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        if (showContext) ...[
                                          _ComposerContextIndicator(
                                            contextWindow: contextWindow,
                                            remainingContext: remainingContext!,
                                            showRing: !compactFastModel,
                                          ),
                                          const SizedBox(width: 2),
                                        ],
                                        if (canQueueSend)
                                          _ComposerWellCircleButton(
                                            buttonKey: const ValueKey(
                                              'composer-queue-action',
                                            ),
                                            tooltip: '排队发送',
                                            onPressed: onSend,
                                            child: SmartIcon(
                                              PhosphorIconsRegular.listPlus,
                                              size: 17,
                                              color: palette.composerControlInk,
                                            ),
                                          ),
                                        SignalPressEffect(
                                          key: const ValueKey(
                                            'composer-primary-press',
                                          ),
                                          enabled: primaryAction != null,
                                          child: SizedBox(
                                            width: 44,
                                            height: AppSizes.touchTarget,
                                            child: IconButton(
                                              key: const ValueKey(
                                                'composer-primary-action',
                                              ),
                                              onPressed: primaryAction,
                                              tooltip: primaryTooltip,
                                              padding: EdgeInsets.zero,
                                              constraints: const BoxConstraints(
                                                minWidth: 44,
                                                minHeight: AppSizes.touchTarget,
                                              ),
                                              style: const ButtonStyle(
                                                tapTargetSize:
                                                    MaterialTapTargetSize
                                                        .shrinkWrap,
                                              ),
                                              icon: Container(
                                                key: const ValueKey(
                                                  'composer-primary-visual',
                                                ),
                                                width: AppSizes.iconControl,
                                                height: AppSizes.iconControl,
                                                decoration: BoxDecoration(
                                                  color: primaryColor,
                                                  shape: BoxShape.circle,
                                                  border: isStoppingActive
                                                      ? Border.all(
                                                          color: palette.onStop
                                                              .withValues(
                                                                alpha: 0.28,
                                                              ),
                                                          width: 0.8,
                                                        )
                                                      : (highContrast &&
                                                                !waiting
                                                            ? Border.all(
                                                                color:
                                                                    palette.ink,
                                                                width: 1,
                                                              )
                                                            : null),
                                                  boxShadow: isStoppingActive
                                                      ? AppElevation.stopControl(
                                                          context: context,
                                                        )
                                                      : (!waiting &&
                                                                !stoppingAction &&
                                                                canSend
                                                            ? AppElevation.surfaceCard(
                                                                context:
                                                                    context,
                                                              )
                                                            : null),
                                                ),
                                                alignment: Alignment.center,
                                                child: primaryIcon,
                                              ),
                                            ),
                                          ),
                                        ),
                                      ],
                                    );
                                  },
                                ),
                              ],
                            );
                          },
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _QueuedPromptChip extends StatelessWidget {
  const _QueuedPromptChip({required this.preview, this.onCancel});

  final String preview;
  final VoidCallback? onCancel;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      key: const ValueKey('composer-queued-chip'),
      decoration: BoxDecoration(
        color: AppPalette.of(context).composerControlFill,
        borderRadius: BorderRadius.circular(AppRadii.pill),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 6, 4, 6),
        child: Row(
          children: [
            SmartIcon(
              LucideIcons.listPlus,
              size: AppIconSizes.inline,
              color: AppPalette.of(context).accentStrong,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                preview,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: AppPalette.of(context).ink,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            IconButton(
              key: const ValueKey('composer-queued-cancel'),
              tooltip: '取消排队',
              onPressed: onCancel,
              visualDensity: VisualDensity.compact,
              icon: const SmartIcon(LucideIcons.x, size: AppIconSizes.inline),
            ),
          ],
        ),
      ),
    );
  }
}

class _ComposerWellCircleButton extends StatelessWidget {
  const _ComposerWellCircleButton({
    this.buttonKey,
    this.visualKey,
    required this.tooltip,
    required this.onPressed,
    required this.child,
    this.restFill,
    this.pressedFill,
    this.highContrastBorderColor,
  });

  final Key? buttonKey;
  final Key? visualKey;
  final String tooltip;
  final VoidCallback? onPressed;
  final Widget child;
  final Color? restFill;
  final Color? pressedFill;
  final Color? highContrastBorderColor;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final highContrast = MediaQuery.highContrastOf(context);
    final baseFill = restFill ?? palette.composerWellFill;
    final activePressFill = pressedFill ?? palette.composerWellPressed;
    final borderColor = highContrastBorderColor ?? palette.ink;
    return SizedBox(
      width: 44,
      height: AppSizes.touchTarget,
      child: SignalPressEffect(
        enabled: onPressed != null,
        builder: (context, pressed, child) => IconButton(
          key: buttonKey,
          onPressed: onPressed,
          tooltip: tooltip,
          padding: EdgeInsets.zero,
          constraints: const BoxConstraints(
            minWidth: 44,
            minHeight: AppSizes.touchTarget,
          ),
          style: const ButtonStyle(
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
          icon: SignalAnimatedSurface(
            key: visualKey,
            duration: appPressAnimationDuration(context, pressed),
            decoration: BoxDecoration(
              color: pressed ? activePressFill : baseFill,
              shape: BoxShape.circle,
              border: highContrast
                  ? Border.all(color: borderColor, width: 1)
                  : null,
            ),
            child: SizedBox.square(
              dimension: AppSizes.iconControl,
              child: Center(child: child),
            ),
          ),
        ),
        child: child,
      ),
    );
  }
}

class _ComposerWellPillButton extends StatelessWidget {
  const _ComposerWellPillButton({
    this.buttonKey,
    this.visualKey,
    required this.tooltip,
    required this.onPressed,
    required this.child,
    this.restFill,
    this.pressedFill,
    this.highContrastBorderColor,
    this.maxWidth,
    this.horizontalPadding = 12,
  });

  final Key? buttonKey;
  final Key? visualKey;
  final String tooltip;
  final VoidCallback? onPressed;
  final Widget child;
  final Color? restFill;
  final Color? pressedFill;
  final Color? highContrastBorderColor;
  final double? maxWidth;
  final double horizontalPadding;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final highContrast = MediaQuery.highContrastOf(context);
    final baseFill = restFill ?? palette.composerWellFill;
    final activePressFill = pressedFill ?? palette.composerWellPressed;
    final borderColor = highContrastBorderColor ?? palette.ink;
    final radius = BorderRadius.circular(AppRadii.pill);
    return Tooltip(
      message: tooltip,
      child: Semantics(
        button: true,
        enabled: onPressed != null,
        label: tooltip,
        child: SignalPressEffect(
          enabled: onPressed != null,
          builder: (context, pressed, child) => Material(
            type: MaterialType.transparency,
            child: InkWell(
              key: buttonKey,
              onTap: onPressed,
              borderRadius: radius,
              splashFactory: NoSplash.splashFactory,
              highlightColor: Colors.transparent,
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  minWidth: 44,
                  minHeight: AppSizes.touchTarget,
                  maxWidth: maxWidth ?? double.infinity,
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 4,
                    vertical: 6,
                  ),
                  child: SignalAnimatedSurface(
                    key: visualKey,
                    duration: appPressAnimationDuration(context, pressed),
                    decoration: BoxDecoration(
                      color: pressed ? activePressFill : baseFill,
                      borderRadius: radius,
                      border: highContrast
                          ? Border.all(color: borderColor, width: 1)
                          : null,
                    ),
                    child: SizedBox(
                      height: AppSizes.iconControl,
                      child: Padding(
                        padding: EdgeInsets.symmetric(
                          horizontal: horizontalPadding,
                        ),
                        child: Center(widthFactor: 1, child: child),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
          child: child,
        ),
      ),
    );
  }
}

class _ComposerIconButton extends StatelessWidget {
  const _ComposerIconButton({
    super.key,
    required this.tooltip,
    required this.icon,
    required this.onPressed,
  });

  final String tooltip;
  final IconData icon;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final enabled = onPressed != null;
    return _ComposerWellCircleButton(
      visualKey: const ValueKey('composer-expand-visual'),
      tooltip: tooltip,
      onPressed: onPressed,
      child: SmartIcon(
        icon,
        size: 18,
        color: enabled
            ? AppPalette.of(context).composerControlInk
            : AppPalette.of(context).inactive,
      ),
    );
  }
}

class _ComposerEffortButton extends StatelessWidget {
  const _ComposerEffortButton({
    required this.effort,
    required this.enabled,
    required this.onPressed,
  });

  final ClaudeEffortPreference effort;
  final bool enabled;
  final VoidCallback onPressed;

  bool get _elevated =>
      effort == ClaudeEffortPreference.high ||
      effort == ClaudeEffortPreference.xhigh ||
      effort == ClaudeEffortPreference.max;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final activeTint = enabled && _elevated;
    final icon = switch (effort) {
      ClaudeEffortPreference.automatic => PhosphorIconsRegular.sparkle,
      ClaudeEffortPreference.low ||
      ClaudeEffortPreference.medium => PhosphorIconsDuotone.sparkle,
      ClaudeEffortPreference.high ||
      ClaudeEffortPreference.xhigh ||
      ClaudeEffortPreference.max => PhosphorIconsFill.sparkle,
    };
    final ink = !enabled
        ? palette.inactive
        : activeTint
        ? palette.composerEffortActiveInk
        : palette.composerControlInk;
    return _ComposerWellCircleButton(
      buttonKey: const ValueKey('composer-effort-button'),
      visualKey: const ValueKey('composer-effort-visual'),
      tooltip: '思考强度：${effort.label}',
      onPressed: enabled ? onPressed : null,
      restFill: activeTint
          ? palette.composerEffortActiveFill
          : palette.composerWellFill,
      pressedFill: activeTint
          ? Color.alphaBlend(
              palette.composerWellPressed,
              palette.composerEffortActiveFill,
            )
          : palette.composerWellPressed,
      highContrastBorderColor: activeTint
          ? palette.composerEffortActiveInk
          : palette.ink,
      child: SmartIcon(icon, size: 17, color: ink),
    );
  }
}

class _ComposerModelButton extends StatelessWidget {
  const _ComposerModelButton({
    required this.engine,
    required this.modelName,
    required this.selectedModel,
    this.selectedCodexModel,
    required this.selectedCodexSpeed,
    required this.compact,
    this.onPressed,
  });

  final SessionEngine engine;
  final String? modelName;
  final ClaudeModelPreference selectedModel;
  final String? selectedCodexModel;
  final CodexSpeedPreference selectedCodexSpeed;
  final bool compact;
  final ValueChanged<BuildContext>? onPressed;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final enabled = onPressed != null;
    final showFast =
        engine == SessionEngine.codex &&
        selectedCodexSpeed == CodexSpeedPreference.fast;
    final ink = enabled ? palette.composerControlInk : palette.inactive;
    final fullLabel = engine == SessionEngine.codex
        ? selectedCodexModel != null
              ? formatModelName(selectedCodexModel!)
              : modelName == null
              ? 'Codex'
              : formatModelName(modelName!)
        : selectedModel == ClaudeModelPreference.followComputer
        ? modelName == null
              ? 'Claude'
              : formatModelName(modelName!)
        : selectedModel.label;
    final compactLabel = formatComposerModelLabel(
      engine: engine,
      modelName: modelName,
      selectedCodexModel: selectedCodexModel,
      selectedClaudeLabel: selectedModel == ClaudeModelPreference.followComputer
          ? null
          : selectedModel.label,
    );
    return Builder(
      builder: (buttonContext) => _ComposerWellPillButton(
        buttonKey: const ValueKey('composer-model-button'),
        visualKey: const ValueKey('composer-model-visual'),
        tooltip: '选择模型：$fullLabel${showFast ? ' · Fast' : ''}',
        maxWidth: 126,
        horizontalPadding: compact && showFast ? 5 : 11,
        onPressed: onPressed == null ? null : () => onPressed!(buttonContext),
        child: ExcludeSemantics(
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(
                child: Text(
                  compactLabel,
                  maxLines: 1,
                  softWrap: false,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: ink,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    letterSpacing: -0.1,
                    height: 1,
                  ),
                ),
              ),
              if (showFast) ...[
                const SizedBox(width: 4),
                SmartIcon(PhosphorIconsFill.lightning, size: 12, color: ink),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _ComposerPermissionButton extends StatelessWidget {
  const _ComposerPermissionButton({
    this.mode,
    this.sandboxMode,
    this.compact = false,
    required this.enabled,
    required this.onPressed,
  });

  final PermissionMode? mode;
  final CodexSandboxMode? sandboxMode;
  final bool compact;
  final bool enabled;
  final ValueChanged<BuildContext> onPressed;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final danger =
        mode == PermissionMode.bypassPermissions ||
        sandboxMode == CodexSandboxMode.dangerFullAccess;
    final planOrReadOnly =
        mode == PermissionMode.plan ||
        sandboxMode == CodexSandboxMode.readOnly;
    final icon = sandboxMode?.icon ?? mode?.icon ?? PhosphorIconsRegular.shieldCheck;
    final shortLabel = switch (sandboxMode) {
      CodexSandboxMode.readOnly => '只读',
      CodexSandboxMode.dangerFullAccess => '完全',
      CodexSandboxMode.workspaceWrite || null => switch (mode) {
        PermissionMode.plan => '规划',
        PermissionMode.bypassPermissions => '跳过',
        _ => null,
      },
    };
    final label = sandboxMode?.label ?? mode?.label ?? '权限';
    final ink = !enabled
        ? palette.inactive
        : danger
        ? palette.stop
        : planOrReadOnly
        ? palette.composerPlanInk
        : palette.composerControlInk;
    final restFill = !enabled
        ? palette.composerWellFill
        : danger
        ? palette.composerDangerFill
        : planOrReadOnly
        ? palette.composerPlanFill
        : palette.composerWellFill;
    final pressedFill = !enabled
        ? palette.composerWellPressed
        : (danger || planOrReadOnly)
        ? Color.alphaBlend(palette.composerWellPressed, restFill)
        : palette.composerWellPressed;
    final borderColor = !enabled
        ? palette.inactive
        : danger
        ? palette.stop
        : planOrReadOnly
        ? palette.composerPlanInk
        : palette.ink;
    final showPillLabel = shortLabel != null && !compact;
    if (showPillLabel) {
      return Builder(
        builder: (buttonContext) => _ComposerWellPillButton(
          buttonKey: const ValueKey('permission-mode-chip'),
          visualKey: const ValueKey('permission-mode-visual'),
          tooltip: '访问权限：$label',
          horizontalPadding: 10,
          restFill: restFill,
          pressedFill: pressedFill,
          highContrastBorderColor: borderColor,
          onPressed: enabled ? () => onPressed(buttonContext) : null,
          child: ExcludeSemantics(
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                SmartIcon(icon, size: 16, color: ink),
                const SizedBox(width: 4),
                Text(
                  shortLabel,
                  maxLines: 1,
                  softWrap: false,
                  style: TextStyle(
                    color: ink,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    height: 1,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }
    return Builder(
      builder: (buttonContext) => _ComposerWellCircleButton(
        buttonKey: const ValueKey('permission-mode-chip'),
        visualKey: const ValueKey('permission-mode-visual'),
        tooltip: '访问权限：$label',
        restFill: restFill,
        pressedFill: pressedFill,
        highContrastBorderColor: borderColor,
        onPressed: enabled ? () => onPressed(buttonContext) : null,
        child: SmartIcon(icon, size: 17, color: ink),
      ),
    );
  }
}

class _ComposerContextIndicator extends StatelessWidget {
  const _ComposerContextIndicator({
    required this.contextWindow,
    required this.remainingContext,
    required this.showRing,
  });

  final int? contextWindow;
  final int remainingContext;
  final bool showRing;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final highContrast = MediaQuery.highContrastOf(context);
    final hasWindow = contextWindow != null && contextWindow! > 0;
    final fraction = hasWindow
        ? (remainingContext / contextWindow!).clamp(0.0, 1.0)
        : null;
    final usedFraction = fraction == null ? 0.0 : 1 - fraction;
    final shortLabel = fraction == null
        ? _formatTokenCount(remainingContext)
        : '${(fraction * 100).round()}%';
    final fullLabel = hasWindow
        ? '上下文剩余 ${_formatTokenCount(remainingContext)} / ${_formatTokenCount(contextWindow!)}，$shortLabel'
        : '上下文剩余 ${_formatTokenCount(remainingContext)}';
    final lowRemaining = fraction != null && fraction <= 0.15;
    final readoutColor = lowRemaining ? palette.warning : palette.muted;
    final content = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (showRing) ...[
          SizedBox.square(
            dimension: 14.5,
            child: CircularProgressIndicator(
              value: usedFraction,
              strokeWidth: 2,
              strokeCap: StrokeCap.round,
              backgroundColor: palette.line,
              color: lowRemaining ? palette.warning : palette.inactive,
            ),
          ),
          const SizedBox(width: 5),
        ],
        RollingNumber(
          text: shortLabel,
          value: fraction ?? remainingContext,
          reserve: fraction == null ? null : '888%',
          style: TextStyle(
            color: readoutColor,
            fontSize: 11.5,
            fontWeight: FontWeight.w600,
            height: 1,
          ),
        ),
      ],
    );
    return Tooltip(
      message: fullLabel,
      child: Semantics(
        label: fullLabel,
        child: ExcludeSemantics(
          child: SizedBox(
            key: const ValueKey('composer-context-indicator'),
            height: AppSizes.touchTarget,
            child: Center(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: lowRemaining ? palette.statusWarnSoft : null,
                  borderRadius: BorderRadius.circular(AppRadii.pill),
                  border: lowRemaining && highContrast
                      ? Border.all(color: palette.warning, width: 1)
                      : null,
                ),
                child: Padding(
                  padding: lowRemaining
                      ? const EdgeInsets.symmetric(horizontal: 8, vertical: 6)
                      : const EdgeInsets.symmetric(horizontal: 2),
                  child: content,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

String _formatTokenCount(int tokens) {
  if (tokens >= 1000000) {
    final value = tokens / 1000000;
    return '${value.toStringAsFixed(value >= 10 ? 0 : 1)}M';
  }
  if (tokens >= 1000) return '${(tokens / 1000).round()}K';
  return '$tokens';
}

class PendingAttachmentStrip extends StatelessWidget {
  const PendingAttachmentStrip({
    super.key,
    required this.attachments,
    required this.uploading,
    required this.onRemove,
  });

  final List<AttachmentDraft> attachments;
  final bool uploading;
  final ValueChanged<AttachmentDraft> onRemove;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 68,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: attachments.length,
        separatorBuilder: (_, _) => const SizedBox(width: 8),
        itemBuilder: (context, index) {
          final attachment = attachments[index];
          return Container(
            key: ValueKey('pending-attachment-${attachment.path}'),
            width: 174,
            padding: const EdgeInsets.fromLTRB(7, 7, 2, 7),
            decoration: BoxDecoration(
              color: AppPalette.of(context).porcelainMuted,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                color: AppPalette.of(context).bubbleOutline,
                width: 0.5,
              ),
            ),
            child: Row(
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(9),
                  child: SizedBox.square(
                    dimension: 48,
                    child:
                        attachment.isImage && attachmentFileExists(attachment)
                        ? Image.file(
                            File(attachment.path),
                            fit: BoxFit.cover,
                            cacheWidth: 160,
                            semanticLabel: attachment.name,
                          )
                        : ColoredBox(
                            color: AppPalette.of(context).surface,
                            child: SmartIcon(
                              LucideIcons.file,
                              color: AppPalette.of(context).muted,
                              size: AppIconSizes.control,
                            ),
                          ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        attachment.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 12,
                          height: 1.2,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        uploading
                            ? '上传中'
                            : formatAttachmentSize(attachment.size),
                        style: TextStyle(
                          color: AppPalette.of(context).muted,
                          fontSize: 12,
                          height: 1.2,
                        ),
                      ),
                    ],
                  ),
                ),
                SizedBox.square(
                  dimension: 44,
                  child: IconButton(
                    onPressed: uploading ? null : () => onRemove(attachment),
                    icon: const SmartIcon(
                      LucideIcons.x,
                      size: AppIconSizes.control,
                    ),
                    tooltip: '移除 ${attachment.name}',
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

extension PermissionModePresentation on PermissionMode {
  String get label => switch (this) {
    PermissionMode.manual => '询问权限',
    PermissionMode.acceptEdits => '自动编辑',
    PermissionMode.auto => '自动判断',
    PermissionMode.dontAsk => '不询问',
    PermissionMode.plan => '规划模式',
    PermissionMode.bypassPermissions => '跳过权限',
  };

  String get description => switch (this) {
    PermissionMode.manual => '需要授权时在手机上确认',
    PermissionMode.acceptEdits => '自动允许文件编辑，其他操作仍询问',
    PermissionMode.auto => '交给 Claude Code 判断权限',
    PermissionMode.dontAsk => '未预先允许的操作直接拒绝',
    PermissionMode.plan => '只分析和规划，不执行修改',
    PermissionMode.bypassPermissions => '当前对话跳过全部权限检查',
  };

  IconData get icon => switch (this) {
    PermissionMode.manual => PhosphorIconsRegular.shieldCheck,
    PermissionMode.acceptEdits => PhosphorIconsRegular.pencilSimpleLine,
    PermissionMode.auto => PhosphorIconsRegular.shield,
    PermissionMode.dontAsk => PhosphorIconsRegular.prohibit,
    PermissionMode.plan => PhosphorIconsRegular.compass,
    PermissionMode.bypassPermissions => PhosphorIconsFill.shieldWarning,
  };
}

extension CodexSandboxModePresentation on CodexSandboxMode {
  IconData get icon => switch (this) {
    CodexSandboxMode.readOnly => PhosphorIconsRegular.eye,
    CodexSandboxMode.workspaceWrite => PhosphorIconsRegular.pencilSimpleLine,
    CodexSandboxMode.dangerFullAccess => PhosphorIconsFill.shieldWarning,
  };
}

Future<void> showPermissionModePicker(
  BuildContext context, {
  required PermissionMode selected,
  required bool allowBypassPermissions,
  required ValueChanged<PermissionMode> onSelected,
}) async {
  final mode = await showAppOptionPicker<PermissionMode>(
    context,
    lens: true,
    scrollContent: false,
    builder: (sheetContext) => ConversationOptionSheet<PermissionMode>(
      title: 'Claude Code 权限模式',
      detail: '当前对话',
      selected: selected,
      options: [
        for (final item in PermissionMode.values)
          ConversationPickerOption(
            value: item,
            id: 'permission-mode-${item.wireName}',
            title: item.label,
            description:
                item == PermissionMode.bypassPermissions &&
                    !allowBypassPermissions
                ? '电脑端尚未允许跳过权限检查'
                : item.description,
            separate: item == PermissionMode.bypassPermissions,
            enabled:
                item != PermissionMode.bypassPermissions ||
                allowBypassPermissions,
            danger: item == PermissionMode.bypassPermissions,
            plan: item == PermissionMode.plan,
            icon: item.icon,
            confirmation: item == PermissionMode.bypassPermissions &&
                    allowBypassPermissions
                ? const ConversationPickerConfirmation(
                    title: '跳过当前对话的全部权限检查',
                    description:
                        'Claude Code 将能直接修改文件和执行命令。此设置仅作用于当前对话，切换或新建对话后不会沿用。',
                    scope: '仅作用于当前对话',
                    action: '按住开启',
                  )
                : null,
          ),
      ],
    ),
  );

  if (mode == null || !context.mounted) return;
  onSelected(mode);
}

Future<void> showCodexSandboxModePicker(
  BuildContext context, {
  required CodexSandboxMode selected,
  List<CodexSandboxMode> modes = CodexSandboxMode.supportedModes,
  required ValueChanged<CodexSandboxMode> onSelected,
}) async {
  final mode = await showAppOptionPicker<CodexSandboxMode>(
    context,
    lens: true,
    scrollContent: false,
    builder: (sheetContext) => ConversationOptionSheet<CodexSandboxMode>(
      title: 'Codex 沙箱模式',
      detail: '当前对话',
      footer: 'Codex 执行时不会弹出权限审批',
      selected: selected,
      options: [
        for (final item in modes)
          ConversationPickerOption(
            value: item,
            id: 'codex-sandbox-${item.wireName}',
            title: item.label,
            description: item.description,
            separate: item == CodexSandboxMode.dangerFullAccess,
            danger: item == CodexSandboxMode.dangerFullAccess,
            plan: item == CodexSandboxMode.readOnly,
            icon: item.icon,
            confirmation: item == CodexSandboxMode.dangerFullAccess &&
                    item != selected
                ? const ConversationPickerConfirmation(
                    title: '当前对话使用完全访问',
                    description:
                        'Codex 将能访问工作区外的文件和命令。之后的消息沿用此模式，可随时在沙箱模式中切换。',
                    scope: '当前对话后续消息沿用',
                    action: '按住使用完全访问',
                  )
                : null,
          ),
      ],
    ),
  );

  if (mode == null || !context.mounted) return;
  onSelected(mode);
}

final _userBubbleEdgeNewlines = RegExp(
  r'^(?:[ \t]*\r?\n)+|(?:\r?\n[ \t]*)+$',
);
final _commandQueryWhitespace = RegExp(r'\s');

String? commandQuery(String text) {
  if (!text.startsWith('/')) return null;
  final query = text.substring(1);
  if (query.contains(_commandQueryWhitespace)) return null;
  return query.toLowerCase();
}

class _ValueListenableSelector<T, S> extends StatefulWidget {
  const _ValueListenableSelector({
    required this.valueListenable,
    required this.selector,
    required this.builder,
    this.child,
  });

  final ValueListenable<T> valueListenable;
  final S Function(T value) selector;
  final Widget Function(BuildContext context, S selected, Widget? child)
  builder;
  final Widget? child;

  @override
  State<_ValueListenableSelector<T, S>> createState() =>
      _ValueListenableSelectorState<T, S>();
}

class _ValueListenableSelectorState<T, S>
    extends State<_ValueListenableSelector<T, S>> {
  late S _selected = widget.selector(widget.valueListenable.value);

  @override
  void initState() {
    super.initState();
    widget.valueListenable.addListener(_handleChange);
  }

  @override
  void didUpdateWidget(covariant _ValueListenableSelector<T, S> oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.valueListenable != widget.valueListenable) {
      oldWidget.valueListenable.removeListener(_handleChange);
      _selected = widget.selector(widget.valueListenable.value);
      widget.valueListenable.addListener(_handleChange);
    } else {
      _selected = widget.selector(widget.valueListenable.value);
    }
  }

  void _handleChange() {
    final next = widget.selector(widget.valueListenable.value);
    if (next == _selected) return;
    setState(() => _selected = next);
  }

  @override
  void dispose() {
    widget.valueListenable.removeListener(_handleChange);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      widget.builder(context, _selected, widget.child);
}

List<String> filterCommands(List<String> commands, String query) {
  final prefixMatches = commands
      .where((command) => command.toLowerCase().startsWith(query))
      .toList();
  final containsMatches = commands.where((command) {
    final normalized = command.toLowerCase();
    return !normalized.startsWith(query) && normalized.contains(query);
  });
  return [...prefixMatches, ...containsMatches];
}

class CommandSuggestions extends StatelessWidget {
  const CommandSuggestions({
    super.key,
    required this.commands,
    this.commandEntries = const {},
    this.engine = SessionEngine.claude,
    required this.loading,
    this.query = '',
    this.failed = false,
    this.onRefresh,
    this.maxHeight = 328,
    required this.onSelected,
  });

  final List<String> commands;
  final Map<String, CommandCatalogEntry> commandEntries;
  final SessionEngine engine;
  final bool loading;
  final String query;
  final bool failed;
  final VoidCallback? onRefresh;
  final double maxHeight;
  final ValueChanged<String> onSelected;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final hasResults = commands.isNotEmpty;
    final groups = <CommandSource, List<String>>{};
    for (final source in CommandSource.values) {
      final items = commands.where((name) {
        return (commandEntries[name]?.source ?? CommandSource.unknown) == source;
      }).toList();
      if (items.isNotEmpty) groups[source] = items;
    }
    final statusTitle = loading
        ? '正在获取指令'
        : failed
        ? '指令获取失败，请刷新重试'
        : query.isEmpty
        ? '暂无可用指令'
        : '没有匹配的指令';
    final statusDetail = loading
        ? '正在同步当前会话的可用指令。'
        : failed
        ? '检查电脑端连接后重新获取。'
        : query.isEmpty
        ? '电脑端尚未提供指令，可以稍后刷新。'
        : '换个关键词，或删除 / 后的内容查看全部。';
    final statusColor = failed && !loading ? palette.danger : palette.muted;
    return ConstrainedBox(
      key: const ValueKey('command-suggestions'),
      constraints: BoxConstraints(maxHeight: maxHeight),
      child: ChatGlass(
        translucent: false,
        shape: const RoundedSuperellipseBorder(
          borderRadius: BorderRadius.all(Radius.circular(AppRadii.overlay)),
        ),
        child: Material(
          color: Colors.transparent,
          child: LayoutBuilder(
            builder: (context, constraints) => Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 2, 8, 2),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          '快捷指令',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: palette.ink,
                            fontSize: 17,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      Icon(
                        PhosphorIconsRegular.desktop,
                        size: 15,
                        color: palette.muted,
                      ),
                      const SizedBox(width: 5),
                      Text(
                        engine == SessionEngine.codex ? 'Codex' : 'Claude',
                        style: TextStyle(color: palette.muted, fontSize: 11.5),
                      ),
                      if (onRefresh != null)
                        IconButton(
                          tooltip: '刷新指令',
                          onPressed: loading ? null : onRefresh,
                          constraints: const BoxConstraints.tightFor(
                            width: AppSizes.touchTarget,
                            height: AppSizes.touchTarget,
                          ),
                          icon: Icon(
                            PhosphorIconsRegular.arrowsClockwise,
                            size: 20,
                            color: loading ? palette.inactive : palette.muted,
                          ),
                        )
                      else
                        const SizedBox(height: AppSizes.touchTarget, width: 12),
                    ],
                  ),
                ),
                Flexible(
                  child: CustomScrollView(
                    primary: false,
                    shrinkWrap: true,
                    slivers: [
                      if (!hasResults)
                        SliverToBoxAdapter(
                          child: Semantics(
                            liveRegion: true,
                            child: Padding(
                              padding: const EdgeInsets.all(AppSpacing.lg),
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  if (loading &&
                                      !MediaQuery.disableAnimationsOf(context))
                                    SizedBox.square(
                                      dimension: AppIconSizes.control,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 1.8,
                                        color: palette.muted,
                                        semanticsLabel: '正在获取指令',
                                      ),
                                    )
                                  else
                                    Icon(
                                      loading
                                          ? PhosphorIconsRegular.arrowsClockwise
                                          : failed
                                          ? PhosphorIconsRegular.wifiSlash
                                          : PhosphorIconsRegular
                                                .magnifyingGlass,
                                      size: AppIconSizes.control,
                                      color: statusColor,
                                    ),
                                  const SizedBox(width: AppSpacing.sm),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          statusTitle,
                                          style: TextStyle(
                                            color: statusColor,
                                            fontSize: 14,
                                            fontWeight: FontWeight.w600,
                                            height: 1.4,
                                          ),
                                        ),
                                        const SizedBox(height: AppSpacing.xxs),
                                        Text(
                                          statusDetail,
                                          style: TextStyle(
                                            color: palette.muted,
                                            fontSize: 12,
                                            height: 1.5,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        )
                      else
                        for (final group in groups.entries) ...[
                          SliverToBoxAdapter(
                            child: _groupHeader(
                              context,
                              group.key,
                              group.value.length,
                              separated: group.key != groups.keys.first,
                            ),
                          ),
                          SliverPadding(
                            padding: const EdgeInsets.symmetric(horizontal: 12),
                            sliver: SliverList.builder(
                              itemCount: group.value.length,
                              itemBuilder: (context, index) => _commandRow(
                                context,
                                group.value[index],
                                group.key,
                              ),
                            ),
                          ),
                        ],
                    ],
                  ),
                ),
                if (hasResults && constraints.maxHeight >= 160)
                  Container(
                    width: double.infinity,
                    decoration: BoxDecoration(
                      color: palette.surface,
                      border: Border(
                        top: BorderSide(
                          color: palette.line,
                          width: MediaQuery.highContrastOf(context) ? 1 : 0.5,
                        ),
                      ),
                    ),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 20,
                      vertical: 8,
                    ),
                    child: Semantics(
                      liveRegion: failed,
                      child: Text(
                        failed
                            ? '刷新失败，当前显示上次结果'
                            : loading
                            ? '正在刷新，当前列表仍可点选'
                            : '点选填入，发送后执行',
                        style: TextStyle(
                          color: failed ? palette.danger : palette.muted,
                          fontSize: 11,
                          height: 1.4,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _groupHeader(
    BuildContext context,
    CommandSource source,
    int count, {
    required bool separated,
  }) {
    final palette = AppPalette.of(context);
    final title = switch (source) {
      CommandSource.builtin => '内置工具',
      CommandSource.skill => 'Skills',
      CommandSource.unknown => '其他指令',
    };
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 20),
      constraints: const BoxConstraints(minHeight: 28),
      decoration: separated
          ? BoxDecoration(
              border: Border(top: BorderSide(color: palette.line, width: 0.5)),
            )
          : null,
      padding: EdgeInsets.only(top: separated ? 6 : 2, bottom: 2),
      child: Semantics(
        header: true,
        child: Row(
          children: [
            Icon(
              source == CommandSource.skill
                  ? PhosphorIconsRegular.puzzlePiece
                  : PhosphorIconsRegular.terminalWindow,
              size: 14,
              color: palette.muted,
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                title,
                style: TextStyle(
                  color: palette.muted,
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            Text(
              '$count ${query.isEmpty ? '项' : '个匹配'}',
              style: TextStyle(color: palette.muted, fontSize: 10),
            ),
          ],
        ),
      ),
    );
  }

  Widget _commandRow(
    BuildContext context,
    String command,
    CommandSource source,
  ) {
    final palette = AppPalette.of(context);
    final detail = commandEntries[command]?.description ?? '';
    final description = detail.isNotEmpty
        ? detail
        : switch (source) {
            CommandSource.builtin => '电脑端内置工具',
            CommandSource.skill => '扩展技能',
            CommandSource.unknown => '电脑端指令',
          };
    final icon = source == CommandSource.skill
        ? PhosphorIconsRegular.puzzlePiece
        : source == CommandSource.builtin && command == 'compact'
        ? PhosphorIconsRegular.arrowsInLineVertical
        : source == CommandSource.builtin && command == 'review'
        ? PhosphorIconsRegular.gitDiff
        : PhosphorIconsRegular.terminalWindow;
    final nameStyle = TextStyle(
      color: palette.ink,
      fontFamily: AppTypography.codeFontFamily,
      fontFamilyFallback: AppTypography.codeFontFamilyFallback,
      fontSize: 13,
      fontWeight: FontWeight.w500,
      height: 1.3,
    );
    return Tooltip(
      message: '/$command\n$description',
      excludeFromSemantics: true,
      child: Semantics(
        button: true,
        label: '填入 /$command，$description',
        onTap: () => onSelected(command),
        excludeSemantics: true,
        child: InkWell(
          key: ValueKey('command-option-$command'),
          borderRadius: BorderRadius.circular(10),
          canRequestFocus: false,
          onTap: () => onSelected(command),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: AppSizes.touchTarget),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
              child: Row(
                children: [
                  Container(
                    width: 32,
                    height: 32,
                    decoration: BoxDecoration(
                      color: palette.iconAccent.withValues(alpha: 0.08),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Icon(icon, size: 21, color: palette.iconAccent),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Text(
                              '/',
                              style: nameStyle.copyWith(
                                color: palette.iconAccent,
                              ),
                            ),
                            Flexible(
                              child: Text(
                                command,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: nameStyle,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 3),
                        Text(
                          description,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: palette.muted,
                            fontSize: 11,
                            height: 1.4,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  Icon(
                    PhosphorIconsRegular.arrowElbowDownLeft,
                    size: 17,
                    color: palette.muted,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class ScanFrame extends StatelessWidget {
  const ScanFrame({super.key, required this.child, this.compact = false});

  final Widget child;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: AppPalette.of(context).surfaceElevated,
        borderRadius: BorderRadius.circular(
          compact ? AppRadii.surface : AppRadii.header,
        ),
        border: Border.all(color: AppPalette.of(context).line),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(
          compact ? AppRadii.surface - 1 : AppRadii.header - 1,
        ),
        child: Stack(
          children: [
            Center(child: child),
            Positioned(
              top: compact ? 10 : 14,
              left: compact ? 10 : 14,
              child: Container(
                padding: EdgeInsets.symmetric(
                  horizontal: compact ? 8 : 10,
                  vertical: compact ? 4 : 6,
                ),
                decoration: BoxDecoration(
                  color: AppPalette.of(context).surfaceElevated,
                  borderRadius: BorderRadius.circular(AppRadii.compact),
                  border: Border.all(color: AppPalette.of(context).line),
                ),
                child: Text(
                  '对准二维码',
                  style: TextStyle(
                    color: AppPalette.of(context).muted,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
            Positioned(
              top: compact ? 12 : 18,
              right: compact ? 12 : 18,
              child: RotatedBox(
                quarterTurns: 1,
                child: ScanCorner(compact: compact),
              ),
            ),
            Positioned(
              bottom: compact ? 12 : 18,
              right: compact ? 12 : 18,
              child: RotatedBox(
                quarterTurns: 2,
                child: ScanCorner(compact: compact),
              ),
            ),
            Positioned(
              bottom: compact ? 12 : 18,
              left: compact ? 12 : 18,
              child: RotatedBox(
                quarterTurns: 3,
                child: ScanCorner(compact: compact),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class ScanCorner extends StatelessWidget {
  const ScanCorner({super.key, this.compact = false});

  final bool compact;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: compact ? 22 : 34,
      height: compact ? 22 : 34,
      child: DecoratedBox(
        decoration: BoxDecoration(
          border: Border(
            top: BorderSide(color: AppPalette.of(context).accent, width: 3),
            left: BorderSide(color: AppPalette.of(context).accent, width: 3),
          ),
        ),
      ),
    );
  }
}

class AppBackground extends StatelessWidget {
  const AppBackground({
    super.key,
    required this.child,
    this.customWallpaper = false,
  });

  final Widget child;
  final bool customWallpaper;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final wallpaper = WallpaperScope.maybeOf(context);
    final content = RepaintBoundary(
      child: _KeyboardResizeBody(child: BackdropGroup(child: child)),
    );
    return Scaffold(
      resizeToAvoidBottomInset: false,
      backgroundColor: palette.paper,
      body: wallpaper != null
          ? WallpaperBackground(
              wallpaper: customWallpaper ? wallpaper.value : null,
              store: wallpaper.store,
              child: content,
            )
          : ChatBackdrop(
              key: const ValueKey('chat-background-layer'),
              child: content,
            ),
    );
  }
}

class _KeyboardResizeBody extends StatelessWidget {
  const _KeyboardResizeBody({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final bottomInset = media.viewInsets.bottom;
    final stableViewInsets = EdgeInsets.fromLTRB(
      media.viewInsets.left > 0 ? 1 : 0,
      media.viewInsets.top > 0 ? 1 : 0,
      media.viewInsets.right > 0 ? 1 : 0,
      bottomInset > 0 ? 1 : 0,
    );
    return Padding(
      padding: EdgeInsets.only(bottom: bottomInset),
      child: MediaQuery(
        // Descendants only need keyboard visibility. Keeping the animated
        // height here would rebuild the full transcript on every IME frame.
        data: media.copyWith(viewInsets: stableViewInsets),
        child: child,
      ),
    );
  }
}

Future<T?> showAppOptionPicker<T>(
  BuildContext context, {
  bool requestFocus = true,
  bool scrollContent = true,
  bool lens = false,
  required Widget Function(BuildContext sheetContext) builder,
}) {
  if (lens) {
    return showConversationLensPicker<T>(
      context,
      requestFocus: requestFocus,
      builder: (sheetContext) => AppSheetSurface(
        lens: true,
        radius: AppRadii.pickerTray,
        padding: const EdgeInsets.symmetric(
          horizontal: AppRadii.pickerTrayInset,
          vertical: AppRadii.pickerTrayInset,
        ),
        child: builder(sheetContext),
      ),
    );
  }
  return showModalBottomSheet<T>(
    context: context,
    sheetAnimationStyle: appOverlayAnimationStyle(context),
    backgroundColor: Colors.transparent,
    barrierColor: Colors.transparent,
    isScrollControlled: true,
    showDragHandle: false,
    enableDrag: false,
    requestFocus: requestFocus,
    builder: (sheetContext) {
      // Option rows plus the header can outgrow short screens; keep the
      // sheet within bounds and scroll instead of clipping trailing rows.
      final media = MediaQuery.of(sheetContext);
      final available = media.size.height - media.padding.vertical - 120;
      return appModalSheetScaffold(
        SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: available,
                maxWidth: adaptiveSheetMaxWidth(sheetContext, wideWidth: 560),
              ),
              child: AppSheetSurface(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                child: scrollContent
                    ? SingleChildScrollView(child: builder(sheetContext))
                    : builder(sheetContext),
              ),
            ),
          ),
        ),
        barrierColor: AppPalette.of(sheetContext).scrim,
        onBarrierTap: () => Navigator.pop(sheetContext),
      );
    },
  );
}

/// 对话框与选择弹层共用外框，长内容可滚动。
class AppDialog extends StatelessWidget {
  const AppDialog({
    super.key,
    required this.title,
    this.content,
    this.actions = const [],
  });

  final Widget title;
  final Widget? content;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return Dialog(
      backgroundColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      insetPadding: const EdgeInsets.symmetric(horizontal: 32, vertical: 24),
      child: ChatGlass(
        translucent: false,
        shape: const RoundedSuperellipseBorder(
          borderRadius: BorderRadius.all(Radius.circular(AppRadii.overlay)),
        ),
        child: Container(
          constraints: const BoxConstraints(maxWidth: 560),
          padding: const EdgeInsets.fromLTRB(20, 20, 20, 14),
          // Scrollable so long copy and large text never overflow a short screen;
          // AlertDialog did this for us before the shadow change.
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Semantics(
                  header: true,
                  child: DefaultTextStyle.merge(
                    style: TextStyle(
                      color: palette.ink,
                      fontSize: 20,
                      fontWeight: FontWeight.w700,
                      height: 1.3,
                    ),
                    child: title,
                  ),
                ),
                if (content != null) ...[
                  const SizedBox(height: 12),
                  DefaultTextStyle.merge(
                    style: TextStyle(
                      color: palette.muted,
                      fontSize: 14,
                      height: 1.45,
                    ),
                    child: content!,
                  ),
                ],
                if (actions.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  // OverflowBar stacks the buttons vertically when large text
                  // makes them wider than the dialog, instead of clipping.
                  OverflowBar(
                    alignment: MainAxisAlignment.end,
                    spacing: 8,
                    overflowSpacing: 8,
                    children: actions,
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class AppSheetSurface extends StatelessWidget {
  const AppSheetSurface({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(16),
    this.radius = AppRadii.overlay,
    this.borderRadius,
    this.lens = false,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final double radius;
  final BorderRadius? borderRadius;
  final bool lens;

  @override
  Widget build(BuildContext context) {
    final effectiveBorderRadius = borderRadius ?? BorderRadius.circular(radius);
    return ChatGlass(
      translucent: lens,
      fillOpacity: lens ? AppPalette.pickerGlassOpacity : null,
      material: lens
          ? ChatGlassMaterial.staticClearRim
          : ChatGlassMaterial.frosted,
      shape: RoundedSuperellipseBorder(borderRadius: effectiveBorderRadius),
      child: Material(
        type: MaterialType.transparency,
        child: Padding(
          padding: padding,
          child: SizedBox(width: double.infinity, child: child),
        ),
      ),
    );
  }
}

class ScreenTitle extends StatelessWidget {
  const ScreenTitle({super.key, required this.title, required this.subtitle});

  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: const TextStyle(fontSize: 28, fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 8),
        Text(
          subtitle,
          style: TextStyle(fontSize: 15, color: AppPalette.of(context).muted),
        ),
      ],
    );
  }
}

class StatusLabel extends StatelessWidget {
  const StatusLabel({
    super.key,
    required this.icon,
    required this.label,
    required this.color,
  });

  final IconData icon;
  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        SmartIcon(icon, size: AppIconSizes.inline, color: color),
        const SizedBox(width: 5),
        Text(
          label,
          style: TextStyle(
            color: color,
            fontSize: 12,
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    );
  }
}

class ActionButton extends StatelessWidget {
  const ActionButton({
    super.key,
    required this.label,
    required this.icon,
    required this.onPressed,
  });

  final String label;
  final IconData icon;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    return SignalPressEffect(
      enabled: onPressed != null,
      scaleOnPress: false,
      child: FilledButton.icon(
        onPressed: onPressed,
        icon: SmartIcon(icon),
        label: Text(label),
        style: FilledButton.styleFrom(
          backgroundColor: AppPalette.of(context).accent,
          foregroundColor: AppPalette.of(context).onCta,
          minimumSize: const Size.fromHeight(48),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppRadii.control),
          ),
        ),
      ),
    );
  }
}

class PromptChip extends StatelessWidget {
  const PromptChip({
    super.key,
    required this.label,
    required this.onTap,
    this.icon,
    this.caption,
  });

  final String label;
  final VoidCallback onTap;
  final IconData? icon;
  final String? caption;

  @override
  Widget build(BuildContext context) {
    final borderRadius = BorderRadius.circular(AppRadii.surface);
    return SignalPressEffect(
      builder: (context, pressed, child) => SignalAnimatedSurface(
        duration: appPressAnimationDuration(context, pressed),
        decoration: AppLiquidGlass.thin(
          context: context,
          borderRadius: borderRadius,
          pressed: pressed,
        ),
        child: child,
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          borderRadius: borderRadius,
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    if (icon != null)
                      SmartIcon(
                        icon,
                        size: AppIconSizes.control,
                        color: AppPalette.of(context).accentStrong,
                      ),
                    const Spacer(),
                    SmartIcon(
                      LucideIcons.arrowUpRight,
                      size: AppIconSizes.control,
                      color: AppPalette.of(context).inactive,
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Text(
                  label,
                  style: TextStyle(
                    color: AppPalette.of(context).ink,
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.1,
                  ),
                ),
                if (caption != null) ...[
                  const SizedBox(height: 3),
                  Text(
                    caption!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: AppPalette.of(context).muted,
                      fontSize: 12,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class MonoText extends StatelessWidget {
  const MonoText(this.text, {super.key, this.style});

  final String text;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) {
    final base = TextStyle(
      color: AppPalette.of(context).muted,
      fontFamily: AppTypography.codeFontFamily,
      fontFamilyFallback: AppTypography.codeFontFamilyFallback,
      fontSize: 13,
      height: 1.35,
    );
    return Text(
      text,
      overflow: TextOverflow.ellipsis,
      maxLines: 3,
      style: style == null ? base : base.merge(style),
    );
  }
}

Future<String?> promptSessionTitle(
  BuildContext context, {
  required String initial,
}) {
  final controller = TextEditingController(text: initial);
  return showDialog<String>(
    context: context,
    animationStyle: appOverlayAnimationStyle(context),
    builder: (dialogContext) => AppDialog(
      title: const Text('重命名会话'),
      content: TextField(
        key: const ValueKey('rename-session-field'),
        controller: controller,
        autofocus: true,
        maxLength: 48,
        decoration: const InputDecoration(hintText: '会话标题'),
        onSubmitted: (value) => Navigator.pop(dialogContext, value.trim()),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialogContext),
          child: const Text('取消'),
        ),
        FilledButton(
          key: const ValueKey('rename-session-confirm'),
          onPressed: () => Navigator.pop(dialogContext, controller.text.trim()),
          child: const Text('保存'),
        ),
      ],
    ),
  ).whenComplete(controller.dispose);
}

Future<bool?> confirmSessionDelete(
  BuildContext context,
  String title, {
  bool lastSession = false,
}) {
  return showDialog<bool>(
    context: context,
    animationStyle: appOverlayAnimationStyle(context),
    builder: (dialogContext) => AppDialog(
      title: const Text('删除会话？'),
      content: Text(
        '将永久删除 CC Remote 中「$title」的消息记录与附件，无法恢复。电脑上原生客户端的历史记录会保留。'
        '${lastSession ? '\n\n这是项目中最后一个未归档会话，删除后会自动创建一个同引擎的空白会话。' : ''}',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialogContext, false),
          child: const Text('取消'),
        ),
        FilledButton(
          key: const ValueKey('delete-session-confirm'),
          onPressed: () => Navigator.pop(dialogContext, true),
          child: const Text('删除'),
        ),
      ],
    ),
  );
}

class UnauthorizedSession implements Exception {
  const UnauthorizedSession();
}

class TokenStore {
  TokenStore({FlutterSecureStorage? storage})
    : storage = storage ?? const FlutterSecureStorage();

  static const key = 'cc_remote_session';
  final FlutterSecureStorage storage;

  Future<SavedSession?> load() async {
    final raw = await storage.read(key: key);
    if (raw == null) return null;
    try {
      return SavedSession.fromJson(jsonDecode(raw) as Map<String, dynamic>);
    } catch (_) {
      await clear();
      return null;
    }
  }

  Future<void> save(SavedSession session) {
    return storage.write(key: key, value: jsonEncode(session.toJson()));
  }

  Future<void> clear() {
    return storage.delete(key: key);
  }
}

String _encodeTranscriptSnapshot(TranscriptSnapshot snapshot) =>
    jsonEncode(snapshot.toJson());

class TranscriptStore {
  TranscriptStore({FlutterSecureStorage? storage})
    : storage = storage ?? const FlutterSecureStorage();

  static const key = 'cc_remote_transcript';
  final FlutterSecureStorage storage;
  Future<void> _lastWrite = Future<void>.value();
  TranscriptSnapshot? _pendingSnapshot;
  bool _snapshotWriteQueued = false;
  int _generation = 0;

  Future<TranscriptSnapshot?> load() async {
    final raw = await storage.read(key: key);
    if (raw == null) return null;
    try {
      return TranscriptSnapshot.fromJson(
        jsonDecode(raw) as Map<String, dynamic>,
      );
    } catch (_) {
      await clear();
      return null;
    }
  }

  Future<void> save(TranscriptSnapshot snapshot) {
    _pendingSnapshot = snapshot;
    if (_snapshotWriteQueued) return _lastWrite;
    _snapshotWriteQueued = true;
    final generation = _generation;
    return _queueWrite(() async {
      if (generation != _generation) return;
      final latest = _pendingSnapshot;
      _pendingSnapshot = null;
      _snapshotWriteQueued = false;
      if (latest != null) {
        var characters = 0;
        var large = latest.messages.length >= 200;
        for (final message in latest.messages) {
          if (large) break;
          characters +=
              message.text.length + (message.activityDetail?.length ?? 0);
          large = characters >= 64000;
        }
        final raw = large
            ? await compute(
                _encodeTranscriptSnapshot,
                latest,
                debugLabel: 'transcript encoding',
              )
            : _encodeTranscriptSnapshot(latest);
        if (generation != _generation) return;
        await storage.write(key: key, value: raw);
      }
    });
  }

  Future<void> clear() {
    _generation++;
    _pendingSnapshot = null;
    _snapshotWriteQueued = false;
    return _queueWrite(() => storage.delete(key: key));
  }

  Future<void> _queueWrite(Future<void> Function() write) {
    final previous = _lastWrite;
    _lastWrite = () async {
      try {
        await previous;
      } catch (_) {}
      await write();
    }();
    return _lastWrite;
  }
}

String errorText(Object err) {
  if (err is FormatException) return '这不是 CC Remote 配对二维码';
  if (err is TimeoutException) return '连接超时，请检查电脑端和隧道';
  if (err is StateError) {
    if (err.message == 'pairing_code_locked') {
      return '配对码已锁定，请在电脑刷新后重试';
    }
    if (err.message == 'device_limit') {
      return '已达到设备数量上限，请先撤销不再使用的设备';
    }
    if (err.message == 'invalid_pairing_code') {
      return '配对凭据错误、已过期或已使用，请检查或在电脑刷新';
    }
  }
  return '配对失败，请检查服务地址和网络，或在电脑刷新后重试';
}

bool isBlankAssistantMessage(TranscriptMessage message) {
  return message.role == MessageRole.assistant &&
      message.text.trim().isEmpty &&
      message.attachments.isEmpty;
}

bool hasAssistantReplyAfterLastUser(List<TranscriptMessage> messages) {
  final lastUser = messages.lastIndexWhere(
    (message) => message.role == MessageRole.user,
  );
  if (lastUser < 0) return true;
  return messages
      .skip(lastUser + 1)
      .any(
        (message) =>
            message.role == MessageRole.assistant &&
            (message.text.trim().isNotEmpty || message.attachments.isNotEmpty),
      );
}

void beginPrompt(
  List<TranscriptMessage> messages,
  String text, {
  List<RemoteAttachment> attachments = const [],
}) {
  messages.add(TranscriptMessage.user(text, attachments: attachments));
  mergeRemoteActivity(
    messages,
    const RemoteActivity(
      id: 'thinking',
      kind: ActivityKind.thinking,
      state: ActivityState.running,
    ),
  );
}

void mergeRemoteActivity(
  List<TranscriptMessage> messages,
  RemoteActivity activity,
) {
  if (activity.kind == ActivityKind.summary) return;

  final start =
      messages.lastIndexWhere((message) => message.role == MessageRole.user) +
      1;

  if (activity.kind == ActivityKind.tool &&
      activity.state == ActivityState.running) {
    finishRunningActivities(
      messages,
      ActivityState.done,
      start: start,
      kind: ActivityKind.thinking,
    );
  }
  var existingIndex = -1;
  for (var index = messages.length - 1; index >= start; index--) {
    if (messages[index].activityId == activity.id) {
      existingIndex = index;
      break;
    }
  }

  final existing = existingIndex >= 0 ? messages[existingIndex] : null;
  final toolName = activity.toolName ?? existing?.activityTool;
  final detail = activity.detail ?? existing?.activityDetail;
  final durationMs = activity.durationMs ?? existing?.activityDurationMs;

  final next = TranscriptMessage.activity(
    activityLabel(activity.kind, toolName, activity.state),
    id: activity.id,
    kind: activity.kind,
    state: activity.state,
    tool: toolName,
    detail: detail,
    durationMs: durationMs,
  );
  if (existingIndex >= 0) {
    messages[existingIndex] = next;
  } else {
    messages.add(next);
  }
}

void removeCurrentTurnActivities(List<TranscriptMessage> messages) {
  final start =
      messages.lastIndexWhere((message) => message.role == MessageRole.user) +
      1;
  finishRunningActivities(messages, ActivityState.done, start: start);
}

void finishRunningActivities(
  List<TranscriptMessage> messages,
  ActivityState state, {
  int start = 0,
  ActivityKind? kind,
  int? durationMs,
}) {
  for (var index = start; index < messages.length; index++) {
    final message = messages[index];
    if (message.activityState != ActivityState.running ||
        (kind != null && message.activityKind != kind)) {
      continue;
    }
    messages[index] = TranscriptMessage.activity(
      activityLabel(message.activityKind!, message.activityTool, state),
      id: message.activityId!,
      kind: message.activityKind!,
      state: state,
      tool: message.activityTool,
      detail: message.activityDetail,
      durationMs: durationMs ?? message.activityDurationMs,
    );
  }
}

String activityLabel(ActivityKind kind, String? toolName, ActivityState state) {
  if (kind == ActivityKind.thinking) {
    return switch (state) {
      ActivityState.running => '正在思考',
      ActivityState.done => '思考完成',
      ActivityState.error => '思考失败',
      ActivityState.stopped => '已停止思考',
    };
  }
  if (kind == ActivityKind.summary) {
    return state == ActivityState.error ? '任务未完成' : '任务完成';
  }

  final action = switch (toolName) {
    'Read' => '读取文件',
    'Edit' => '修改文件',
    'Write' => '写入文件',
    'FileChange' => '变更文件',
    'Bash' => '运行命令',
    'Grep' => '搜索内容',
    'Glob' => '查找文件',
    'Task' => '执行子任务',
    'WebSearch' => '搜索网页',
    'WebFetch' => '读取网页',
    'Skill' => '调用技能',
    final String name when name.isNotEmpty => '调用 $name',
    _ => '调用工具',
  };
  return switch (state) {
    ActivityState.running => '正在$action',
    ActivityState.done => '已$action',
    ActivityState.error => '$action失败',
    ActivityState.stopped => '已停止$action',
  };
}
