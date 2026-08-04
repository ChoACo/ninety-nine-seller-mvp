// ignore_for_file: curly_braces_in_flow_control_structures

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

final class OpenRouterCredentialException implements Exception {
  const OpenRouterCredentialException(this.message);

  final String message;

  @override
  String toString() => message;
}

abstract interface class ApiKeyReader {
  Future<String?> read();
}

abstract interface class OpenRouterCredentialReader implements ApiKeyReader {}

abstract interface class OpenRouterCredentialWriter {
  Future<bool> isConfigured();
  Future<OpenRouterCredentialMetadata> metadata();
  Future<void> write(String apiKey);
  Future<void> recordConnectionResult({
    required bool succeeded,
    required String message,
  });
  Future<void> delete();
}

abstract interface class OpenRouterCredentialStore
    implements OpenRouterCredentialReader, OpenRouterCredentialWriter {}

final class OpenRouterCredentialMetadata {
  const OpenRouterCredentialMetadata({
    required this.configured,
    this.changedAt,
    this.connectionSucceeded,
    this.connectionMessage,
    this.connectionCheckedAt,
  });

  final bool configured;
  final DateTime? changedAt;
  final bool? connectionSucceeded;
  final String? connectionMessage;
  final DateTime? connectionCheckedAt;

  Map<String, Object?> toJson() => <String, Object?>{
    'changedAt': changedAt?.toUtc().toIso8601String(),
    'connectionSucceeded': connectionSucceeded,
    'connectionMessage': connectionMessage,
    'connectionCheckedAt': connectionCheckedAt?.toUtc().toIso8601String(),
  };

  factory OpenRouterCredentialMetadata.fromJson(
    Map<String, Object?> json, {
    required bool configured,
  }) {
    DateTime? date(String key) =>
        DateTime.tryParse(json[key]?.toString() ?? '')?.toLocal();
    return OpenRouterCredentialMetadata(
      configured: configured,
      changedAt: date('changedAt'),
      connectionSucceeded: json['connectionSucceeded'] is bool
          ? json['connectionSucceeded']! as bool
          : null,
      connectionMessage: _safeMetadataMessage(
        json['connectionMessage']?.toString(),
      ),
      connectionCheckedAt: date('connectionCheckedAt'),
    );
  }
}

/// Stores the single OpenRouter master key for the current Windows account.
///
/// The plaintext key is sent to a short-lived PowerShell process through
/// standard input, protected with Windows DPAPI, and only the ciphertext is
/// written to disk. The key is never passed on the process command line.
/// Every phase of the multi-agent ensemble (boundary, visual facts,
/// copywriting) authenticates with this one key.
final class WindowsDpapiOpenRouterCredentialStore
    implements OpenRouterCredentialStore {
  WindowsDpapiOpenRouterCredentialStore({String? credentialPath})
    : credentialPath = credentialPath ?? defaultCredentialPath();

  final String credentialPath;
  String get metadataPath => '$credentialPath.metadata.json';

  static String defaultCredentialPath() {
    final localAppData = Platform.environment['LOCALAPPDATA']?.trim();
    if (localAppData == null || localAppData.isEmpty) {
      throw const OpenRouterCredentialException(
        'Windows 사용자 설정 폴더를 찾지 못했습니다.',
      );
    }
    return p.join(
      localAppData,
      'NinetyNineSeller',
      'config',
      'openrouter_key.dpapi',
    );
  }

  @override
  Future<bool> isConfigured() async {
    if (!Platform.isWindows) return false;
    final file = File(credentialPath);
    return await file.exists() && await file.length() > 0;
  }

  @override
  Future<OpenRouterCredentialMetadata> metadata() async {
    final configured = await isConfigured();
    final file = File(metadataPath);
    if (!await file.exists()) {
      return OpenRouterCredentialMetadata(configured: configured);
    }
    try {
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is! Map) {
        return OpenRouterCredentialMetadata(configured: configured);
      }
      return OpenRouterCredentialMetadata.fromJson(
        Map<String, Object?>.from(decoded),
        configured: configured,
      );
    } on Object {
      return OpenRouterCredentialMetadata(configured: configured);
    }
  }

  @override
  Future<String?> read() async {
    _requireWindows();
    final file = File(credentialPath);
    if (!await file.exists()) return null;
    final protectedText = (await file.readAsString()).trim();
    if (protectedText.isEmpty) return null;
    return validateOpenRouterApiKey(
      await _runDpapi(_unprotectScript, protectedText),
    );
  }

  @override
  Future<void> write(String apiKey) async {
    _requireWindows();
    final protectedText = await _runDpapi(
      _protectScript,
      validateOpenRouterApiKey(apiKey),
    );
    final file = File(credentialPath);
    await file.parent.create(recursive: true);
    final temporary = File(
      '${file.path}.${DateTime.now().microsecondsSinceEpoch}.tmp',
    );
    try {
      await temporary.writeAsString(protectedText, encoding: utf8, flush: true);
      if (await file.exists()) await file.delete();
      await temporary.rename(file.path);
      await _writeMetadata(
        OpenRouterCredentialMetadata(
          configured: true,
          changedAt: DateTime.now(),
        ),
      );
    } finally {
      if (await temporary.exists()) await temporary.delete();
    }
  }

  @override
  Future<void> recordConnectionResult({
    required bool succeeded,
    required String message,
  }) async {
    _requireWindows();
    final current = await metadata();
    await _writeMetadata(
      OpenRouterCredentialMetadata(
        configured: current.configured,
        changedAt: current.changedAt,
        connectionSucceeded: succeeded,
        connectionMessage: _safeMetadataMessage(message),
        connectionCheckedAt: DateTime.now(),
      ),
    );
  }

  Future<void> _writeMetadata(OpenRouterCredentialMetadata value) async {
    final file = File(metadataPath);
    await file.parent.create(recursive: true);
    final temporary = File(
      '${file.path}.${DateTime.now().microsecondsSinceEpoch}.tmp',
    );
    try {
      await temporary.writeAsString(
        jsonEncode(value.toJson()),
        encoding: utf8,
        flush: true,
      );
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
    final metadataFile = File(metadataPath);
    if (await metadataFile.exists()) await metadataFile.delete();
  }

  void _requireWindows() {
    if (!Platform.isWindows) {
      throw const OpenRouterCredentialException(
        'OpenRouter 키 보관은 Windows에서만 지원합니다.',
      );
    }
  }
}

