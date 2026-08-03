// ignore_for_file: curly_braces_in_flow_control_structures

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../config/product_visual_fact_config.dart';
import '../config/ai_model_policy.dart';
import '../models/product_listing.dart';
import '../models/photo_asset.dart';
import '../models/product_visual_facts.dart';
import '../models/ai_pipeline_metrics.dart';
import 'openai_credential_store.dart';
import 'image_processing/image_processing_models.dart';
import 'image_processing/image_worker_pool.dart';
import 'product_auto_fill_service.dart';

typedef ProductVisualFactRetryDelay = Future<void> Function(Duration duration);

abstract interface class ProductVisualFactExtractor {
  Future<ProductVisualFacts> extract(ProductListing product);
}

abstract final class ProductVisualFactImageSelector {
  static List<(int, PhotoAsset)> select(ProductListing product) {
    final photos = product.photos;
    if (photos.length <= ProductVisualFactConfig.maximumImages) {
      return [for (var i = 0; i < photos.length; i++) (i, photos[i])];
    }
    final indices = <int>{0, photos.length - 1};
    return [for (final i in indices) (i, photos[i])];
  }
}

final class WorkerPoolProductVisualFactImageProvider
    implements ProductAutoFillImageProvider, ProductAutoFillTemporaryCache {
  WorkerPoolProductVisualFactImageProvider(this.workerPool);

  final ImageWorkerPool workerPool;
  final Map<String, Future<PreparedImage>> _prepared =
      <String, Future<PreparedImage>>{};

  Future<PreparedImage> prepare(PhotoAsset photo) => _prepared.putIfAbsent(
    photo.stableId,
    () => workerPool.process(
      ImageProcessingTask(
        filePath: photo.path,
        purpose: ImageProcessingPurpose.aiAnalysis,
      ),
    ),
  );

  @override
  Future<Uint8List> compressedImage(PhotoAsset photo) async =>
      (await prepare(photo)).jpegBytes;

  @override
  void clearTemporaryCache() => _prepared.clear();
}

