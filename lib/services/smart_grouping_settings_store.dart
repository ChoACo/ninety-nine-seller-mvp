import 'package:shared_preferences/shared_preferences.dart';

import '../models/smart_grouping_settings.dart';

abstract interface class SmartGroupingSettingsStore {
  Future<SmartGroupingSettings> load();
  Future<void> save(SmartGroupingSettings settings);
}

final class SharedPreferencesSmartGroupingSettingsStore
    implements SmartGroupingSettingsStore {
  const SharedPreferencesSmartGroupingSettingsStore();

  static const _apiAssistKey = 'smart_grouping.api_assist';
  static const _maxRequestsKey = 'smart_grouping.max_requests';
  static const _maxBoundariesKey = 'smart_grouping.max_boundaries';
  static const _highResolutionKey = 'smart_grouping.high_resolution';
  static const _localOnlyKey = 'smart_grouping.local_only';

  @override
  Future<SmartGroupingSettings> load() async {
    final preferences = await SharedPreferences.getInstance();
    return SmartGroupingSettings(
      apiAssistEnabled: preferences.getBool(_apiAssistKey) ?? true,
      maxApiRequests: (preferences.getInt(_maxRequestsKey) ?? 3).clamp(0, 3),
      maxBoundariesPerRequest: (preferences.getInt(_maxBoundariesKey) ?? 5)
          .clamp(1, 5),
      highResolutionReviewAllowed:
          preferences.getBool(_highResolutionKey) ?? false,
      localOnly: preferences.getBool(_localOnlyKey) ?? false,
    );
  }

  @override
  Future<void> save(SmartGroupingSettings settings) async {
    final preferences = await SharedPreferences.getInstance();
    await Future.wait([
      preferences.setBool(_apiAssistKey, settings.apiAssistEnabled),
      preferences.setInt(_maxRequestsKey, settings.maxApiRequests),
      preferences.setInt(_maxBoundariesKey, settings.maxBoundariesPerRequest),
      preferences.setBool(
        _highResolutionKey,
        settings.highResolutionReviewAllowed,
      ),
      preferences.setBool(_localOnlyKey, settings.localOnly),
    ]);
  }
}
