import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'data/remote_models.dart';

enum ClaudeModelPreference {
  followComputer(null, '跟随电脑配置'),
  fable('fable', 'Fable 5.2'),
  opus('opus', 'Opus 5.5'),
  sonnet('sonnet', 'Sonnet 5.5'),
  haiku('haiku', 'Haiku 5.5');

  const ClaudeModelPreference(this.wireName, this.label);

  final String? wireName;
  final String label;

  static ClaudeModelPreference fromWireName(String? value) {
    return values.firstWhere(
      (preference) => preference.wireName == value,
      orElse: () => followComputer,
    );
  }
}

class ClaudeModelPreferenceStore {
  ClaudeModelPreferenceStore({FlutterSecureStorage? storage})
    : storage = storage ?? const FlutterSecureStorage();

  static const key = 'cc_remote_model_preference';
  final FlutterSecureStorage storage;

  Future<ClaudeModelPreference> load() async {
    try {
      return ClaudeModelPreference.fromWireName(await storage.read(key: key));
    } catch (_) {
      return ClaudeModelPreference.followComputer;
    }
  }

  Future<void> save(ClaudeModelPreference preference) {
    final value = preference.wireName;
    if (value == null) return storage.delete(key: key);
    return storage.write(key: key, value: value);
  }
}

String modelPreferenceDescription(
  ClaudeModelPreference preference,
  String? currentModel,
) {
  if (preference != ClaudeModelPreference.followComputer) {
    return '后续消息使用 ${preference.label}';
  }
  final current = currentModel?.trim();
  return current == null || current.isEmpty
      ? '使用电脑端默认模型'
      : '当前：${formatModelName(current)}';
}

String modelPreferenceOptionDescription(
  ClaudeModelPreference preference, {
  String? currentModel,
}) {
  return switch (preference) {
    ClaudeModelPreference.followComputer =>
      currentModel?.trim().isNotEmpty == true
          ? '${modelPreferenceDescription(preference, currentModel)} · 使用电脑端默认配置'
          : '使用电脑端默认配置',
    ClaudeModelPreference.fable => 'Mythos 级旗舰，适合深度推理和超长程任务',
    ClaudeModelPreference.opus => '适合复杂架构推理、大型重构和重度编码',
    ClaudeModelPreference.sonnet => '兼顾速度与智能，适合日常开发',
    ClaudeModelPreference.haiku => '响应快、延迟低，适合常规处理',
  };
}

enum CodexSpeedPreference {
  followComputer(null, '跟随电脑'),
  standard('default', '标准'),
  fast('priority', 'Fast');

  const CodexSpeedPreference(this.wireName, this.label);

  final String? wireName;
  final String label;
}

class CodexModelPreferenceStore {
  CodexModelPreferenceStore({FlutterSecureStorage? storage})
    : storage = storage ?? const FlutterSecureStorage();

  static const key = 'cc_remote_codex_model_preference';
  static const speedKey = 'cc_remote_codex_speed_preference';
  final FlutterSecureStorage storage;

  Future<String?> load() async {
    try {
      return normalizeCodexModel(await storage.read(key: key));
    } catch (_) {
      return null;
    }
  }

  Future<void> save(String? model) {
    final value = normalizeCodexModel(model);
    if (value == null) return storage.delete(key: key);
    return storage.write(key: key, value: value);
  }

  Future<CodexSpeedPreference> loadSpeed() async {
    try {
      final value = await storage.read(key: speedKey);
      return CodexSpeedPreference.values.firstWhere(
        (speed) => speed.wireName == value,
        orElse: () => CodexSpeedPreference.followComputer,
      );
    } catch (_) {
      return CodexSpeedPreference.followComputer;
    }
  }

  Future<void> saveSpeed(CodexSpeedPreference speed) {
    final value = speed.wireName;
    if (value == null) return storage.delete(key: speedKey);
    return storage.write(key: speedKey, value: value);
  }
}

String? normalizeCodexModel(String? value) {
  final model = value?.trim();
  if (model == null ||
      !RegExp(r'^[A-Za-z0-9][A-Za-z0-9._/-]{0,127}$').hasMatch(model)) {
    return null;
  }
  return model;
}
