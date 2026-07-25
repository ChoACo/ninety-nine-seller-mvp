import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:path/path.dart' as p;

class AppUpdateException implements Exception {
  const AppUpdateException(this.message, [this.cause]);

  final String message;
  final Object? cause;

  @override
  String toString() => message;
}

class AppVersion implements Comparable<AppVersion> {
  const AppVersion(this.major, this.minor, this.patch, this.build);

  factory AppVersion.parse(String value, {int? build}) {
    final match = RegExp(
      r'^(\d+)\.(\d+)\.(\d+)(?:-[0-9A-Za-z.-]+)?(?:\+(\d+))?$',
    ).firstMatch(value.trim());
    if (match == null) {
      throw FormatException('올바르지 않은 앱 버전입니다: $value');
    }
    return AppVersion(
      int.parse(match.group(1)!),
      int.parse(match.group(2)!),
      int.parse(match.group(3)!),
      build ?? int.tryParse(match.group(4) ?? '') ?? 0,
    );
  }

  final int major;
  final int minor;
  final int patch;
  final int build;

  String get versionName => '$major.$minor.$patch';

  String get displayName => build > 0 ? '$versionName+$build' : versionName;

  @override
  int compareTo(AppVersion other) {
    for (final comparison in <int>[
      major.compareTo(other.major),
      minor.compareTo(other.minor),
      patch.compareTo(other.patch),
      build.compareTo(other.build),
    ]) {
      if (comparison != 0) return comparison;
    }
    return 0;
  }

  @override
  String toString() => displayName;
}

class AppUpdateManifest {
  const AppUpdateManifest({
    required this.version,
    required this.installerUri,
    required this.installerSha256,
    required this.installerSize,
    required this.releaseNotes,
    required this.mandatory,
    required this.publishedAt,
    required this.authenticodePublisher,
    required this.authenticodeCertificateSha256,
  });

  factory AppUpdateManifest.fromJson(Map<String, Object?> json) {
    final versionName = _requiredString(json, 'version');
    final build = _requiredInt(json, 'build');
    final installerUri = Uri.tryParse(_requiredString(json, 'installerUrl'));
    if (installerUri == null) {
      throw const FormatException('설치 파일 주소가 올바르지 않습니다.');
    }
    AppUpdateService._validateHttpsUri(installerUri, fieldName: 'installerUrl');

    final sha256 = _requiredString(json, 'installerSha256').toUpperCase();
    if (!RegExp(r'^[0-9A-F]{64}$').hasMatch(sha256)) {
      throw const FormatException('설치 파일 SHA-256 값이 올바르지 않습니다.');
    }
    final installerSize = _requiredInt(json, 'installerSize');
    if (installerSize <= 0) {
      throw const FormatException('설치 파일 크기는 0보다 커야 합니다.');
    }
    final publishedAtText = _requiredString(json, 'publishedAt');
    final publishedAt = DateTime.tryParse(publishedAtText)?.toUtc();
    if (publishedAt == null) {
      throw const FormatException('업데이트 게시 시각이 올바르지 않습니다.');
    }

    final releaseNotesValue = json['releaseNotes'];
    final releaseNotes = switch (releaseNotesValue) {
      String value => value.trim(),
      List<Object?> values =>
        values
            .whereType<String>()
            .map((value) => value.trim())
            .where((value) => value.isNotEmpty)
            .join('\n'),
      _ => '',
    };
    final authenticodePublisher = _requiredString(
      json,
      'authenticodePublisher',
    );
    final authenticodeCertificateSha256 = _requiredString(
      json,
      'authenticodeCertificateSha256',
    ).toUpperCase();
    if (!RegExp(r'^[0-9A-F]{64}$').hasMatch(authenticodeCertificateSha256)) {
      throw const FormatException('Authenticode 인증서 SHA-256 값이 올바르지 않습니다.');
    }
    return AppUpdateManifest(
      version: AppVersion.parse(versionName, build: build),
      installerUri: installerUri,
      installerSha256: sha256,
      installerSize: installerSize,
      releaseNotes: releaseNotes,
      mandatory: json['mandatory'] == true,
      publishedAt: publishedAt,
      authenticodePublisher: authenticodePublisher,
      authenticodeCertificateSha256: authenticodeCertificateSha256,
    );
  }

