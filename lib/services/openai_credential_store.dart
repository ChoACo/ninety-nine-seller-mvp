import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

final class OpenAiCredentialException implements Exception {
  const OpenAiCredentialException(this.message);

  final String message;

  @override
  String toString() => message;
}

abstract interface class OpenAiCredentialReader {
  Future<String?> read();
}

abstract interface class OpenAiCredentialWriter {
  Future<bool> isConfigured();

  Future<void> write(String apiKey);

  Future<void> delete();
}

abstract interface class OpenAiCredentialStore
    implements OpenAiCredentialReader, OpenAiCredentialWriter {}

/// Stores the OpenAI API key for the current Windows account.
///
/// The plaintext key is sent to a short-lived PowerShell process through
/// standard input, protected with Windows DPAPI, and only the ciphertext is
/// written to disk. The key is never passed on the process command line.
final class WindowsDpapiOpenAiCredentialStore implements OpenAiCredentialStore {
  WindowsDpapiOpenAiCredentialStore({String? credentialPath})
    : credentialPath = credentialPath ?? defaultCredentialPath();

  final String credentialPath;

  static String defaultCredentialPath() {
    final localAppData = Platform.environment['LOCALAPPDATA']?.trim();
    if (localAppData == null || localAppData.isEmpty) {
      throw const OpenAiCredentialException('Windows 사용자 설정 폴더를 찾지 못했습니다.');
    }
    return p.join(
      localAppData,
      'NinetyNineSeller',
      'config',
      'openai_key.dpapi',
    );
  }

  @override
  Future<bool> isConfigured() async {
    if (!Platform.isWindows) return false;
    final file = File(credentialPath);
    return await file.exists() && await file.length() > 0;
  }

  @override
  Future<String?> read() async {
    _requireWindows();
    final file = File(credentialPath);
    if (!await file.exists()) return null;
    final protectedText = (await file.readAsString()).trim();
    if (protectedText.isEmpty) return null;
    final plaintext = await _runDpapi(_unprotectScript, protectedText);
    return validateOpenAiApiKey(plaintext);
  }

  @override
  Future<void> write(String apiKey) async {
    _requireWindows();
    final normalized = validateOpenAiApiKey(apiKey);
    final protectedText = await _runDpapi(_protectScript, normalized);
    final file = File(credentialPath);
    await file.parent.create(recursive: true);
    final temporary = File(
      '${file.path}.${DateTime.now().microsecondsSinceEpoch}.tmp',
    );
    try {
      await temporary.writeAsString(protectedText, encoding: utf8, flush: true);
      if (await file.exists()) await file.delete();
      await temporary.rename(file.path);
    } finally {
      if (await temporary.exists()) await temporary.delete();
    }
  }

  @override
  Future<void> delete() async {
    _requireWindows();
    final file = File(credentialPath);
    if (await file.exists()) await file.delete();
  }

  void _requireWindows() {
    if (!Platform.isWindows) {
      throw const OpenAiCredentialException('OpenAI 키 보관은 Windows에서만 지원합니다.');
    }
  }
}

String validateOpenAiApiKey(String value) {
  final normalized = value.trim();
  if (!RegExp(r'^sk-[A-Za-z0-9_-]{20,}$').hasMatch(normalized)) {
    throw const OpenAiCredentialException('OpenAI API 키 형식이 올바르지 않습니다.');
  }
  return normalized;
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
    ], mode: ProcessStartMode.normal);
  } on ProcessException {
    throw const OpenAiCredentialException('Windows 보안 저장소를 시작하지 못했습니다.');
  }

  process.stdin.write(input);
  await process.stdin.close();
  final stdoutFuture = process.stdout.transform(utf8.decoder).join();
  final stderrFuture = process.stderr.transform(utf8.decoder).join();
  final exitCode = await process.exitCode;
  final output = (await stdoutFuture).trim();
  await stderrFuture;
  if (exitCode != 0 || output.isEmpty) {
    throw const OpenAiCredentialException(
      'Windows 보안 저장소에서 OpenAI 키를 처리하지 못했습니다.',
    );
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
