// ignore_for_file: curly_braces_in_flow_control_structures

import 'dart:async';
import 'dart:convert';

import '../../catalog/bunjang_clothing_category.dart';
import '../../config/openrouter_ai_config.dart';
import '../../config/product_auto_fill_config.dart';
import '../../models/ai_pipeline_metrics.dart';
import '../../models/product_auto_fill.dart';
import '../../utils/cancellation_token.dart';
import 'openrouter_credential_store.dart';
import '../product_auto_fill_service.dart';
import '../product_description_normalizer.dart';
import 'resilient_llm_client.dart';
import 'unified_llm_client.dart';

/// Phase 3 - reasoning/copywriting through the master key.
///
/// The default route is the text-only [OpenRouterAiConfig.copywritingModel]
/// (deepseek-r1). It maps the validated visual facts onto the allowed 58-ish
/// category ids and writes the product drafts; it never receives image bytes.
/// Image-only requests are relayed to a vision model instead.
final class OpenRouterProductAutoFillApi implements ProductAutoFillApi {
  OpenRouterProductAutoFillApi({
    ResilientLlmClient? client,
    String? model,
  }) : client = client ?? ResilientLlmClient(),
       model = model ?? OpenRouterAiConfig.copywritingModel;

  final ResilientLlmClient client;
  final String model;

  @override
  Future<ProductAutoFillResult> classify(
    ProductAutoFillRequest request, {
    required String apiKey,
    CancellationToken? cancellationToken,
  }) async {
    final stopwatch = Stopwatch()..start();
    final useVisionModel =
        request.visualFacts == null && request.images.isNotEmpty;
    final selectedModel = useVisionModel
        ? OpenRouterAiConfig.visionCopywritingModel
        : model;
    var inputTokens = 0;
    var outputTokens = 0;
    try {
      final response = await client.complete(
        apiKey: apiKey,
        request: UnifiedLlmRequest(
          model: selectedModel,
          maxTokens: ProductAutoFillConfig.maximumOutputTokens,
          messages: _messages(request),
        ),
        stage: AiPipelineStage.productCopy,
        cancellationToken: cancellationToken,
      );
      inputTokens = response.inputTokens;
      outputTokens = response.outputTokens;
      final parsed = _parseOutput(
        response.text,
        request.productGroupId,
        request.images.length,
      );
      final validated = _validatedCategoryResult(parsed, request.allowedCategories);
      _recordMetric(
        request,
        stopwatch,
        selectedModel: selectedModel,
        success: true,
        inputTokens: inputTokens,
        outputTokens: outputTokens,
      );
      return validated;
    } on UnifiedLlmException catch (error) {
      _recordMetric(
        request,
        stopwatch,
        selectedModel: selectedModel,
        failure: true,
        http429: error.isRateLimited,
      );
      throw ProductAutoFillException(
        error.isRateLimited
            ? '상품 자동 입력 한도가 초과되었습니다. 잠시 후 다시 시도해 주세요.'
            : redactSensitiveText(error.toString()),
      );
    } on ProductAutoFillException {
      rethrow;
    } on FormatException {
      _recordMetric(
        request,
        stopwatch,
        selectedModel: selectedModel,
        failure: true,
      );
      throw const ProductAutoFillException('상품 자동 입력 응답을 검증하지 못했습니다.');
    }
  }

  void _recordMetric(
    ProductAutoFillRequest request,
    Stopwatch stopwatch, {
    required String selectedModel,
    bool success = false,
    bool failure = false,
    bool http429 = false,
    int inputTokens = 0,
    int outputTokens = 0,
  }) {
    stopwatch.stop();
    AiPipelineMetricsRegistry.instance.record(
      AiPipelineMetricEvent(
        provider: 'openrouter',
        model: selectedModel,
        stage: AiPipelineStage.productCopy,
        apiRequests: 1,
        inputImages: request.images.length,
        inputTokens: inputTokens,
        outputTokens: outputTokens,
        http429: http429 ? 1 : 0,
        successes: success ? 1 : 0,
        failures: failure ? 1 : 0,
        elapsed: stopwatch.elapsed,
      ),
    );
  }