  final AppVersion version;
  final Uri installerUri;
  final String installerSha256;
  final int installerSize;
  final String releaseNotes;
  final bool mandatory;
  final DateTime publishedAt;
  final String authenticodePublisher;
  final String authenticodeCertificateSha256;

  static int _requiredInt(Map<String, Object?> json, String key) {
    final value = json[key];
    if (value is int) return value;
    if (value is num && value.isFinite && value == value.roundToDouble()) {
      return value.toInt();
    }
    throw FormatException('$key 값이 정수가 아닙니다.');
  }

  static String _requiredString(Map<String, Object?> json, String key) {
    final value = json[key];
    if (value is String && value.trim().isNotEmpty) return value.trim();
    throw FormatException('$key 값이 비어 있거나 문자열이 아닙니다.');
  }
}

enum UpdateCheckStatus { notConfigured, disabled, upToDate, updateAvailable }

class UpdateCheckResult {
  const UpdateCheckResult({
    required this.status,
    required this.currentVersion,
    this.manifest,
  });

  final UpdateCheckStatus status;
  final AppVersion currentVersion;
  final AppUpdateManifest? manifest;

  bool get updateAvailable => status == UpdateCheckStatus.updateAvailable;
}

class PreparedUpdateScript {
  const PreparedUpdateScript({
    required this.script,
    required this.readyFile,
    required this.errorFile,
  });

  final File script;
  final File readyFile;
  final File errorFile;
}

class AppUpdateService {
  const AppUpdateService({
    this.manifestUrl = compiledManifestUrl,
    this.appVersion = compiledAppVersion,
    this.appBuild = compiledAppBuild,
    this.updateSigningKeyId = compiledUpdateSigningKeyId,
    this.updateSigningPublicKey = compiledUpdateSigningPublicKey,
    this.allowInsecureHttpForTests = false,
  });

  static const String compiledManifestUrl = String.fromEnvironment(
    'UPDATE_MANIFEST_URL',
  );
  static const String compiledAppVersion = String.fromEnvironment(
    'APP_VERSION',
    defaultValue: '0.1.0',
  );
  static const int compiledAppBuild = int.fromEnvironment(
    'APP_BUILD',
    defaultValue: 1,
  );
  static const String compiledUpdateSigningKeyId = String.fromEnvironment(
    'UPDATE_SIGNING_KEY_ID',
  );
  static const String compiledUpdateSigningPublicKey = String.fromEnvironment(
    'UPDATE_SIGNING_PUBLIC_KEY',
  );

  static const String scriptFileName = 'update_installer.ps1';
  static const String installerFileName = 'NinetyNineSellerSetup.exe';
  static const String readyFileName = 'download_verified.ready';
  static const String errorFileName = 'update_error.txt';
  static const int maximumManifestBytes = 256 * 1024;

  final String manifestUrl;
  final String appVersion;
  final int appBuild;
  final String updateSigningKeyId;
  final String updateSigningPublicKey;
  final bool allowInsecureHttpForTests;

  AppVersion get currentVersion =>
      AppVersion.parse(appVersion, build: appBuild);

