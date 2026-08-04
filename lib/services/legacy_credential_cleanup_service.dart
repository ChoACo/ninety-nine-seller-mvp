// ignore_for_file: curly_braces_in_flow_control_structures

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

final class LegacyCredentialCleanupException implements Exception {
  const LegacyCredentialCleanupException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// What was found on disk / in the environment. Values are never read back,
/// only existence is reported.
final class LegacyCredentialSnapshot {
  const LegacyCredentialSnapshot({
    required this.localFiles,
    required this.environmentNames,
  });

  final List<String> localFiles;
  final List<String> environmentNames;

  bool get isEmpty => localFiles.isEmpty && environmentNames.isEmpty;
  int get count => localFiles.length + environmentNames.length;
}

/// Result of a cleanup run. Only names that were actually removed are listed;
/// [errors] carries human-readable failures.
final class LegacyCredentialCleanupResult {
  const LegacyCredentialCleanupResult({
    this.deletedLocalFiles = const <String>[],
    this.deletedEnvironmentNames = const <String>[],
    this.errors = const <String>[],
  });

  final List<String> deletedLocalFiles;
  final List<String> deletedEnvironmentNames;
  final List<String> errors;
}

typedef EnvironmentVariableRemover =
    Future<List<String>> Function(List<String> names);

/// Deletes the pre-OpenRouter Gemini/OpenAI master keys that older builds
/// stored next to the current OpenRouter key: local DPAPI files under
/// `%LOCALAPPDATA%\NinetyNineSeller\config` and user/system environment
/// variables. Only a fixed allowlist of legacy names is touched - never the
/// current `openrouter_key.dpapi` and never arbitrary variables.
abstract interface class LegacyCredentialCleaner {
  Future<LegacyCredentialSnapshot> snapshot();

  Future<LegacyCredentialCleanupResult> deleteAll();
}

final class DefaultLegacyCredentialCleaner implements LegacyCredentialCleaner {
  DefaultLegacyCredentialCleaner({
    String? configDirectory,
    Map<String, String?>? environment,
    EnvironmentVariableRemover? removeEnvironmentVariables,
  }) : configDirectory = configDirectory ?? defaultConfigDirectory(),
       environment = Map<String, String?>.of(
         environment ?? Platform.environment,
       ),
       removeEnvironmentVariables =
           removeEnvironmentVariables ?? _removeEnvironmentVariablesViaPowerShell;

  /// Local key files written by pre-OpenRouter builds.
  static const List<String> localFileNames = <String>[
    'google_ai_key.dpapi',
    'google_ai_key.dpapi.metadata.json',
    'openai_key.dpapi',
    'openai_key.dpapi.metadata.json',
  ];

  /// Environment variables set by pre-OpenRouter builds.
  static const List<String> environmentVariableNames = <String>[
    'GEMINI_API_KEY',
    'GOOGLE_API_KEY',
    'GOOGLE_AI_API_KEY',
    'GOOGLE_GEMINI_API_KEY',
    'OPENAI_API_KEY',
    'OPENAI_KEY',
    'NINETY_NINE_OPENAI_KEY',
    'ANTHROPIC_API_KEY',
  ];

  final String configDirectory;
  final Map<String, String?> environment;
  final EnvironmentVariableRemover removeEnvironmentVariables;
  final Set<String> _removedEnvironmentNames = <String>{};

  static String defaultConfigDirectory() {
    final localAppData = Platform.environment['LOCALAPPDATA']?.trim();
    if (localAppData == null || localAppData.isEmpty) {
      throw const LegacyCredentialCleanupException(
        'Windows 사용자 설정 폴더를 찾지 못했습니다.',
      );
    }
    return p.join(localAppData, 'NinetyNineSeller', 'config');
  }

  List<String> _existingLocalFiles() {
    return localFileNames.where(
      (name) => File(p.join(configDirectory, name)).existsSync(),
    ).toList();
  }

  List<String> _existingEnvironmentVariables() {
    return environmentVariableNames.where((name) {
      if (_removedEnvironmentNames.contains(name)) return false;
      final value = environment[name]?.trim();
      return value != null && value.isNotEmpty;
    }).toList();
  }

  @override
  Future<LegacyCredentialSnapshot> snapshot() async {
    return LegacyCredentialSnapshot(
      localFiles: _existingLocalFiles(),
      environmentNames: _existingEnvironmentVariables(),
    );
  }

  @override
  Future<LegacyCredentialCleanupResult> deleteAll() async {
    final deletedLocal = <String>[];
    final errors = <String>[];
    for (final name in localFileNames) {
      final file = File(p.join(configDirectory, name));
      try {
        if (await file.exists()) {
          await file.delete();
          deletedLocal.add(name);
        }
      } on Object {
        errors.add('로컬 파일 삭제 실패: $name');
      }
    }

    final envNames = _existingEnvironmentVariables();
    final deletedEnv = <String>[];
    if (envNames.isNotEmpty) {
      try {
        final removed = await removeEnvironmentVariables(envNames);
        deletedEnv.addAll(removed);
        _removedEnvironmentNames.addAll(removed);
      } on LegacyCredentialCleanupException catch (error) {
        errors.add(error.message);
      } on Object {
        errors.add('환경변수 삭제에 실패했습니다.');
      }
    }

    return LegacyCredentialCleanupResult(
      deletedLocalFiles: deletedLocal,
      deletedEnvironmentNames: deletedEnv,
      errors: errors,
    );
  }

  static Future<List<String>> _removeEnvironmentVariablesViaPowerShell(
    List<String> names,
  ) async {
    late final Process process;
    try {
      process = await Process.start('powershell.exe', <String>[
        '-NoProfile',
        '-NonInteractive',
        '-ExecutionPolicy',
        'Bypass',
        '-Command',
        _removeEnvironmentScript,
      ], mode: ProcessStartMode.normal);
    } on ProcessException {
      throw const LegacyCredentialCleanupException(
        '환경변수 정리를 위한 PowerShell을 시작하지 못했습니다.',
      );
    }

    process.stdin.write(jsonEncode(names));
    await process.stdin.close();
    final stdoutFuture = process.stdout.transform(utf8.decoder).join();
    final stderrFuture = process.stderr.transform(utf8.decoder).join();
    final exitCode = await process.exitCode;
    final output = (await stdoutFuture).trim();
    await stderrFuture;
    if (exitCode != 0) {
      throw const LegacyCredentialCleanupException(
        '환경변수 정리에 실패했습니다.',
      );
    }
    return output.isEmpty ? <String>[] : LineSplitter.split(output).toList();
  }
}

const _removeEnvironmentScript = r'''
$ErrorActionPreference = 'Continue'
$names = [Console]::In.ReadToEnd() | ConvertFrom-Json
foreach ($n in $names) {
  $removed = $false
  try {
    [Environment]::SetEnvironmentVariable($n, $null, 'User')
    if (-not [Environment]::GetEnvironmentVariable($n, 'User')) { $removed = $true }
  } catch {}
  if (-not $removed) {
    try {
      [Environment]::SetEnvironmentVariable($n, $null, 'Machine')
      if (-not [Environment]::GetEnvironmentVariable($n, 'Machine')) { $removed = $true }
    } catch {}
  }
  if ($removed) { Write-Output $n }
}
''';
