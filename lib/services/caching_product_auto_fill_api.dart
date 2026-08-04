import 'dart:convert';

import '../config/product_auto_fill_config.dart';
import '../models/ai_pipeline_metrics.dart';
import '../models/product_auto_fill.dart';
import '../utils/cancellation_token.dart';
import 'ai_cache/ai_cache_key_builder.dart';
import 'ai_cache/ai_response_cache.dart';
import 'ai_cache/file_ai_response_cache.dart';
import 'ai_cache/single_flight_request_registry.dart';
import 'openrouter/openrouter_product_auto_fill_api.dart';
import 'product_auto_fill_service.dart';

/// Text-only cache for OpenRouter product copy. Failed, timed-out,
/// rate-limited, malformed, and otherwise exceptional requests never reach
/// [cache.write].
final class CachingProductAutoFillApi implements ProductAutoFillApi {
  CachingProductAutoFillApi({
    ProductAutoFillApi? delegate,
    AiResponseCache? cache,
    SingleFlightRequestRegistry? singleFlightRegistry,
  }) : delegate = delegate ?? OpenRouterProductAutoFillApi(),
       cache = cache ?? FileAiResponseCache(),
       singleFlightRegistry =
           singleFlightRegistry ?? SingleFlightRequestRegistry();

  static const _namespace = 'openrouter-product-copy';
  static const _payloadVersion = 1;

  final ProductAutoFillApi delegate;
  final AiResponseCache cache;
  final SingleFlightRequestRegistry singleFlightRegistry;

  @override
  Future<ProductAutoFillResult> classify(
    ProductAutoFillRequest request, {
    required String apiKey,
    CancellationToken? cancellationToken,
  }) async {
    if (request.images.isNotEmpty || request.visualFacts == null) {
      return delegate.classify(
        request,
        apiKey: apiKey,
        cancellationToken: cancellationToken,
      );
    }
    final key = AiCacheKeyBuilder.buildText(
      namespace: _namespace,
      model: request.model,
      promptOrPolicyVersion: ProductAutoFillConfig.promptVersion,
      canonicalInput: _canonicalInput(request),
    );
    final hit = await _read(key);
    if (hit != null) {
      _metric(request, cacheHits: 1, success: true);
      return hit;
    }
    _metric(request, cacheMisses: 1);
    // See CachingProductVisualFactExtractor for the same single-flight
    // cancellation caveat: only the caller that actually starts the shared
    // flight can abort its underlying HTTP call.
    return singleFlightRegistry.run(key, () async {
      final secondHit = await _read(key);
      if (secondHit != null) return secondHit;
      try {
        final result = await delegate.classify(
          request,
          apiKey: apiKey,
          cancellationToken: cancellationToken,
        );
        await _write(key, result);
        return result;
      } on Object {
        rethrow;
      }
    }, onJoin: () => _metric(request, singleFlightJoins: 1));
  }

  String _canonicalInput(ProductAutoFillRequest request) => jsonEncode({
    'visualFacts': request.visualFacts!.toJson(),
    'workMode': request.workMode.storageValue,
    'allowedCategoryIds': [
      for (final item in request.allowedCategories) item.categoryId,
    ],
    'currentCategoryId': request.currentCategoryId,
    'userProductName': request.userProductName,
    'userSize': request.userSize,
    'userCondition': request.userCondition,
    'userContext': request.userContext,
    'sellerNotice': request.sellerNotice,
    'pricingDescription': request.pricingDescription,
    'strictGender': request.strictGender,
    'strictGenderRule': request.strictGenderRule,
    'strictGenderConfidence': request.strictGenderConfidence,
  });

  Future<ProductAutoFillResult?> _read(AiCacheKey key) async {
    try {
      final value = await cache.read(key);
      if (value == null) return null;
      if (value.payload['payloadVersion'] != _payloadVersion ||
          value.payload['result'] is! Map) {
        throw const FormatException('invalid product copy cache');
      }
      return _resultFromJson(
        Map<String, Object?>.from(value.payload['result'] as Map),
      );
    } on Object {
      try {
        await cache.remove(key);
      } on Object {
        // Corrupt cache entries are misses even when cleanup fails.
      }
      return null;
    }
  }

