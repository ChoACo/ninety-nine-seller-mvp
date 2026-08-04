// ignore_for_file: curly_braces_in_flow_control_structures

import 'dart:math' as math;
import 'dart:typed_data';

import '../catalog/bunjang_clothing_category.dart';
import '../config/product_auto_fill_config.dart';
import '../models/photo_asset.dart';
import '../models/product_auto_fill.dart';
import '../models/product_listing.dart';
import '../models/product_visual_facts.dart';
import '../models/seller_work_mode.dart';
import '../utils/cancellation_token.dart';
import 'caching_product_visual_fact_extractor.dart';
import 'image_processing/image_processing_models.dart';
import 'image_processing/image_worker_pool.dart';
import 'openrouter/openrouter_credential_store.dart';
import 'openrouter/openrouter_product_auto_fill_api.dart';
import 'product_visual_fact_service.dart';
import 'strict_product_classification_service.dart';

abstract interface class ProductAutoFillAnalyzer {
  Future<ProductAutoFillResult> analyze(
    ProductListing product,
    List<BunjangClothingCategory> allowedCategories, {
    CancellationToken? cancellationToken,
  });
}

final class ProductAutoFillImage {
  const ProductAutoFillImage({
    required this.id,
    required this.jpegBytes,
    required this.detail,
  });

  final String id;
  final Uint8List jpegBytes;
  final String detail;
}

final class ProductAutoFillRequest {
  const ProductAutoFillRequest({
    required this.productGroupId,
    required this.model,
    required this.allowedCategories,
    required this.images,
    this.currentCategoryId,
    this.userProductName = '',
    this.userSize,
    this.userCondition,
    this.userContext = '',
    this.visualFacts,
    this.workMode = SellerWorkMode.band,
    this.sellerNotice = '',
    this.pricingDescription = '',
    this.strictGender,
    this.strictGenderRule,
    this.strictGenderConfidence,
  });

  final String productGroupId;
  final String model;
  final List<BunjangClothingCategory> allowedCategories;
  final List<ProductAutoFillImage> images;
  final String? currentCategoryId;
  final String userProductName;
  final String? userSize;
  final int? userCondition;
  final String userContext;
  final ProductVisualFacts? visualFacts;
  final SellerWorkMode workMode;
  final String sellerNotice;
  final String pricingDescription;
  final String? strictGender;
  final String? strictGenderRule;
  final double? strictGenderConfidence;
}

abstract interface class ProductAutoFillApi {
  Future<ProductAutoFillResult> classify(
    ProductAutoFillRequest request, {
    required String apiKey,
    CancellationToken? cancellationToken,
  });
}

abstract interface class ProductAutoFillImageProvider {
  Future<Uint8List> compressedImage(PhotoAsset photo);
}

abstract interface class ProductAutoFillTemporaryCache {
  void clearTemporaryCache();
}

final class LocalProductAutoFillImageProvider
    implements ProductAutoFillImageProvider, ProductAutoFillTemporaryCache {
  LocalProductAutoFillImageProvider({ImageWorkerPool? workerPool})
    : workerPool = workerPool ?? ImageWorkerPool();

  final ImageWorkerPool workerPool;
  final Map<String, Future<PreparedImage>> _prepared =
      <String, Future<PreparedImage>>{};

  Future<PreparedImage> _prepare(
    PhotoAsset photo,
    ImageProcessingPurpose purpose,
  ) => _prepared.putIfAbsent(
    '${photo.stableId}|${purpose.name}',
    () => workerPool.process(
      ImageProcessingTask(filePath: photo.path, purpose: purpose),
    ),
  );

  @override
  Future<Uint8List> compressedImage(PhotoAsset photo) async =>
      (await _prepare(photo, ImageProcessingPurpose.aiAnalysis)).jpegBytes;

  @override
  void clearTemporaryCache() => _prepared.clear();
}

