import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import 'bunjang_automation_models.dart';

abstract interface class BunjangSessionStore {
  Future<bool> isConfigured();
  Future<Map<String, Object?>?> read();
  Future<void> write(Map<String, Object?> storageState);
  Future<void> delete();
}

/// Encrypts the complete Playwright storage state (cookies and site storage)
/// with Windows DPAPI CurrentUser. Plaintext is only passed through local
/// process pipes and is never written to disk.
final class WindowsDpapiBunjangSessionStore implements BunjangSessionStore {
  WindowsDpapiBunjangSessionStore({String? sessionPath})
    : sessionPath = sessionPath ?? defaultSessionPath();

  final String sessionPath;

  static String defaultSessionPath() {
    final localAppData = Platform.environment['LOCALAPPDATA']?.trim();
    if (localAppData == null || localAppData.isEmpty) {
      throw const BunjangAutomationException('Windows 사용자 설정 폴더를 찾지 못했습니다.');
    }
    return p.join(
      localAppData,
      'NinetyNineSeller',
      'config',
      'bunjang_session.dpapi',
    );
  }

  @override
  Future<bool> isConfigured() async {
    if (!Platform.isWindows) return false;
    try {
      return await read() != null;
    } on BunjangAutomationException {
      return false;
    }
  }

  @override
  Future<Map<String, Object?>?> read() async {
    _requireWindows();
    final file = File(sessionPath);
    if (!await file.exists()) return null;
    final encrypted = (await file.readAsString()).trim();
    if (encrypted.isEmpty) return null;
    final plaintext = await _runDpapi(_unprotectScript, encrypted);
    try {
      final decoded = jsonDecode(plaintext);
      if (decoded is! Map) throw const FormatException();
      final state = Map<String, Object?>.from(decoded);
      if (!hasRestorableBunjangSessionState(state)) {
        throw const BunjangAutomationException(
          '저장된 번개장터 로그인 정보가 비어 있거나 만료되었습니다.',
          code: 'session_empty',
        );
      }
      return state;
    } on FormatException {
      throw const BunjangAutomationException('저장된 번개장터 세션 형식이 손상되었습니다.');
    }
  }

  @override
  Future<void> write(Map<String, Object?> storageState) async {
    _requireWindows();
    if (!hasRestorableBunjangSessionState(storageState)) {
      throw const BunjangAutomationException(
        '로그인은 완료되었지만 저장할 수 있는 번개장터 인증 정보를 확인하지 못했습니다.',
        code: 'session_not_persisted',
      );
    }
    // A persistent Chrome profile already stores its cookies and browser data
    // using Chrome's Windows encryption. Persist only a DPAPI-protected marker
    // in that mode instead of duplicating the potentially very large
    // Playwright state through PowerShell pipes.
    final stateToPersist = storageState['profileBacked'] == true
        ? <String, Object?>{'profileBacked': true, 'sessionMarkerVersion': 1}
        : storageState;
    final plaintext = jsonEncode(stateToPersist);
    final encrypted = await _runDpapi(_protectScript, plaintext);
    final file = File(sessionPath);
    await file.parent.create(recursive: true);
    final temporary = File(
      '${file.path}.$pid.${DateTime.now().microsecondsSinceEpoch}.tmp',
    );
    try {
      await temporary.writeAsString(encrypted, encoding: utf8, flush: true);
      if (await file.exists()) await file.delete();
      await temporary.rename(file.path);
    } finally {
      if (await temporary.exists()) await temporary.delete();
    }
  }

  @override
  Future<void> delete() async {
    _requireWindows();
    final file = File(sessionPath);
    if (await file.exists()) await file.delete();
  }

  void _requireWindows() {
    if (!Platform.isWindows) {
      throw const BunjangAutomationException('번개장터 세션 보관은 Windows에서만 지원합니다.');
    }
  }
}

