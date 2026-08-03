import 'package:flutter_test/flutter_test.dart';
import 'package:ninety_nine_seller_mvp/services/bunjang_rpa/bunjang_automation_models.dart';
import 'package:ninety_nine_seller_mvp/services/bunjang_rpa/bunjang_browser_automation_service.dart';
import 'package:ninety_nine_seller_mvp/services/bunjang_rpa/bunjang_session_store.dart';

void main() {
  test('mobile login is captured and stored', () async {
    final store = _MemorySessionStore();
    final runner = _RecordingRunner();
    final service = BunjangBrowserAutomationService(
      sessionStore: store,
      runner: runner,
      browserProfilePath: r'C:\test\bunjang-profile',
    );

    final result = await service.connectSession();

    expect(runner.command['command'], 'captureSession');
    expect(
      runner.command['loginUrl'],
      BunjangBrowserAutomationService.mobileLoginUrl,
    );
    expect(
      runner.command['mobileHomeUrl'],
      BunjangBrowserAutomationService.mobileHomeUrl,
    );
    expect(
      runner.command['targetUrl'],
      BunjangBrowserAutomationService.targetUrl,
    );
    expect(runner.command['userDataDir'], r'C:\test\bunjang-profile');
    expect(runner.command, isNot(contains('storageState')));
    expect(store.value, isNotNull);
    expect(result.phase, BunjangAutomationPhase.sessionConnected);
    expect(result.message, contains('모바일 로그인'));
  });

  test('a saved session is restored before asking for login again', () async {
    final existingState = _authState('existing-token');
    final store = _MemorySessionStore()..value = existingState;
    final runner = _RecordingRunner();
    final service = BunjangBrowserAutomationService(
      sessionStore: store,
      runner: runner,
      browserProfilePath: r'C:\test\bunjang-profile',
    );

    await service.connectSession();

    expect(runner.command['storageState'], existingState);
    expect(store.value, isNotNull);
  });

  test('an empty browser state is never reported as a saved login', () async {
    final store = _MemorySessionStore();
    final runner = _RecordingRunner(
      storageState: const {'cookies': <Object?>[], 'origins': <Object?>[]},
    );
    final service = BunjangBrowserAutomationService(
      sessionStore: store,
      runner: runner,
      browserProfilePath: r'C:\test\bunjang-profile',
    );

    await expectLater(
      service.connectSession(),
      throwsA(isA<BunjangAutomationException>()),
    );
    expect(store.value, isNull);
  });
}

final class _RecordingRunner implements BunjangBrowserRunner {
  _RecordingRunner({Map<String, Object?>? storageState})
    : storageState = storageState ?? _authState('new-token');

  final Map<String, Object?> storageState;
  Map<String, Object?> command = const {};

  @override
  Future<Map<String, Object?>> run(
    Map<String, Object?> command, {
    required Duration timeout,
  }) async {
    this.command = command;
    return {
      'ok': true,
      'phase': 'sessionConnected',
      'sellerAccess': null,
      'message': '모바일 로그인을 저장했습니다.',
      'storageState': storageState,
    };
  }
}

Map<String, Object?> _authState(String value) => {
  'cookies': <Object?>[
    <String, Object?>{
      'name': 'session',
      'value': value,
      'domain': '.bunjang.co.kr',
      'path': '/',
      'expires': -1,
    },
  ],
  'origins': <Object?>[],
};

final class _MemorySessionStore implements BunjangSessionStore {
  Map<String, Object?>? value;

  @override
  Future<void> delete() async => value = null;

  @override
  Future<bool> isConfigured() async => value != null;

  @override
  Future<Map<String, Object?>?> read() async => value;

  @override
  Future<void> write(Map<String, Object?> storageState) async {
    value = storageState;
  }
}
