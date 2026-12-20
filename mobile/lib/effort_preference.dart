import 'package:flutter_secure_storage/flutter_secure_storage.dart';

enum CodexEffortPreference {
  automatic('auto', '自动'),
  low('low', '低'),
  medium('medium', '中'),
  high('high', '高'),
  xhigh('xhigh', '超高');

  const CodexEffortPreference(this.wireName, this.label);

  final String wireName;
  final String label;

  static CodexEffortPreference fromWireName(String? value) {
    return values.firstWhere(
      (preference) => preference.wireName == value,
      orElse: () => automatic,
    );
  }
}

class CodexEffortPreferenceStore {
  CodexEffortPreferenceStore({FlutterSecureStorage? storage})
    : storage = storage ?? const FlutterSecureStorage();

  static const key = 'cc_remote_effort_preference';
  final FlutterSecureStorage storage;

  Future<CodexEffortPreference> load() async {
    try {
      return CodexEffortPreference.fromWireName(await storage.read(key: key));
    } catch (_) {
      return CodexEffortPreference.automatic;
    }
  }

  Future<void> save(CodexEffortPreference preference) {
    if (preference == CodexEffortPreference.automatic) {
      return storage.delete(key: key);
    }
    return storage.write(key: key, value: preference.wireName);
  }
}

String effortPreferenceDescription(CodexEffortPreference preference) {
  return switch (preference) {
    CodexEffortPreference.automatic => '使用当前模型与 Codex 的默认强度',
    CodexEffortPreference.low => '适合短小、明确、重视响应速度的任务',
    CodexEffortPreference.medium => '降低耗时与用量，适合日常轻量任务',
    CodexEffortPreference.high => '能力与速度均衡，也是多数模型的默认档',
    CodexEffortPreference.xhigh => '更深入推理，适合复杂编码与高自主任务',
  };
}
