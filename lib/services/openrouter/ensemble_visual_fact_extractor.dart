// ignore_for_file: curly_braces_in_flow_control_structures

import 'dart:convert';

import '../../config/openrouter_ai_config.dart';
import '../../models/ai_pipeline_metrics.dart';
import '../../models/product_listing.dart';
import '../../models/product_visual_facts.dart';
import '../../utils/cancellation_token.dart';
import 'openrouter_credential_store.dart';
import '../product_auto_fill_service.dart';
import '../product_visual_fact_service.dart';
import 'resilient_llm_client.dart';
import 'unified_llm_client.dart';

/// Phase 2 - multi-agent visual fact cross-check.
///
/// The same image bytes are sent in parallel to two free vision models
/// ([OpenRouterAiConfig.visualFactModels]) through the master key. Only
/// corroborated OCR/logos are adopted; any disagreement lowers the confidence
/// of the affected field instead of trusting a single model.
final class EnsembleVisualFactExtractor implements ProductVisualFactExtractor {
  EnsembleVisualFactExtractor({
    ResilientLlmClient? client,
    OpenRouterCredentialReader? credentialReader,
    ProductAutoFillImageProvider? imageProvider,
    String? promptVersion,
  }) : client = client ?? ResilientLlmClient(),
       credentialReader =
           credentialReader ?? WindowsDpapiOpenRouterCredentialStore(),
       imageProvider = imageProvider ?? LocalProductAutoFillImageProvider(),
       promptVersion = promptVersion ?? OpenRouterAiConfig.promptVersion;

  final ResilientLlmClient client;
  final OpenRouterCredentialReader credentialReader;
  final ProductAutoFillImageProvider imageProvider;
  final String promptVersion;

  @override
  Future<ProductVisualFacts> extract(
    ProductListing product, {
    CancellationToken? cancellationToken,
  }) async {
    cancellationToken?.throwIfCancelled();
    final key = await credentialReader.read();
    if (key == null || key.trim().isEmpty) {
      throw const ProductAutoFillException(
        '설정 탭에서 OpenRouter API 키를 먼저 저장해 주세요.',
      );
    }
    final selected = ProductVisualFactImageSelector.select(product);
    if (selected.isEmpty) {
      throw const ProductAutoFillException('분석할 상품 사진이 없습니다.');
    }
    final images = <UnifiedLlmImagePart>[];
    try {
      for (final entry in selected) {
        images.add(
          UnifiedLlmImagePart(
            id: 'photo-${entry.$1 + 1}',
            jpegBytes: await imageProvider.compressedImage(entry.$2),
          ),
        );
      }
      cancellationToken?.throwIfCancelled();
      final attempts = await Future.wait<Object?>([
        for (final model in OpenRouterAiConfig.visualFactModels)
          _requestOne(
            model,
            product.id,
            images,
            key,
            userContext: product.userContext,
            cancellationToken: cancellationToken,
          ).then<Object?>((value) => value).catchError(
            (Object error, StackTrace stackTrace) => _FailedMemberAttempt(error),
          ),
      ]);
      cancellationToken?.throwIfCancelled();
      final members = attempts
          .whereType<_VisualFactMember>()
          .toList(growable: false);
      final failures = attempts
          .whereType<_FailedMemberAttempt>()
          .toList(growable: false);
      if (members.isEmpty && failures.isNotEmpty) {
        throw ProductAutoFillException(
          redactSensitiveText(failures.last.error),
        );
      }
      return _merge(product.id, members);
    } finally {
      final Object provider = imageProvider;
      if (provider is ProductAutoFillTemporaryCache) {
        provider.clearTemporaryCache();
      }
    }
  }

  Future<_VisualFactMember> _requestOne(
    String model,
    String productGroupId,
    List<UnifiedLlmImagePart> images,
    String apiKey, {
    String userContext = '',
    CancellationToken? cancellationToken,
  }) async {
    final stopwatch = Stopwatch()..start();
    try {
      final response = await client.complete(
        apiKey: apiKey,
        request: UnifiedLlmRequest(
          model: model,
          maxTokens: OpenRouterAiConfig.maximumOutputTokens,
          messages: [
            UnifiedLlmMessage(
              role: UnifiedLlmRole.system,
              text: _systemPrompt(
                productGroupId: productGroupId,
                userContext: userContext,
              ),
            ),
            UnifiedLlmMessage(
              role: UnifiedLlmRole.user,
              text: '사진 ID의 순서대로 객관적으로 보이는 시각 팩트만 추출한다.',
              images: images,
            ),
          ],
        ),
        stage: AiPipelineStage.visualFacts,
        cancellationToken: cancellationToken,
      );
      final facts = _parseFacts(response.text, productGroupId, images.length);
      _recordMember(
        model,
        images.length,
        stopwatch: stopwatch,
        success: true,
        inputTokens: response.inputTokens,
        outputTokens: response.outputTokens,
      );
      return _VisualFactMember(model: model, facts: facts);
    } on Object catch (error) {
      _recordMember(
        model,
        images.length,
        stopwatch: stopwatch,
        failure: true,
        http429: error is UnifiedLlmException && error.isRateLimited,
      );
      rethrow;
    }
  }

