import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import 'bunjang_automation_models.dart';
import 'bunjang_registration_guard.dart';
import 'bunjang_session_store.dart';

abstract interface class BunjangMassUploadAutomation {
  Future<bool> hasSavedSession();
  Future<BunjangAutomationResult> connectSession();
  Future<BunjangAutomationResult> register(BunjangMassUploadRequest request);
  Future<void> clearSession();
}

abstract interface class BunjangBrowserRunner {
  Future<Map<String, Object?>> run(
    Map<String, Object?> command, {
    required Duration timeout,
  });
}

final class BunjangBrowserAutomationService
    implements BunjangMassUploadAutomation {
  BunjangBrowserAutomationService({
    BunjangSessionStore? sessionStore,
    BunjangRegistrationGuard? registrationGuard,
    BunjangBrowserRunner? runner,
    String? browserProfilePath,
  }) : sessionStore = sessionStore ?? WindowsDpapiBunjangSessionStore(),
       registrationGuard = registrationGuard ?? BunjangRegistrationGuard(),
       runner = runner ?? NodeBunjangBrowserRunner(),
       browserProfilePath = browserProfilePath ?? defaultBrowserProfilePath();

  static const targetUrl =
      'https://seller.bunjang.co.kr/proshop/feature/mass-upload/upload';
  static const mobileHomeUrl = 'https://m.bunjang.co.kr/';
  static const mobileLoginUrl = 'https://m.bunjang.co.kr/login?header=true';

  final BunjangSessionStore sessionStore;
  final BunjangRegistrationGuard registrationGuard;
  final BunjangBrowserRunner runner;
  final String browserProfilePath;

  static String defaultBrowserProfilePath() {
    final localAppData = Platform.environment['LOCALAPPDATA']?.trim();
    if (localAppData == null || localAppData.isEmpty) {
      throw const BunjangAutomationException('Windows 사용자 설정 폴더를 찾지 못했습니다.');
    }
    return p.join(
      localAppData,
      'NinetyNineSeller',
      'data',
      'bunjang-browser-profile-v1',
    );
  }

  @override
  Future<bool> hasSavedSession() => sessionStore.isConfigured();

  @override
  Future<BunjangAutomationResult> connectSession() async {
    Map<String, Object?>? savedState;
    try {
      savedState = await sessionStore.read();
    } on BunjangAutomationException {
      // The explicit connect action replaces an empty/corrupt old session.
      savedState = null;
    }
    final response = await runner.run(<String, Object?>{
      'command': 'captureSession',
      'targetUrl': targetUrl,
      'mobileHomeUrl': mobileHomeUrl,
      'loginUrl': mobileLoginUrl,
      'userDataDir': browserProfilePath,
      if (savedState != null) 'storageState': savedState,
    }, timeout: const Duration(minutes: 12));
    _throwIfFailed(response);
    final storageState = response['storageState'];
    if (storageState is! Map ||
        !hasRestorableBunjangSessionState(storageState)) {
      throw const BunjangAutomationException('브라우저에서 로그인 세션을 받지 못했습니다.');
    }
    await sessionStore.write(Map<String, Object?>.from(storageState));
    final verifiedState = await sessionStore.read();
    if (verifiedState == null ||
        !hasRestorableBunjangSessionState(verifiedState)) {
      throw const BunjangAutomationException(
        '번개장터 로그인 세션을 저장한 후 다시 읽지 못했습니다.',
        code: 'session_write_verification_failed',
      );
    }
    return BunjangAutomationResult(
      phase: BunjangAutomationPhase.sessionConnected,
      message:
          response['message']?.toString() ?? '번개장터 모바일 로그인 세션을 안전하게 저장했습니다.',
    );
  }

  @override
  Future<BunjangAutomationResult> register(
    BunjangMassUploadRequest request,
  ) async {
    final permit = await registrationGuard.prepare(request);
    final storageState = await sessionStore.read();
    if (storageState == null) {
      throw const BunjangAutomationException(
        '저장된 번개장터 로그인 세션이 없습니다. 먼저 로그인을 연결해 주세요.',
        code: 'session_missing',
      );
    }
    final response = await runner.run(<String, Object?>{
      'command': 'massUpload',
      'targetUrl': targetUrl,
      'storageState': storageState,
      'userDataDir': browserProfilePath,
      'xlsxPath': File(request.xlsxPath).absolute.path,
      'imagePaths': request.imagePaths
          .map((path) => File(path).absolute.path)
          .toList(growable: false),
      'expectedProductCount': request.productCount,
      'phaseDelayMilliseconds': permit.phaseDelayMilliseconds,
      'confirmFinalRegistration': request.confirmFinalRegistration,
    }, timeout: const Duration(minutes: 30));
    _throwIfFailed(response);
    final phase = response['phase']?.toString();
    if (phase != 'submitted') {
      throw const BunjangAutomationException('전체 상품 등록 버튼이 실행되지 않았습니다.');
    }
    // The external side effect has occurred. Record the attempt even when the
    // remote site later rejects individual rows, preventing accidental replay.
    await registrationGuard.markSubmitted(permit);
    final refreshedState = response['storageState'];
    if (refreshedState is Map) {
      await sessionStore.write(Map<String, Object?>.from(refreshedState));
    }
    return BunjangAutomationResult(
      phase: BunjangAutomationPhase.submitted,
      message:
          response['message']?.toString() ??
          '전체 상품 등록을 요청했습니다. 판매자센터 결과를 확인해 주세요.',
    );
  }

  @override
  Future<void> clearSession() => sessionStore.delete();

  static void _throwIfFailed(Map<String, Object?> response) {
    if (response['ok'] == true) return;
    throw BunjangAutomationException(
      response['message']?.toString() ?? '번개장터 브라우저 자동화에 실패했습니다.',
      code: response['code']?.toString(),
    );
  }
}

