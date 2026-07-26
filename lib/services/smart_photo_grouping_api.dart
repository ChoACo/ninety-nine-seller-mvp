import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../config/smart_grouping_config.dart';
import '../models/smart_grouping.dart';
import '../prompts/smart_boundary_prompt.dart';
import 'openai_credential_store.dart';
import 'smart_grouping_response_validator.dart';

abstract interface class SmartPhotoGroupingApi {
  Future<SmartApiResult> classify(
    SmartGroupingRequest request, {
    required String apiKey,
  });
}

final class OpenAiSmartPhotoGroupingApi implements SmartPhotoGroupingApi {
  OpenAiSmartPhotoGroupingApi({
    Uri? endpoint,
    this.allowInsecureLoopbackForTests = false,
    this.validator = const SmartGroupingResponseValidator(),
  }) : endpoint = endpoint ?? Uri.parse('https://api.openai.com/v1/responses');

  final Uri endpoint;
  final bool allowInsecureLoopbackForTests;
  final SmartGroupingResponseValidator validator;

  @override
  Future<SmartApiResult> classify(
    SmartGroupingRequest request, {
    required String apiKey,
  }) async {
    _validateEndpoint();
    final key = validateOpenAiApiKey(apiKey);
    final body = _buildBody(request);
    final client = HttpClient()..userAgent = 'NinetyNineSeller/smart-grouping';
    try {
      final httpRequest = await client
          .postUrl(endpoint)
          .timeout(const Duration(seconds: 20));
      httpRequest.headers.set(HttpHeaders.authorizationHeader, 'Bearer $key');
      httpRequest.headers.contentType = ContentType.json;
      httpRequest.write(jsonEncode(body));
      final response = await httpRequest.close().timeout(
        const Duration(seconds: 45),
      );
      final responseBody = await utf8.decoder
          .bind(response)
          .join()
          .timeout(const Duration(seconds: 10));
      if (response.statusCode != HttpStatus.ok) {
        throw SmartGroupingApiException(
          'OpenAI 사진 판정에 실패했습니다. (HTTP ${response.statusCode})',
        );
      }
      final decoded = jsonDecode(responseBody);
      if (decoded is! Map) {
        throw const SmartGroupingApiException('OpenAI 응답 형식이 올바르지 않습니다.');
      }
      final outputText = _outputText(decoded);
      final usage = decoded['usage'];
      return validator.validateJson(
        outputText,
        expectedBoundaryIds: request.boundaries
            .map((boundary) => boundary.boundaryId)
            .toSet(),
        inputTokens: usage is Map
            ? (usage['input_tokens'] as num?)?.toInt() ?? 0
            : 0,
        outputTokens: usage is Map
            ? (usage['output_tokens'] as num?)?.toInt() ?? 0
            : 0,
      );
    } on SmartGroupingApiException {
      rethrow;
    } on TimeoutException {
      throw const SmartGroupingApiException('OpenAI 사진 판정 시간이 초과되었습니다.');
    } on SocketException {
      throw const SmartGroupingApiException('OpenAI 서버에 연결할 수 없습니다.');
    } on FormatException {
      throw const SmartGroupingApiException('OpenAI 사진 판정 응답을 검증하지 못했습니다.');
    } finally {
      client.close(force: true);
    }
  }

  Map<String, Object?> _buildBody(SmartGroupingRequest request) {
    final content = <Map<String, Object?>>[
      {
        'type': 'input_text',
        'text':
            '$smartBoundarySystemPrompt\n\n'
            '${buildSmartBoundaryInput(request.boundaries)}',
      },
      for (final image in request.images) ...[
        {'type': 'input_text', 'text': 'Reference ${image.id}'},
        {
          'type': 'input_image',
          'image_url':
              'data:image/jpeg;base64,${base64Encode(image.jpegBytes)}',
          'detail': SmartGroupingConfig.imageDetail,
        },
      ],
    ];
    return {
      'model': request.model,
      'store': false,
      'reasoning': {'effort': 'minimal'},
      'max_output_tokens': 500,
      'input': [
        {'role': 'user', 'content': content},
      ],
      'text': {
        'format': {
          'type': 'json_schema',
          'name': 'product_photo_boundary_decisions',
          'strict': true,
          'schema': {
            'type': 'object',
            'additionalProperties': false,
            'properties': {
              'schemaVersion': {'type': 'integer', 'const': 1},
              'boundaries': {
                'type': 'array',
                'items': {
                  'type': 'object',
                  'additionalProperties': false,
                  'properties': {
                    'boundaryId': {'type': 'string'},
                    'decision': {
                      'type': 'string',
                      'enum': ['same_product', 'new_product', 'uncertain'],
                    },
                    'confidence': {
                      'type': 'number',
                      'minimum': 0,
                      'maximum': 1,
                    },
                    'reasonCode': {
                      'type': 'string',
                      'enum': [
                        'SAME_GARMENT_DIFFERENT_VIEW',
                        'SAME_GARMENT_TAG_OR_LABEL',
                        'SAME_GARMENT_DEFECT_PHOTO',
                        'NEW_OVERVIEW_DIFFERENT_GARMENT',
                        'VISUAL_FEATURE_CHANGE',
                        'INSUFFICIENT_VISUAL_EVIDENCE',
                      ],
                    },
                  },
                  'required': [
                    'boundaryId',
                    'decision',
                    'confidence',
                    'reasonCode',
                  ],
                },
              },
            },
            'required': ['schemaVersion', 'boundaries'],
          },
        },
      },
    };
  }

  static String _outputText(Map<dynamic, dynamic> response) {
    final output = response['output'];
    if (output is! List) {
      throw const FormatException('output is missing');
    }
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
    throw const FormatException('output_text is missing');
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
      throw const SmartGroupingApiException('OpenAI 요청 주소가 올바르지 않습니다.');
    }
  }
}

final class SmartGroupingApiException implements Exception {
  const SmartGroupingApiException(this.message);
  final String message;

  @override
  String toString() => message;
}
