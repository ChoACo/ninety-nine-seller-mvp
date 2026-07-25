import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ninety_nine_seller_mvp/services/openai_credential_store.dart';

void main() {
  test('accepts current OpenAI API key shapes without exposing the value', () {
    expect(
      validateOpenAiApiKey(
        'sk-proj-local-test-abcdefghijklmnopqrstuvwxyz_123456',
      ),
      startsWith('sk-proj-'),
    );
    expect(
      () => validateOpenAiApiKey('not-a-key'),
      throwsA(isA<OpenAiCredentialException>()),
    );
  });

  test(
    'Windows DPAPI store round-trips and deletes a per-user credential',
    () async {
      if (!Platform.isWindows) return;
      final directory = await Directory.systemTemp.createTemp(
        'ninety_nine_credential_test_',
      );
      final store = WindowsDpapiOpenAiCredentialStore(
        credentialPath: '${directory.path}\\openai_key.dpapi',
      );
      const apiKey = 'sk-local-test-abcdefghijklmnopqrstuvwxyz123456';
      try {
        expect(await store.isConfigured(), isFalse);
        await store.write(apiKey);
        expect(await store.isConfigured(), isTrue);
        expect(await store.read(), apiKey);

        final ciphertext = await File(store.credentialPath).readAsString();
        expect(ciphertext, isNot(contains(apiKey)));

        await store.delete();
        expect(await store.isConfigured(), isFalse);
        expect(await store.read(), isNull);
      } finally {
        if (await directory.exists()) {
          await directory.delete(recursive: true);
        }
      }
    },
  );
}
