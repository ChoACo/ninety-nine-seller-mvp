// ignore_for_file: curly_braces_in_flow_control_structures

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import '../catalog/bunjang_clothing_category.dart';
import '../config/product_auto_fill_config.dart';
import '../config/ai_model_policy.dart';
import '../models/photo_asset.dart';
import '../models/product_auto_fill.dart';
import '../models/product_listing.dart';
import '../models/product_visual_facts.dart';
import '../models/ai_pipeline_metrics.dart';
import '../models/seller_work_mode.dart';
import 'openai_credential_store.dart';
import 'caching_product_visual_fact_extractor.dart';
import 'image_processing/image_processing_models.dart';
import 'image_processing/image_worker_pool.dart';
import 'product_auto_fill_advanced_service.dart';
import 'product_description_normalizer.dart';
import 'product_visual_fact_service.dart';
import 'strict_product_classification_service.dart';

abstract interface class ProductAutoFillAnalyzer {
  Future<ProductAutoFillResult> analyze(
    ProductListing product,
    List<BunjangClothingCategory> allowedCategories,
  );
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
  });
}

abstract interface class ProductAutoFillImageProvider {
  Future<Uint8List> compressedImage(PhotoAsset photo);
}

abstract interface class ProductAutoFillContactSheetProvider {
  Future<Uint8List> buildContactSheet(List<PhotoAsset> photos);
}

abstract interface class ProductAutoFillRecoveryImageProvider {
  Future<Uint8List> recoveryImage(PhotoAsset photo);
}

abstract interface class ProductAutoFillTemporaryCache {
  void clearTemporaryCache();
}

final class LocalProductAutoFillImageProvider
    implements
        ProductAutoFillImageProvider,
        ProductAutoFillContactSheetProvider,
        ProductAutoFillRecoveryImageProvider,
        ProductAutoFillTemporaryCache {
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
  Future<Uint8List> recoveryImage(PhotoAsset photo) async =>
      (await _prepare(photo, ImageProcessingPurpose.recovery)).jpegBytes;

  @override
  Future<Uint8List> buildContactSheet(List<PhotoAsset> photos) async {
    final sources = photos.take(12).toList(growable: false);
    if (sources.isEmpty) {
      throw const ProductAutoFillException('상품 사진 연락판을 만들 수 없습니다.');
    }
    final prepared = await workerPool.process(
      ImageProcessingTask(
        filePath: sources.first.path,
        additionalFilePaths: [for (final photo in sources.skip(1)) photo.path],
        purpose: ImageProcessingPurpose.contactSheet,
      ),
    );
    return prepared.jpegBytes;
  }

  @override
  void clearTemporaryCache() => _prepared.clear();
}

final class OpenAiProductAutoFillAnalyzer implements ProductAutoFillAnalyzer {
  OpenAiProductAutoFillAnalyzer({
    ProductAutoFillApi? api,
    ProductAutoFillAdvancedApi? advancedApi,
    OpenAiCredentialReader? credentialReader,
    ProductAutoFillImageProvider? imageProvider,
    String? model,
  }) : api = api ?? OpenAiProductAutoFillApi(),
       advancedApi =
           advancedApi ??
           (api == null ? OpenAiProductAutoFillAdvancedApi() : null),
       credentialReader =
           credentialReader ?? WindowsDpapiOpenAiCredentialStore(),
       imageProvider = imageProvider ?? LocalProductAutoFillImageProvider(),
       model = model ?? ProductAutoFillConfig.model;

  final ProductAutoFillApi api;
  final ProductAutoFillAdvancedApi? advancedApi;
  final OpenAiCredentialReader credentialReader;
  final ProductAutoFillImageProvider imageProvider;
  final String model;
  String? _sessionApiKey;

  @override
  Future<ProductAutoFillResult> analyze(
    ProductListing product,
    List<BunjangClothingCategory> allowedCategories,
  ) async {
    try {
      if (allowedCategories.isEmpty) {
        throw const ProductAutoFillException('사용 가능한 상품 카테고리가 없습니다.');
      }
      final key = await _readKey();
      final selections = await _selectEvidencePhotos(product, key);
      final prepared = await _prepareImages(selections);
      if (prepared.isEmpty) {
        throw const ProductAutoFillException('분석할 상품 사진이 없습니다.');
      }
      final initial = await api.classify(
        ProductAutoFillRequest(
          productGroupId: product.id,
          model: model,
          allowedCategories: allowedCategories,
          images: prepared.map((item) => item.image).toList(growable: false),
          currentCategoryId:
              product.manuallyEditedFields.contains(
                ProductListingField.category,
              )
              ? product.categoryId
              : null,
          userProductName:
              product.manuallyEditedFields.contains(
                ProductListingField.productName,
              )
              ? product.productName
              : '',
          userSize: product.manuallyProvidedSize,
          userCondition:
              product.manuallyEditedFields.contains(
                ProductListingField.condition,
              )
              ? product.condition
              : null,
          userContext: product.userContext,
        ),
        apiKey: key,
      );
      return _recoverMissingFields(product, initial, prepared, key);
    } finally {
      final Object provider = imageProvider;
      if (provider is ProductAutoFillTemporaryCache) {
        provider.clearTemporaryCache();
      }
    }
  }

  Future<String> _readKey() async {
    final cached = _sessionApiKey;
    if (cached != null) return cached;
    String? key;
    try {
      key = await credentialReader.read();
    } on Object {
      key = null;
    }
    if (key == null || key.trim().isEmpty) {
      throw const ProductAutoFillException('설정 탭에서 OpenAI API 키를 먼저 저장해 주세요.');
    }
    _sessionApiKey = key;
    return key;
  }