/// Plain-JSON vault alternative to DPAPI. Stores the single master key at
/// `<LOCALAPPDATA>\NinetyNineSeller\config\.ninety_nine_vault.json`. It is
/// intentionally not encrypted: prefer [WindowsDpapiOpenRouterCredentialStore]
/// on Windows, and use this only for non-Windows or portable setups.
final class VaultFileOpenRouterCredentialStore
    implements OpenRouterCredentialStore {
  VaultFileOpenRouterCredentialStore({String? vaultPath})
    : vaultPath = vaultPath ?? defaultVaultPath();

  final String vaultPath;

  static String defaultVaultPath() {
    final localAppData = Platform.environment['LOCALAPPDATA']?.trim();
    if (localAppData == null || localAppData.isEmpty) {
      throw const OpenRouterCredentialException(
        'Windows 사용자 설정 폴더를 찾지 못했습니다.',
      );
    }
    return p.join(
      localAppData,
      'NinetyNineSeller',
      'config',
      '.ninety_nine_vault.json',
    );
  }

  static const String _keyName = 'openrouterApiKey';

  @override
  Future<bool> isConfigured() async {
    final file = File(vaultPath);
    return await file.exists() && await file.length() > 0;
  }

  @override
  Future<OpenRouterCredentialMetadata> metadata() async {
    final configured = await isConfigured();
    final decoded = await _readJson();
    if (decoded == null) {
      return OpenRouterCredentialMetadata(configured: configured);
    }
    final changedAt = DateTime.tryParse(
      decoded['changedAt']?.toString() ?? '',
    )?.toLocal();
    final connectionSucceeded = decoded['connectionSucceeded'];
    return OpenRouterCredentialMetadata(
      configured: configured,
      changedAt: changedAt,
      connectionSucceeded: connectionSucceeded is bool
          ? connectionSucceeded
          : null,
      connectionMessage: _safeMetadataMessage(
        decoded['connectionMessage']?.toString(),
      ),
      connectionCheckedAt: DateTime.tryParse(
        decoded['connectionCheckedAt']?.toString() ?? '',
      )?.toLocal(),
    );
  }

  @override
  Future<String?> read() async {
    final decoded = await _readJson();
    final value = decoded?[_keyName]?.toString();
    if (value == null || value.trim().isEmpty) return null;
    return validateOpenRouterApiKey(value);
  }

  @override
  Future<void> write(String apiKey) async {
    final current = await _readJson() ?? <String, Object?>{};
    final updated = <String, Object?>{
      ...current,
      _keyName: validateOpenRouterApiKey(apiKey),
      'changedAt': DateTime.now().toUtc().toIso8601String(),
    };
    await _writeJson(updated);
  }

  @override
  Future<void> recordConnectionResult({
    required bool succeeded,
    required String message,
  }) async {
    final current = await _readJson() ?? <String, Object?>{};
    await _writeJson(<String, Object?>{
      ...current,
      'connectionSucceeded': succeeded,
      'connectionMessage': _safeMetadataMessage(message),
      'connectionCheckedAt': DateTime.now().toUtc().toIso8601String(),
    });
  }

  @override
  Future<void> delete() async {
    final file = File(vaultPath);
    if (await file.exists()) await file.delete();
  }

  Future<Map<String, Object?>?> _readJson() async {
    final file = File(vaultPath);
    if (!await file.exists()) return null;
    try {
      final decoded = jsonDecode(await file.readAsString());
      return decoded is Map ? Map<String, Object?>.from(decoded) : null;
    } on Object {
      return null;
    }
  }

  Future<void> _writeJson(Map<String, Object?> value) async {
    final file = File(vaultPath);
    await file.parent.create(recursive: true);
    final temporary = File(
      '${file.path}.${DateTime.now().microsecondsSinceEpoch}.tmp',
    );
    try {
      await temporary.writeAsString(
        jsonEncode(value),
        encoding: utf8,
        flush: true,
      );
      if (await file.exists()) await file.delete();
      await temporary.rename(file.path);
    } finally {
      if (await temporary.exists()) await temporary.delete();
    }
  }
}

