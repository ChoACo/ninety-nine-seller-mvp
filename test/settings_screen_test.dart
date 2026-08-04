import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ninety_nine_seller_mvp/screens/settings_screen.dart';
import 'package:ninety_nine_seller_mvp/services/legacy_credential_cleanup_service.dart';
import 'package:ninety_nine_seller_mvp/services/openrouter/api_quota_monitor.dart';
import 'package:ninety_nine_seller_mvp/services/openrouter/openrouter_connection_service.dart';
import 'package:ninety_nine_seller_mvp/services/openrouter/openrouter_credential_store.dart';
import 'package:ninety_nine_seller_mvp/services/openrouter/unified_llm_client.dart';

void main() {
  testWidgets(
    'settings-only app saves and replaces the OpenRouter master key without displaying it',
    (tester) async {
      final store = _MemoryOpenRouterCredentialStore();
      await tester.pumpWidget(
        MaterialApp(
          home: SettingsScreen(
            openRouterCredentialStore: store,
            checkForUpdatesOnStart: false,
          ),
        ),
      );
      await tester.pumpAndSettle();
      await _scrollToOpenRouter(tester);

      expect(find.text('밴드용 판매기 설정'), findsOneWidget);
      expect(find.text('OpenRouter 저장 상태: 저장되지 않음'), findsOneWidget);
      const firstKey =
          'sk-or-v1-test-first-secret-abcdefghijklmnopqrstuvwxyz0123456789';
      final fieldFinder = find.byKey(const Key('openrouter-api-key-field'));
      final field = tester.widget<TextField>(fieldFinder);
      expect(field.obscureText, isTrue);

      await tester.enterText(fieldFinder, firstKey);
      await tester.tap(find.byKey(const Key('save-openrouter-api-key-button')));
      await tester.pumpAndSettle();

      expect(store.key, firstKey);
      expect(tester.widget<TextField>(fieldFinder).controller!.text, isEmpty);
      expect(find.text(firstKey), findsNothing);
      expect(find.text('OpenRouter 저장 상태: 저장됨'), findsOneWidget);

      const replacementKey =
          'sk-or-v1-test-replacement-secret-abcdefghijklmnopqrstuvwxyz0123456789';
      await tester.enterText(fieldFinder, replacementKey);
      await tester.tap(find.byKey(const Key('save-openrouter-api-key-button')));
      await tester.pumpAndSettle();

      expect(store.key, replacementKey);
      expect(store.writes, 2);
      expect(find.text(replacementKey), findsNothing);
    },
  );

  testWidgets('connection failures are redacted before UI and metadata', (
    tester,
  ) async {
    const key =
        'sk-or-v1-test-never-show-this-secret-abcdefghijklmnopqrstuvwxyz0123456789';
    final store = _MemoryOpenRouterCredentialStore()..key = key;
    await tester.pumpWidget(
      MaterialApp(
        home: SettingsScreen(
          openRouterCredentialStore: store,
          openRouterConnectionTester: (_) async =>
              const OpenRouterConnectionResult(
            succeeded: false,
            error: 'Bearer sk-or-v1-test-never-show-this-secret-abcdefghijklmnopqrstuvwxyz0123456789',
          ),
          checkForUpdatesOnStart: false,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await _scrollToOpenRouter(tester);

    await tester.tap(find.byKey(const Key('test-openrouter-api-key-button')));
    await tester.pumpAndSettle();

    expect(store.lastConnectionMessage, isNot(contains(key)));
    expect(store.lastConnectionMessage, contains('Bearer ***'));
    expect(find.textContaining(key), findsNothing);
  });

  testWidgets(
    'OpenRouter connection test probes the master key and refreshes the HP bar',
    (tester) async {
      const savedKey =
          'sk-or-v1-test-saved-secret-abcdefghijklmnopqrstuvwxyz0123456789';
      final store = _MemoryOpenRouterCredentialStore()..key = savedKey;
      final monitor = ApiQuotaMonitor();
      String? probedKey;
      await tester.pumpWidget(
        MaterialApp(
          home: SettingsScreen(
            openRouterCredentialStore: store,
            openRouterConnectionTester: (key) async {
              probedKey = key;
              return const OpenRouterConnectionResult(
                succeeded: true,
                summary: '잔여 한도 142 / 200',
                rateLimit: LlmRateLimitSnapshot(
                  limitRequests: 200,
                  remainingRequests: 142,
                ),
              );
            },
            apiQuotaMonitor: monitor,
            checkForUpdatesOnStart: false,
          ),
        ),
      );
      await tester.pumpAndSettle();
      await _scrollToOpenRouter(tester);

      await tester.tap(find.byKey(const Key('test-openrouter-api-key-button')));
      await tester.pumpAndSettle();

      expect(probedKey, savedKey);
      expect(store.lastConnectionSucceeded, isTrue);
      expect(store.lastConnectionMessage, contains('잔여 한도 142 / 200'));
      expect(monitor.remaining, 142);
      expect(monitor.limit, 200);
      expect(find.text('API HP: 142 / 200'), findsOneWidget);
      expect(find.textContaining('연결 성공!'), findsOneWidget);
    },
  );

  testWidgets(
    'OpenRouter connection test shows the credit balance from /api/v1/key',
    (tester) async {
      const savedKey =
          'sk-or-v1-test-credit-secret-abcdefghijklmnopqrstuvwxyz0123456789';
      final store = _MemoryOpenRouterCredentialStore()..key = savedKey;
      final monitor = ApiQuotaMonitor();
      String? probedKey;
      await tester.pumpWidget(
        MaterialApp(
          home: SettingsScreen(
            openRouterCredentialStore: store,
            openRouterConnectionTester: (key) async {
              probedKey = key;
              return const OpenRouterConnectionResult(
                succeeded: true,
                summary: '잔여 크레딧 \$87.66 / \$100.00',
                credit: LlmCreditSnapshot(
                  remaining: 87.66,
                  limit: 100,
                  usage: 12.34,
                ),
              );
            },
            apiQuotaMonitor: monitor,
            checkForUpdatesOnStart: false,
          ),
        ),
      );
      await tester.pumpAndSettle();
      await _scrollToOpenRouter(tester);

      await tester.tap(find.byKey(const Key('test-openrouter-api-key-button')));
      await tester.pumpAndSettle();

      expect(probedKey, savedKey);
      expect(store.lastConnectionSucceeded, isTrue);
      expect(store.lastConnectionMessage, contains('잔여 크레딧 \$87.66'));
      expect(monitor.creditRemaining, 87.66);
      expect(monitor.creditLimit, 100);
      expect(find.text('API HP: \$87.66 / \$100.00'), findsOneWidget);
      expect(find.textContaining('연결 성공!'), findsOneWidget);
    },
  );

  testWidgets(
    'legacy Gemini/OpenAI keys are listed and deleted with confirmation',
    (tester) async {
      final cleaner = _FakeLegacyCredentialCleaner(
        current: const LegacyCredentialSnapshot(
          localFiles: <String>['google_ai_key.dpapi', 'openai_key.dpapi'],
          environmentNames: <String>['OPENAI_API_KEY'],
        ),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: SettingsScreen(
            openRouterCredentialStore: _MemoryOpenRouterCredentialStore(),
            legacyCredentialCleaner: cleaner,
            checkForUpdatesOnStart: false,
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(
        find.byKey(const Key('delete-legacy-keys-button')),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();

      expect(find.text('발견된 레거시 키 3개'), findsOneWidget);
      expect(find.textContaining('google_ai_key.dpapi'), findsOneWidget);
      expect(find.textContaining('OPENAI_API_KEY'), findsOneWidget);

      await tester.tap(find.byKey(const Key('delete-legacy-keys-button')));
      await tester.pumpAndSettle();
      expect(find.text('레거시 AI 키 삭제'), findsOneWidget);

      await tester.tap(find.widgetWithText(FilledButton, '삭제'));
      await tester.pumpAndSettle();

      expect(cleaner.deleteCount, 1);
      expect(find.textContaining('3개를 삭제했습니다'), findsOneWidget);

      await tester.scrollUntilVisible(
        find.byKey(const Key('legacy-cleanup-empty')),
        -300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('legacy-cleanup-empty')),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'OpenRouter connection failure redacts the key and records the outcome',
    (tester) async {
      const key =
          'sk-or-v1-test-leak-secret-abcdefghijklmnopqrstuvwxyz0123456789';
      final store = _MemoryOpenRouterCredentialStore()..key = key;
      final monitor = ApiQuotaMonitor();
      await tester.pumpWidget(
        MaterialApp(
          home: SettingsScreen(
            openRouterCredentialStore: store,
            openRouterConnectionTester: (_) async =>
                const OpenRouterConnectionResult(
                  succeeded: false,
                  error: 'Bearer sk-or-v1-test-leak-secret-abcdefghijklmnopqrstuvwxyz0123456789',
                ),
            apiQuotaMonitor: monitor,
            checkForUpdatesOnStart: false,
          ),
        ),
      );
      await tester.pumpAndSettle();
      await _scrollToOpenRouter(tester);

      await tester.tap(find.byKey(const Key('test-openrouter-api-key-button')));
      await tester.pumpAndSettle();

      expect(store.lastConnectionSucceeded, isFalse);
      expect(store.lastConnectionMessage, isNot(contains(key)));
      expect(store.lastConnectionMessage, contains('Bearer ***'));
      expect(find.textContaining(key), findsNothing);
      expect(find.textContaining('연결 실패:'), findsOneWidget);
      expect(monitor.remaining, isNull);
    },
  );
}

final class _MemoryOpenRouterCredentialStore
    implements OpenRouterCredentialStore {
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
  Future<OpenRouterCredentialMetadata> metadata() async =>
      OpenRouterCredentialMetadata(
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
    key = validateOpenRouterApiKey(apiKey);
    writes++;
  }
}

final class _FakeLegacyCredentialCleaner implements LegacyCredentialCleaner {
  _FakeLegacyCredentialCleaner({required this.current});

  LegacyCredentialSnapshot current;
  int deleteCount = 0;

  @override
  Future<LegacyCredentialSnapshot> snapshot() async => current;

  @override
  Future<LegacyCredentialCleanupResult> deleteAll() async {
    deleteCount++;
    current = const LegacyCredentialSnapshot(
      localFiles: <String>[],
      environmentNames: <String>[],
    );
    return const LegacyCredentialCleanupResult(
      deletedLocalFiles: <String>[
        'google_ai_key.dpapi',
        'openai_key.dpapi',
      ],
      deletedEnvironmentNames: <String>['OPENAI_API_KEY'],
    );
  }
}

Future<void> _scrollToOpenRouter(WidgetTester tester) async {
  await tester.scrollUntilVisible(
    find.byKey(const Key('openrouter-api-key-field')),
    300,
    scrollable: find.byType(Scrollable).first,
  );
  await tester.pumpAndSettle();
}