  Future<List<_PreparedEvidencePhoto>> _prepareImages(
    List<_EvidencePhotoSelection> selected,
  ) async {
    final prepared = List<_PreparedEvidencePhoto?>.filled(
      selected.length,
      null,
    );
    var cursor = 0;

    Future<void> worker() async {
      while (cursor < selected.length) {
        final index = cursor++;
        final selection = selected[index];
        final highDetail =
            selection.roles.contains(_ProductEvidenceRole.brand) ||
            selection.roles.contains(_ProductEvidenceRole.size);
        final roleLabel = selection.roles.map((role) => role.name).join('-');
        prepared[index] = _PreparedEvidencePhoto(
          selection: selection,
          image: ProductAutoFillImage(
            id: 'photo-${selection.sourceIndex + 1}-$roleLabel',
            jpegBytes: await imageProvider.compressedImage(selection.photo),
            detail: highDetail ? 'high' : 'low',
          ),
        );
      }
    }

    await Future.wait([
      for (var index = 0; index < math.min(2, selected.length); index++)
        worker(),
    ]);
    return List<_PreparedEvidencePhoto>.unmodifiable(
      prepared.whereType<_PreparedEvidencePhoto>(),
    );
  }

  Future<List<_EvidencePhotoSelection>> _selectEvidencePhotos(
    ProductListing product,
    String apiKey,
  ) async {
    final fallback = _fallbackSelections(product.photos);
    final selector = advancedApi;
    final contactProvider = imageProvider;
    if (product.photos.length <=
            ProductAutoFillConfig.maximumImagesPerProduct ||
        product.photos.length > 12 ||
        selector == null ||
        contactProvider is! ProductAutoFillContactSheetProvider) {
      return fallback;
    }
    final contactSheetProvider =
        contactProvider as ProductAutoFillContactSheetProvider;
    try {
      final photoIds = <String>[
        for (var index = 0; index < product.photos.length; index++)
          'photo-${index + 1}',
      ];
      final contactSheet = await contactSheetProvider.buildContactSheet(
        product.photos,
      );
      final roles = await selector.selectPhotoRoles(
        ProductPhotoRoleSelectionRequest(
          productGroupId: product.id,
          model: model,
          contactSheetJpegBytes: contactSheet,
          photoIds: photoIds,
        ),
        apiKey: apiKey,
      );
      final selected = <_EvidencePhotoSelection>[];

      void add(String? photoId, _ProductEvidenceRole role) {
        final sourceIndex = photoId == null ? -1 : photoIds.indexOf(photoId);
        if (sourceIndex < 0 || sourceIndex >= product.photos.length) return;
        final existingIndex = selected.indexWhere(
          (item) => item.sourceIndex == sourceIndex,
        );
        if (existingIndex >= 0) {
          selected[existingIndex] = selected[existingIndex].withRole(role);
          return;
        }
        selected.add(
          _EvidencePhotoSelection(
            photo: product.photos[sourceIndex],
            sourceIndex: sourceIndex,
            roles: <_ProductEvidenceRole>{role},
          ),
        );
      }

      add(roles.overallPhotoId, _ProductEvidenceRole.overall);
      add(roles.brandPhotoId, _ProductEvidenceRole.brand);
      add(roles.sizePhotoId, _ProductEvidenceRole.size);
      for (final role in _ProductEvidenceRole.values) {
        if (selected.any((item) => item.roles.contains(role))) continue;
        for (final candidate in fallback) {
          if (!candidate.roles.contains(role)) continue;
          add('photo-${candidate.sourceIndex + 1}', role);
          break;
        }
      }
      for (final candidate in fallback) {
        if (selected.length >= ProductAutoFillConfig.maximumImagesPerProduct) {
          break;
        }
        if (selected.any((item) => item.sourceIndex == candidate.sourceIndex)) {
          continue;
        }
        selected.add(candidate);
      }
      return List<_EvidencePhotoSelection>.unmodifiable(
        selected.take(ProductAutoFillConfig.maximumImagesPerProduct),
      );
    } on Object {
      return fallback;
    }
  }