String? _safeMetadataMessage(String? value) {
  final normalized = redactSensitiveText(
    value,
  ).replaceAll(RegExp(r'\s+'), ' ').trim();
  if (normalized.isEmpty) return null;
  return normalized.length <= 160 ? normalized : normalized.substring(0, 160);
}

/// Removes credential-shaped values before text reaches UI, logs, or metadata.
String redactSensitiveText(Object? value) {
  var redacted = value?.toString() ?? '';
  redacted = redacted.replaceAll(
    RegExp(r'\bsk-or-v1-[A-Za-z0-9_-]{16,}', caseSensitive: false),
    'sk-or-v1-***',
  );
  redacted = redacted.replaceAll(
    RegExp(r'\bsk-[A-Za-z0-9_-]{8,}', caseSensitive: false),
    'sk-***',
  );
  redacted = redacted.replaceAll(
    RegExp(r'\b(?:AIza|AQ)[A-Za-z0-9_-]{18,}', caseSensitive: false),
    'GoogleKey-***',
  );
  redacted = redacted.replaceAll(
    RegExp(
      r'data:image/[^;,\s]+;base64,[A-Za-z0-9+/=_-]+',
      caseSensitive: false,
    ),
    'data:image/***',
  );
  redacted = redacted.replaceAll(
    RegExp(r'\b[A-Za-z]:\\[^\r\n,;]+'),
    '[local-path]',
  );
  redacted = redacted.replaceAll(
    RegExp(r'\bBearer\s+[^\s,;}\]]+', caseSensitive: false),
    'Bearer ***',
  );
  for (final quote in <String>['"', "'"]) {
    final escaped = RegExp.escape(quote);
    redacted = redacted.replaceAllMapped(
      RegExp(
        '($escaped?(?:api[_-]?key|authorization|access[_-]?token|'
        'refresh[_-]?token)$escaped?\\s*[:=]\\s*$escaped)'
        '[^$escaped]*($escaped)',
        caseSensitive: false,
      ),
      (match) => '${match.group(1)}***${match.group(2)}',
    );
  }
  redacted = redacted.replaceAllMapped(
    RegExp(
      r'(\b(?:api[_-]?key|authorization|access[_-]?token|'
      r'refresh[_-]?token)\b\s*[:=]\s*)([^,\r\n;&}]+)',
      caseSensitive: false,
    ),
    (match) => '${match.group(1)}***',
  );
  return redacted;
}

String validateOpenRouterApiKey(String value) {
  var normalized = value.trim();
  final assignment = RegExp(
    r'^(?:OPENROUTER_API_KEY|OPENROUTER_KEY)\s*=\s*',
    caseSensitive: false,
  ).firstMatch(normalized);
  if (assignment != null) {
    normalized = normalized.substring(assignment.end).trim();
  }
  if (!RegExp(r'^sk-or-v1-[A-Za-z0-9_\-]{16,}$').hasMatch(normalized)) {
    throw const OpenRouterCredentialException(
      'OpenRouter API 키 형식이 올바르지 않습니다.',
    );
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
    throw const OpenRouterCredentialException(
      'Windows 보안 저장소를 시작하지 못했습니다.',
    );
  }

  process.stdin.write(input);
  await process.stdin.close();
  final stdoutFuture = process.stdout.transform(utf8.decoder).join();
  final stderrFuture = process.stderr.transform(utf8.decoder).join();
  final exitCode = await process.exitCode;
  final output = (await stdoutFuture).trim();
  await stderrFuture;
  if (exitCode != 0 || output.isEmpty) {
    throw const OpenRouterCredentialException(
      'Windows 보안 저장소에서 OpenRouter 키를 처리하지 못했습니다.',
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
