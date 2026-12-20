import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:cc_remote/model_preference.dart';

void main() {
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  test(
    'Codex model preference ignores obsolete settings and can be cleared',
    () async {
      FlutterSecureStorage.setMockInitialValues({
        'cc_remote_model_preference': 'legacy',
      });
      final codex = CodexModelPreferenceStore();
      expect(await codex.load(), isNull);
      await codex.save('gpt-test-codex');
      expect(await codex.load(), 'gpt-test-codex');
      await codex.save(null);
      expect(await codex.load(), isNull);
    },
  );

  test('Codex model preference preserves provider-qualified IDs', () async {
    final store = CodexModelPreferenceStore();
    await store.save('workbuddy-ai/deepseek-v4.1-flash');
    expect(await store.load(), 'workbuddy-ai/deepseek-v4.1-flash');
  });

  test('invalid stored Codex model follows the computer', () async {
    FlutterSecureStorage.setMockInitialValues({
      CodexModelPreferenceStore.key: 'invalid model\n--flag',
    });
    expect(await CodexModelPreferenceStore().load(), isNull);
  });
}