  Future<UpdateCheckResult> checkForUpdate({
    Duration timeout = const Duration(seconds: 15),
  }) async {
    final current = currentVersion;
    final rawManifestUrl = manifestUrl.trim();
    if (rawManifestUrl.isEmpty) {
      return UpdateCheckResult(
        status: UpdateCheckStatus.notConfigured,
        currentVersion: current,
      );
    }
    final uri = Uri.tryParse(rawManifestUrl);
    if (uri == null) {
      throw const AppUpdateException('업데이트 확인 주소가 올바르지 않습니다.');
    }
    _validateManifestUri(uri);

    final client = HttpClient()
      ..userAgent = 'NinetyNineSeller/${current.displayName}';
    try {
      final request = await client.getUrl(uri).timeout(timeout);
      request.headers.set(HttpHeaders.acceptHeader, 'application/json');
      final response = await request.close().timeout(timeout);
      if (response.statusCode != HttpStatus.ok) {
        throw AppUpdateException(
          '업데이트 확인에 실패했습니다. (HTTP ${response.statusCode})',
        );
      }
      final bytes = BytesBuilder(copy: false);
      await for (final chunk in response.timeout(timeout)) {
        if (bytes.length + chunk.length > maximumManifestBytes) {
          throw const AppUpdateException('업데이트 정보 파일이 너무 큽니다.');
        }
        bytes.add(chunk);
      }
      final decoded = jsonDecode(utf8.decode(bytes.takeBytes()));
      if (decoded is! Map<String, Object?>) {
        throw const FormatException('업데이트 정보가 JSON 객체가 아닙니다.');
      }
      final payload = await _verifyManifestEnvelope(decoded);
      if (payload['enabled'] == false) {
        return UpdateCheckResult(
          status: UpdateCheckStatus.disabled,
          currentVersion: current,
        );
      }
      final manifest = AppUpdateManifest.fromJson(payload);
      return UpdateCheckResult(
        status: manifest.version.compareTo(current) > 0
            ? UpdateCheckStatus.updateAvailable
            : UpdateCheckStatus.upToDate,
        currentVersion: current,
        manifest: manifest,
      );
    } on AppUpdateException {
      rethrow;
    } on TimeoutException catch (error) {
      throw AppUpdateException('업데이트 서버 응답 시간이 초과되었습니다.', error);
    } on FormatException catch (error) {
      throw AppUpdateException('업데이트 정보 형식이 올바르지 않습니다.', error);
    } on SocketException catch (error) {
      throw AppUpdateException('업데이트 서버에 연결할 수 없습니다.', error);
    } on HttpException catch (error) {
      throw AppUpdateException('업데이트 정보를 받지 못했습니다.', error);
    } finally {
      client.close(force: true);
    }
  }

  Future<Map<String, Object?>> _verifyManifestEnvelope(
    Map<String, Object?> envelope,
  ) async {
    if (updateSigningKeyId.trim().isEmpty ||
        updateSigningPublicKey.trim().isEmpty) {
      throw const AppUpdateException('업데이트 서명 공개키가 설정되지 않아 안전하게 확인할 수 없습니다.');
    }
    final schema = envelope['schema'];
    if (schema != 2) {
      throw FormatException('지원하지 않는 업데이트 명세 버전입니다: $schema');
    }
    final keyId = envelope['keyId'];
    if (keyId is! String || keyId.trim() != updateSigningKeyId.trim()) {
      throw const FormatException('업데이트 서명 키가 신뢰 목록과 일치하지 않습니다.');
    }
    final payloadValue = envelope['payload'];
    final signatureValue = envelope['signature'];
    if (payloadValue is! String || payloadValue.isEmpty) {
      throw const FormatException('업데이트 서명 payload가 비어 있습니다.');
    }
    if (signatureValue is! String || signatureValue.isEmpty) {
      throw const FormatException('업데이트 서명이 비어 있습니다.');
    }

    final payloadBytes = _decodeBase64Url(payloadValue, fieldName: 'payload');
    if (payloadBytes.isEmpty || payloadBytes.length > maximumManifestBytes) {
      throw const FormatException('업데이트 payload 크기가 올바르지 않습니다.');
    }
    final signatureBytes = _decodeBase64Url(
      signatureValue,
      fieldName: 'signature',
    );
    if (signatureBytes.length != 64) {
      throw const FormatException('Ed25519 서명 길이가 올바르지 않습니다.');
    }
    final publicKeyBytes = _decodeBase64Url(
      updateSigningPublicKey.trim(),
      fieldName: 'publicKey',
    );
    if (publicKeyBytes.length != 32) {
      throw const FormatException('Ed25519 공개키 길이가 올바르지 않습니다.');
    }
    final signedBytes = <int>[
      ...utf8.encode('NinetyNineSeller Update Manifest v2\n$keyId\n'),
      ...payloadBytes,
    ];
    final verified = await Ed25519().verify(
      signedBytes,
      signature: Signature(
        signatureBytes,
        publicKey: SimplePublicKey(publicKeyBytes, type: KeyPairType.ed25519),
      ),
    );
    if (!verified) {
      throw const FormatException('업데이트 매니페스트 서명이 올바르지 않습니다.');
    }

    final Object? decodedPayload;
    try {
      decodedPayload = jsonDecode(utf8.decode(payloadBytes));
    } on FormatException {
      rethrow;
    }
    if (decodedPayload is! Map<String, Object?>) {
      throw const FormatException('업데이트 payload가 JSON 객체가 아닙니다.');
    }
    if (decodedPayload['enabled'] is! bool) {
      throw const FormatException('업데이트 enabled 값이 불리언이 아닙니다.');
    }
    return decodedPayload;
  }

