import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  group('secure update release contract', () {
    test(
      'main push validates, builds, signs, and publishes Windows updates',
      () {
        final workflow = File(
          '.github/workflows/release.yml',
        ).readAsStringSync();
        final pubspec = File('pubspec.yaml').readAsStringSync();
        final version = RegExp(
          r'^version:\s*(\d+\.\d+\.\d+)\+\d+\s*$',
          multiLine: true,
        ).firstMatch(pubspec)!.group(1)!;
        expect(workflow, contains('- main'));
        expect(workflow, contains('RELEASE_VERSION: "$version"'));
        expect(workflow, contains(r'$env:GITHUB_RUN_NUMBER'));
        expect(workflow, contains('NinetyNineSellerSetup.exe'));
        expect(workflow, contains('flutter analyze'));
        expect(workflow, contains('flutter test'));
        expect(workflow, contains('UPDATE_SIGNING_PRIVATE_KEY_JSON'));
      },
    );

    test('installer compatibility remains per-user and unsigned', () {
      final installer = File('windows_installer.iss').readAsStringSync();
      expect(installer, contains('PrivilegesRequired=lowest'));
      expect(
        installer,
        contains(r'DefaultDirName={localappdata}\Programs\NinetyNineSeller'),
      );
      expect(installer, contains('OutputBaseFilename=NinetyNineSellerSetup'));
      expect(installer, isNot(contains('SignTool=')));
      expect(installer, isNot(contains('SignedUninstaller=yes')));
    });

    test(
      'release keeps the Ed25519 manifest signature and integrity fields',
      () {
        final publish = File(
          'tool/publish_dropbox_update.ps1',
        ).readAsStringSync();
        final signingTool = File(
          'tool/update_manifest_signing.dart',
        ).readAsStringSync();
        expect(publish, contains('UPDATE_SIGNING_KEY_ID'));
        expect(publish, contains('UPDATE_SIGNING_PUBLIC_KEY'));
        expect(publish, contains('commitSha'));
        expect(publish, contains('installerSha256'));
        expect(publish, isNot(contains('NINETY_NINE_OPENAI_KEY')));
        expect(signingTool, contains("const _manifestSchema = 2;"));
        expect(signingTool, contains('NinetyNineSeller Update Manifest v2'));
      },
    );

    test('release secrets remain scoped to the publishing step', () {
      final workflow = File('.github/workflows/release.yml').readAsStringSync();
      final jobEnvironment = workflow
          .split('    steps:')[0]
          .split('    env:')[1];
      expect(jobEnvironment, isNot(contains('secrets.')));
      expect(
        workflow,
        contains(
          'UPDATE_SIGNING_PRIVATE_KEY_JSON: '
          r'${{ secrets.UPDATE_SIGNING_PRIVATE_KEY_JSON }}',
        ),
      );
      expect(workflow, contains(r'Remove-Item -LiteralPath $keyPath -Force'));
    });

    test('example config contains only update distribution metadata', () {
      final decoded =
          jsonDecode(
                File(
                  'tool/release_config.local.example.json',
                ).readAsStringSync(),
              )
              as Map<String, Object?>;
      expect(decoded['refreshTokenProtected'], isA<String>());
      expect(decoded['updateSigning'], isA<Map<String, Object?>>());
      expect(decoded.containsKey('codeSigning'), isFalse);
      expect(decoded.containsKey('directOpenAi'), isFalse);
    });

    test('required update publishing and verification files remain', () {
      for (final path in <String>[
        '.github/workflows/release.yml',
        'windows_installer.iss',
        'release.ps1',
        'tool/dropbox_release_common.ps1',
        'tool/publish_dropbox_update.ps1',
        'tool/update_manifest_signing.dart',
        'tool/verify_published_update.dart',
        'tool/verify_source_secrets.ps1',
      ]) {
        expect(File(path).existsSync(), isTrue, reason: path);
      }
    });
  });
}
