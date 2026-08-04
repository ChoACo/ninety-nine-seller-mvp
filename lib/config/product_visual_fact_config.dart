import 'dart:io';

final class ProductVisualFactConfig {
  const ProductVisualFactConfig._();

  static const String modelEnvironmentName = 'PRODUCT_VISUAL_FACT_MODEL';
  static const String defaultModel = 'google/gemini-2.5-flash:free';
  static const String promptOrPolicyVersion = 'product-visual-facts-v5';
  static const String preprocessingPolicyVersion = 'smart-crop-v2-384-two';
  static const int maximumImages = 2;
  static const int maximumServiceUnavailableRetries = 2;
  static const Duration serviceUnavailableRetryBaseDelay = Duration(
    milliseconds: 700,
  );
  static const Duration maximumServiceUnavailableRetryDelay = Duration(
    seconds: 3,
  );

  static String get model {
    return modelForEnvironment(Platform.environment);
  }

  static String modelForEnvironment(Map<String, String> environment) {
    final value = environment[modelEnvironmentName]?.trim();
    if (value == null || value.isEmpty) {
      return defaultModel;
    }
    return value;
  }
}
