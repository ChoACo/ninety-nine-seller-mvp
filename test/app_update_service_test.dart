import 'dart:convert';
import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ninety_nine_seller_mvp/services/app_update_service.dart';

void main() {
  const signingKeyId = 'test-release-2026';
  late KeyPair signingKeyPair;
  late String signingPublicKey;

  setUpAll(() async {
    signingKeyPair = await Ed25519().newKeyPair();
    final publicKey =
        await signingKeyPair.extractPublicKey() as SimplePublicKey;
    signingPublicKey = _base64UrlNoPadding(publicKey.bytes);
  });

  group('AppVersion', () {
    test('compares semantic version and build number', () {
      expect(
        AppVersion.parse('1.2.0+3').compareTo(AppVersion.parse('1.1.9+99')),
        greaterThan(0),
      );
      expect(
        AppVersion.parse('1.2.0+4').compareTo(AppVersion.parse('1.2.0+3')),
        greaterThan(0),
      );
      expect(
        AppVersion.parse(
          '1.2.0',
          build: 3,
        ).compareTo(AppVersion.parse('1.2.0+3')),
        0,
      );
    });
  });

  group('AppUpdateService', () {
    test('returns notConfigured when the manifest URL is empty', () async {
      const service = AppUpdateService(
        manifestUrl: '',
        appVersion: '1.0.0',
        appBuild: 1,
      );

      final result = await service.checkForUpdate();

      expect(result.status, UpdateCheckStatus.notConfigured);
      expect(result.currentVersion.displayName, '1.0.0+1');
    });

    test('detects a newer signed manifest from the update server', () async {
      final envelope = await _signedEnvelope(
        _manifestPayload(),
        keyId: signingKeyId,
        keyPair: signingKeyPair,
      );
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      server.listen((request) async {
        request.response.headers.contentType = ContentType.json;
        request.response.write(jsonEncode(envelope));
        await request.response.close();
      });
      final service = AppUpdateService(
        manifestUrl: 'http://127.0.0.1:${server.port}/latest.json',
        appVersion: '1.1.0',
        appBuild: 4,
        updateSigningKeyId: signingKeyId,
        updateSigningPublicKey: signingPublicKey,
        allowInsecureHttpForTests: true,
      );

      final result = await service.checkForUpdate();

      expect(result.status, UpdateCheckStatus.updateAvailable);
      expect(result.manifest!.version.displayName, '1.2.0+5');
      expect(result.manifest!.installerSize, 12698199);
      expect(result.manifest!.releaseNotes, contains('사진 검수'));
    });

    test('reports upToDate for the same or older manifest', () async {
      final envelope = await _signedEnvelope(
        _manifestPayload(),
        keyId: signingKeyId,
        keyPair: signingKeyPair,
      );
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      server.listen((request) async {
        request.response.headers.contentType = ContentType.json;
        request.response.write(jsonEncode(envelope));
        await request.response.close();
      });
      final service = AppUpdateService(
        manifestUrl: 'http://127.0.0.1:${server.port}/latest.json',
        appVersion: '1.2.0',
        appBuild: 5,
        updateSigningKeyId: signingKeyId,
        updateSigningPublicKey: signingPublicKey,
        allowInsecureHttpForTests: true,
      );

      final result = await service.checkForUpdate();

      expect(result.status, UpdateCheckStatus.upToDate);
    });

    test(
      'accepts a signed remote kill switch without installer fields',
      () async {
        final envelope = await _signedEnvelope(
          <String, Object?>{'enabled': false},
          keyId: signingKeyId,
          keyPair: signingKeyPair,
        );
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => server.close(force: true));
        server.listen((request) async {
          request.response.headers.contentType = ContentType.json;
          request.response.write(jsonEncode(envelope));
          await request.response.close();
        });
        final service = AppUpdateService(
          manifestUrl: 'http://127.0.0.1:${server.port}/latest.json',
          appVersion: '1.0.0',
          appBuild: 1,
          updateSigningKeyId: signingKeyId,
          updateSigningPublicKey: signingPublicKey,
          allowInsecureHttpForTests: true,
        );

        final result = await service.checkForUpdate();

        expect(result.status, UpdateCheckStatus.disabled);
      },
    );

    test('rejects an invalid installer hash', () {
      final json = _manifestPayload()..['installerSha256'] = 'not-a-hash';

      expect(
        () => AppUpdateManifest.fromJson(json),
        throwsA(isA<FormatException>()),
      );
    });

    test('rejects an unsigned schema 1 manifest', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      server.listen((request) async {
        request.response.headers.contentType = ContentType.json;
        request.response.write(
          jsonEncode(<String, Object?>{'schema': 1, ..._manifestPayload()}),
        );
        await request.response.close();
      });
      final service = AppUpdateService(
        manifestUrl: 'http://127.0.0.1:${server.port}/latest.json',
        updateSigningKeyId: signingKeyId,
        updateSigningPublicKey: signingPublicKey,
        allowInsecureHttpForTests: true,
      );

      expect(service.checkForUpdate(), throwsA(isA<AppUpdateException>()));
    });

    test('rejects a payload changed after signing', () async {
      final envelope = await _signedEnvelope(
        _manifestPayload(),
        keyId: signingKeyId,
        keyPair: signingKeyPair,
      );
      final changedPayload = _manifestPayload()..['build'] = 999;
      envelope['payload'] = _base64UrlNoPadding(
        utf8.encode(jsonEncode(changedPayload)),
      );
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      server.listen((request) async {
        request.response.headers.contentType = ContentType.json;
        request.response.write(jsonEncode(envelope));
        await request.response.close();
      });
      final service = AppUpdateService(
        manifestUrl: 'http://127.0.0.1:${server.port}/latest.json',
        updateSigningKeyId: signingKeyId,
        updateSigningPublicKey: signingPublicKey,
        allowInsecureHttpForTests: true,
      );

      expect(service.checkForUpdate(), throwsA(isA<AppUpdateException>()));
    });

    test('creates a size, hash and publisher verifying updater script', () async {
      final directory = await Directory.systemTemp.createTemp(
        'ninety_nine_update_test_',
      );
      addTearDown(() async {
        if (await directory.exists()) {
          await directory.delete(recursive: true);
        }
      });
      const service = AppUpdateService();
      final manifest = AppUpdateManifest.fromJson(_manifestPayload());

      final prepared = await service.createPowerShellScript(
        manifest: manifest,
        temporaryDirectory: directory,
        currentProcessId: 4242,
        currentExecutablePath:
            r'C:\Users\employee\AppData\Local\Programs\NinetyNineSeller\ninety_nine_seller_mvp.exe',
      );
      final bytes = await prepared.script.readAsBytes();
      final contents = utf8.decode(bytes.sublist(3));

      expect(prepared.script.parent.path, directory.path);
      expect(prepared.readyFile.path, endsWith(AppUpdateService.readyFileName));
      expect(prepared.errorFile.path, endsWith(AppUpdateService.errorFileName));
      expect(contents, contains('Invoke-WebRequest'));
      expect(contents, contains("'NinetyNineSellerSetup.exe.partial'"));
      expect(
        contents,
        contains(
          'Invoke-WebRequest -Uri \$downloadUrl -OutFile \$partialInstallerPath',
        ),
      );
      expect(
        contents,
        contains(
          'Get-FileHash -LiteralPath \$partialInstallerPath -Algorithm SHA256',
        ),
      );
      expect(contents, contains('\$actualSize -ne \$expectedSize'));
      expect(contents, contains('Get-AuthenticodeSignature'));
      expect(contents, contains("\$authenticode.Status -ne 'Valid'"));
      expect(contents, contains(manifest.authenticodePublisher));
      expect(contents, contains(manifest.authenticodeCertificateSha256));
      expect(contents, contains(AppUpdateService.readyFileName));
      expect(contents, contains('Get-Process -Id \$currentProcessId'));
      expect(contents, contains("'/SILENT'"));
      expect(contents, contains('\$installerProcess.ExitCode -ne 0'));
      expect(contents, contains('PresentationFramework'));
      expect(contents, isNot(contains("Read-Host '창을 닫으려면 엔터를 누르세요'")));
      expect(
        contents,
        contains('Start-Process -FilePath \$currentExecutablePath'),
      );
      expect(contents, contains(manifest.installerSha256));
      expect(contents, contains(manifest.installerSize.toString()));

      final downloadIndex = contents.indexOf('Invoke-WebRequest');
      final hashIndex = contents.indexOf('Get-FileHash');
      final signatureIndex = contents.indexOf('Get-AuthenticodeSignature');
      final promoteIndex = contents.indexOf(
        'Move-Item -LiteralPath \$partialInstallerPath',
      );
      final readyIndex = contents.indexOf(
        '[IO.File]::WriteAllText(\$readyPath',
      );
      final installIndex = contents.indexOf(
        '\$installerProcess = Start-Process',
      );
      expect(hashIndex, greaterThan(downloadIndex));
      expect(signatureIndex, greaterThan(hashIndex));
      expect(promoteIndex, greaterThan(signatureIndex));
      expect(readyIndex, greaterThan(promoteIndex));
      expect(readyIndex, greaterThan(signatureIndex));
      expect(installIndex, greaterThan(readyIndex));
      final finallyIndex = contents.indexOf('finally {');
      final partialCleanupIndex = contents.lastIndexOf(
        'Remove-Item -LiteralPath \$partialInstallerPath',
      );
      final installerCleanupIndex = contents.lastIndexOf(
        'Remove-Item -LiteralPath \$installerPath',
      );
      expect(partialCleanupIndex, greaterThan(finallyIndex));
      expect(installerCleanupIndex, greaterThan(finallyIndex));

      if (Platform.isWindows) {
        final powershell = File(
          '${Platform.environment['SystemRoot']}\\System32\\WindowsPowerShell\\v1.0\\powershell.exe',
        );
        final escapedPath = prepared.script.path.replaceAll("'", "''");
        final parserCommand =
            "\$tokens = \$null; \$errors = \$null; "
            '[System.Management.Automation.Language.Parser]::ParseFile('
            "'$escapedPath', [ref]\$tokens, [ref]\$errors) | Out-Null; "
            'if (\$errors.Count -gt 0) { '
            '\$errors | ForEach-Object { Write-Host \$_.Message }; exit 1 }';
        final result = await Process.run(powershell.path, [
          '-NoProfile',
          '-Command',
          parserCommand,
        ]);
        expect(result.exitCode, 0, reason: result.stdout.toString());
      }
    });
  });
}