  List<UnifiedLlmMessage> _messages(ProductAutoFillRequest request) {
    final facts = request.visualFacts;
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
        'strictGender=${request.strictGender}, '
            'strictGenderRule=${request.strictGenderRule}, '
            'strictGenderConfidence=${request.strictGenderConfidence}',
    ].join(', ');
    final system = UnifiedLlmMessage(
      role: UnifiedLlmRole.system,
      text: _systemPrompt(allowed: allowed, factsPresent: facts != null),
    );
    final userText = '상품 그룹: ${request.productGroupId}. '
        '${explicitUserValues.isEmpty ? '명시적인 사용자 입력 없음' : '명시적인 사용자 값: $explicitUserValues'}. '
        '${facts != null ? '시각 팩트 JSON: ${facts.toPromptJson()}. ' : ''}'
        '명시적인 값과 팩트만 근거로 사용하고 스키마 결과만 반환한다.';
    if (facts != null || request.images.isEmpty) {
      return <UnifiedLlmMessage>[
        system,
        UnifiedLlmMessage(role: UnifiedLlmRole.user, text: userText),
      ];
    }
    return <UnifiedLlmMessage>[
      system,
      UnifiedLlmMessage(
        role: UnifiedLlmRole.user,
        text: userText,
        images: [
          for (final image in request.images)
            UnifiedLlmImagePart(id: image.id, jpegBytes: image.jpegBytes),
        ],
      ),
    ];
  }

  static String _systemPrompt({
    required String allowed,
    required bool factsPresent,
  }) =>
      '${factsPresent ? '검증된 시각 팩트 JSON과 명시적인 사용자 정보만 사용해 한국 중고 의류 판매 정보를 구조화한다. 이미지는 전달되지 않는다. 팩트에 없는 사실·정품 여부·출시 연도·실측 치수는 추측하지 않는다. ' : '한국 빈티지·중고 의류 한 상품의 판매 정보만 식별한다. 사진과 명시적인 사용자 정보에서 확인되는 사실만 반환한다. '}'
      '가격은 계산하지 않는다. 읽지 못하는 값은 null로 둔다. '
      'categoryId는 반드시 아래 허용 카테고리 목록에서 하나만 선택하고 null 금지. '
      'suggestedCategoryIds는 가능성 높은 순서로 최대 3개. '
      'gender는 female/male만 허용하고 unisex/review는 금지한다. '
      'rawBrand/rawSize에는 사진 라벨 원문만, brand/size에는 정규화 값을 넣는다. '
      'productNameDraft/descriptionDraft/tagsDraft는 팩트만 사용한 판매 초안으로 '
      '작성하고 descriptionDraft에는 판매 공지가 있으면 포함한다. '
      'photoRoles는 입력 사진 순서대로 fullGarment, brandLabel, sizeLabel, '
      'careLabel, defect, unknown 중 하나. fieldConfidences는 각 필드 근거 '
      '확신도를 0~1로 기록한다. 브랜드 변환표:\n'
      '${ProductDescriptionNormalizer.brandAliasPrompt}\n'
      '허용 카테고리:\n$allowed\n'
      'Return JSON only with this schema: '
      '{"productGroupId": string, "categoryId": string, '
      '"suggestedCategoryIds": string[], "size": string|null, '
      '"brand": string|null, "rawBrand": string|null, "rawSize": string|null, '
      '"productType": string|null, "gender": "female"|"male", '
      '"primaryColor": string|null, "material": string|null, '
      '"recommendedSize": string|null, "condition": '
      '"near_unused"|"good"|"light_wear"|"normal_wear"|"defect"|"review", '
      '"features": string[], "defects": string[], "confidence": number, '
      '"reviewReason": string|null, "fieldConfidences": object, '
      '"photoRoles": string[], "productNameDraft": string|null, '
      '"descriptionDraft": string|null, "tagsDraft": string|null}';

  static ProductAutoFillResult _parseOutput(
    String source,
    String expectedProductGroupId,
    int expectedPhotoCount,
  ) {
    final decoded = jsonDecode(_extractJsonObject(source));
    if (decoded is! Map) throw const FormatException('not an object');
    final confidence = decoded['confidence'];
    if (confidence is! num ||
        !confidence.toDouble().isFinite ||
        confidence < 0 ||
        confidence > 1) {
      throw const FormatException('invalid product auto fill response');
    }
    return ProductAutoFillResult(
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

  static String _extractJsonObject(String value) {
    final normalized = value
        .trim()
        .replaceFirst(RegExp(r'^```(?:json)?\s*', caseSensitive: false), '')
        .replaceFirst(RegExp(r'\s*```$'), '')
        .trim();
    final start = normalized.indexOf('{');
    final end = normalized.lastIndexOf('}');
    if (start < 0 || end < start) throw const FormatException('json missing');
    return normalized.substring(start, end + 1);
  }
}
