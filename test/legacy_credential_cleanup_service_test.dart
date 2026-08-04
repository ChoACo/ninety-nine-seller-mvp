import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ninety_nine_seller_mvp/services/legacy_credential_cleanup_service.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory tempDir;
  late String configDir;
  late Map<String, String?> environment;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('legacy_cleanup_test');
    configDir = p.join(tempDir.path, 'config');
    Directory(configDir).createSync(recursive: true);
    environment = <String, String?>{};
  });

  tearDown(() {
    try {
      tempDir.deleteSync(recursive: true);
    } on Object {
      // best-effort cleanup
    }
  });

  DefaultLegacyCredentialCleaner cleaner({
    List<String> removed = const <String>[],
    EnvironmentVariableRemover? remover,
  }) {
    return DefaultLegacyCredentialCleaner(
      configDirectory: configDir,
      environment: environment,
      removeEnvironmentVariables: remover ??
          (names) async {
            removed.addAll(names);
            return List<String>.from(names);
          },
    );
  }

  test('detects legacy local files and environment variables', () async {
    for (final name in DefaultLegacyCredentialCleaner.localFileNames) {
      File(p.join(configDir, name)).writeAsStringSync('ciphertext');
    }
    environment['OPENAI_API_KEY'] = 'sk-proj-legacy-value';
    environment['GEMINI_API_KEY'] = 'AIza-legacy-value';

    final snapshot = await cleaner().snapshot();

    expect(snapshot.localFiles, DefaultLegacyCredentialCleaner.localFileNames);
    expect(
      snapshot.environmentNames,
      containsAll(<String>['OPENAI_API_KEY', 'GEMINI_API_KEY']),
    );
    expect(snapshot.count, 6);
  });

  test('ignores empty environment values and files that do not exist',
      () async {
    environment['OPENAI_API_KEY'] = '   ';

    final snapshot = await cleaner().snapshot();

    expect(snapshot.isEmpty, isTrue);
    expect(snapshot.count, 0);
  });

  test('never targets the current OpenRouter key file', () {
    expect(
      DefaultLegacyCredentialCleaner.localFileNames,
      isNot(contains('openrouter_key.dpapi')),
    );
    expect(
      DefaultLegacyCredentialCleaner.localFileNames,
      isNot(contains('openrouter_key.dpapi.metadata.json')),
    );
  });

  test('deleteAll removes local files and reports the removed names', () async {
    for (final name in <String>[
      'google_ai_key.dpapi',
      'openai_key.dpapi',
    ]) {
      File(p.join(configDir, name)).writeAsStringSync('ciphertext');
    }

    final result = await cleaner().deleteAll();

    expect(result.deletedLocalFiles, containsAll(<String>[
      'google_ai_key.dpapi',
      'openai_key.dpapi',
    ]));
    expect(
      File(p.join(configDir, 'google_ai_key.dpapi')).existsSync(),
      isFalse,
    );
    expect(File(p.join(configDir, 'openai_key.dpapi')).existsSync(), isFalse);
  });

  test('deleteAll clears environment variables and refreshes the snapshot',
      () async {
    environment['OPENAI_API_KEY'] = 'sk-proj-legacy-value';
    final removed = <String>[];
    final c = cleaner(removed: removed);

    final result = await c.deleteAll();
    final after = await c.snapshot();

    expect(removed, <String>['OPENAI_API_KEY']);
    expect(result.deletedEnvironmentNames, <String>['OPENAI_API_KEY']);
    expect(after.isEmpty, isTrue);
  });

  test('an environment remover failure surfaces as an error', () async {
    environment['OPENAI_API_KEY'] = 'sk-proj-legacy-value';
    final c = cleaner(
      remover: (_) async =>
          throw const LegacyCredentialCleanupException('env 삭제 실패'),
    );

    final result = await c.deleteAll();

    expect(result.errors, isNotEmpty);
    expect(result.deletedEnvironmentNames, isEmpty);
  });
}
