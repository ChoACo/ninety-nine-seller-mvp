import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'openai_credential_store.dart';

final class ProductPhotoRoleSelectionRequest {
  const ProductPhotoRoleSelectionRequest({
    required this.productGroupId,
    required this.model,
    required this.contactSheetJpegBytes,
    required this.photoIds,
  });

  final String productGroupId;
  final String model;
  final Uint8List contactSheetJpegBytes;
  final List<String> photoIds;
}

final class ProductPhotoRoleSelection {
  const ProductPhotoRoleSelection({
    required this.overallPhotoId,
    required this.brandPhotoId,
    required this.sizePhotoId,
  });

  final String? overallPhotoId;
  final String? brandPhotoId;
  final String? sizePhotoId;
}

final class ProductAutoFillRecoveryImage {
  const ProductAutoFillRecoveryImage({
    required this.id,
    required this.jpegBytes,
  });

  final String id;
  final Uint8List jpegBytes;
}

final class ProductAutoFillRecoveryRequest {
  const ProductAutoFillRecoveryRequest({
    required this.productGroupId,
    required this.model,
    required this.images,
    required this.recoverBrand,
    required this.recoverSize,
    required this.userContext,
  });

  final String productGroupId;
  final String model;
  final List<ProductAutoFillRecoveryImage> images;
  final bool recoverBrand;
  final bool recoverSize;
  final String userContext;
}

final class ProductAutoFillRecoveryResult {
  const ProductAutoFillRecoveryResult({
    required this.productGroupId,
    required this.brand,
    required this.rawBrand,
    required this.normalizedSize,
    required this.rawSize,
    required this.fieldConfidences,
  });

  final String productGroupId;
  final String? brand;
  final String? rawBrand;
  final String? normalizedSize;
  final String? rawSize;
  final Map<String, double> fieldConfidences;
}

abstract interface class ProductAutoFillAdvancedApi {
  Future<ProductPhotoRoleSelection> selectPhotoRoles(
    ProductPhotoRoleSelectionRequest request, {
    required String apiKey,
  });

  Future<ProductAutoFillRecoveryResult> recoverMissingFields(
    ProductAutoFillRecoveryRequest request, {
    required String apiKey,
  });
}

