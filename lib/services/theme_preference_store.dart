import 'package:shared_preferences/shared_preferences.dart';

abstract interface class ThemePreferenceStore {
  Future<bool> loadDarkMode();

  Future<void> saveDarkMode(bool enabled);
}

final class SharedPreferencesThemePreferenceStore
    implements ThemePreferenceStore {
  static const String darkModePreferenceKey =
      'ninety_nine_seller.dark_mode_enabled';

  @override
  Future<bool> loadDarkMode() async {
    final preferences = await SharedPreferences.getInstance();
    return preferences.getBool(darkModePreferenceKey) ?? false;
  }

  @override
  Future<void> saveDarkMode(bool enabled) async {
    final preferences = await SharedPreferences.getInstance();
    final saved = await preferences.setBool(darkModePreferenceKey, enabled);
    if (!saved) {
      throw StateError('다크 모드 설정을 저장하지 못했습니다.');
    }
  }
}
