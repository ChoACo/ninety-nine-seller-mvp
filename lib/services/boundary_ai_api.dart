// ignore_for_file: curly_braces_in_flow_control_structures

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../config/hybrid_boundary_config.dart';
import '../config/ai_model_policy.dart';
import '../models/hybrid_boundary.dart';
import 'openai_credential_store.dart';

abstract interface class BoundaryAiApi {
  Future<BoundaryAiResponse> classify(
    BoundaryAiRequest request, {
    required String apiKey,
  });
}

final class OpenAiBoundaryApi implements BoundaryAiApi {
  OpenAiBoundaryApi({Uri? endpoint, this.allowInsecureLoopbackForTests = false})
    : endpoint = endpoint ?? Uri.parse('https://api.openai.com/v1/responses');

  final Uri endpoint;
  final bool allowInsecureLoopbackForTests;

  @override
  Future<BoundaryAiResponse> classify(
    BoundaryAiRequest request, {
    required String apiKey,
  }) async {
    _validateEndpoint();
    final key = validateOpenAiApiKey(apiKey);
    final client = HttpClient()..userAgent = 'NinetyNineSeller/boundary-v2';
    try {
      final httpRequest = await client
          .postUrl(endpoint)
          .timeout(const Duration(seconds: 15));
      httpRequest.headers.set(HttpHeaders.authorizationHeader, 'Bearer $key');
      httpRequest.headers.contentType = ContentType.json;
      httpRequest.write(jsonEncode(_body(request)));
      final response = await httpRequest.close().timeout(
        const Duration(seconds: 30),
      );
      final responseBody = await utf8.decoder
          .bind(response)
          .join()
          .timeout(const Duration(seconds: 10));
      if (response.statusCode != HttpStatus.ok) {
        throw BoundaryAiException('AI 경계 판정 실패 (HTTP ${response.statusCode})');
      }
      final decoded = jsonDecode(responseBody);
      if (decoded is! Map) {
        throw const BoundaryAiException('AI 응답 형식이 올바르지 않습니다.');
      }
      final result = _parseOutput(_outputText(decoded), request.boundaryId);
      final usage = decoded['usage'];
      return BoundaryAiResponse(
        decision: result,
        inputTokens: usage is Map
            ? (usage['input_tokens'] as num?)?.toInt() ?? 0
            : 0,
        outputTokens: usage is Map
            ? (usage['output_tokens'] as num?)?.toInt() ?? 0
            : 0,
      );
    } on BoundaryAiException {
      rethrow;
    } on TimeoutException {
      throw const BoundaryAiException('AI 경계 판정 시간이 초과되었습니다.');
    } on SocketException {
      throw const BoundaryAiException('인터넷 연결 없이 로컬 결과를 유지합니다.');
    } on FormatException {
      throw const BoundaryAiException('AI 경계 응답을 검증하지 못했습니다.');
    } finally {
      client.close(force: true);
    }
  }

  Map<String, Object?> _body(BoundaryAiRequest request) {
    final content = <Map<String, Object?>>[
      {
        'type': 'input_text',
        'text':
            'Decide whether the photos across one product boundary show the '
            'same garment or a new garment. Return only the schema result. '
            'If evidence is weak, choose uncertain. Boundary: '
            '${request.boundaryId}. Local: '
            '${request.localDecision.storageName}.',
      },
      for (final image in request.images) ...[
        {'type': 'input_text', 'text': image.id},
        {
          'type': 'input_image',
          'image_url':
              'data:image/jpeg;base64,${base64Encode(image.jpegBytes)}',
          'detail': HybridBoundaryConfig.imageDetail,
        },
      ],
    ];
    return <String, Object?>{
      'model': request.model,
      'store': false,
      'max_output_tokens': HybridBoundaryConfig.maximumOutputTokens,
      'input': [
        {'role': 'user', 'content': content},
      ],
      'text': {
        'format': {
          'type': 'json_schema',
          'name': 'photo_boundary_decision',
          'strict': true,
          'schema': {
            'type': 'object',
            'additionalProperties': false,
            'properties': {
              'boundaryId': {'type': 'string'},
              'decision': {
                'type': 'string',
                'enum': ['same_product', 'new_product', 'uncertain'],
              },
              'confidence': {'type': 'number', 'minimum': 0, 'maximum': 1},
              'reasonCode': {
                'type': 'string',
                'enum': [
                  'visual_similarity',
                  'new_front_view',
                  'label_to_front',
                  'insufficient_evidence',
                ],
              },
            },
            'required': ['boundaryId', 'decision', 'confidence', 'reasonCode'],
          },
        },
      },
    };
  }