final class GeminiProductVisualFactExtractor
    implements ProductVisualFactExtractor {
  GeminiProductVisualFactExtractor({
    GoogleAiCredentialReader? credentialReader,
    ProductAutoFillImageProvider? imageProvider,
    Uri? endpoint,
    String? model,
    ProductVisualFactRetryDelay? retryDelay,
    this.allowInsecureLoopbackForTests = false,
  }) : credentialReader =
           credentialReader ?? WindowsDpapiGoogleAiCredentialStore(),
       imageProvider = imageProvider ?? LocalProductAutoFillImageProvider(),
       endpoint =
           endpoint ??
           Uri.parse('https://generativelanguage.googleapis.com/v1beta/models'),
       model = model ?? ProductVisualFactConfig.model,
       retryDelay = retryDelay ?? Future<void>.delayed;

  final GoogleAiCredentialReader credentialReader;
  final ProductAutoFillImageProvider imageProvider;
  final Uri endpoint;
  final String model;
  final ProductVisualFactRetryDelay retryDelay;
  final bool allowInsecureLoopbackForTests;

  @override
  Future<ProductVisualFacts> extract(ProductListing product) async {
    final key = await credentialReader.read();
    if (key == null || key.trim().isEmpty)
      throw const ProductAutoFillException(
        '설정 탭에서 Google AI API 키를 먼저 저장해 주세요.',
      );
    final selected = ProductVisualFactImageSelector.select(product);
    if (selected.isEmpty)
      throw const ProductAutoFillException('분석할 상품 사진이 없습니다.');
    final images = <ProductAutoFillImage>[];
    try {
      for (final entry in selected) {
        images.add(
          ProductAutoFillImage(
            id: 'photo-${entry.$1 + 1}',
            jpegBytes: await imageProvider.compressedImage(entry.$2),
            detail: 'high',
          ),
        );
      }
      return await _request(
        product.id,
        images,
        key,
        userContext: product.userContext,
      );
    } finally {
      final Object provider = imageProvider;
      if (provider is ProductAutoFillTemporaryCache) {
        provider.clearTemporaryCache();
      }
    }
  }

  Future<ProductVisualFacts> _request(
    String productGroupId,
    List<ProductAutoFillImage> images,
    String apiKey, {
    String userContext = '',
  }) async {
    final key = validateGoogleAiApiKey(apiKey);
    final selectedModel = AiModelPolicy.validateProviderModel(
      model,
      AiProvider.google,
    );
    final base = endpoint.toString().replaceAll(RegExp(r'/$'), '');
    final uri = Uri.parse('$base/$selectedModel:generateContent');
    final loopback =
        allowInsecureLoopbackForTests &&
        uri.scheme == 'http' &&
        (uri.host == '127.0.0.1' || uri.host == 'localhost');
    if (!loopback &&
        (uri.scheme != 'https' ||
            uri.host != 'generativelanguage.googleapis.com'))
      throw const ProductAutoFillException('Gemini 시각 분석 주소가 올바르지 않습니다.');
    final client = HttpClient()
      ..userAgent = 'NinetyNineSeller/gemini-visual-facts-v1';
    try {
      var serviceUnavailableRetries = 0;
      while (true) {
        final stopwatch = Stopwatch()..start();
        final request = await client
            .postUrl(uri)
            .timeout(const Duration(seconds: 15));
        request.headers.set('x-goog-api-key', key);
        request.headers.contentType = ContentType.json;
        request.write(
          jsonEncode(_body(productGroupId, images, userContext: userContext)),
        );
        final response = await request.close().timeout(
          const Duration(seconds: 45),
        );
        final body = await utf8.decoder
            .bind(response)
            .join()
            .timeout(const Duration(seconds: 10));
        if (response.statusCode == HttpStatus.serviceUnavailable &&
            serviceUnavailableRetries <
                ProductVisualFactConfig.maximumServiceUnavailableRetries) {
          serviceUnavailableRetries++;
          _recordMetric(
            images: images.length,
            stopwatch: stopwatch,
            failure: true,
            retries: 1,
          );
          await retryDelay(_retryDelay(serviceUnavailableRetries));
          continue;
        }
        if (response.statusCode != HttpStatus.ok) {
          _recordMetric(
            images: images.length,
            stopwatch: stopwatch,
            failure: true,
            http429: response.statusCode == 429,
          );
          throw ProductAutoFillException(switch (response.statusCode) {
            HttpStatus.notFound =>
              '현재 Google AI 계정에서 $selectedModel 모델을 사용할 수 없습니다. '
                  'Google AI 연결 확인 후 다시 시도해 주세요. (HTTP 404)',
            HttpStatus.serviceUnavailable =>
              'Gemini 시각 팩트 서비스가 일시적으로 혼잡합니다. '
                  '잠시 후 다시 분석해 주세요. (HTTP 503)',
            _ => 'Gemini 시각 팩트 추출 실패 (HTTP ${response.statusCode})',
          });
        }
        final decoded = jsonDecode(body);
        final usage = decoded is Map ? decoded['usageMetadata'] : null;
        final result = _parse(_text(decoded), productGroupId, images.length);
        _recordMetric(
          images: images.length,
          stopwatch: stopwatch,
          success: true,
          inputTokens: usage is Map
              ? (usage['promptTokenCount'] as num?)?.toInt() ?? 0
              : 0,
          outputTokens: usage is Map
              ? (usage['candidatesTokenCount'] as num?)?.toInt() ?? 0
              : 0,
        );
        return result;
      }
    } on ProductAutoFillException {
      rethrow;
    } on TimeoutException {
      _recordMetric(
        images: images.length,
        stopwatch: Stopwatch()..stop(),
        failure: true,
      );
      throw const ProductAutoFillException('Gemini 시각 팩트 추출 시간이 초과되었습니다.');
    } on SocketException {
      _recordMetric(
        images: images.length,
        stopwatch: Stopwatch()..stop(),
        failure: true,
      );
      throw const ProductAutoFillException('인터넷 연결을 확인해 주세요.');
    } on FormatException catch (error) {
      _recordMetric(
        images: images.length,
        stopwatch: Stopwatch()..stop(),
        failure: true,
      );
      throw ProductAutoFillException(_validationFailureMessage(error));
    } finally {
      client.close(force: true);
    }
  }

  static String _validationFailureMessage(FormatException error) {
    return switch (error.message) {
      'candidate' ||
      'parts' ||
      'text' => 'Gemini가 시각 분석 결과를 반환하지 않았습니다. 잠시 후 다시 시도해 주세요.',
      'json missing' => 'Gemini 응답에 분석 JSON이 없습니다. 다시 분석해 주세요.',
      'empty visual facts' =>
        '사진에서 확인 가능한 시각 팩트를 찾지 못했습니다. 대표 사진이나 추가 정보를 확인해 주세요.',
      _ => 'Gemini 시각 팩트 응답 형식이 올바르지 않습니다. 다시 분석해 주세요.',
    };
  }

  void _recordMetric({
    required int images,
    required Stopwatch stopwatch,
    bool success = false,
    bool failure = false,
    bool http429 = false,
    int retries = 0,
    int inputTokens = 0,
    int outputTokens = 0,
  }) {
    stopwatch.stop();
    AiPipelineMetricsRegistry.instance.record(
      AiPipelineMetricEvent(
        provider: 'google',
        model: model,
        stage: AiPipelineStage.visualFacts,
        apiRequests: 1,
        inputImages: images,
        inputTokens: inputTokens,
        outputTokens: outputTokens,
        http429: http429 ? 1 : 0,
        retries: retries,
        successes: success ? 1 : 0,
        failures: failure ? 1 : 0,
        elapsed: stopwatch.elapsed,
      ),
    );
  }

  static Duration _retryDelay(int retryNumber) {
    final base =
        ProductVisualFactConfig.serviceUnavailableRetryBaseDelay.inMilliseconds;
    final maximum = ProductVisualFactConfig
        .maximumServiceUnavailableRetryDelay
        .inMilliseconds;
    final milliseconds = (base * (1 << (retryNumber - 1))).clamp(0, maximum);
    return Duration(milliseconds: milliseconds);
  }

  Map<String, Object?> _body(
    String groupId,
    List<ProductAutoFillImage> images, {
    String userContext = '',
  }) => {
    'contents': [
      {
        'role': 'user',
        'parts': [
          {
            'text':
                '한 중고 상품의 사진에서 객관적으로 보이는 원시 팩트만 추출한다. 의류뿐 아니라 모자와 가방도 식별한다. 추측·정품 판정·가격·카테고리 ID·판매 문구를 만들지 않는다. rawBrand/rawSize에는 실제 OCR 텍스트만, 읽지 못하면 null. gender는 라벨·제품 라인 표기·사용자 추가 정보·사이즈 체계와 전체 형태를 종합해 female/male/unisex/unknown 중 하나로 반환한다. 디자인만으로 단정하지 말고 근거가 부족하면 unknown으로 두며, 실제 사용한 짧은 근거만 genderEvidence에 넣는다. 여성복 시각 형태가 명확할 때만 femaleShapeSignals에 cropped_length, waist_darts, female_button_orientation 중 해당 값을 넣고, 불명확하면 빈 배열로 둔다. defects에는 사진으로 확인되는 하자·오염만 넣고 없으면 빈 배열. 사용자 추가 정보는 사진 해석의 우선 보조 근거로 사용하되 사진과 충돌하면 features에 충돌 사실을 기록한다. 추가 정보=${userContext.trim().isEmpty ? '없음' : userContext.trim()}. productGroupId=$groupId.',
          },
          for (final image in images) ...[
            {'text': image.id},
            {
              'inlineData': {
                'mimeType': 'image/jpeg',
                'data': base64Encode(image.jpegBytes),
              },
            },
          ],
        ],
      },
    ],
    'generationConfig': {
      'temperature': 0,
      'responseMimeType': 'application/json',
      'responseSchema': {
        'type': 'OBJECT',
        'properties': {
          'productGroupId': {'type': 'STRING'},
          'rawBrand': {'type': 'STRING', 'nullable': true},
          'rawSize': {'type': 'STRING', 'nullable': true},
          'productType': {'type': 'STRING', 'nullable': true},
          'gender': {
            'type': 'STRING',
            'enum': ['female', 'male', 'unisex', 'unknown'],
          },
          'genderEvidence': {
            'type': 'ARRAY',
            'items': {'type': 'STRING'},
          },
          'femaleShapeSignals': {
            'type': 'ARRAY',
            'items': {
              'type': 'STRING',
              'enum': [
                'cropped_length',
                'waist_darts',
                'female_button_orientation',
              ],
            },
          },
          'primaryColor': {'type': 'STRING', 'nullable': true},
          'pattern': {'type': 'STRING', 'nullable': true},
          'material': {'type': 'STRING', 'nullable': true},
          'features': {
            'type': 'ARRAY',
            'items': {'type': 'STRING'},
          },
          'defects': {
            'type': 'ARRAY',
            'items': {'type': 'STRING'},
          },
          'photoRoles': {
            'type': 'ARRAY',
            'items': {'type': 'STRING'},
          },
          'confidences': {
            'type': 'OBJECT',
            'properties': {
              'brand': {'type': 'NUMBER'},
              'size': {'type': 'NUMBER'},
              'productType': {'type': 'NUMBER'},
              'gender': {'type': 'NUMBER'},
              'color': {'type': 'NUMBER'},
              'material': {'type': 'NUMBER'},
              'defects': {'type': 'NUMBER'},
            },
            'required': [
              'brand',
              'size',
              'productType',
              'gender',
              'color',
              'material',
              'defects',
            ],
          },
        },
        'required': [
          'productGroupId',
          'rawBrand',
          'rawSize',
          'productType',
          'gender',
          'genderEvidence',
          'femaleShapeSignals',
          'primaryColor',
          'pattern',
          'material',
          'features',
          'defects',
          'photoRoles',
          'confidences',
        ],
      },
    },
  };

  static ProductVisualFacts _parse(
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
      if (value is num && value.toDouble().isFinite) {
        final raw = value.toDouble();
        confidences[key] = (raw > 1 && raw <= 100 ? raw / 100 : raw).clamp(
          0,
          1,
        );
      } else {
        confidences[key] = 0;
      }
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
      confidences: Map.unmodifiable(confidences),
    );
    if (!_hasUsableFact(result)) {
      throw const FormatException('empty visual facts');
    }
    return result;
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

  static String _text(dynamic response) {
    if (response is! Map) throw const FormatException('response');
    final candidates = response['candidates'];
    if (candidates is! List || candidates.isEmpty || candidates.first is! Map)
      throw const FormatException('candidate');
    final content = (candidates.first as Map)['content'];
    final parts = content is Map ? content['parts'] : null;
    if (parts is! List) throw const FormatException('parts');
    final text = parts
        .whereType<Map>()
        .map((part) => part['text'])
        .whereType<String>()
        .join();
    if (text.trim().isNotEmpty) return text;
    throw const FormatException('text');
  }
}
