import 'dart:io';

abstract final class ProductAutoFillConfig {
  static const String modelEnvironmentName = 'PRODUCT_AUTO_FILL_MODEL';
  static const String defaultModel = 'deepseek/deepseek-r1:free';
  static const String promptVersion = 'product-recognition-v7';
  static const String normalizationModelEnvironmentName =
      'PRODUCT_NORMALIZATION_MODEL';
  static const String defaultNormalizationModel = 'deepseek/deepseek-r1:free';
  static const int maximumImagesPerProduct = 3;
  static const int maximumConcurrentRequests = 2;
  // This is an upper bound, not a fixed charge. The API bills actual output.
  // The structured result contains drafts plus 20+ fields, so 420 frequently
  // truncated otherwise valid JSON before its closing brace.
  static const int maximumOutputTokens = 1000;
  static const int recoveryMaximumOutputTokens = 1600;

  static String get model {
    return modelForEnvironment(Platform.environment);
  }

  static String modelForEnvironment(Map<String, String> environment) {
    final configured = environment[modelEnvironmentName]?.trim();
    return configured == null || configured.isEmpty ? defaultModel : configured;
  }
}