  static BoundaryAiDecision _parseOutput(
    String value,
    String expectedBoundaryId,
  ) {
    final decoded = jsonDecode(value);
    if (decoded is! Map) throw const FormatException('not an object');
    final boundaryId = decoded['boundaryId']?.toString() ?? '';
    final confidence = decoded['confidence'];
    if (boundaryId != expectedBoundaryId ||
        confidence is! num ||
        !confidence.toDouble().isFinite ||
        confidence < 0 ||
        confidence > 1) {
      throw const FormatException('invalid boundary response');
    }
    return BoundaryAiDecision(
      boundaryId: boundaryId,
      decision: ProductBoundaryDecisionStorage.parse(
        decoded['decision']?.toString() ?? '',
      ),
      confidence: confidence.toDouble(),
      reasonCode: BoundaryReasonCodeStorage.parse(
        decoded['reasonCode']?.toString() ?? '',
      ),
    );
  }

  static String _outputText(Map<dynamic, dynamic> response) {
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
          return part['text'] as String;
        }
      }
    }
    throw const FormatException('output_text missing');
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
      throw const BoundaryAiException('AI 요청 주소가 올바르지 않습니다.');
    }
  }
}

/// Gemini-only visual boundary judge. The local grouping and JSONL learning
/// history remain upstream of this class; this class only replaces the remote
/// visual call for the 2–4 ambiguous photos.
final class GeminiBoundaryApi implements BoundaryAiApi {
  GeminiBoundaryApi({Uri? endpoint, this.allowInsecureLoopbackForTests = false})
    : endpoint =
          endpoint ??
          Uri.parse('https://generativelanguage.googleapis.com/v1beta/models');

  final Uri endpoint;
  final bool allowInsecureLoopbackForTests;

  @override
  Future<BoundaryAiResponse> classify(
    BoundaryAiRequest request, {
    required String apiKey,
  }) async {
    final key = validateGoogleAiApiKey(apiKey);
    final model = AiModelPolicy.validateProviderModel(
      request.model,
      AiProvider.google,
    );
    if (request.images.length < 2 ||
        request.images.length > HybridBoundaryConfig.maximumImagesPerBoundary) {
      throw const BoundaryAiException('AI 경계 판정 사진 수가 올바르지 않습니다.');
    }
    final base = endpoint.toString().replaceAll(RegExp(r'/$'), '');
    final uri = Uri.parse('$base/$model:generateContent');
    final loopback =
        allowInsecureLoopbackForTests &&
        uri.scheme == 'http' &&
        (uri.host == 'localhost' || uri.host == '127.0.0.1');
    if (!loopback &&
        (uri.scheme != 'https' ||
            uri.host != 'generativelanguage.googleapis.com')) {
      throw const BoundaryAiException('Gemini 경계 판정 주소가 올바르지 않습니다.');
    }
    final client = HttpClient()
      ..userAgent = 'NinetyNineSeller/gemini-boundary-v1';
    try {
      final http = await client
          .postUrl(uri)
          .timeout(const Duration(seconds: 15));
      http.headers.set('x-goog-api-key', key);
      http.headers.contentType = ContentType.json;
      http.write(jsonEncode(_body(request)));
      final response = await http.close().timeout(const Duration(seconds: 35));
      final text = await utf8.decoder
          .bind(response)
          .join()
          .timeout(const Duration(seconds: 10));
      if (response.statusCode != HttpStatus.ok)
        throw BoundaryAiException(
          'Gemini 경계 판정 실패 (HTTP ${response.statusCode})',
        );
      final decoded = jsonDecode(text);
      if (decoded is! Map) throw const FormatException('not object');
      return BoundaryAiResponse(
        decision: _parseGeminiOutput(_geminiText(decoded), request),
        inputTokens:
            ((decoded['usageMetadata'] as Map?)?['promptTokenCount'] as num?)
                ?.toInt() ??
            0,
        outputTokens:
            ((decoded['usageMetadata'] as Map?)?['candidatesTokenCount']
                    as num?)
                ?.toInt() ??
            0,
      );
    } on BoundaryAiException {
      rethrow;
    } on TimeoutException {
      throw const BoundaryAiException('Gemini 경계 판정 시간이 초과되었습니다.');
    } on SocketException {
      throw const BoundaryAiException('인터넷 연결 없이 로컬 결과를 유지합니다.');
    } on FormatException {
      throw const BoundaryAiException('Gemini 경계 응답을 검증하지 못했습니다.');
    } finally {
      client.close(force: true);
    }
  }