  static Uint8List _decodeBase64Url(String value, {required String fieldName}) {
    if (!RegExp(r'^[A-Za-z0-9_-]+$').hasMatch(value)) {
      throw FormatException('$fieldName 값이 Base64URL 형식이 아닙니다.');
    }
    var normalized = value.replaceAll('-', '+').replaceAll('_', '/');
    final remainder = normalized.length % 4;
    if (remainder == 1) {
      throw FormatException('$fieldName 값의 길이가 올바르지 않습니다.');
    }
    if (remainder > 0) {
      normalized += '=' * (4 - remainder);
    }
    try {
      return Uint8List.fromList(base64.decode(normalized));
    } on FormatException {
      throw FormatException('$fieldName 값을 디코딩하지 못했습니다.');
    }
  }

  Future<void> launchUpdater(
    AppUpdateManifest manifest, {
    Duration readyTimeout = const Duration(minutes: 15),
  }) async {
    if (!Platform.isWindows) {
      throw const AppUpdateException('자동 업데이트는 Windows에서만 사용할 수 있습니다.');
    }
    final prepared = await createPowerShellScript(manifest: manifest);
    final systemRoot = Platform.environment['SystemRoot'];
    if (systemRoot == null || systemRoot.trim().isEmpty) {
      throw const AppUpdateException('Windows 시스템 폴더를 찾지 못했습니다.');
    }
    final powershell = File(
      p.join(
        systemRoot,
        'System32',
        'WindowsPowerShell',
        'v1.0',
        'powershell.exe',
      ),
    );
    if (!await powershell.exists()) {
      throw const AppUpdateException('Windows PowerShell을 찾지 못했습니다.');
    }

    try {
      final process = await Process.start(powershell.path, [
        '-ExecutionPolicy',
        'Bypass',
        '-NoProfile',
        '-WindowStyle',
        'Hidden',
        '-File',
        prepared.script.path,
      ], mode: ProcessStartMode.normal);
      int? exitCode;
      unawaited(process.exitCode.then((value) => exitCode = value));
      final deadline = DateTime.now().add(readyTimeout);
      while (DateTime.now().isBefore(deadline)) {
        if (await prepared.readyFile.exists()) return;
        if (await prepared.errorFile.exists()) {
          final details = (await prepared.errorFile.readAsString()).trim();
          throw AppUpdateException(
            details.isEmpty ? '업데이트 파일 준비에 실패했습니다.' : details,
          );
        }
        if (exitCode != null) {
          throw AppUpdateException('업데이트 준비 프로그램이 종료되었습니다. (코드 $exitCode)');
        }
        await Future<void>.delayed(const Duration(milliseconds: 250));
      }
      process.kill();
      throw const AppUpdateException('업데이트 다운로드 시간이 초과되었습니다.');
    } on AppUpdateException {
      rethrow;
    } on ProcessException catch (error) {
      throw AppUpdateException('업데이트 프로그램을 시작하지 못했습니다.', error);
    } on FileSystemException catch (error) {
      throw AppUpdateException('업데이트 준비 파일을 처리하지 못했습니다.', error);
    }
  }

  Future<PreparedUpdateScript> createPowerShellScript({
    required AppUpdateManifest manifest,
    Directory? temporaryDirectory,
    int? currentProcessId,
    String? currentExecutablePath,
  }) async {
    _validateHttpsUri(manifest.installerUri, fieldName: 'installerUrl');
    try {
      final directory =
          temporaryDirectory ??
          await Directory.systemTemp.createTemp('ninety_nine_update_');
      await directory.create(recursive: true);
      final script = File(p.join(directory.path, scriptFileName));
      final readyFile = File(p.join(directory.path, readyFileName));
      final errorFile = File(p.join(directory.path, errorFileName));
      final contents = _buildPowerShellScript(
        manifest: manifest,
        workDirectory: directory.path,
        currentProcessId: currentProcessId ?? pid,
        currentExecutablePath:
            currentExecutablePath ?? Platform.resolvedExecutable,
      );
      await script.writeAsBytes([
        0xef,
        0xbb,
        0xbf,
        ...utf8.encode(contents),
      ], flush: true);
      return PreparedUpdateScript(
        script: script,
        readyFile: readyFile,
        errorFile: errorFile,
      );
    } on FileSystemException catch (error) {
      throw AppUpdateException('임시 업데이트 스크립트를 만들지 못했습니다.', error);
    }
  }

