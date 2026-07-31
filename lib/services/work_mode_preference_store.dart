import 'package:shared_preferences/shared_preferences.dart';

import '../models/seller_work_mode.dart';

abstract interface class WorkModePreferenceStore {
  Future<SellerWorkMode> loadWorkMode();

  Future<void> saveWorkMode(SellerWorkMode mode);
}

final class SharedPreferencesWorkModePreferenceStore
    implements WorkModePreferenceStore {
  static const String workModePreferenceKey = 'ninety_nine_seller.work_mode';

  @override
  Future<SellerWorkMode> loadWorkMode() async {
    final preferences = await SharedPreferences.getInstance();
    return SellerWorkMode.fromStorage(
      preferences.getString(workModePreferenceKey),
    );
  }

  @override
  Future<void> saveWorkMode(SellerWorkMode mode) async {
    final preferences = await SharedPreferences.getInstance();
    final saved = await preferences.setString(
      workModePreferenceKey,
      mode.storageValue,
    );
    if (!saved) {
      throw StateError('작업 모드 설정을 저장하지 못했습니다.');
    }
  }
}