  Map<String, Object?> _body(BoundaryAiRequest request) => <String, Object?>{
    'contents': [
      {
        'role': 'user',
        'parts': [
          {
            'text':
                '사진 순서와 로컬 학습 결과를 근거로 경계 전후가 같은 상품인지 판정한다. 학습 기록·로컬 판단을 무시하지 말고, 불확실하면 confidence를 낮춘다. Return JSON only. boundary_index=${request.boundaryIndex}; local=${request.localDecision.storageName}.',
          },
          for (final image in request.images) ...[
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
      'responseMimeType': 'application/json',
      'responseSchema': {
        'type': 'OBJECT',
        'properties': {
          'is_same_product': {'type': 'BOOLEAN'},
          'confidence': {'type': 'NUMBER'},
          'boundary_index': {'type': 'INTEGER'},
          'reason': {'type': 'STRING'},
        },
        'required': [
          'is_same_product',
          'confidence',
          'boundary_index',
          'reason',
        ],
      },
    },
  };

  static BoundaryAiDecision _parseGeminiOutput(
    String text,
    BoundaryAiRequest request,
  ) {
    final value = jsonDecode(text);
    if (value is! Map ||
        value['is_same_product'] is! bool ||
        value['confidence'] is! num ||
        value['boundary_index'] is! num ||
        value['boundary_index']!.toInt() != request.boundaryIndex)
      throw const FormatException('invalid schema');
    final confidence = (value['confidence'] as num).toDouble();
    if (!confidence.isFinite || confidence < 0 || confidence > 1)
      throw const FormatException('invalid confidence');
    final reason = value['reason']?.toString().toLowerCase() ?? '';
    return BoundaryAiDecision(
      boundaryId: request.boundaryId,
      decision: value['is_same_product']! as bool
          ? ProductBoundaryDecision.sameProduct
          : ProductBoundaryDecision.newProduct,
      confidence: confidence,
      reasonCode: reason.contains('label')
          ? BoundaryReasonCode.labelToFront
          : reason.contains('front') || reason.contains('new')
          ? BoundaryReasonCode.newFrontView
          : reason.contains('uncertain') || reason.contains('insufficient')
          ? BoundaryReasonCode.insufficientEvidence
          : BoundaryReasonCode.visualSimilarity,
    );
  }

  static String _geminiText(Map value) {
    final candidates = value['candidates'];
    if (candidates is! List || candidates.isEmpty)
      throw const FormatException('candidate missing');
    final parts = (candidates.first as Map?)?['content'] is Map
        ? ((candidates.first as Map)['content'] as Map)['parts']
        : null;
    if (parts is! List) throw const FormatException('parts missing');
    for (final part in parts) {
      if (part is Map && part['text'] is String) return part['text'] as String;
    }
    throw const FormatException('text missing');
  }
}

final class BoundaryAiException implements Exception {
  const BoundaryAiException(this.message);
  final String message;

  @override
  String toString() => message;
}