  Future<void> _write(AiCacheKey key, ProductAutoFillResult result) async {
    try {
      await cache.write(key, {
        'payloadVersion': _payloadVersion,
        'result': _resultToJson(result),
      });
    } on Object {
      // Cache storage never changes a successful API outcome.
    }
  }

  void _metric(
    ProductAutoFillRequest request, {
    int cacheHits = 0,
    int cacheMisses = 0,
    int singleFlightJoins = 0,
    bool success = false,
  }) => AiPipelineMetricsRegistry.instance.record(
    AiPipelineMetricEvent(
      provider: 'openrouter',
      model: request.model,
      stage: AiPipelineStage.productCopy,
      cacheHits: cacheHits,
      cacheMisses: cacheMisses,
      singleFlightJoins: singleFlightJoins,
      successes: success ? 1 : 0,
    ),
  );
}

Map<String, Object?> _resultToJson(ProductAutoFillResult value) => {
  'productGroupId': value.productGroupId,
  'categoryId': value.categoryId,
  'suggestedCategoryIds': value.suggestedCategoryIds,
  'size': value.size,
  'brand': value.brand,
  'primaryColor': value.primaryColor,
  'material': value.material,
  'recommendedSize': value.recommendedSize,
  'productType': value.productType,
  'gender': value.gender.name,
  'rawBrand': value.rawBrand,
  'rawSize': value.rawSize,
  'fieldConfidences': value.fieldConfidences,
  'photoRoles': value.photoRoles,
  'productNameDraft': value.productNameDraft,
  'descriptionDraft': value.descriptionDraft,
  'tagsDraft': value.tagsDraft,
  'strictCategoryAssignment': value.strictCategoryAssignment,
  'genderTieBreaker': value.genderTieBreaker,
  'detectedCondition': value.detectedCondition.name,
  'features': value.features,
  'defects': value.defects,
  'confidence': value.confidence,
  'reviewReason': value.reviewReason,
};

ProductAutoFillResult _resultFromJson(Map<String, Object?> value) {
  List<String> strings(String key) =>
      List<String>.unmodifiable((value[key] as List).cast<String>());
  final rawConfidence = value['fieldConfidences'] as Map;
  return ProductAutoFillResult(
    productGroupId: value['productGroupId'] as String,
    categoryId: value['categoryId'] as String?,
    suggestedCategoryIds: strings('suggestedCategoryIds'),
    size: value['size'] as String?,
    brand: value['brand'] as String?,
    primaryColor: value['primaryColor'] as String?,
    material: value['material'] as String?,
    recommendedSize: value['recommendedSize'] as String?,
    productType: value['productType'] as String?,
    gender: ProductDetectedGender.values.byName(value['gender'] as String),
    rawBrand: value['rawBrand'] as String?,
    rawSize: value['rawSize'] as String?,
    fieldConfidences: Map<String, double>.unmodifiable(
      rawConfidence.map(
        (key, item) => MapEntry(key.toString(), (item as num).toDouble()),
      ),
    ),
    photoRoles: strings('photoRoles'),
    productNameDraft: value['productNameDraft'] as String?,
    descriptionDraft: value['descriptionDraft'] as String?,
    tagsDraft: value['tagsDraft'] as String?,
    strictCategoryAssignment: value['strictCategoryAssignment'] as bool,
    genderTieBreaker: value['genderTieBreaker'] as bool,
    detectedCondition: ProductDetectedCondition.values.byName(
      value['detectedCondition'] as String,
    ),
    features: strings('features'),
    defects: strings('defects'),
    confidence: (value['confidence'] as num).toDouble(),
    reviewReason: value['reviewReason'] as String?,
  );
}