bool hasRestorableBunjangSessionState(Map<dynamic, dynamic> storageState) {
  if (storageState['profileBacked'] == true) return true;
  final nowSeconds = DateTime.now().millisecondsSinceEpoch / 1000;
  final cookies = storageState['cookies'];
  if (cookies is List &&
      cookies.whereType<Map>().any((cookie) {
        final domain = cookie['domain']?.toString().toLowerCase() ?? '';
        final value = cookie['value']?.toString() ?? '';
        final expires = cookie['expires'];
        final isSupportedDomain =
            domain == 'bunjang.co.kr' ||
            domain.endsWith('.bunjang.co.kr') ||
            domain == 'kakao.com' ||
            domain.endsWith('.kakao.com');
        final isUnexpired =
            expires is! num || expires <= 0 || expires > nowSeconds;
        return isSupportedDomain && value.isNotEmpty && isUnexpired;
      })) {
    return true;
  }
  final origins = storageState['origins'];
  final hasOriginState =
      origins is List &&
      origins.whereType<Map>().any((origin) {
        final rawOrigin = origin['origin']?.toString() ?? '';
        final uri = Uri.tryParse(rawOrigin);
        if (uri == null ||
            !(uri.host == 'bunjang.co.kr' ||
                uri.host.endsWith('.bunjang.co.kr') ||
                uri.host == 'kakao.com' ||
                uri.host.endsWith('.kakao.com'))) {
          return false;
        }
        final localStorage = origin['localStorage'];
        final indexedDb = origin['indexedDB'];
        return (localStorage is List && localStorage.isNotEmpty) ||
            (indexedDb is List && indexedDb.isNotEmpty);
      });
  if (hasOriginState) return true;
  final sessionStorage = storageState['sessionStorage'];
  return sessionStorage is List &&
      sessionStorage.whereType<Map>().any((origin) {
        final rawOrigin = origin['origin']?.toString() ?? '';
        final uri = Uri.tryParse(rawOrigin);
        final entries = origin['entries'];
        return uri != null &&
            (uri.host == 'bunjang.co.kr' ||
                uri.host.endsWith('.bunjang.co.kr') ||
                uri.host == 'kakao.com' ||
                uri.host.endsWith('.kakao.com')) &&
            entries is List &&
            entries.isNotEmpty;
      });
}

Future<String> _runDpapi(String script, String input) async {
  late final Process process;
  try {
    process = await Process.start('powershell.exe', <String>[
      '-NoProfile',
      '-NonInteractive',
      '-ExecutionPolicy',
      'Bypass',
      '-Command',
      script,
    ]);
  } on ProcessException {
    throw const BunjangAutomationException('Windows 보안 저장소를 시작하지 못했습니다.');
  }
  // Start draining both output pipes before sending the payload. A complete
  // Playwright storage state can be much larger than a Windows pipe buffer.
  // Waiting for PowerShell to exit before reading stdout would deadlock once
  // DPAPI's Base64 output fills that buffer.
  final outputFuture = process.stdout.transform(utf8.decoder).join();
  final errorFuture = process.stderr.transform(utf8.decoder).join();
  process.stdin.write(input);
  await process.stdin.close();
  late final List<Object> values;
  try {
    values = await Future.wait<Object>(<Future<Object>>[
      process.exitCode,
      outputFuture,
      errorFuture,
    ]).timeout(const Duration(seconds: 30));
  } on TimeoutException {
    process.kill();
    throw const BunjangAutomationException(
      'Windows 보안 저장소의 세션 처리가 시간 내 완료되지 않았습니다.',
      code: 'session_store_timeout',
    );
  }
  final exitCode = values[0] as int;
  final output = (values[1] as String).trim();
  if (exitCode != 0 || output.isEmpty) {
    throw const BunjangAutomationException('Windows 보안 저장소에서 세션을 처리하지 못했습니다.');
  }
  return output;
}

const _protectScript = r'''
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Security
$plainText = [Console]::In.ReadToEnd()
$plainBytes = [Text.Encoding]::UTF8.GetBytes($plainText)
$protectedBytes = [Security.Cryptography.ProtectedData]::Protect(
  $plainBytes,
  $null,
  [Security.Cryptography.DataProtectionScope]::CurrentUser
)
[Console]::Out.Write([Convert]::ToBase64String($protectedBytes))
''';

const _unprotectScript = r'''
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Security
$protectedText = [Console]::In.ReadToEnd().Trim()
$protectedBytes = [Convert]::FromBase64String($protectedText)
$plainBytes = [Security.Cryptography.ProtectedData]::Unprotect(
  $protectedBytes,
  $null,
  [Security.Cryptography.DataProtectionScope]::CurrentUser
)
[Console]::Out.Write([Text.Encoding]::UTF8.GetString($plainBytes))
''';
