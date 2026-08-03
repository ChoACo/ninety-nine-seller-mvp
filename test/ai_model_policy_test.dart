import 'package:flutter_test/flutter_test.dart';
import 'package:ninety_nine_seller_mvp/config/ai_model_policy.dart';
import 'package:ninety_nine_seller_mvp/config/hybrid_boundary_config.dart';
import 'package:ninety_nine_seller_mvp/config/product_auto_fill_config.dart';
import 'package:ninety_nine_seller_mvp/config/product_visual_fact_config.dart';

void main() {
  test('verified defaults use the requested cost routing', () {
    expect(HybridBoundaryConfig.defaultModel, 'gemini-3.1-flash-lite');
    expect(ProductVisualFactConfig.defaultModel, 'gemini-3.1-flash-lite');
    expect(ProductAutoFillConfig.defaultModel, 'gpt-5-mini');
    expect(
      AiModelPolicy.isPreview(ProductVisualFactConfig.defaultModel),
      isFalse,
    );
  });

  test('provider/model mixing is blocked before a request', () {
    expect(
      () =>
          AiModelPolicy.validateProviderModel('gpt-5-mini', AiProvider.google),
      throwsFormatException,
    );
    expect(
      () => AiModelPolicy.validateProviderModel(
        'gemini-3-flash-preview',
        AiProvider.openAi,
      ),
      throwsFormatException,
    );
  });

  test('unknown same-provider environment models stay explicit', () {
    expect(
      AiModelPolicy.validateProviderModel(
        'gemini-account-model',
        AiProvider.google,
      ),
      'gemini-account-model',
    );
    expect(AiModelPolicy.verifiedModels['gemini-account-model'], isNull);
  });

  test('environment overrides are preserved without silent substitution', () {
    expect(
      HybridBoundaryConfig.modelForEnvironment({
        HybridBoundaryConfig.modelEnvironmentName: 'gemini-account-boundary',
      }),
      'gemini-account-boundary',
    );
    expect(
      ProductVisualFactConfig.modelForEnvironment({
        ProductVisualFactConfig.modelEnvironmentName: 'gemini-2.5-flash',
      }),
      'gemini-2.5-flash',
    );
    expect(
      ProductAutoFillConfig.modelForEnvironment({
        ProductAutoFillConfig.modelEnvironmentName: 'gpt-account-copy',
      }),
      'gpt-account-copy',
    );
  });
}
