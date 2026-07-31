import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ninety_nine_seller_mvp/screens/settings_screen.dart';
import 'package:ninety_nine_seller_mvp/services/openai_connection_service.dart';
import 'package:ninety_nine_seller_mvp/services/openai_credential_store.dart';

void main() {
  testWidgets(
    'settings-only app saves and replaces a key without displaying it',
    (tester) async {
      final store = _MemoryCredentialStore();
      await tester.pumpWidget(
        MaterialApp(
          home: SettingsScreen(
            credentialStore: store,
            connectionChecker: const _SuccessfulConnectionChecker(),
            checkForUpdatesOnStart: false,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('밴드용 판매기 설정'), findsOneWidget);
      expect(find.text('저장 상태: 저장되지 않음'), findsOneWidget);
      const firstKey = 'sk-local-test-first-secret-abcdefghijklmnopqrstuvwxyz';
      final fieldFinder = find.byKey(const Key('openai-api-key-field'));
      final field = tester.widget<TextField>(fieldFinder);
      expect(field.obscureText, isTrue);

      await tester.enterText(fieldFinder, firstKey);
      await tester.tap(find.byKey(const Key('save-api-key-button')));
      await tester.pumpAndSettle();

      expect(store.key, firstKey);
      expect(tester.widget<TextField>(fieldFinder).controller!.text, isEmpty);
      expect(find.text(firstKey), findsNothing);
      expect(find.text('저장 상태: 저장됨'), findsOneWidget);

      const replacementKey =
          'sk-local-test-replacement-secret-abcdefghijklmnopqrstuvwxyz';
      await tester.enterText(fieldFinder, replacementKey);
      await tester.tap(find.byKey(const Key('save-api-key-button')));
      await tester.pumpAndSettle();

      expect(store.key, replacementKey);
      expect(store.writes, 2);
      expect(tester.widget<TextField>(fieldFinder).controller!.text, isEmpty);
      expect(find.text(replacementKey), findsNothing);
    },
  );

  testWidgets('connection failures are redacted before UI and metadata', (
    tester,
  ) async {
    const key =
        'sk-local-test-never-show-this-secret-abcdefghijklmnopqrstuvwxyz';
    final store = _MemoryCredentialStore()..key = key;
    await tester.pumpWidget(
      MaterialApp(
        home: SettingsScreen(
          credentialStore: store,
          connectionChecker: const _LeakingConnectionChecker(),
          checkForUpdatesOnStart: false,
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('test-api-key-button')));
    await tester.pumpAndSettle();

    expect(store.lastConnectionMessage, isNot(contains(key)));
    expect(store.lastConnectionMessage, contains('Bearer ***'));
    expect(find.textContaining(key), findsNothing);
  });

  testWidgets('explains limited classification-only API use', (tester) async {
    tester.view.physicalSize = const Size(1200, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        home: SettingsScreen(
          credentialStore: _MemoryCredentialStore(),
          connectionChecker: const _SuccessfulConnectionChecker(),
          checkForUpdatesOnStart: false,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('상품 카테고리·사이즈·태그·설명 자동 입력'), findsOneWidget);
    expect(find.textContaining('상품 가격 검색이나 가격 산정에는 사용하지 않습니다'), findsOneWidget);
    expect(find.textContaining('스마트 API 보조'), findsNothing);
  });
}

final class _MemoryCredentialStore implements OpenAiCredentialStore {
  String? key;
  int writes = 0;
  String? lastConnectionMessage;
  bool? lastConnectionSucceeded;

  @override
  Future<void> delete() async {
    key = null;
  }

  @override
  Future<bool> isConfigured() async => key != null;

  @override
  Future<OpenAiCredentialMetadata> metadata() async => OpenAiCredentialMetadata(
    configured: key != null,
    connectionSucceeded: lastConnectionSucceeded,
    connectionMessage: lastConnectionMessage,
  );

  @override
  Future<String?> read() async => key;

  @override
  Future<void> recordConnectionResult({
    required bool succeeded,
    required String message,
  }) async {
    lastConnectionSucceeded = succeeded;
    lastConnectionMessage = redactSensitiveText(message);
  }

  @override
  Future<void> write(String apiKey) async {
    key = validateOpenAiApiKey(apiKey);
    writes++;
  }
}

final class _SuccessfulConnectionChecker implements OpenAiConnectionChecker {
  const _SuccessfulConnectionChecker();

  @override
  Future<void> verify(String apiKey) async {}
}

final class _LeakingConnectionChecker implements OpenAiConnectionChecker {
  const _LeakingConnectionChecker();

  @override
  Future<void> verify(String apiKey) async {
    throw StateError('Bearer $apiKey');
  }
}
