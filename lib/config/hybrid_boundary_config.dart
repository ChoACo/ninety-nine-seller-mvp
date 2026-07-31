import 'dart:io';

final class HybridBoundaryConfig {
  const HybridBoundaryConfig._();

  static const String modelEnvironmentName = 'PHOTO_BOUNDARY_MODEL';
  static const String defaultModel = 'gpt-5.4-nano';
  static const String promptVersion = 'photo-boundary-v2';
  static const String algorithmVersion = 'local-dp-v2';
  static const String learningProfileVersion = 'boundary-profile-v2';
  static const String imageDetail = 'low';
  static const int maximumImagesPerBoundary = 4;
  static const int defaultImagesPerBoundary = 2;
  static const int maximumConcurrentApiRequests = 2;
  static const int maximumOutputTokens = 160;
  static const double aiApplyConfidence = 0.82;
  static const double aiLearningWeight = 0.2;
  static const double maximumAiLearningWeight = 0.35;

  static String get model {
    final configured = Platform.environment[modelEnvironmentName]?.trim();
    return configured == null || configured.isEmpty ? defaultModel : configured;
  }
}
