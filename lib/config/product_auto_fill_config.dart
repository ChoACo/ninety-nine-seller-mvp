import 'dart:io';

abstract final class ProductAutoFillConfig {
  static const String modelEnvironmentName = 'PRODUCT_AUTO_FILL_MODEL';
  static const String defaultModel = 'gpt-5.6-luna';
  static const String promptVersion = 'product-recognition-v3';
  static const int maximumImagesPerProduct = 3;
  static const int maximumConcurrentRequests = 2;
  static const int maximumOutputTokens = 420;

  static String get model {
    final configured = Platform.environment[modelEnvironmentName]?.trim();
    return configured == null || configured.isEmpty ? defaultModel : configured;
  }
}
