import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ninety_nine_seller_mvp/services/openai_credential_store.dart';

void main() {
  test('redaction removes OpenAI and Google credential shapes', () {
    const openAi = 'sk-local-test-private-abcdefghijklmnopqrstuvwxyz';
    const google = 'AIzaPrivateGoogleCredential1234567890';
    final safe = redactSensitiveText(
      r'keys='
      '$openAi and $google '
      r'C:\private\photo.jpg '
      'data:image/jpeg;base64,QUJDREVGRw==',
    );
    expect(safe, isNot(contains(openAi)));
    expect(safe, isNot(contains(google)));
    expect(safe, isNot(contains(r'C:\private\photo.jpg')));
    expect(safe, isNot(contains('QUJDREVGRw==')));
  });

  test('accepts current Google AI key variants as opaque credentials', () {
    const authKey = 'AQ.test-current-google-auth-key_1234567890';
    expect(validateGoogleAiApiKey(authKey), authKey);
    expect(validateGoogleAiApiKey('GEMINI_API_KEY="$authKey"'), authKey);
    expect(
      () => validateGoogleAiApiKey('YOUR_API_KEY'),
      throwsA(isA<OpenAiCredentialException>()),
    );
  });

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
      const replacementKey =
          'sk-local-test-replacement-abcdefghijklmnopqrstuvwxyz123456';
      try {
        expect(await store.isConfigured(), isFalse);
        await store.write(apiKey);
        expect(await store.isConfigured(), isTrue);
        expect(await store.read(), apiKey);
        final metadata = await store.metadata();
        expect(metadata.configured, isTrue);
        expect(metadata.changedAt, isNotNull);

        await store.write(replacementKey);
        expect(await store.read(), replacementKey);

        await File(store.metadataPath).writeAsString(
          '{"lastFour":"3456","changedAt":"2026-07-26T00:00:00Z"}',
        );
        await store.recordConnectionResult(
          succeeded: true,
          message: 'OpenAI API 연결 성공',
        );
        final connected = await store.metadata();
        expect(connected.connectionSucceeded, isTrue);
        expect(connected.connectionMessage, 'OpenAI API 연결 성공');

        final ciphertext = await File(store.credentialPath).readAsString();
        expect(ciphertext, isNot(contains(apiKey)));
        expect(ciphertext, isNot(contains(replacementKey)));
        final metadataText = await File(store.metadataPath).readAsString();
        expect(metadataText, isNot(contains(apiKey)));
        expect(metadataText, isNot(contains(replacementKey)));
        expect(metadataText, isNot(contains('lastFour')));

        await store.delete();
        expect(await store.isConfigured(), isFalse);
        expect(await store.read(), isNull);
        expect(await File(store.metadataPath).exists(), isFalse);
      } finally {
        if (await directory.exists()) {
          await directory.delete(recursive: true);
        }
      }
    },
  );
}
