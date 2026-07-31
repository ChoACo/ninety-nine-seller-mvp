import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ninety_nine_seller_mvp/main.dart';
import 'package:ninety_nine_seller_mvp/services/theme_preference_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets(
    'main is default and product, Excel, settings tabs open from the left',
    (tester) async {
      final store = _MemoryThemePreferenceStore();
      await tester.pumpWidget(NinetyNineSellerApp(themePreferenceStore: store));
      await tester.pumpAndSettle();

      expect(find.text('사진 폴더를 선택해 주세요'), findsOneWidget);
      expect(find.text('OpenAI API 키'), findsNothing);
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

      await tester.tap(
        find.byKey(const Key('product-analysis-navigation-tab')),
      );
      await tester.pumpAndSettle();
      expect(find.text('확인할 상품이 없습니다'), findsOneWidget);

      await tester.tap(find.byKey(const Key('excel-export-navigation-tab')));
      await tester.pumpAndSettle();
      expect(find.text('번개장터 엑셀 양식'), findsOneWidget);

      await tester.tap(find.byKey(const Key('settings-navigation-tab')));
      await tester.pumpAndSettle();

      expect(find.text('밴드용 판매기 설정'), findsOneWidget);
      expect(find.text('OpenAI API 키'), findsOneWidget);
      expect(find.text('메인 화면'), findsNothing);
    },
  );

  testWidgets('dark mode switches the monochrome theme and saves the choice', (
    tester,
  ) async {
    final store = _MemoryThemePreferenceStore();
    await tester.pumpWidget(NinetyNineSellerApp(themePreferenceStore: store));
    await tester.pumpAndSettle();

    expect(
      Theme.of(tester.element(find.text('사진 폴더를 선택해 주세요'))).brightness,
      Brightness.light,
    );
    await tester.tap(find.byKey(const Key('dark-mode-toggle')));
    await tester.pumpAndSettle();

    expect(store.savedDarkMode, isTrue);
    expect(find.text('활성화됨'), findsOneWidget);
    expect(
      Theme.of(tester.element(find.text('사진 폴더를 선택해 주세요'))).brightness,
      Brightness.dark,
    );

    await tester.pumpWidget(
      NinetyNineSellerApp(
        initialDarkModeEnabled: store.savedDarkMode!,
        themePreferenceStore: store,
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
    'shared preferences permanently restores the dark-mode choice',
    () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final firstStore = SharedPreferencesThemePreferenceStore();
      await firstStore.saveDarkMode(true);

      final restartedStore = SharedPreferencesThemePreferenceStore();
      expect(await restartedStore.loadDarkMode(), isTrue);

      await restartedStore.saveDarkMode(false);
      expect(await firstStore.loadDarkMode(), isFalse);
    },
  );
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