  Future<ProductAutoFillResult> _recoverMissingFields(
    ProductListing product,
    ProductAutoFillResult initial,
    List<_PreparedEvidencePhoto> prepared,
    String apiKey,
  ) async {
    final recoveryApi = advancedApi;
    if (recoveryApi == null) return initial;
    final brandResolution = ProductDescriptionNormalizer.resolveBrand(
      brand: initial.brand,
      rawBrand: initial.rawBrand,
      modelConfidence: initial.fieldConfidences['brand'],
    );
    final recoverBrand = brandResolution.needsReview;
    final recoverSize =
        product.manuallyProvidedSize == null &&
        !initial.hasReliableNormalizedSize;
    if (!recoverBrand && !recoverSize) return initial;

    final candidates = <_PreparedEvidencePhoto>[];
    void addCandidate(_PreparedEvidencePhoto candidate) {
      if (candidates.any(
        (item) => item.selection.sourceIndex == candidate.selection.sourceIndex,
      )) {
        return;
      }
      candidates.add(candidate);
    }

    for (var index = 0; index < prepared.length; index++) {
      final candidate = prepared[index];
      final intended = candidate.selection.roles;
      final observedRole = index < initial.photoRoles.length
          ? initial.photoRoles[index]
          : 'unknown';
      final brandEvidence =
          intended.contains(_ProductEvidenceRole.brand) ||
          observedRole == 'brandLabel';
      final sizeEvidence =
          intended.contains(_ProductEvidenceRole.size) ||
          observedRole == 'sizeLabel' ||
          observedRole == 'careLabel';
      if ((recoverBrand && brandEvidence) || (recoverSize && sizeEvidence)) {
        addCandidate(candidate);
      }
    }
    // Photo roles come from the first model pass. If it could not label a
    // close-up, still retry from the prepared evidence set instead of
    // skipping brand/size recovery for the entire product.
    if (candidates.isEmpty) {
      for (final candidate in prepared) {
        addCandidate(candidate);
      }
    }

    try {
      final recoveryImages = await _prepareRecoveryImages(candidates.take(3));
      final recovered = await recoveryApi.recoverMissingFields(
        ProductAutoFillRecoveryRequest(
          productGroupId: product.id,
          model: model,
          images: recoveryImages,
          recoverBrand: recoverBrand,
          recoverSize: recoverSize,
          userContext: product.userContext,
        ),
        apiKey: apiKey,
      );
      final confidences = Map<String, double>.of(initial.fieldConfidences);
      String? brand;
      String? rawBrand;
      String? normalizedSize;
      String? rawSize;

      final recoveredBrandConfidence = recovered.fieldConfidences['brand'] ?? 0;
      final recoveredBrandResolution =
          ProductDescriptionNormalizer.resolveBrand(
            brand: recovered.brand,
            rawBrand: recovered.rawBrand,
            modelConfidence: recoveredBrandConfidence,
          );
      if (recoverBrand &&
          !recoveredBrandResolution.needsReview &&
          (recovered.brand != null || recovered.rawBrand != null)) {
        brand = recovered.brand ?? recovered.rawBrand;
        rawBrand = recovered.rawBrand;
        confidences['brand'] = recoveredBrandConfidence;
      }
      final recoveredNormalizedSizeConfidence =
          recovered.fieldConfidences['normalizedSize'] ?? 0;
      if (recoverSize &&
          recovered.normalizedSize != null &&
          recoveredNormalizedSizeConfidence >=
              ProductAutoFillResult.autoApplyFieldConfidence) {
        normalizedSize = recovered.normalizedSize;
        rawSize = recovered.rawSize;
        if (rawSize != null) {
          confidences['rawSize'] = recovered.fieldConfidences['rawSize'] ?? 0;
        }
        confidences['normalizedSize'] = recoveredNormalizedSizeConfidence;
      }
      if (brand == null &&
          rawBrand == null &&
          normalizedSize == null &&
          rawSize == null) {
        return initial;
      }
      return initial.copyWith(
        brand: brand,
        rawBrand: rawBrand,
        size: normalizedSize,
        rawSize: rawSize,
        fieldConfidences: Map<String, double>.unmodifiable(confidences),
      );
    } on Object {
      return initial;
    }
  }

  Future<List<ProductAutoFillRecoveryImage>> _prepareRecoveryImages(
    Iterable<_PreparedEvidencePhoto> candidates,
  ) async {
    final source = candidates.toList(growable: false);
    final Object provider = imageProvider;
    if (provider is! ProductAutoFillRecoveryImageProvider) {
      return <ProductAutoFillRecoveryImage>[
        for (final candidate in source)
          ProductAutoFillRecoveryImage(
            id: candidate.image.id,
            jpegBytes: candidate.image.jpegBytes,
          ),
      ];
    }
    final images = List<ProductAutoFillRecoveryImage?>.filled(
      source.length,
      null,
    );
    var cursor = 0;

    Future<void> worker() async {
      while (cursor < source.length) {
        final index = cursor++;
        final candidate = source[index];
        Uint8List bytes;
        try {
          bytes = await provider.recoveryImage(candidate.selection.photo);
        } on Object {
          bytes = candidate.image.jpegBytes;
        }
        images[index] = ProductAutoFillRecoveryImage(
          id: candidate.image.id,
          jpegBytes: bytes,
        );
      }
    }

    await Future.wait([
      for (var index = 0; index < math.min(2, source.length); index++) worker(),
    ]);
    return List<ProductAutoFillRecoveryImage>.unmodifiable(
      images.whereType<ProductAutoFillRecoveryImage>(),
    );
  }

  static List<_EvidencePhotoSelection> _fallbackSelections(
    List<PhotoAsset> photos,
  ) {
    if (photos.isEmpty) return const <_EvidencePhotoSelection>[];
    if (photos.length == 1) {
      return <_EvidencePhotoSelection>[
        _EvidencePhotoSelection(
          photo: photos.first,
          sourceIndex: 0,
          roles: const <_ProductEvidenceRole>{
            _ProductEvidenceRole.overall,
            _ProductEvidenceRole.brand,
            _ProductEvidenceRole.size,
          },
        ),
      ];
    }
    if (photos.length == 2) {
      return <_EvidencePhotoSelection>[
        _EvidencePhotoSelection(
          photo: photos.first,
          sourceIndex: 0,
          roles: const <_ProductEvidenceRole>{_ProductEvidenceRole.overall},
        ),
        _EvidencePhotoSelection(
          photo: photos.last,
          sourceIndex: 1,
          roles: const <_ProductEvidenceRole>{
            _ProductEvidenceRole.brand,
            _ProductEvidenceRole.size,
          },
        ),
      ];
    }
    final brandIndex = photos.length <= 3 ? 1 : photos.length - 2;
    final sizeIndex = photos.length <= 3 ? 2 : photos.length - 1;
    return <_EvidencePhotoSelection>[
      _EvidencePhotoSelection(
        photo: photos.first,
        sourceIndex: 0,
        roles: const <_ProductEvidenceRole>{_ProductEvidenceRole.overall},
      ),
      _EvidencePhotoSelection(
        photo: photos[brandIndex],
        sourceIndex: brandIndex,
        roles: const <_ProductEvidenceRole>{_ProductEvidenceRole.brand},
      ),
      _EvidencePhotoSelection(
        photo: photos[sizeIndex],
        sourceIndex: sizeIndex,
        roles: const <_ProductEvidenceRole>{_ProductEvidenceRole.size},
      ),
    ];
  }
}