final class OpenAiProductAutoFillAdvancedApi
    implements ProductAutoFillAdvancedApi {
  OpenAiProductAutoFillAdvancedApi({
    Uri? endpoint,
    this.allowInsecureLoopbackForTests = false,
  }) : endpoint = endpoint ?? Uri.parse('https://api.openai.com/v1/responses');

  final Uri endpoint;
  final bool allowInsecureLoopbackForTests;

  @override
  Future<ProductPhotoRoleSelection> selectPhotoRoles(
    ProductPhotoRoleSelectionRequest request, {
    required String apiKey,
  }) async {
    if (request.photoIds.isEmpty ||
        request.photoIds.length > 12 ||
        request.photoIds.toSet().length != request.photoIds.length) {
      throw const FormatException('invalid photo role selection input');
    }
    final decoded = await _post(
      _selectionBody(request),
      apiKey: apiKey,
      operation: '상품 사진 역할 선택',
    );
    final source = _decodeOutput(decoded);
    final allowedIds = request.photoIds.toSet();
    String? selected(Object? value) {
      if (value == null) return null;
      final id = value.toString().trim();
      return allowedIds.contains(id) ? id : null;
    }

    return ProductPhotoRoleSelection(
      overallPhotoId: selected(source['overallPhotoId']),
      brandPhotoId: selected(source['brandPhotoId']),
      sizePhotoId: selected(source['sizePhotoId']),
    );
  }

  @override
  Future<ProductAutoFillRecoveryResult> recoverMissingFields(
    ProductAutoFillRecoveryRequest request, {
    required String apiKey,
  }) async {
    if ((!request.recoverBrand && !request.recoverSize) ||
        request.images.isEmpty ||
        request.images.length > 3) {
      throw const FormatException('invalid recovery input');
    }
    final decoded = await _post(
      _recoveryBody(request),
      apiKey: apiKey,
      operation: '상품 라벨 재분석',
    );
    final source = _decodeOutput(decoded);
    if (source['productGroupId']?.toString() != request.productGroupId) {
      throw const FormatException('recovery product group mismatch');
    }
    final rawConfidences = source['fieldConfidences'];
    if (rawConfidences is! Map) {
      throw const FormatException('invalid recovery confidences');
    }
    final confidences = <String, double>{};
    for (final key in const <String>['brand', 'rawSize', 'normalizedSize']) {
      final value = rawConfidences[key];
      if (value is! num ||
          !value.toDouble().isFinite ||
          value < 0 ||
          value > 1) {
        throw const FormatException('invalid recovery confidence');
      }
      confidences[key] = value.toDouble();
    }
    return ProductAutoFillRecoveryResult(
      productGroupId: request.productGroupId,
      brand: _nullableText(source['brand'], maximumLength: 40),
      rawBrand: _nullableText(source['rawBrand'], maximumLength: 40),
      normalizedSize: _nullableText(
        source['normalizedSize'],
        maximumLength: 20,
      ),
      rawSize: _nullableText(source['rawSize'], maximumLength: 20),
      fieldConfidences: Map<String, double>.unmodifiable(confidences),
    );
  }

  Future<Map<dynamic, dynamic>> _post(
    Map<String, Object?> body, {
    required String apiKey,
    required String operation,
  }) async {
    _validateEndpoint();
    final key = validateOpenAiApiKey(apiKey);
    final client = HttpClient()..userAgent = 'BandSeller/product-evidence-v1';
    try {
      final request = await client
          .postUrl(endpoint)
          .timeout(const Duration(seconds: 15));
      request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $key');
      request.headers.contentType = ContentType.json;
      request.write(jsonEncode(body));
      final response = await request.close().timeout(
        const Duration(seconds: 45),
      );
      final responseBody = await utf8.decoder
          .bind(response)
          .join()
          .timeout(const Duration(seconds: 10));
      if (response.statusCode != HttpStatus.ok) {
        throw StateError('$operation 실패 (HTTP ${response.statusCode})');
      }
      final decoded = jsonDecode(responseBody);
      if (decoded is! Map) throw const FormatException('invalid response');
      return decoded;
    } finally {
      client.close(force: true);
    }
  }

  Map<String, Object?> _selectionBody(
    ProductPhotoRoleSelectionRequest request,
  ) {
    return <String, Object?>{
      'model': request.model,
      'store': false,
      'reasoning': {'effort': 'minimal'},
      'max_output_tokens': 120,
      'input': [
        {
          'role': 'developer',
          'content': [
            {
              'type': 'input_text',
              'text':
                  '한 상품의 사진 연락판에서 분석 근거가 가장 좋은 사진 ID만 고른다. '
                  '상품명이나 브랜드를 추측하지 않는다. overallPhotoId는 전체 의류 '
                  '형태가 가장 선명한 사진, brandPhotoId는 브랜드 글자나 로고가 '
                  '가장 크게 보이는 사진, sizePhotoId는 표기 사이즈가 가장 잘 '
                  '보이는 사진이다. 근거 사진이 없으면 null로 반환한다. 같은 사진이 '
                  '브랜드와 사이즈 역할을 함께 가져도 된다. 연락판에 표시되고 허용된 '
                  '사진 ID만 반환한다.',
            },
          ],
        },
        {
          'role': 'user',
          'content': [
            {
              'type': 'input_text',
              'text':
                  '상품 그룹 ${request.productGroupId}. 허용 사진 ID: '
                  '${request.photoIds.join(', ')}',
            },
            {
              'type': 'input_image',
              'image_url':
                  'data:image/jpeg;base64,${base64Encode(request.contactSheetJpegBytes)}',
              'detail': 'high',
            },
          ],
        },
      ],
      'text': {
        'format': {
          'type': 'json_schema',
          'name': 'product_photo_role_selection',
          'strict': true,
          'schema': {
            'type': 'object',
            'additionalProperties': false,
            'properties': {
              'overallPhotoId': {
                'type': ['string', 'null'],
              },
              'brandPhotoId': {
                'type': ['string', 'null'],
              },
              'sizePhotoId': {
                'type': ['string', 'null'],
              },
            },
            'required': ['overallPhotoId', 'brandPhotoId', 'sizePhotoId'],
          },
        },
      },
    };
  }

  Map<String, Object?> _recoveryBody(ProductAutoFillRecoveryRequest request) {
    return <String, Object?>{
      'model': request.model,
      'store': false,
      'reasoning': {'effort': 'minimal'},
      'max_output_tokens': 180,
      'input': [
        {
          'role': 'developer',
          'content': [
            {
              'type': 'input_text',
              'text':
                  '한국 빈티지·중고 의류 한 상품의 누락된 라벨 필드만 재확인한다. '
                  'rawBrand와 rawSize는 사진에서 실제로 읽은 원문만 반환한다. '
                  'brand는 통용 표준명이 확실하면 정규화하고, 처음 보는 브랜드라도 '
                  '라벨 원문이 선명하면 그 원문을 그대로 유지한다. normalizedSize는 '
                  'rawSize를 판매용 표기로 정리한 값이며 근거가 없으면 null이다. '
                  '요청하지 않은 필드는 null과 신뢰도 0으로 반환한다. 추측하거나 '
                  '유명 브랜드에 억지로 맞추지 않는다.',
            },
          ],
        },
        {
          'role': 'user',
          'content': [
            {
              'type': 'input_text',
              'text':
                  '상품 그룹 ${request.productGroupId}. 브랜드 재확인='
                  '${request.recoverBrand}, 사이즈 재확인=${request.recoverSize}. '
                  '추가 정보=${request.userContext.trim().isEmpty ? '없음' : request.userContext.trim()}.',
            },
            for (final image in request.images) ...[
              {'type': 'input_text', 'text': image.id},
              {
                'type': 'input_image',
                'image_url':
                    'data:image/jpeg;base64,${base64Encode(image.jpegBytes)}',
                'detail': 'high',
              },
            ],
          ],
        },
      ],
      'text': {
        'format': {
          'type': 'json_schema',
          'name': 'product_label_recovery',
          'strict': true,
          'schema': {
            'type': 'object',
            'additionalProperties': false,
            'properties': {
              'productGroupId': {'type': 'string'},
              'brand': {
                'type': ['string', 'null'],
              },
              'rawBrand': {
                'type': ['string', 'null'],
              },
              'normalizedSize': {
                'type': ['string', 'null'],
              },
              'rawSize': {
                'type': ['string', 'null'],
              },
              'fieldConfidences': {
                'type': 'object',
                'additionalProperties': false,
                'properties': {
                  'brand': {'type': 'number', 'minimum': 0, 'maximum': 1},
                  'rawSize': {'type': 'number', 'minimum': 0, 'maximum': 1},
                  'normalizedSize': {
                    'type': 'number',
                    'minimum': 0,
                    'maximum': 1,
                  },
                },
                'required': ['brand', 'rawSize', 'normalizedSize'],
              },
            },
            'required': [
              'productGroupId',
              'brand',
              'rawBrand',
              'normalizedSize',
              'rawSize',
              'fieldConfidences',
            ],
          },
        },
      },
    };
  }

  static Map<dynamic, dynamic> _decodeOutput(Map<dynamic, dynamic> response) {
    final output = response['output'];
    if (output is! List) throw const FormatException('output missing');
    for (final item in output) {
      if (item is! Map || item['type'] != 'message') continue;
      final content = item['content'];
      if (content is! List) continue;
      for (final part in content) {
        if (part is Map &&
            part['type'] == 'output_text' &&
            part['text'] is String) {
          final decoded = jsonDecode(part['text'] as String);
          if (decoded is Map) return decoded;
        }
      }
    }
    throw const FormatException('output_text missing');
  }

  static String? _nullableText(Object? value, {required int maximumLength}) {
    if (value == null) return null;
    final text = value.toString().replaceAll(RegExp(r'\s+'), ' ').trim();
    if (text.isEmpty) return null;
    if (text.length > maximumLength) {
      throw const FormatException('text too long');
    }
    return text;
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
      throw StateError('상품 근거 분석 요청 주소가 올바르지 않습니다.');
    }
  }
}
