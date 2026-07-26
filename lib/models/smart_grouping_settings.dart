import '../config/smart_grouping_config.dart';

final class SmartGroupingSettings {
  const SmartGroupingSettings({
    this.apiAssistEnabled = true,
    this.maxApiRequests = SmartGroupingConfig.defaultMaxApiRequests,
    this.maxBoundariesPerRequest =
        SmartGroupingConfig.defaultMaxBoundariesPerRequest,
    this.highResolutionReviewAllowed = false,
    this.localOnly = false,
  }) : assert(maxApiRequests >= 0 && maxApiRequests <= 3),
       assert(maxBoundariesPerRequest >= 1 && maxBoundariesPerRequest <= 5);

  final bool apiAssistEnabled;
  final int maxApiRequests;
  final int maxBoundariesPerRequest;
  final bool highResolutionReviewAllowed;
  final bool localOnly;

  bool get canUseApi => apiAssistEnabled && !localOnly && maxApiRequests > 0;

  SmartGroupingSettings copyWith({
    bool? apiAssistEnabled,
    int? maxApiRequests,
    int? maxBoundariesPerRequest,
    bool? highResolutionReviewAllowed,
    bool? localOnly,
  }) {
    return SmartGroupingSettings(
      apiAssistEnabled: apiAssistEnabled ?? this.apiAssistEnabled,
      maxApiRequests: maxApiRequests ?? this.maxApiRequests,
      maxBoundariesPerRequest:
          maxBoundariesPerRequest ?? this.maxBoundariesPerRequest,
      highResolutionReviewAllowed:
          highResolutionReviewAllowed ?? this.highResolutionReviewAllowed,
      localOnly: localOnly ?? this.localOnly,
    );
  }
}