Map<String, Object?> _manifestPayload() {
  return <String, Object?>{
    'enabled': true,
    'version': '1.2.0',
    'build': 5,
    'publishedAt': '2026-07-22T10:00:00Z',
    'installerUrl':
        'https://www.dropbox.com/scl/fi/test/NinetyNineSellerSetup.exe?dl=1',
    'installerSha256':
        '0123456789ABCDEF0123456789ABCDEF0123456789ABCDEF0123456789ABCDEF',
    'installerSize': 12698199,
    'releaseNotes': ['사진 검수 개선', '업데이트 안정화'],
    'mandatory': false,
    'authenticodePublisher':
        'CN=Ninety Nine Seller Internal Code Signing, O=Ninety Nine Vintage',
    'authenticodeCertificateSha256':
        'ABCDEF0123456789ABCDEF0123456789ABCDEF0123456789ABCDEF0123456789',
  };
}

Future<Map<String, Object?>> _signedEnvelope(
  Map<String, Object?> payload, {
  required String keyId,
  required KeyPair keyPair,
}) async {
  final payloadBytes = utf8.encode(jsonEncode(payload));
  final signedBytes = <int>[
    ...utf8.encode('NinetyNineSeller Update Manifest v2\n$keyId\n'),
    ...payloadBytes,
  ];
  final signature = await Ed25519().sign(signedBytes, keyPair: keyPair);
  return <String, Object?>{
    'schema': 2,
    'keyId': keyId,
    'payload': _base64UrlNoPadding(payloadBytes),
    'signature': _base64UrlNoPadding(signature.bytes),
  };
}

String _base64UrlNoPadding(List<int> bytes) {
  return base64UrlEncode(bytes).replaceAll('=', '');
}