final class NodeBunjangBrowserRunner implements BunjangBrowserRunner {
  NodeBunjangBrowserRunner({String? nodeExecutable, String? scriptPath})
    : nodeExecutable = nodeExecutable ?? 'node',
      scriptPath = scriptPath ?? defaultScriptPath();

  final String nodeExecutable;
  final String scriptPath;

  static String defaultScriptPath() {
    final override = Platform.environment['BUNJANG_RPA_RUNNER']?.trim();
    if (override != null && override.isNotEmpty) return override;
    final executableDirectory = File(Platform.resolvedExecutable).parent.path;
    final candidates = <String>[
      p.join(Directory.current.path, 'tool', 'bunjang_rpa', 'runner.mjs'),
      p.join(
        executableDirectory,
        'data',
        'flutter_assets',
        'tool',
        'bunjang_rpa',
        'runner.mjs',
      ),
    ];
    return candidates.firstWhere(
      (candidate) => File(candidate).existsSync(),
      orElse: () => candidates.first,
    );
  }

  @override
  Future<Map<String, Object?>> run(
    Map<String, Object?> command, {
    required Duration timeout,
  }) async {
    final script = File(await _prepareRuntime());
    if (!await script.exists()) {
      throw const BunjangAutomationException('번개장터 브라우저 실행기를 찾지 못했습니다.');
    }
    late final Process process;
    try {
      process = await Process.start(nodeExecutable, <String>[script.path]);
    } on ProcessException {
      throw const BunjangAutomationException(
        'Node.js를 시작하지 못했습니다. 번개장터 RPA 실행 환경을 확인해 주세요.',
      );
    }
    process.stdin.writeln(jsonEncode(command));
    await process.stdin.close();
    final outputFuture = process.stdout.transform(utf8.decoder).join();
    final errorFuture = process.stderr.transform(utf8.decoder).join();
    try {
      final values = await Future.wait<Object>(<Future<Object>>[
        process.exitCode,
        outputFuture,
        errorFuture,
      ]).timeout(timeout);
      final exitCode = values[0] as int;
      final output = (values[1] as String).trim();
      final error = _safeProcessMessage(values[2] as String);
      if (output.isEmpty) {
        throw BunjangAutomationException(
          error.isEmpty ? '브라우저 실행기가 응답하지 않았습니다.' : error,
        );
      }
      final line = output.split(RegExp(r'[\r\n]+')).last;
      final decoded = jsonDecode(line);
      if (decoded is! Map) throw const FormatException();
      final response = Map<String, Object?>.from(decoded);
      if (exitCode != 0 && response['ok'] != false) {
        throw BunjangAutomationException(
          error.isEmpty ? '브라우저 실행기가 비정상 종료되었습니다.' : error,
        );
      }
      return response;
    } on TimeoutException {
      process.kill();
      throw const BunjangAutomationException(
        '브라우저 작업 시간이 초과되었습니다. 업로드 상태를 직접 확인해 주세요.',
        code: 'timeout',
      );
    } on FormatException {
      throw const BunjangAutomationException('브라우저 실행기 응답 형식이 올바르지 않습니다.');
    }
  }

  Future<String> _prepareRuntime() async {
    final source = File(scriptPath);
    if (!await source.exists()) return scriptPath;
    final sourceDirectory = source.parent.path;
    if (await File(
      p.join(
        sourceDirectory,
        'node_modules',
        'playwright-core',
        'package.json',
      ),
    ).exists()) {
      return source.path;
    }

    final localAppData = Platform.environment['LOCALAPPDATA']?.trim();
    if (localAppData == null || localAppData.isEmpty) {
      throw const BunjangAutomationException('브라우저 자동화 런타임 폴더를 찾지 못했습니다.');
    }
    final runtimeDirectory = Directory(
      p.join(localAppData, 'NinetyNineSeller', 'runtime', 'bunjang-rpa-v1'),
    );
    await runtimeDirectory.create(recursive: true);
    for (final name in <String>[
      'runner.mjs',
      'package.json',
      'package-lock.json',
    ]) {
      final bundled = File(p.join(sourceDirectory, name));
      if (!await bundled.exists()) {
        throw const BunjangAutomationException('브라우저 자동화 런타임 파일이 누락되었습니다.');
      }
      await bundled.copy(p.join(runtimeDirectory.path, name));
    }
    final installedPackage = File(
      p.join(
        runtimeDirectory.path,
        'node_modules',
        'playwright-core',
        'package.json',
      ),
    );
    if (!await installedPackage.exists()) {
      late final ProcessResult installation;
      try {
        installation = await Process.run(
          Platform.isWindows ? 'npm.cmd' : 'npm',
          const <String>[
            'ci',
            '--omit=dev',
            '--ignore-scripts',
            '--no-audit',
            '--no-fund',
          ],
          workingDirectory: runtimeDirectory.path,
        ).timeout(const Duration(minutes: 3));
      } on Object {
        throw const BunjangAutomationException(
          '브라우저 자동화 구성요소를 설치하지 못했습니다. Node.js와 인터넷 연결을 확인해 주세요.',
        );
      }
      if (installation.exitCode != 0 || !await installedPackage.exists()) {
        throw const BunjangAutomationException(
          '브라우저 자동화 구성요소를 설치하지 못했습니다. Node.js와 인터넷 연결을 확인해 주세요.',
        );
      }
    }
    return p.join(runtimeDirectory.path, 'runner.mjs');
  }
}

String _safeProcessMessage(String value) {
  final normalized = value.replaceAll(RegExp(r'\s+'), ' ').trim();
  if (normalized.isEmpty) return '';
  return normalized.length <= 240 ? normalized : normalized.substring(0, 240);
}
