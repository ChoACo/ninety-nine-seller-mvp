import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  group('lean release pipeline contract', () {
    test('main push produces a numbered Windows release', () {
      final workflow = File('.github/workflows/release.yml').readAsStringSync();
      final pubspec = File('pubspec.yaml').readAsStringSync();
      final version = RegExp(
        r'^version:\s*(\d+\.\d+\.\d+)\+\d+\s*$',
        multiLine: true,
      ).firstMatch(pubspec)!.group(1)!;
      expect(workflow, contains('branches:'));
      expect(workflow, contains('- main'));
      expect(workflow, contains('RELEASE_VERSION: "$version"'));
      expect(workflow, contains(r'$env:GITHUB_RUN_NUMBER'));
      expect(workflow, contains('NinetyNineSellerSetup.exe'));
      expect(workflow, contains('- name: Validate source'));
      expect(workflow, contains('- name: Build and publish'));
      expect(workflow, contains('-SkipTests'));
    });

    test(
      'installer is per-user and does not require private certificate trust',
      () {
        final installer = File('windows_installer.iss').readAsStringSync();
        expect(installer, contains('PrivilegesRequired=lowest'));
        expect(installer, isNot(contains('SignTool=')));
        expect(installer, isNot(contains('SignedUninstaller=yes')));
      },
    );

    test(
      'release keeps one Ed25519 manifest signature and no embedded AI key',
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
        expect(
          publish,
          contains(
            '--dart-define=NINETY_NINE_RECOGNITION_MODEL='
            r'$productionRecognitionModel',
          ),
        );
        expect(
          publish,
          contains(
            '--dart-define=NINETY_NINE_RECOGNITION_REVIEW_MODEL='
            r'$productionRecognitionReviewModel',
          ),
        );
        expect(
          publish,
          contains(
            '--dart-define=NINETY_NINE_MARKET_MODEL='
            r'$productionMarketModel',
          ),
        );
        expect(publish, isNot(contains('NINETY_NINE_OPENAI_KEY')));
        expect(publish, isNot(contains('authenticodePublisher')));
        expect(signingTool, contains("const _manifestSchema = 2;"));
        expect(signingTool, contains('NinetyNineSeller Update Manifest v2'));
      },
    );

    test('live OpenAI smoke uses the exact production model defaults', () {
      final publish = File(
        'tool/publish_dropbox_update.ps1',
      ).readAsStringSync();
      final smoke = File(
        'tool/run_live_direct_openai_smoke_test.ps1',
      ).readAsStringSync();
      for (final model in <String>['gpt-5.6-terra', 'gpt-5.6-sol']) {
        expect(publish, contains(model));
        expect(smoke, contains(model));
      }
      expect(smoke, isNot(contains('directOpenAi')));
      expect(smoke, isNot(contains('NINETY_NINE_OPENAI_KEY')));
      expect(
        File('tool/live_direct_openai_smoke_test.dart').readAsStringSync(),
        contains('DirectOpenAiClient.fromCredentialStore()'),
      );
    });

    test('release secrets are scoped only to the steps that use them', () {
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
      expect(
        workflow,
        contains(
          'DROPBOX_REFRESH_TOKEN: '
          r'${{ secrets.DROPBOX_REFRESH_TOKEN }}',
        ),
      );
      expect(
        workflow.indexOf('- name: Validate source'),
        lessThan(workflow.indexOf('UPDATE_SIGNING_PRIVATE_KEY_JSON:')),
      );
      expect(workflow, contains('finally {'));
      expect(workflow, contains(r'Remove-Item -LiteralPath $keyPath -Force'));
      expect(workflow, isNot(contains('UPDATE_PRIVATE_KEY_PATH=')));
    });

    test('example config contains only distribution metadata', () {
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

    test('removed enterprise signing scripts do not return', () {
      for (final path in <String>[
        'tool/create_internal_signing_certificate.ps1',
        'tool/initialize_release_security.ps1',
        'tool/install_internal_release_trust.ps1',
        'tool/release_signing_common.ps1',
        'tool/sign_release_file.ps1',
        'tool/set_openai_release_key.ps1',
      ]) {
        expect(File(path).existsSync(), isFalse, reason: path);
      }
    });

    test(
      'batch commands preserve URL arguments without child-process waits',
      () {
        final common = File(
          'tool/dropbox_release_common.ps1',
        ).readAsStringSync();
        expect(common, contains("'ISCC.exe'"));
        expect(common, contains('Start-Process'));
        expect(common, contains('-Wait'));
        expect(common, contains('-PassThru'));
        expect(common, contains("@('.bat', '.cmd')"));
        expect(common, contains(r'& $env:ComSpec /d /s /c $commandLine'));
      },
    );
  });
}