  void _recordMember(
    String model,
    int images, {
    required Stopwatch stopwatch,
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
        model: model,
        stage: AiPipelineStage.visualFacts,
        apiRequests: 1,
        inputImages: images,
        inputTokens: inputTokens,
        outputTokens: outputTokens,
        http429: http429 ? 1 : 0,
        successes: success ? 1 : 0,
        failures: failure ? 1 : 0,
        elapsed: stopwatch.elapsed,
      ),
    );
  }

  static String _systemPrompt({
    required String productGroupId,
    required String userContext,
  }) =>
      '한 중고 상품의 사진에서 객관적으로 보이는 원시 팩트만 추출한다. '
      '의류뿐 아니라 모자와 가방도 식별한다. 추측·정품 판정·가격·카테고리 ID·'
      '판매 문구를 만들지 않는다. rawBrand/rawSize에는 실제 OCR 텍스트만, '
      '읽지 못하면 null. gender는 female/male/unisex/unknown 중 하나로 반환하고 '
      '근거가 부족하면 unknown으로 둔다. defects에는 사진으로 확인되는 하자·오염만 '
      '넣고 없으면 빈 배열. 사용자 추가 정보는 사진 해석의 우선 보조 근거로 '
      '사용하되 사진과 충돌하면 features에 충돌 사실을 기록한다. '
      '추가 정보=${userContext.trim().isEmpty ? '없음' : userContext.trim()}. '
      'productGroupId=$productGroupId. Return JSON only. Schema: '
      '{"productGroupId": string, "rawBrand": string|null, "rawSize": string|null, '
      '"productType": string|null, "gender": "female"|"male"|"unisex"|"unknown", '
      '"genderEvidence": string[], "femaleShapeSignals": '
      '["cropped_length","waist_darts","female_button_orientation"]|[], '
      '"primaryColor": string|null, "pattern": string|null, "material": string|null, '
      '"features": string[], "defects": string[], "photoRoles": string[], '
      '"confidences": {"brand":0.0,"size":0.0,"productType":0.0,"gender":0.0,'
      '"color":0.0,"material":0.0,"defects":0.0}}';

  static ProductVisualFacts _parseFacts(
    String text,
    String expectedId,
    int imageCount,
  ) {
    final decoded = jsonDecode(_extractJsonObject(text));
    if (decoded is! Map) throw const FormatException('invalid visual facts');
    final json = decoded['facts'] is Map ? decoded['facts'] as Map : decoded;

    List<String> list(Object? value, int max) {
      if (value == null) return const <String>[];
      final values = value is List ? value : <Object?>[value];
      return List.unmodifiable(
        values.take(max).map((v) => _textValue(v, 160)).whereType<String>(),
      );
    }

    final roles = <String>[
      ...list(json['photoRoles'] ?? json['photo_roles'], imageCount),
    ];
    while (roles.length < imageCount) {
      roles.add('unknown');
    }
    final rawConfidence = json['confidences'];
    final confidenceSource = rawConfidence is Map
        ? rawConfidence
        : const <String, Object?>{};
    final confidences = <String, double>{};
    for (final key in [
      'brand',
      'size',
      'productType',
      'gender',
      'color',
      'material',
      'defects',
    ]) {
      final value = confidenceSource[key];
      confidences[key] = value is num && value.toDouble().isFinite
          ? (value.toDouble() > 1 && value.toDouble() <= 100
                    ? value.toDouble() / 100
                    : value.toDouble())
                .clamp(0, 1)
          : 0;
    }
    final result = ProductVisualFacts(
      productGroupId: expectedId,
      rawBrand: _textValue(json['rawBrand'] ?? json['brand'], 80),
      rawSize: _textValue(json['rawSize'] ?? json['size'], 60),
      productType: _textValue(
        json['productType'] ?? json['product_type'] ?? json['category'],
        80,
      ),
      gender: _genderValue(json['gender']),
      genderEvidence: list(
        json['genderEvidence'] ?? json['gender_evidence'],
        3,
      ),
      femaleShapeSignals: _shapeSignals(
        json['femaleShapeSignals'] ?? json['female_shape_signals'],
      ),
      primaryColor: _textValue(
        json['primaryColor'] ?? json['primary_color'] ?? json['color'],
        60,
      ),
      pattern: _textValue(json['pattern'], 40),
      material: _textValue(json['material'] ?? json['fabric'], 100),
      features: list(json['features'], 5),
      defects: list(json['defects'] ?? json['flaws'], 5),
      photoRoles: roles,
      confidences: Map<String, double>.unmodifiable(confidences),
    );
    if (!_hasUsableFact(result)) {
      throw const FormatException('empty visual facts');
    }
    return result;
  }

  /// Only corroborated evidence survives. OCR (rawBrand/rawSize) is dropped
  /// entirely on disagreement; other fields keep the higher-confidence value at
  /// half confidence.
  static ProductVisualFacts _merge(
    String productGroupId,
    List<_VisualFactMember> members,
  ) {
    if (members.isEmpty) {
      throw const FormatException('visual fact ensemble had no members');
    }
    if (members.length == 1) return members.first.facts;
    final facts = [for (final member in members) member.facts];
    final conflictFields = <String>{};

    final brand = _adoptOcr(
      facts.map((f) => f.rawBrand).toList(growable: false),
      facts.map((f) => _confidence(f, 'brand')).toList(growable: false),
      conflicts: conflictFields,
    );
    final size = _adoptOcr(
      facts.map((f) => f.rawSize).toList(growable: false),
      facts.map((f) => _confidence(f, 'size')).toList(growable: false),
      conflicts: conflictFields,
    );
    final productType = _adoptScalar(
      facts.map((f) => f.productType).toList(growable: false),
      facts.map((f) => _confidence(f, 'productType')).toList(growable: false),
      conflicts: conflictFields,
    );
    final primaryColor = _adoptScalar(
      facts.map((f) => f.primaryColor).toList(growable: false),
      facts.map((f) => _confidence(f, 'color')).toList(growable: false),
      conflicts: conflictFields,
    );
    final pattern = _adoptScalar(
      facts.map((f) => f.pattern).toList(growable: false),
      facts.map((f) => _confidence(f, 'color')).toList(growable: false),
      conflicts: conflictFields,
    );
    final material = _adoptScalar(
      facts.map((f) => f.material).toList(growable: false),
      facts.map((f) => _confidence(f, 'material')).toList(growable: false),
      conflicts: conflictFields,
    );
    final gender = _adoptGender(facts);

    final defects = _unionTexts(
      facts.map((f) => f.defects).toList(growable: false),
      5,
    );
    final features = _unionTexts(
      facts.map((f) => f.features).toList(growable: false),
      5,
    );
    final photoRoles = facts
        .firstWhere(
          (f) => f.photoRoles.isNotEmpty,
          orElse: () => facts.first,
        )
        .photoRoles;
    final genderConfidence = gender.confidence;
    final defectsConfidence = defects.isEmpty
        ? 0.0
        : facts
              .map((f) => _confidence(f, 'defects'))
              .fold<double>(0, (sum, value) => sum + value) /
          facts.length;

    return ProductVisualFacts(
      productGroupId: productGroupId,
      rawBrand: brand.value,
      rawSize: size.value,
      productType: productType.value,
      gender: gender.value,
      genderEvidence: _unionTexts(
        facts.map((f) => f.genderEvidence).toList(growable: false),
        3,
      ),
      femaleShapeSignals: _unionTexts(
        facts.map((f) => f.femaleShapeSignals).toList(growable: false),
        3,
      ),
      primaryColor: primaryColor.value,
      pattern: pattern.value,
      material: material.value,
      features: features,
      defects: defects,
      photoRoles: photoRoles,
      confidences: Map<String, double>.unmodifiable({
        'brand': brand.confidence,
        'size': size.confidence,
        'productType': productType.confidence,
        'gender': genderConfidence,
        'color': primaryColor.confidence,
        'material': material.confidence,
        'defects': defectsConfidence.clamp(0, 1),
        if (conflictFields.isNotEmpty) 'ensembleConflict': 0.5,
      }),
    );
  }

  static ({String? value, double confidence}) _adoptOcr(
    List<String?> values,
    List<double> confidences, {
    required Set<String> conflicts,
  }) {
    final present = <int>[];
    for (var i = 0; i < values.length; i++) {
      if (_normalize(values[i]) != null) present.add(i);
    }
    if (present.isEmpty) return (value: null, confidence: 0);
    final distinct = present.map((i) => _normalize(values[i])!).toSet();
    if (distinct.length == 1) {
      final index = present.first;
      return (value: values[index], confidence: confidences[index].clamp(0, 1));
    }
    conflicts.add('ocr');
    return (value: null, confidence: 0);
  }

  static ({String? value, double confidence}) _adoptScalar(
    List<String?> values,
    List<double> confidences, {
    required Set<String> conflicts,
  }) {
    final present = <int>[];
    for (var i = 0; i < values.length; i++) {
      if (_normalize(values[i]) != null) present.add(i);
    }
    if (present.isEmpty) return (value: null, confidence: 0);
    final distinct = present.map((i) => _normalize(values[i])!).toSet();
    if (distinct.length == 1) {
      final index = present.first;
      return (value: values[index], confidence: confidences[index].clamp(0, 1));
    }
    var best = present.first;
    for (final index in present.skip(1)) {
      if (confidences[index] > confidences[best]) best = index;
    }
    conflicts.add('scalar');
    return (
      value: values[best],
      confidence: confidences[best].clamp(0, 1) * 0.5,
    );
  }

  static ({String value, double confidence}) _adoptGender(
    List<ProductVisualFacts> facts,
  ) {
    final votes = <String, int>{};
    for (final member in facts) {
      votes[member.gender] = (votes[member.gender] ?? 0) + 1;
    }
    final ranked = votes.entries.toList()
      ..sort((left, right) => right.value.compareTo(left.value));
    final top = ranked.first;
    final tied = ranked.length > 1 && ranked[1].value == top.value;
    if (tied || top.key == 'unknown') return (value: 'unknown', confidence: 0.4);
    final average =
        facts
            .map((f) => _confidence(f, 'gender'))
            .fold<double>(0, (sum, value) => sum + value) /
        facts.length;
    return (value: top.key, confidence: average.clamp(0, 1));
  }

  static List<String> _unionTexts(List<List<String>> lists, int maximum) {
    final seen = <String>{};
    final result = <String>[];
    for (final list in lists) {
      for (final item in list) {
        final key = _normalize(item);
        if (key == null || !seen.add(key)) continue;
        result.add(item);
        if (result.length >= maximum) {
          return List<String>.unmodifiable(result);
        }
      }
    }
    return List<String>.unmodifiable(result);
  }

  static double _confidence(ProductVisualFacts facts, String key) =>
      (facts.confidences[key] ?? 0).clamp(0, 1).toDouble();

  static String? _normalize(String? value) {
    final normalized = value?.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (normalized == null || normalized.isEmpty) return null;
    return normalized.toLowerCase();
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

  static bool _hasUsableFact(ProductVisualFacts facts) =>
      facts.rawBrand != null ||
      facts.rawSize != null ||
      facts.productType != null ||
      facts.primaryColor != null ||
      facts.pattern != null ||
      facts.material != null ||
      facts.features.isNotEmpty ||
      facts.defects.isNotEmpty;

  static String? _textValue(Object? value, int max) {
    if (value == null) return null;
    final text = value.toString().replaceAll(RegExp(r'\s+'), ' ').trim();
    if (text.isEmpty) return null;
    return text.length <= max ? text : text.substring(0, max).trimRight();
  }

  static String _genderValue(Object? value) {
    final normalized = value?.toString().trim().toLowerCase();
    if (const {'여성', '여성복', '여자', 'woman', 'women'}.contains(normalized)) {
      return 'female';
    }
    if (const {'남성', '남성복', '남자', 'man', 'men'}.contains(normalized)) {
      return 'male';
    }
    if (const {'공용', '남녀공용', '유니섹스'}.contains(normalized)) {
      return 'unisex';
    }
    return const {'female', 'male', 'unisex', 'unknown'}.contains(normalized)
        ? normalized!
        : 'unknown';
  }

  static List<String> _shapeSignals(Object? value) {
    const allowed = {
      'cropped_length',
      'waist_darts',
      'female_button_orientation',
    };
    if (value is! List) return const <String>[];
    return List<String>.unmodifiable(
      value.map((entry) => entry.toString()).where(allowed.contains),
    );
  }
}

final class _VisualFactMember {
  const _VisualFactMember({required this.model, required this.facts});

  final String model;
  final ProductVisualFacts facts;
}

final class _FailedMemberAttempt {
  const _FailedMemberAttempt(this.error);

  final Object error;
}
