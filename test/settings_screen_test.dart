import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ninety_nine_seller_mvp/screens/settings_screen.dart';
import 'package:ninety_nine_seller_mvp/models/smart_grouping_settings.dart';
import 'package:ninety_nine_seller_mvp/services/grouping_cache_service.dart';
import 'package:ninety_nine_seller_mvp/services/openai_connection_service.dart';
import 'package:ninety_nine_seller_mvp/services/openai_credential_store.dart';
import 'package:ninety_nine_seller_mvp/services/smart_grouping_settings_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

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

      expect(find.text('NinetyNineSeller 설정'), findsOneWidget);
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

  testWidgets('smart grouping settings are visible, saved, and cache clears', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final settingsStore = _MemorySettingsStore();
    final cache = _MemoryGroupingCache();
    await tester.pumpWidget(
      MaterialApp(
        home: SettingsScreen(
          credentialStore: _MemoryCredentialStore(),
          connectionChecker: const _SuccessfulConnectionChecker(),
          smartGroupingSettingsStore: settingsStore,
          groupingCache: cache,
          checkForUpdatesOnStart: false,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('스마트 사진 분류'), findsOneWidget);
    expect(find.text('세션당 최대 API 요청'), findsOneWidget);
    expect(find.text('요청당 최대 경계'), findsOneWidget);
    final localOnly = find.byKey(const Key('smart-local-only-toggle'));
    await tester.ensureVisible(localOnly);
    await tester.tap(localOnly);
    await tester.pumpAndSettle();
    expect(settingsStore.value.localOnly, isTrue);

    final clear = find.byKey(const Key('clear-smart-grouping-cache-button'));
    await tester.ensureVisible(clear);
    await tester.tap(clear);
    await tester.pumpAndSettle();
    expect(cache.clearCalls, 1);
  });

  test('smart grouping choices persist in shared preferences', () async {
    SharedPreferences.setMockInitialValues({});
    const store = SharedPreferencesSmartGroupingSettingsStore();
    const expected = SmartGroupingSettings(
      apiAssistEnabled: false,
      maxApiRequests: 1,
      maxBoundariesPerRequest: 2,
      highResolutionReviewAllowed: true,
      localOnly: true,
    );
    await store.save(expected);
    final restored = await store.load();

    expect(restored.apiAssistEnabled, isFalse);
    expect(restored.maxApiRequests, 1);
    expect(restored.maxBoundariesPerRequest, 2);
    expect(restored.highResolutionReviewAllowed, isTrue);
    expect(restored.localOnly, isTrue);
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

final class _MemorySettingsStore implements SmartGroupingSettingsStore {
  SmartGroupingSettings value = const SmartGroupingSettings();

  @override
  Future<SmartGroupingSettings> load() async => value;

  @override
  Future<void> save(SmartGroupingSettings settings) async {
    value = settings;
  }
}

final class _MemoryGroupingCache implements GroupingCache {
  int clearCalls = 0;

  @override
  Future<void> clear() async {
    clearCalls++;
  }

  @override
  Future<CachedBoundaryDecision?> read(String key) async => null;

  @override
  Future<void> write(String key, CachedBoundaryDecision value) async {}
}
