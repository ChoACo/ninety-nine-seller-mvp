import 'dart:io';

final class HybridBoundaryConfig {
  const HybridBoundaryConfig._();

  static const String modelEnvironmentName = 'PHOTO_BOUNDARY_MODEL';
  static const String defaultModel = 'google/gemini-2.5-flash:free';
  static const String promptVersion = 'photo-boundary-v3';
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
  static const bool escalationEnabled = false;
  static const int maximumEscalationsPerAnalysis = 0;
  static const String escalationModelEnvironmentName =
      'PHOTO_BOUNDARY_ESCALATION_MODEL';

  static String? get escalationModel {
    final value = Platform.environment[escalationModelEnvironmentName]?.trim();
    return value == null || value.isEmpty ? null : value;
  }

  static String get model {
    return modelForEnvironment(Platform.environment);
  }

  static String modelForEnvironment(Map<String, String> environment) {
    final configured = environment[modelEnvironmentName]?.trim();
    if (configured == null || configured.isEmpty) {
      return defaultModel;
    }
    return configured;
  }
}
