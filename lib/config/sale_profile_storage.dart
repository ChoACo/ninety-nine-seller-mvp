import 'package:shared_preferences/shared_preferences.dart';

import '../models/workflow_models.dart';

extension SaleProfileLabel on SaleProfile {
  String get label => switch (this) {
    SaleProfile.general => '일반',
    SaleProfile.fast => '빠른 판매',
    SaleProfile.clearance => '재고 정리',
  };
}

class SaleProfileStorage {
  const SaleProfileStorage();

  static const preferenceKey = 'sale_profile';

  Future<SaleProfile> load() async {
    final preferences = await SharedPreferences.getInstance();
    return saleProfileFromStorage(preferences.getString(preferenceKey));
  }

  Future<void> save(SaleProfile profile) async {
    final preferences = await SharedPreferences.getInstance();
    await preferences.setString(preferenceKey, profile.name);
  }
}
