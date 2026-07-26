import 'dart:io';

final class SmartGroupingConfig {
  const SmartGroupingConfig._();

  static const String modelEnvironmentName = 'SMART_GROUPING_MODEL';
  static const String defaultModel = 'gpt-5.6-luna';
  static String get model {
    final configured = Platform.environment[modelEnvironmentName]?.trim();
    return configured == null || configured.isEmpty ? defaultModel : configured;
  }

  static const String promptVersion = 'photo-boundary-v1';
  static const String schemaVersion = 'boundary-decisions-v1';
  static const String imageDetail = 'low';

  static const double sameProductThreshold = 0.20;
  static const double newProductThreshold = 0.80;
  static const int defaultMaxApiRequests = 3;
  static const int defaultMaxBoundariesPerRequest = 5;
  static const int maxUniqueImagesPerRequest = 16;
  static const int maxImagesPerBoundary = 4;
  static const int imageLongestSide = 640;
  static const int jpegQuality = 76;
}
