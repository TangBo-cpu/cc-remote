import 'package:flutter_secure_storage/flutter_secure_storage.dart';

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
