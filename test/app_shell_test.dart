import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ninety_nine_seller_mvp/main.dart';
import 'package:ninety_nine_seller_mvp/services/image_processing/image_worker_pool.dart';
import 'package:ninety_nine_seller_mvp/models/seller_work_mode.dart';
import 'package:ninety_nine_seller_mvp/services/theme_preference_store.dart';
import 'package:ninety_nine_seller_mvp/services/work_mode_preference_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('app owns and closes the injected image worker singleton', (
    tester,
  ) async {
    final pool = ImageWorkerPool(
      workerCount: 1,
      maximumConcurrentDecodes: 1,
      maximumQueuedTasks: 1,
    );
    await tester.pumpWidget(NinetyNineSellerApp(imageWorkerPool: pool));
    expect(pool.isClosed, isFalse);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();

    expect(pool.isClosed, isTrue);
  });

  testWidgets(
    'band and Bunjang workspaces are selected and separated from the left',
    (tester) async {
      final themeStore = _MemoryThemePreferenceStore();
      final workModeStore = _MemoryWorkModePreferenceStore();
      await tester.pumpWidget(
        NinetyNineSellerApp(
          themePreferenceStore: themeStore,
          workModePreferenceStore: workModeStore,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('사진 폴더를 선택해 주세요'), findsOneWidget);
      expect(find.text('밴드 사진 분류'), findsOneWidget);
      expect(
        find.text('밴드 가격으로 사진 분류, 상품 분석과 엑셀 내보내기를 준비합니다.'),
        findsOneWidget,
      );
      expect(find.text('OpenAI API 키'), findsNothing);
      expect(find.byKey(const Key('work-mode-selector')), findsOneWidget);
      expect(find.byKey(const Key('main-navigation-tab')), findsOneWidget);
      expect(
        find.byKey(const Key('product-analysis-navigation-tab')),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('excel-export-navigation-tab')),
        findsOneWidget,
      );
      expect(find.byKey(const Key('settings-navigation-tab')), findsOneWidget);
      expect(
        find.byKey(const Key('open-product-analysis-button')),
        findsOneWidget,
      );

      await tester.tap(
        find.byKey(const Key('product-analysis-navigation-tab')),
      );
      await tester.pumpAndSettle();
      expect(find.text('밴드 상품 분석'), findsOneWidget);

      await tester.tap(find.byKey(const Key('excel-export-navigation-tab')));
      await tester.pumpAndSettle();
      expect(find.text('밴드 엑셀 내보내기'), findsOneWidget);
      expect(find.text('밴드 엑셀 양식'), findsOneWidget);
      expect(
        find.textContaining('밴드 가격: 여성복 3,000원 · 남성복 5,000원'),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('connect-bunjang-session-button')),
        findsNothing,
      );
      expect(find.byKey(const Key('bunjang-mass-upload-button')), findsNothing);

      await tester.tap(find.byKey(const Key('main-navigation-tab')));
      await tester.pumpAndSettle();

      await tester.tap(find.text('번장'));
      await tester.pumpAndSettle();

      expect(workModeStore.savedWorkMode, SellerWorkMode.bunjang);
      expect(find.text('번장 사진 분류'), findsOneWidget);
      expect(find.text('번장 상품 분석과 엑셀 등록을 준비합니다.'), findsOneWidget);
      expect(
        find.byKey(const Key('product-analysis-navigation-tab')),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('excel-export-navigation-tab')),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('open-product-analysis-button')),
        findsOneWidget,
      );

      await tester.tap(
        find.byKey(const Key('product-analysis-navigation-tab')),
      );
      await tester.pumpAndSettle();
      expect(
        find.text('확인할 상품이 없습니다').evaluate().isNotEmpty ||
            find.text('카테고리 정보를 준비하고 있습니다').evaluate().isNotEmpty,
        isTrue,
      );
      expect(find.text('번장 상품 분석'), findsOneWidget);

      await tester.tap(find.byKey(const Key('excel-export-navigation-tab')));
      await tester.pumpAndSettle();
      expect(find.text('번개장터 엑셀 양식'), findsOneWidget);
      expect(find.text('번장 엑셀 내보내기'), findsOneWidget);
      expect(
        find.byKey(const Key('connect-bunjang-session-button')),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('bunjang-mass-upload-button')),
        findsOneWidget,
      );

      await tester.tap(find.byKey(const Key('settings-navigation-tab')));
      await tester.pumpAndSettle();

      expect(find.text('밴드용 판매기 설정'), findsOneWidget);
      expect(find.text('통합 AI 설정 (OpenRouter)'), findsOneWidget);
      expect(find.text('메인 화면'), findsNothing);
    },
  );

  testWidgets('dark mode switches the monochrome theme and saves the choice', (
    tester,
  ) async {
    final themeStore = _MemoryThemePreferenceStore();
    final workModeStore = _MemoryWorkModePreferenceStore();
    await tester.pumpWidget(
      NinetyNineSellerApp(
        themePreferenceStore: themeStore,
        workModePreferenceStore: workModeStore,
      ),
    );
    await tester.pumpAndSettle();

    expect(
      Theme.of(tester.element(find.text('사진 폴더를 선택해 주세요'))).brightness,
      Brightness.light,
    );
    await tester.tap(find.byKey(const Key('dark-mode-toggle')));
    await tester.pumpAndSettle();

    expect(themeStore.savedDarkMode, isTrue);
    expect(find.text('활성화됨'), findsOneWidget);
    expect(
      Theme.of(tester.element(find.text('사진 폴더를 선택해 주세요'))).brightness,
      Brightness.dark,
    );

    await tester.pumpWidget(
      NinetyNineSellerApp(
        initialDarkModeEnabled: themeStore.savedDarkMode!,
        themePreferenceStore: themeStore,
        workModePreferenceStore: workModeStore,
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('활성화됨'), findsOneWidget);
    expect(
      Theme.of(tester.element(find.text('사진 폴더를 선택해 주세요'))).brightness,
      Brightness.dark,
    );
  });

  test(
    'shared preferences permanently restores theme and work-mode choices',
    () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final firstThemeStore = SharedPreferencesThemePreferenceStore();
      final firstWorkModeStore = SharedPreferencesWorkModePreferenceStore();
      await firstThemeStore.saveDarkMode(true);
      await firstWorkModeStore.saveWorkMode(SellerWorkMode.bunjang);

      final restartedThemeStore = SharedPreferencesThemePreferenceStore();
      final restartedWorkModeStore = SharedPreferencesWorkModePreferenceStore();
      expect(await restartedThemeStore.loadDarkMode(), isTrue);
      expect(
        await restartedWorkModeStore.loadWorkMode(),
        SellerWorkMode.bunjang,
      );

      await restartedThemeStore.saveDarkMode(false);
      await restartedWorkModeStore.saveWorkMode(SellerWorkMode.band);
      expect(await firstThemeStore.loadDarkMode(), isFalse);
      expect(await firstWorkModeStore.loadWorkMode(), SellerWorkMode.band);
    },
  );

  test('unknown saved work mode fails closed to band mode', () {
    expect(SellerWorkMode.fromStorage('unknown'), SellerWorkMode.band);
    expect(SellerWorkMode.fromStorage(null), SellerWorkMode.band);
  });
}

final class _MemoryThemePreferenceStore implements ThemePreferenceStore {
  bool? savedDarkMode;

  @override
  Future<bool> loadDarkMode() async => savedDarkMode ?? false;

  @override
  Future<void> saveDarkMode(bool enabled) async {
    savedDarkMode = enabled;
  }
}

final class _MemoryWorkModePreferenceStore implements WorkModePreferenceStore {
  SellerWorkMode? savedWorkMode;

  @override
  Future<SellerWorkMode> loadWorkMode() async {
    return savedWorkMode ?? SellerWorkMode.band;
  }

  @override
  Future<void> saveWorkMode(SellerWorkMode mode) async {
    savedWorkMode = mode;
  }
}