  void _validateManifestUri(Uri uri) {
    if (allowInsecureHttpForTests &&
        uri.scheme == 'http' &&
        (uri.host == '127.0.0.1' || uri.host == 'localhost')) {
      return;
    }
    _validateHttpsUri(uri, fieldName: 'UPDATE_MANIFEST_URL');
  }

  static void _validateHttpsUri(Uri uri, {required String fieldName}) {
    if (uri.scheme != 'https' ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        uri.fragment.isNotEmpty) {
      throw FormatException('$fieldName 값은 유효한 HTTPS 주소여야 합니다.');
    }
  }

  static String _buildPowerShellScript({
    required AppUpdateManifest manifest,
    required String workDirectory,
    required int currentProcessId,
    required String currentExecutablePath,
  }) {
    return r'''
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'Continue'
$downloadUrl = '__DOWNLOAD_URL__'
$expectedHash = '__EXPECTED_HASH__'
$expectedSize = __EXPECTED_SIZE__
$expectedPublisher = '__EXPECTED_PUBLISHER__'
$expectedCertificateSha256 = '__EXPECTED_CERTIFICATE_SHA256__'
$currentProcessId = __CURRENT_PROCESS_ID__
$currentExecutablePath = '__CURRENT_EXECUTABLE_PATH__'
$workDirectory = '__WORK_DIRECTORY__'
$installerPath = Join-Path $workDirectory 'NinetyNineSellerSetup.exe'
$partialInstallerPath = Join-Path $workDirectory 'NinetyNineSellerSetup.exe.partial'
$readyPath = Join-Path $workDirectory 'download_verified.ready'
$errorPath = Join-Path $workDirectory 'update_error.txt'
$logDirectory = Join-Path ([Environment]::GetFolderPath('LocalApplicationData')) 'NinetyNineSeller\logs'
$logPath = Join-Path $logDirectory ('update-' + (Get-Date -Format 'yyyyMMdd-HHmmss') + '.log')

try {
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    New-Item -ItemType Directory -Path $workDirectory -Force | Out-Null
    New-Item -ItemType Directory -Path $logDirectory -Force | Out-Null
    Remove-Item -LiteralPath $readyPath -Force -ErrorAction SilentlyContinue
    Remove-Item -LiteralPath $errorPath -Force -ErrorAction SilentlyContinue
    Remove-Item -LiteralPath $installerPath -Force -ErrorAction SilentlyContinue
    Remove-Item -LiteralPath $partialInstallerPath -Force -ErrorAction SilentlyContinue

    Write-Host '새 버전을 다운로드하고 있습니다...' -ForegroundColor Cyan
    Invoke-WebRequest -Uri $downloadUrl -OutFile $partialInstallerPath -UseBasicParsing -TimeoutSec 900
    if (-not (Test-Path -LiteralPath $partialInstallerPath)) {
        throw '업데이트 설치 파일이 생성되지 않았습니다.'
    }
    $actualSize = (Get-Item -LiteralPath $partialInstallerPath).Length
    if ($actualSize -ne $expectedSize) {
        throw "업데이트 파일 크기가 일치하지 않습니다. expected=$expectedSize actual=$actualSize"
    }
    $actualHash = (Get-FileHash -LiteralPath $partialInstallerPath -Algorithm SHA256).Hash.ToUpperInvariant()
    if ($actualHash -ne $expectedHash) {
        throw '업데이트 파일 무결성 검증에 실패했습니다.'
    }

    $authenticode = Get-AuthenticodeSignature -LiteralPath $partialInstallerPath
    if ($null -eq $authenticode.SignerCertificate -or $authenticode.Status -ne 'Valid') {
        throw "설치 파일의 코드 서명이 유효하지 않습니다. status=$($authenticode.Status)"
    }
    $actualPublisher = $authenticode.SignerCertificate.Subject
    if ($actualPublisher -ne $expectedPublisher) {
        throw "설치 파일 게시자가 일치하지 않습니다. actual=$actualPublisher"
    }
    $certificateHasher = [Security.Cryptography.SHA256]::Create()
    try {
        $certificateHashBytes = $certificateHasher.ComputeHash($authenticode.SignerCertificate.RawData)
        $actualCertificateSha256 = ([BitConverter]::ToString($certificateHashBytes)).Replace('-', '').ToUpperInvariant()
    }
    finally {
        $certificateHasher.Dispose()
    }
    if ($actualCertificateSha256 -ne $expectedCertificateSha256) {
        throw '설치 파일의 코드 서명 인증서가 신뢰된 릴리스 인증서와 다릅니다.'
    }

    Move-Item -LiteralPath $partialInstallerPath -Destination $installerPath -Force

    [IO.File]::WriteAllText($readyPath, $actualHash, [Text.UTF8Encoding]::new($false))
    Write-Host '다운로드와 검증이 완료되었습니다. 앱 종료를 기다립니다.' -ForegroundColor Green
    $waitStartedAt = Get-Date
    while (Get-Process -Id $currentProcessId -ErrorAction SilentlyContinue) {
        if (((Get-Date) - $waitStartedAt).TotalMinutes -ge 3) {
            throw '실행 중인 앱이 종료되지 않아 업데이트를 중단했습니다.'
        }
        Start-Sleep -Milliseconds 500
    }

    $installerArguments = @(
        '/SILENT',
        '/SUPPRESSMSGBOXES',
        '/NORESTART',
        '/SP-',
        ('/LOG="' + $logPath + '"')
    )
    $installerProcess = Start-Process -FilePath $installerPath -ArgumentList $installerArguments -PassThru -Wait
    if ($installerProcess.ExitCode -ne 0) {
        throw "업데이트 설치가 완료되지 않았습니다. exitCode=$($installerProcess.ExitCode)"
    }
    if (Test-Path -LiteralPath $currentExecutablePath) {
        Start-Process -FilePath $currentExecutablePath
    }
}
catch {
    $message = $_.Exception.Message
    [IO.File]::WriteAllText($errorPath, $message, [Text.UTF8Encoding]::new($false))
    Write-Host ''
    Write-Host '========================================' -ForegroundColor Red
    Write-Host ' 업데이트 중 오류가 발생했습니다.' -ForegroundColor Red
    Write-Host " $message" -ForegroundColor Yellow
    Write-Host '========================================' -ForegroundColor Red
    Write-Host ''
    if (-not (Get-Process -Id $currentProcessId -ErrorAction SilentlyContinue)) {
        try {
            Add-Type -AssemblyName PresentationFramework
            [Windows.MessageBox]::Show(
                $message,
                'Ninety Nine Seller 업데이트 오류',
                [Windows.MessageBoxButton]::OK,
                [Windows.MessageBoxImage]::Error
            ) | Out-Null
        }
        catch {
        }
    }
    exit 1
}
finally {
    Remove-Item -LiteralPath $partialInstallerPath -Force -ErrorAction SilentlyContinue
    Remove-Item -LiteralPath $installerPath -Force -ErrorAction SilentlyContinue
}
exit 0
'''
        .replaceAll(
          '__DOWNLOAD_URL__',
          _powerShellLiteral(manifest.installerUri.toString()),
        )
        .replaceAll('__EXPECTED_HASH__', manifest.installerSha256)
        .replaceAll('__EXPECTED_SIZE__', manifest.installerSize.toString())
        .replaceAll(
          '__EXPECTED_PUBLISHER__',
          _powerShellLiteral(manifest.authenticodePublisher),
        )
        .replaceAll(
          '__EXPECTED_CERTIFICATE_SHA256__',
          manifest.authenticodeCertificateSha256,
        )
        .replaceAll('__CURRENT_PROCESS_ID__', currentProcessId.toString())
        .replaceAll(
          '__CURRENT_EXECUTABLE_PATH__',
          _powerShellLiteral(currentExecutablePath),
        )
        .replaceAll('__WORK_DIRECTORY__', _powerShellLiteral(workDirectory));
  }

  static String _powerShellLiteral(String value) {
    return value.replaceAll("'", "''");
  }
}
