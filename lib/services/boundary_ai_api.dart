import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../config/hybrid_boundary_config.dart';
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

final class BoundaryAiException implements Exception {
  const BoundaryAiException(this.message);
  final String message;

  @override
  String toString() => message;
}
