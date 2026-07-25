import 'package:shared_preferences/shared_preferences.dart';

enum ShopMode {
  myShop('나인티나인 빈티지'),
  damiShop('다미네 옷가게'),
  bunjang('번장');

  const ShopMode(this.label);

  final String label;

  String get displayName => label;
}

class ShopModeStorage {
  static const String preferenceKey = 'shop_mode';

  const ShopModeStorage();

  Future<ShopMode> load() async {
    final preferences = await SharedPreferences.getInstance();
    final savedMode = preferences.getString(preferenceKey);

    return ShopMode.values.firstWhere(
      (mode) => mode.name == savedMode,
      orElse: () => ShopMode.myShop,
    );
  }

  Future<void> save(ShopMode mode) async {
    final preferences = await SharedPreferences.getInstance();
    await preferences.setString(preferenceKey, mode.name);
  }
}
