import 'dart:io';

import 'package:ninety_nine_seller_mvp/services/app_update_service.dart';

Future<void> main(List<String> arguments) async {
  final values = <String, String>{};
  for (var index = 0; index < arguments.length; index += 2) {
    if (index + 1 >= arguments.length || !arguments[index].startsWith('--')) {
      _usageError();
    }
    values[arguments[index].substring(2)] = arguments[index + 1];
  }

  final manifestUrl = values['manifest'];
  final currentVersion = values['current-version'];
  final currentBuild = int.tryParse(values['current-build'] ?? '');
  final expectedStatus = values['expect'];
  final updateSigningKeyId = values['key-id'];
  final updateSigningPublicKey = values['public-key'];
  if (manifestUrl == null ||
      currentVersion == null ||
      currentBuild == null ||
      expectedStatus == null ||
      updateSigningKeyId == null ||
      updateSigningPublicKey == null) {
    _usageError();
  }

  final service = AppUpdateService(
    manifestUrl: manifestUrl,
    appVersion: currentVersion,
    appBuild: currentBuild,
    updateSigningKeyId: updateSigningKeyId,
    updateSigningPublicKey: updateSigningPublicKey,
  );
  final result = await service.checkForUpdate();
  if (result.status.name != expectedStatus) {
    stderr.writeln(
      '예상 상태는 $expectedStatus이지만 실제 상태는 ${result.status.name}입니다.',
    );
    exitCode = 1;
    return;
  }

  final remoteVersion = result.manifest?.version.displayName ?? '-';
  stdout.writeln(
    '업데이트 판정 확인: current=${result.currentVersion.displayName} '
    'remote=$remoteVersion status=${result.status.name}',
  );
}

Never _usageError() {
  stderr.writeln(
    '사용법: dart run tool/verify_published_update.dart '
    '--manifest <url> --current-version <1.2.3> --current-build <1> '
    '--expect <updateAvailable|upToDate|disabled> '
    '--key-id <release-key-id> --public-key <unpadded-base64url>',
  );
  exit(64);
}
