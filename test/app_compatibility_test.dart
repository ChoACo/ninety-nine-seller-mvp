import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ninety_nine_seller_mvp/config/app_config.dart';
import 'package:ninety_nine_seller_mvp/services/app_update_service.dart';
import 'package:ninety_nine_seller_mvp/services/openrouter/openrouter_credential_store.dart';

void main() {
  test('version and build defaults match pubspec', () {
    final pubspec = File('pubspec.yaml').readAsStringSync();
    final match = RegExp(
      r'^version:\s*(\d+\.\d+\.\d+)\+(\d+)\s*$',
      multiLine: true,
    ).firstMatch(pubspec)!;
    expect(AppConfig.versionName, match.group(1));
    expect(AppConfig.buildNumber, int.parse(match.group(2)!));
  });

  test('Windows names, paths, and installer filename remain compatible', () {
    final installer = File('windows_installer.iss').readAsStringSync();
    final runner = File('windows/runner/Runner.rc').readAsStringSync();
    final main = File('windows/runner/main.cpp').readAsStringSync();
    expect(AppConfig.appName, '밴드용 판매기');
    expect(AppConfig.displayName, '밴드용 판매기');
    expect(AppConfig.installerFileName, AppUpdateService.installerFileName);
    expect(installer, contains('NinetyNineSellerSetup'));
    expect(installer, contains('NinetyNineSeller'));
    expect(installer, contains(AppConfig.executableName));
    expect(runner, contains(AppConfig.executableName));
    expect(runner, contains('밴드용 판매기'));
    expect(main, contains(r'L"\uBC34\uB4DC\uC6A9 \uD310\uB9E4\uAE30"'));
    expect(installer, contains('#define MyAppName "밴드용 판매기"'));
    expect(
      WindowsDpapiOpenRouterCredentialStore.defaultCredentialPath(),
      contains('NinetyNineSeller'),
    );
  });

  test(
    'updater retains manifest, log, verification, install and restart steps',
    () {
      final source = File(
        'lib/services/app_update_service.dart',
      ).readAsStringSync();
      for (final marker in <String>[
        'NinetyNineSeller Update Manifest v2',
        'Ed25519().verify',
        r'$actualSize -ne $expectedSize',
        'Get-FileHash',
        'NinetyNineSellerSetup.exe.partial',
        r'$logDirectory',
        r'$installerProcess = Start-Process',
        r'Start-Process -FilePath $currentExecutablePath',
      ]) {
        expect(source, contains(marker), reason: marker);
      }
    },
  );
}