/// Production pipeline: the OpenRouter ensemble extracts the visual facts;
/// OpenRouter receives only the validated JSON facts plus the active selling
/// context. A single master key authenticates both stages.
final class HybridProductAutoFillAnalyzer implements ProductAutoFillAnalyzer {
  HybridProductAutoFillAnalyzer({
    ProductVisualFactExtractor? visualFactExtractor,
    ProductAutoFillApi? textApi,
    OpenRouterCredentialReader? credentialReader,
    required this.contextProvider,
    String? model,
  }) : visualFactExtractor =
           visualFactExtractor ?? CachingProductVisualFactExtractor(),
       textApi = textApi ?? OpenRouterProductAutoFillApi(),
       credentialReader =
           credentialReader ?? WindowsDpapiOpenRouterCredentialStore(),
       model = model ?? ProductAutoFillConfig.model;

  final ProductVisualFactExtractor visualFactExtractor;
  final ProductAutoFillApi textApi;
  final OpenRouterCredentialReader credentialReader;
  final ProductAutoFillPipelineContext Function() contextProvider;
  final String model;
  String? _sessionKey;

  @override
  Future<ProductAutoFillResult> analyze(
    ProductListing product,
    List<BunjangClothingCategory> allowedCategories, {
    CancellationToken? cancellationToken,
  }) async {
    if (allowedCategories.isEmpty)
      throw const ProductAutoFillException('사용 가능한 상품 카테고리가 없습니다.');
    cancellationToken?.throwIfCancelled();
    final facts = await visualFactExtractor.extract(
      product,
      cancellationToken: cancellationToken,
    );
    cancellationToken?.throwIfCancelled();
    final genderResolution = StrictProductGenderClassifier.resolve(facts);
    final key = await _readKey();
    final context = contextProvider();
    final textRequest = ProductAutoFillRequest(
      productGroupId: product.id,
      model: model,
      allowedCategories: allowedCategories,
      images: const <ProductAutoFillImage>[],
      currentCategoryId:
          product.manuallyEditedFields.contains(ProductListingField.category)
          ? product.categoryId
          : null,
      userProductName:
          product.manuallyEditedFields.contains(ProductListingField.productName)
          ? product.productName
          : '',
      userSize: product.manuallyProvidedSize,
      userCondition:
          product.manuallyEditedFields.contains(ProductListingField.condition)
          ? product.condition
          : null,
      userContext: product.userContext,
      visualFacts: facts,
      workMode: context.workMode,
      sellerNotice: context.sellerNotice,
      pricingDescription: context.pricingDescription,
      strictGender: genderResolution.promptValue,
      strictGenderRule: genderResolution.ruleName,
      strictGenderConfidence: genderResolution.confidence,
    );
    late final ProductAutoFillResult structured;
    try {
      structured = await textApi.classify(
        textRequest,
        apiKey: key,
        cancellationToken: cancellationToken,
      );
    } on ProductAutoFillException catch (error) {
      if (!_canUseGroundedFallback(error)) rethrow;
      structured = _groundedFallback(product, facts, genderResolution);
    }
    final category = StrictProductCategoryResolver.resolve(
      result: structured,
      facts: facts,
      gender: genderResolution,
      allowedCategories: allowedCategories,
    );
    if (category == null) {
      throw const ProductAutoFillException('엄격한 성별 카테고리를 할당하지 못했습니다.');
    }
    final mergedConfidences = <String, double>{
      ...structured.fieldConfidences,
      'gender': genderResolution.confidence,
      'category': genderResolution.isTieBreaker
          ? 0.49
          : (structured.confidenceFor('category') <
                    ProductAutoFillResult.autoApplyFieldConfidence
                ? ProductAutoFillResult.autoApplyFieldConfidence
                : structured.confidenceFor('category')),
    };
    final suggestions = <String>[
      category.categoryId,
      for (final id in structured.suggestedCategoryIds)
        if (id != category.categoryId) id,
    ].take(3).toList(growable: false);
    return structured.copyWith(
      categoryId: category.categoryId,
      suggestedCategoryIds: suggestions,
      gender: genderResolution.gender,
      photoRoles: facts.photoRoles,
      fieldConfidences: mergedConfidences,
      confidence: genderResolution.isTieBreaker
          ? structured.confidence.clamp(0, 0.49)
          : structured.confidence,
      strictCategoryAssignment: true,
      genderTieBreaker: genderResolution.isTieBreaker,
    );
  }

