import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  group('signed release pipeline contract', () {
    test(
      'repository has one PowerShell release entry and no batch launchers',
      () {
        expect(File('release.ps1').existsSync(), isTrue);
        final batchFiles = Directory.current
            .listSync()
            .whereType<File>()
            .where((file) => file.path.toLowerCase().endsWith('.bat'))
            .toList();
        expect(batchFiles, isEmpty);
      },
    );

    test('Inno Setup signs both setup and uninstaller in signed builds', () {
      final installer = File('windows_installer.iss').readAsStringSync();
      expect(installer, contains('SignTool={#MySignTool}'));
      expect(installer, contains('SignedUninstaller=yes'));
      expect(installer, contains('#ifdef MySignTool'));
    });

    test('Authenticode signing preserves a SignTool-safe timestamp URL', () {
      final signingCommon = File(
        'tool/release_signing_common.ps1',
      ).readAsStringSync();
      expect(signingCommon, contains(r"$normalizedTimestampUrl.TrimEnd('/')"));
      expect(signingCommon, contains("@('http', 'https')"));
      expect(signingCommon, contains(r"'/tr', $normalizedTimestampUrl"));
      expect(
        signingCommon,
        isNot(contains(r"'/tr', $timestampUri.AbsoluteUri")),
      );
    });

    test('release embeds Ed25519 trust and produces a schema 2 envelope', () {
      final publish = File(
        'tool/publish_dropbox_update.ps1',
      ).readAsStringSync();
      final dropboxCommon = File(
        'tool/dropbox_release_common.ps1',
      ).readAsStringSync();
      final signingTool = File(
        'tool/update_manifest_signing.dart',
      ).readAsStringSync();
      expect(publish, contains('UPDATE_SIGNING_KEY_ID'));
      expect(publish, contains('UPDATE_SIGNING_PUBLIC_KEY'));
      expect(publish, contains('NINETY_NINE_OPENAI_KEY'));
      expect(publish, contains('NINETY_NINE_RECOGNITION_MODEL'));
      expect(publish, contains('NINETY_NINE_RECOGNITION_REVIEW_MODEL'));
      expect(publish, contains('NINETY_NINE_MARKET_MODEL'));
      expect(publish, contains('authenticodePublisher'));
      expect(publish, contains('authenticodeCertificateSha256'));
      expect(publish, contains('Remove-OldDropboxReleases'));
      expect(publish, contains('-Retain 3'));
      expect(publish, contains(r'if ($SkipUpload)'));
      expect(publish, contains('Dropbox에는 업로드하지 않았습니다'));
      expect(
        publish.indexOf('Remove-OldDropboxReleases'),
        lessThan(publish.indexOf('# latest.json is uploaded last.')),
      );
      expect(dropboxCommon, contains('/2/files/list_folder'));
      expect(dropboxCommon, contains('/2/files/delete_v2'));
      expect(signingTool, contains("const _manifestSchema = 2;"));
      expect(signingTool, contains('NinetyNineSeller Update Manifest v2'));
    });

    test(
      'example config separates Dropbox, direct OpenAI, Authenticode, and Ed25519 data',
      () {
        final decoded =
            jsonDecode(
                  File(
                    'tool/release_config.local.example.json',
                  ).readAsStringSync(),
                )
                as Map<String, Object?>;
        expect(decoded['refreshTokenProtected'], isA<String>());
        expect(decoded['codeSigning'], isA<Map<String, Object?>>());
        expect(decoded['updateSigning'], isA<Map<String, Object?>>());
        expect(decoded['directOpenAi'], isA<Map<String, Object?>>());
        final updateSigning = decoded['updateSigning']! as Map<String, Object?>;
        final codeSigning = decoded['codeSigning']! as Map<String, Object?>;
        expect(
          codeSigning['timestampUrl'],
          equals('http://timestamp.digicert.com'),
        );
        expect(updateSigning['privateKeyPath'], isA<String>());
        expect(updateSigning['publicKey'], isA<String>());
        final directOpenAi = decoded['directOpenAi']! as Map<String, Object?>;
        expect(directOpenAi['apiKeyProtected'], isA<String>());
        expect(directOpenAi['recognitionModel'], isA<String>());
        expect(directOpenAi['recognitionReviewModel'], isA<String>());
        expect(directOpenAi['marketModel'], isA<String>());
      },
    );
  });
}