/// Production pipeline: Gemini receives the selected product images; OpenAI
/// receives only the validated JSON facts plus the active selling context.
final class HybridProductAutoFillAnalyzer implements ProductAutoFillAnalyzer {
  HybridProductAutoFillAnalyzer({
    ProductVisualFactExtractor? visualFactExtractor,
    ProductAutoFillApi? textApi,
    OpenAiCredentialReader? openAiCredentialReader,
    required this.contextProvider,
    String? model,
  }) : visualFactExtractor =
           visualFactExtractor ?? CachingProductVisualFactExtractor(),
       textApi = textApi ?? OpenAiProductAutoFillApi(),
       openAiCredentialReader =
           openAiCredentialReader ?? WindowsDpapiOpenAiCredentialStore(),
       model = model ?? ProductAutoFillConfig.model;

  final ProductVisualFactExtractor visualFactExtractor;
  final ProductAutoFillApi textApi;
  final OpenAiCredentialReader openAiCredentialReader;
  final ProductAutoFillPipelineContext Function() contextProvider;
  final String model;
  String? _sessionKey;

  @override
  Future<ProductAutoFillResult> analyze(
    ProductListing product,
    List<BunjangClothingCategory> allowedCategories,
  ) async {
    if (allowedCategories.isEmpty)
      throw const ProductAutoFillException('사용 가능한 상품 카테고리가 없습니다.');
    final facts = await visualFactExtractor.extract(product);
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
      structured = await textApi.classify(textRequest, apiKey: key);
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
    final key = await openAiCredentialReader.read();
    if (key == null || key.trim().isEmpty)
      throw const ProductAutoFillException('설정 탭에서 OpenAI API 키를 먼저 저장해 주세요.');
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
      reviewReason: 'OpenAI 응답 복구: Gemini 팩트와 로컬 규칙으로 자동 완성',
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

enum _ProductEvidenceRole { overall, brand, size }

final class _EvidencePhotoSelection {
  const _EvidencePhotoSelection({
    required this.photo,
    required this.sourceIndex,
    required this.roles,
  });

  final PhotoAsset photo;
  final int sourceIndex;
  final Set<_ProductEvidenceRole> roles;

  _EvidencePhotoSelection withRole(_ProductEvidenceRole role) {
    return _EvidencePhotoSelection(
      photo: photo,
      sourceIndex: sourceIndex,
      roles: Set<_ProductEvidenceRole>.unmodifiable(<_ProductEvidenceRole>{
        ...roles,
        role,
      }),
    );
  }
}

final class _PreparedEvidencePhoto {
  const _PreparedEvidencePhoto({required this.selection, required this.image});

  final _EvidencePhotoSelection selection;
  final ProductAutoFillImage image;
}

final class OpenAiProductAutoFillApi implements ProductAutoFillApi {
  OpenAiProductAutoFillApi({
    Uri? endpoint,
    this.allowInsecureLoopbackForTests = false,
  }) : endpoint = endpoint ?? Uri.parse('https://api.openai.com/v1/responses');

  final Uri endpoint;
  final bool allowInsecureLoopbackForTests;

  @override
  Future<ProductAutoFillResult> classify(
    ProductAutoFillRequest request, {
    required String apiKey,
  }) async {
    final stopwatch = Stopwatch()..start();
    _validateEndpoint();
    AiModelPolicy.validateProviderModel(request.model, AiProvider.openAi);
    final key = validateOpenAiApiKey(apiKey);
    final client = HttpClient()..userAgent = 'BandSeller/product-autofill-v1';
    var apiRequests = 0;
    var retries = 0;
    var inputTokens = 0;
    var outputTokens = 0;
    try {
      while (true) {
        apiRequests++;
        final maximumOutputTokens = retries == 0
            ? ProductAutoFillConfig.maximumOutputTokens
            : ProductAutoFillConfig.recoveryMaximumOutputTokens;
        final httpRequest = await client
            .postUrl(endpoint)
            .timeout(const Duration(seconds: 15));
        httpRequest.headers.set(HttpHeaders.authorizationHeader, 'Bearer $key');
        httpRequest.headers.contentType = ContentType.json;
        httpRequest.write(
          jsonEncode(_body(request, maximumOutputTokens: maximumOutputTokens)),
        );
        final response = await httpRequest.close().timeout(
          const Duration(seconds: 45),
        );
        final responseBody = await utf8.decoder
            .bind(response)
            .join()
            .timeout(const Duration(seconds: 10));
        if (response.statusCode != HttpStatus.ok) {
          _recordTextMetric(
            request,
            stopwatch,
            failure: true,
            http429: response.statusCode == 429,
            apiRequests: apiRequests,
            retries: retries,
            inputTokens: inputTokens,
            outputTokens: outputTokens,
          );
          throw ProductAutoFillException(
            '상품 자동 입력 실패 (HTTP ${response.statusCode}'
            '${_safeProviderErrorDetail(responseBody)})',
          );
        }
        final decoded = jsonDecode(responseBody);
        if (decoded is! Map) {
          throw const ProductAutoFillException('상품 자동 입력 응답 형식이 올바르지 않습니다.');
        }
        final usage = decoded['usage'];
        if (usage is Map) {
          inputTokens += (usage['input_tokens'] as num?)?.toInt() ?? 0;
          outputTokens += (usage['output_tokens'] as num?)?.toInt() ?? 0;
        }
        if (_isOutputLimitIncomplete(decoded) && retries == 0) {
          retries++;
          continue;
        }
        final interruption = _responseInterruptionMessage(decoded);
        if (interruption != null) {
          _recordTextMetric(
            request,
            stopwatch,
            failure: true,
            apiRequests: apiRequests,
            retries: retries,
            inputTokens: inputTokens,
            outputTokens: outputTokens,
          );
          throw ProductAutoFillException(interruption);
        }
        final parsed = _parseOutput(
          _outputText(decoded),
          request.productGroupId,
          request.images.length,
        );
        final validated = _validatedCategoryResult(
          parsed,
          request.allowedCategories,
        );
        _recordTextMetric(
          request,
          stopwatch,
          success: true,
          apiRequests: apiRequests,
          retries: retries,
          inputTokens: inputTokens,
          outputTokens: outputTokens,
        );
        return validated;
      }
    } on ProductAutoFillException {
      rethrow;
    } on TimeoutException {
      _recordTextMetric(
        request,
        stopwatch,
        failure: true,
        apiRequests: math.max(1, apiRequests),
        retries: retries,
      );
      throw const ProductAutoFillException('상품 자동 입력 시간이 초과되었습니다.');
    } on SocketException {
      _recordTextMetric(
        request,
        stopwatch,
        failure: true,
        apiRequests: math.max(1, apiRequests),
        retries: retries,
      );
      throw const ProductAutoFillException('인터넷 연결을 확인해 주세요.');
    } on FormatException {
      _recordTextMetric(
        request,
        stopwatch,
        failure: true,
        apiRequests: math.max(1, apiRequests),
        retries: retries,
      );
      throw const ProductAutoFillException('상품 자동 입력 응답을 검증하지 못했습니다.');
    } on Object catch (error) {
      throw ProductAutoFillException(
        redactSensitiveText(error).replaceAll(RegExp(r'\s+'), ' ').trim(),
      );
    } finally {
      client.close(force: true);
    }
  }

  void _recordTextMetric(
    ProductAutoFillRequest request,
    Stopwatch stopwatch, {
    bool success = false,
    bool failure = false,
    bool http429 = false,
    int inputTokens = 0,
    int outputTokens = 0,
    int apiRequests = 1,
    int retries = 0,
  }) {
    stopwatch.stop();
    AiPipelineMetricsRegistry.instance.record(
      AiPipelineMetricEvent(
        provider: 'openai',
        model: request.model,
        stage: AiPipelineStage.productCopy,
        apiRequests: apiRequests,
        inputImages: request.images.length,
        inputTokens: inputTokens,
        outputTokens: outputTokens,
        retries: retries,
        http429: http429 ? 1 : 0,
        successes: success ? 1 : 0,
        failures: failure ? 1 : 0,
        elapsed: stopwatch.elapsed,
      ),
    );
  }

  Map<String, Object?> _body(
    ProductAutoFillRequest request, {
    required int maximumOutputTokens,
  }) {
    final visualFacts = request.visualFacts;
    final allowed = request.allowedCategories
        .map((category) => '${category.categoryId}|${category.displayPath}')
        .join('\n');
    final explicitUserValues = <String>[
      if (request.currentCategoryId != null)
        'categoryId=${request.currentCategoryId}',
      if (request.userProductName.trim().isNotEmpty)
        'productName=${request.userProductName.trim()}',
      if (request.userSize?.trim().isNotEmpty ?? false)
        'size=${request.userSize!.trim()}',
      if (request.userCondition != null) 'condition=${request.userCondition}',
      if (request.userContext.trim().isNotEmpty)
        'userContext=${request.userContext.trim()}',
      if (request.strictGender != null)
        'strictGender=${request.strictGender}, strictGenderRule=${request.strictGenderRule}, strictGenderConfidence=${request.strictGenderConfidence}',
    ].join(', ');
    return <String, Object?>{
      'model': request.model,
      'store': false,
      // gpt-5-mini supports `minimal` as its low-cost reasoning setting.
      // `none` is not accepted by every GPT-5 family model and causes HTTP 400.
      'reasoning': {'effort': 'minimal'},
      'max_output_tokens': maximumOutputTokens,
      'input': [
        {
          'role': 'developer',
          'content': [
            {
              'type': 'input_text',
              'text':
                  '${visualFacts == null ? '한국 빈티지·중고 의류 한 상품의 판매 정보만 식별한다. 사진과 명시적인 사용자 정보에서 확인되는 사실만 반환하고, ' : 'Gemini가 사진에서 추출해 검증한 JSON 팩트와 명시적인 사용자 정보만 사용해 한국 중고 의류 판매 정보를 구조화한다. OpenAI에는 사진이 전달되지 않는다. 팩트에 없는 사실·정품 여부·출시 연도·실측 치수는 추측하지 않는다. '}'
                  '${visualFacts == null ? '' : '현재 모드=${request.workMode.storageValue}. 가격 규칙=${request.pricingDescription}. 판매 공지=${request.sellerNotice.isEmpty ? '없음' : request.sellerNotice}. 가격은 앱이 결정론적으로 적용하므로 숫자를 만들지 않는다. productNameDraft/descriptionDraft/tagsDraft는 팩트만 사용한 판매 초안이며 판매 공지는 descriptionDraft 마지막에 그대로 포함한다. '}'
                  '읽을 수 없는 라벨이나 정품 여부·출시 연도·모델명·실측 치수·'
                  '인치 값을 추측하지 않는다. 가격을 계산하거나 검색하지 않는다. '
                  '의류 categoryId는 반드시 허용 목록의 여성의류 또는 남성의류 ID 하나여야 하며 null/빈값은 금지한다. gender는 female 또는 male만 허용하고 unisex/review는 금지한다. '
                  'suggestedCategoryIds는 가능성이 높은 순서로 최대 3개만 반환한다. '
                  'strictGender와 strictGenderRule은 앱이 사이즈 절대 규칙(44/55/66/77=여성, 100/105/110/115=남성), 여성형 크롭·허리 다트·여성 단추 방향, 불명확 시 남성 강제 할당 순서로 확정한 값이므로 그대로 따른다. male_tie_breaker이면 confidence와 gender/category 신뢰도는 0.49 이하로 둔다. '
                  'rawBrand와 rawSize에는 사진 라벨에서 실제로 읽힌 원문만 넣고, '
                  'brand와 size에는 정규화한 값을 넣는다. 읽지 못하면 null이다. '
                  'rawBrand를 읽었지만 변환표에 없는 브랜드라면 brand에 원문을 '
                  '그대로 유지하며, 미등록이라는 이유로 null로 버리지 않는다. '
                  'productType과 primaryColor는 자연스러운 한국어로 반환한다. '
                  'size는 라벨이나 사용자 정보로 확인될 때만 반환하고, '
                  '시스템 기본값은 사용자 정보가 아니며 rawSize는 사용자 입력이 '
                  '아니라 사진 라벨에서 실제로 읽은 값만 반환한다. '
                  'recommendedSize도 명확한 대응 근거가 있을 때만 반환한다. '
                  'brand는 아래 변환표를 우선 적용하고, 통용 한글명을 확신할 수 '
                  '없는 브랜드는 라벨 영문을 유지한다. 브랜드를 확인하지 못하면 '
                  'null, 브랜드가 없는 제품으로 명확할 때만 노브랜드로 반환한다. '
                  '성별과 카테고리는 strictGender 결정을 바꾸지 않는다. 뚜렷한 하자가 없으면 defects는 '
                  '빈 배열로 둔다. features와 defects는 짧고 사실적으로 작성한다. '
                  'fieldConfidences는 각 필드별 근거 확신도를 0~1로 따로 기록한다. '
                  '카테고리를 확정하지 못해도 확인된 팩트로 productNameDraft, descriptionDraft, tagsDraft를 작성한다. '
                  'photoRoles는 입력 사진 순서대로 fullGarment, brandLabel, '
                  'sizeLabel, careLabel, defect, unknown 중 하나를 반환하며 마지막 '
                  '사진을 항상 라벨로 가정하지 않는다. '
                  '브랜드 변환표:\n'
                  '${ProductDescriptionNormalizer.brandAliasPrompt}\n'
                  '허용 카테고리:\n$allowed',
            },
          ],
        },
        {
          'role': 'user',
          'content': [
            {
              'type': 'input_text',
              'text':
                  '상품 그룹: ${request.productGroupId}. 사진 ID의 역할을 참고해 '
                  '전체 형태, 브랜드·로고, 사이즈·소재 라벨, 상태 정보를 종합한다. '
                  '사용자가 명시적으로 수정하거나 입력한 값: '
                  '${explicitUserValues.isEmpty ? '없음' : explicitUserValues}. '
                  '${visualFacts == null ? '' : 'Gemini 시각 팩트 JSON: ${visualFacts.toPromptJson()}. '}'
                  '명시적인 사용자 값과 Gemini 팩트만 근거로 사용하고 스키마 결과만 '
                  '반환한다.',
            },
            for (final image in request.images) ...[
              {'type': 'input_text', 'text': image.id},
              {
                'type': 'input_image',
                'image_url':
                    'data:image/jpeg;base64,${base64Encode(image.jpegBytes)}',
                'detail': image.detail,
              },
            ],
          ],
        },
      ],
      'text': {
        'format': {
          'type': 'json_schema',
          'name': 'product_auto_fill',
          'strict': true,
          'schema': {
            'type': 'object',
            'additionalProperties': false,
            'properties': {
              'productGroupId': {'type': 'string'},
              'categoryId': {'type': 'string'},
              'suggestedCategoryIds': {
                'type': 'array',
                'items': {'type': 'string'},
                'maxItems': 3,
              },
              'size': {
                'type': ['string', 'null'],
              },
              'brand': {
                'type': ['string', 'null'],
              },
              'rawBrand': {
                'type': ['string', 'null'],
              },
              'rawSize': {
                'type': ['string', 'null'],
              },
              'productType': {
                'type': ['string', 'null'],
              },
              'gender': {
                'type': 'string',
                'enum': ['female', 'male'],
              },
              'primaryColor': {
                'type': ['string', 'null'],
              },
              'material': {
                'type': ['string', 'null'],
              },
              'recommendedSize': {
                'type': ['string', 'null'],
              },
              'condition': {
                'type': 'string',
                'enum': [
                  'near_unused',
                  'good',
                  'light_wear',
                  'normal_wear',
                  'defect',
                  'review',
                ],
              },
              'features': {
                'type': 'array',
                'items': {'type': 'string'},
                'maxItems': 3,
              },
              'defects': {
                'type': 'array',
                'items': {'type': 'string'},
                'maxItems': 3,
              },
              'confidence': {'type': 'number', 'minimum': 0, 'maximum': 1},
              'reviewReason': {
                'type': ['string', 'null'],
              },
              'fieldConfidences': {
                'type': 'object',
                'additionalProperties': false,
                'properties': {
                  'brand': {'type': 'number', 'minimum': 0, 'maximum': 1},
                  'productType': {'type': 'number', 'minimum': 0, 'maximum': 1},
                  'gender': {'type': 'number', 'minimum': 0, 'maximum': 1},
                  'category': {'type': 'number', 'minimum': 0, 'maximum': 1},
                  'rawSize': {'type': 'number', 'minimum': 0, 'maximum': 1},
                  'normalizedSize': {
                    'type': 'number',
                    'minimum': 0,
                    'maximum': 1,
                  },
                  'recommendedSize': {
                    'type': 'number',
                    'minimum': 0,
                    'maximum': 1,
                  },
                  'color': {'type': 'number', 'minimum': 0, 'maximum': 1},
                  'condition': {'type': 'number', 'minimum': 0, 'maximum': 1},
                },
                'required': [
                  'brand',
                  'productType',
                  'gender',
                  'category',
                  'rawSize',
                  'normalizedSize',
                  'recommendedSize',
                  'color',
                  'condition',
                ],
              },
              'photoRoles': {
                'type': 'array',
                'items': {
                  'type': 'string',
                  'enum': [
                    'fullGarment',
                    'brandLabel',
                    'sizeLabel',
                    'careLabel',
                    'defect',
                    'unknown',
                  ],
                },
                'minItems': request.images.length,
                'maxItems': request.images.length,
              },
              'productNameDraft': {
                'type': ['string', 'null'],
              },
              'descriptionDraft': {
                'type': ['string', 'null'],
              },
              'tagsDraft': {
                'type': ['string', 'null'],
              },
            },
            'required': [
              'productGroupId',
              'categoryId',
              'suggestedCategoryIds',
              'size',
              'brand',
              'rawBrand',
              'rawSize',
              'productType',
              'gender',
              'primaryColor',
              'material',
              'recommendedSize',
              'condition',
              'features',
              'defects',
              'confidence',
              'reviewReason',
              'fieldConfidences',
              'photoRoles',
              'productNameDraft',
              'descriptionDraft',
              'tagsDraft',
            ],
          },
        },
      },
    };
  }

  static ProductAutoFillResult _parseOutput(
    String source,
    String expectedProductGroupId,
    int expectedPhotoCount,
  ) {
    final decoded = jsonDecode(source);
    if (decoded is! Map) throw const FormatException('not an object');
    final confidence = decoded['confidence'];
    if (confidence is! num ||
        !confidence.toDouble().isFinite ||
        confidence < 0 ||
        confidence > 1) {
      throw const FormatException('invalid product auto fill response');
    }
    return ProductAutoFillResult(
      // The response belongs to this request. Do not discard otherwise valid
      // structured data because the model copied a display ID imperfectly.
      productGroupId: expectedProductGroupId,
      categoryId: _nullableText(decoded['categoryId']),
      suggestedCategoryIds: _stringList(
        decoded['suggestedCategoryIds'],
        maximumLength: 3,
      ),
      size: _nullableText(decoded['size'], maximumLength: 20),
      brand: _nullableText(decoded['brand'], maximumLength: 40),
      rawBrand: _nullableText(decoded['rawBrand'], maximumLength: 40),
      rawSize: _nullableText(decoded['rawSize'], maximumLength: 20),
      productType: _nullableText(decoded['productType'], maximumLength: 40),
      gender: _parseGender(decoded['gender']),
      primaryColor: _nullableText(decoded['primaryColor'], maximumLength: 20),
      material: _nullableText(decoded['material'], maximumLength: 40),
      recommendedSize: _nullableText(
        decoded['recommendedSize'],
        maximumLength: 30,
      ),
      detectedCondition: _parseCondition(decoded['condition']),
      features: _stringList(decoded['features'], maximumLength: 3),
      defects: _stringList(decoded['defects'], maximumLength: 3),
      confidence: confidence.toDouble(),
      reviewReason: _nullableText(decoded['reviewReason'], maximumLength: 120),
      fieldConfidences: _confidenceMap(decoded['fieldConfidences']),
      photoRoles: _photoRoles(decoded['photoRoles'], expectedPhotoCount),
      productNameDraft: _nullableText(
        decoded['productNameDraft'],
        maximumLength: 120,
      ),
      descriptionDraft: _nullableText(
        decoded['descriptionDraft'],
        maximumLength: 1200,
      ),
      tagsDraft: _nullableText(decoded['tagsDraft'], maximumLength: 240),
    );
  }

  static ProductAutoFillResult _validatedCategoryResult(
    ProductAutoFillResult result,
    List<BunjangClothingCategory> allowedCategories,
  ) {
    final allowedIds = allowedCategories
        .map((category) => category.categoryId)
        .toSet();
    final categoryId = allowedIds.contains(result.categoryId)
        ? result.categoryId
        : null;
    final suggestions = <String>[
      for (final id in result.suggestedCategoryIds)
        if (allowedIds.contains(id)) id,
    ];
    final confidences = <String, double>{...result.fieldConfidences};
    if (categoryId == null) confidences['category'] = 0;
    return result.copyWith(
      categoryId: categoryId,
      clearCategoryId: categoryId == null,
      suggestedCategoryIds: suggestions,
      fieldConfidences: confidences,
    );
  }

  static String? _nullableText(Object? value, {int maximumLength = 40}) {
    if (value == null) return null;
    final text = value.toString().replaceAll(RegExp(r'\s+'), ' ').trim();
    if (text.isEmpty) return null;
    return text.length <= maximumLength
        ? text
        : text.substring(0, maximumLength).trimRight();
  }

  static List<String> _stringList(Object? value, {required int maximumLength}) {
    if (value is! List) return const <String>[];
    return List<String>.unmodifiable(
      value.take(maximumLength).map((entry) {
        final text = entry.toString().replaceAll(RegExp(r'\s+'), ' ').trim();
        if (text.isEmpty) return null;
        return text.length <= 80 ? text : text.substring(0, 80);
      }).whereType<String>(),
    );
  }

  static ProductDetectedCondition _parseCondition(Object? value) {
    return switch (value?.toString()) {
      'near_unused' => ProductDetectedCondition.nearUnused,
      'good' => ProductDetectedCondition.good,
      'light_wear' => ProductDetectedCondition.lightWear,
      'normal_wear' => ProductDetectedCondition.normalWear,
      'defect' => ProductDetectedCondition.defect,
      'review' => ProductDetectedCondition.review,
      _ => throw const FormatException('invalid condition'),
    };
  }

  static ProductDetectedGender _parseGender(Object? value) {
    return switch (value?.toString()) {
      'female' => ProductDetectedGender.female,
      'male' => ProductDetectedGender.male,
      'unisex' => ProductDetectedGender.unisex,
      'review' => ProductDetectedGender.review,
      _ => throw const FormatException('invalid gender'),
    };
  }

  static Map<String, double> _confidenceMap(Object? value) {
    const requiredKeys = <String>{
      'brand',
      'productType',
      'gender',
      'category',
      'rawSize',
      'normalizedSize',
      'recommendedSize',
      'color',
      'condition',
    };
    final source = value is Map ? value : const <String, Object?>{};
    final result = <String, double>{};
    for (final key in requiredKeys) {
      final raw = source[key];
      result[key] = raw is num && raw.toDouble().isFinite
          ? raw.toDouble().clamp(0, 1)
          : 0;
    }
    return Map<String, double>.unmodifiable(result);
  }

  static List<String> _photoRoles(Object? value, int expectedPhotoCount) {
    const allowed = <String>{
      'fullGarment',
      'brandLabel',
      'sizeLabel',
      'careLabel',
      'defect',
      'unknown',
    };
    if (expectedPhotoCount == 0) return const <String>[];
    final source = value is List ? value : const <Object?>[];
    final roles = <String>[
      for (final entry in source.take(expectedPhotoCount))
        allowed.contains(entry.toString()) ? entry.toString() : 'unknown',
    ];
    while (roles.length < expectedPhotoCount) {
      roles.add('unknown');
    }
    return List<String>.unmodifiable(roles);
  }

  static String _outputText(Map<dynamic, dynamic> response) {
    final output = response['output'];
    if (output is! List) throw const FormatException('output missing');
    for (final item in output) {
      if (item is! Map || item['type'] != 'message') continue;
      final content = item['content'];
      if (content is! List) continue;
      for (final part in content) {
        if (part is Map && part['type'] == 'refusal') {
          throw const ProductAutoFillException('상품 자동 입력 응답이 안전 필터에서 중단되었습니다.');
        }
        if (part is Map &&
            part['type'] == 'output_text' &&
            part['text'] is String) {
          return part['text'] as String;
        }
      }
    }
    throw const FormatException('output_text missing');
  }

  static bool _isOutputLimitIncomplete(Map<dynamic, dynamic> response) {
    if (response['status'] != 'incomplete') return false;
    final details = response['incomplete_details'];
    return details is Map && details['reason'] == 'max_output_tokens';
  }

  static String? _responseInterruptionMessage(Map<dynamic, dynamic> response) {
    if (response['status'] != 'incomplete') return null;
    final details = response['incomplete_details'];
    final reason = details is Map ? details['reason']?.toString() : null;
    if (reason == 'max_output_tokens') {
      return '상품 자동 입력 응답이 출력 한도를 초과했습니다.';
    }
    if (reason == 'content_filter') {
      return '상품 자동 입력 응답이 안전 필터에서 중단되었습니다.';
    }
    return '상품 자동 입력 응답이 완료되지 않았습니다.';
  }

  static String _safeProviderErrorDetail(String responseBody) {
    try {
      final decoded = jsonDecode(responseBody);
      if (decoded is! Map || decoded['error'] is! Map) return '';
      final error = decoded['error'] as Map;
      final param = error['param']?.toString().trim() ?? '';
      final code = error['code']?.toString().trim() ?? '';
      if (param == 'reasoning.effort' || param == 'reasoning') {
        return ': 추론 옵션 호환 오류';
      }
      if (param.startsWith('text.format') || param.contains('schema')) {
        return ': JSON 응답 스키마 오류';
      }
      if (param == 'model' || code == 'model_not_found') {
        return ': 모델 사용 불가';
      }
      if (code == 'insufficient_quota') return ': API 한도 부족';
      return '';
    } on FormatException {
      return '';
    }
  }

  void _validateEndpoint() {
    final loopback =
        allowInsecureLoopbackForTests &&
        endpoint.scheme == 'http' &&
        (endpoint.host == 'localhost' || endpoint.host == '127.0.0.1');
    if (loopback) return;
    if (endpoint.scheme != 'https' ||
        endpoint.host != 'api.openai.com' ||
        endpoint.userInfo.isNotEmpty ||
        endpoint.fragment.isNotEmpty) {
      throw const ProductAutoFillException('상품 자동 입력 요청 주소가 올바르지 않습니다.');
    }
  }
}

final class ProductAutoFillException implements Exception {
  const ProductAutoFillException(this.message);

  final String message;

  @override
  String toString() => message;
}