  Future<String> _readKey() async {
    final cached = _sessionKey;
    if (cached != null) return cached;
    final key = await credentialReader.read();
    if (key == null || key.trim().isEmpty)
      throw const ProductAutoFillException('설정 탭에서 OpenRouter API 키를 먼저 저장해 주세요.');
    return _sessionKey = key;
  }

  static bool _canUseGroundedFallback(ProductAutoFillException error) {
    final message = error.message;
    return !RegExp(r'HTTP\s*(?:400|401|403|404)').hasMatch(message) &&
        !message.contains('API 키') &&
        !message.contains('모델 사용 불가');
  }

  static ProductAutoFillResult _groundedFallback(
    ProductListing product,
    ProductVisualFacts facts,
    StrictGenderResolution gender,
  ) {
    final rawSize = _factText(facts.rawSize, 20);
    final rawBrand = _factText(facts.rawBrand, 40);
    final productType = _factText(facts.productType, 40);
    final color = _factText(facts.primaryColor, 20);
    final material = _factText(facts.material, 40);
    final hasDefect = facts.defects.isNotEmpty;
    double confidence(String field, double fallback) =>
        (facts.confidences[field] ?? fallback).clamp(0, 1);
    final overallConfidence = gender.isTieBreaker
        ? 0.49
        : <double>[
            if (productType != null) confidence('productType', 0.8),
            if (color != null) confidence('primaryColor', 0.75),
            if (rawBrand != null) confidence('rawBrand', 0.75),
            if (rawSize != null) confidence('rawSize', 0.75),
          ].fold<double>(0.72, math.max);
    return ProductAutoFillResult(
      productGroupId: product.id,
      categoryId: null,
      suggestedCategoryIds: const <String>[],
      size: rawSize,
      brand: rawBrand,
      rawBrand: rawBrand,
      rawSize: rawSize,
      productType: productType,
      gender: gender.gender,
      primaryColor: color,
      material: material,
      recommendedSize: null,
      detectedCondition: hasDefect
          ? ProductDetectedCondition.defect
          : ProductDetectedCondition.review,
      features: facts.features.take(3).toList(growable: false),
      defects: facts.defects.take(3).toList(growable: false),
      confidence: overallConfidence,
      reviewReason: 'OpenRouter 응답 복구: 시각 팩트와 로컬 규칙으로 자동 완성',
      fieldConfidences: {
        'brand': rawBrand == null ? 0 : confidence('rawBrand', 0.75),
        'productType': productType == null ? 0 : confidence('productType', 0.8),
        'gender': gender.confidence,
        'category': gender.isTieBreaker ? 0.49 : 0.8,
        'rawSize': rawSize == null ? 0 : confidence('rawSize', 0.75),
        'normalizedSize': rawSize == null ? 0 : confidence('rawSize', 0.75),
        'recommendedSize': 0,
        'color': color == null ? 0 : confidence('primaryColor', 0.75),
        'condition': hasDefect ? confidence('defects', 0.8) : 0,
      },
      photoRoles: facts.photoRoles,
    );
  }

  static String? _factText(String? value, int maximumLength) {
    final normalized = value?.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (normalized == null || normalized.isEmpty) return null;
    return normalized.length <= maximumLength
        ? normalized
        : normalized.substring(0, maximumLength).trimRight();
  }
}

final class ProductAutoFillPipelineContext {
  const ProductAutoFillPipelineContext({
    required this.workMode,
    required this.sellerNotice,
    required this.pricingDescription,
  });
  final SellerWorkMode workMode;
  final String sellerNotice;
  final String pricingDescription;
}

final class ProductAutoFillException implements Exception {
  const ProductAutoFillException(this.message);

  final String message;

  @override
  String toString() => message;
}
