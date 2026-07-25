import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'seller_ai_gateway.dart';

/// Internal-only OpenAI client used by the Windows desktop build.
///
/// The key is injected only while the signed installer is built. It is not
/// written to source control, local SQLite, logs, or an external gateway. Like
/// any secret compiled into a desktop application, it can be extracted by a
/// determined recipient; this is an explicitly accepted trade-off for the
/// small, private deployment.
const directOpenAiKey = String.fromEnvironment('NINETY_NINE_OPENAI_KEY');
const directRecognitionModel = String.fromEnvironment(
  'NINETY_NINE_RECOGNITION_MODEL',
  defaultValue: 'gpt-5.6-sol',
);
const directMarketModel = String.fromEnvironment(
  'NINETY_NINE_MARKET_MODEL',
  defaultValue: 'gpt-5.6-sol',
);
const directRecognitionReviewModel = String.fromEnvironment(
  'NINETY_NINE_RECOGNITION_REVIEW_MODEL',
);

const _recognitionPromptVersion = 'recognition-evidence-2026-07-22-v1';
const _recognitionReviewPromptVersion =
    'recognition-evidence-review-2026-07-22-v1';
const _marketPromptVersion = 'market-observation-2026-07-22-v1';
const _directConfigVersion = 'direct-openai-v1';
const _openAiResponsesUri = 'https://api.openai.com/v1/responses';

/// Keeps the existing durable local-workflow contracts while replacing the
/// former intermediary transport with direct, signed-build OpenAI calls.
final class DirectOpenAiClient
    implements SellerAnalysisGateway, SellerMarketGateway {
  DirectOpenAiClient({
    required String apiKey,
    Uri? responsesUri,
    this.recognitionModel = directRecognitionModel,
    this.marketModel = directMarketModel,
    String? recognitionReviewModel,
    this.requestTimeout = const Duration(seconds: 135),
    bool allowInsecureLoopbackForTesting = false,
  }) : _apiKey = _requireApiKey(apiKey),
       recognitionReviewModel =
           recognitionReviewModel == null ||
               recognitionReviewModel.trim().isEmpty
           ? recognitionModel.trim()
           : recognitionReviewModel.trim(),
       _responsesUri = _validateResponsesUri(
         responsesUri ?? Uri.parse(_openAiResponsesUri),
         allowInsecureLoopbackForTesting: allowInsecureLoopbackForTesting,
       ) {
    if (recognitionModel.trim().isEmpty ||
        marketModel.trim().isEmpty ||
        this.recognitionReviewModel.isEmpty) {
      throw ArgumentError('인식, 재확인, 시세 모델을 모두 설정해야 합니다.');
    }
  }

  factory DirectOpenAiClient.fromEnvironment() {
    if (directOpenAiKey.trim().isEmpty) {
      throw const SellerAiGatewayException(
        statusCode: 503,
        code: 'openai_key_not_configured',
        messageKo: '이 설치 파일에 OpenAI 분석 키가 설정되지 않았습니다.',
        retryable: false,
      );
    }
    return DirectOpenAiClient(
      apiKey: directOpenAiKey,
      recognitionReviewModel: directRecognitionReviewModel,
    );
  }

  final String _apiKey;
  final Uri _responsesUri;
  final String recognitionModel;
  final String marketModel;
  final String recognitionReviewModel;
  final Duration requestTimeout;
  final Map<String, _DirectAnalysisSession> _sessions = {};
  var _nextSession = 0;
  var _nextJob = 0;

  @override
  Future<Map<String, Object?>> createAnalysisSession({
    required String workItemId,
    required int photoCount,
  }) async {
    if (workItemId.trim().isEmpty || photoCount < 1 || photoCount > 8) {
      throw ArgumentError('분석 사진은 1~8장이어야 합니다.');
    }
    final id = 'direct-session-${++_nextSession}';
    _sessions[id] = _DirectAnalysisSession(photoCount: photoCount);
    return <String, Object?>{'sessionId': id};
  }

  @override
  Future<Map<String, Object?>> uploadAnalysisImage({
    required String sessionId,
    required int slot,
    required File file,
  }) async {
    final session = _session(sessionId);
    if (slot < 0 || slot >= session.photoCount) {
      throw ArgumentError.value(slot, 'slot', '사진 순서가 올바르지 않습니다.');
    }
    final length = await file.length();
    if (length < 1 || length > 614400) {
      throw ArgumentError.value(length, 'file', 'AI용 사진은 1~600KiB여야 합니다.');
    }
    if (!await file.exists()) {
      throw FileSystemException('AI용 사진을 찾을 수 없습니다.', file.path);
    }
    session.files[slot] = file;
    return <String, Object?>{'uploaded': true, 'slot': slot};
  }

  @override
  Future<Map<String, Object?>> runAnalysis({
    required String sessionId,
    required String idempotencyKey,
    bool confirmRetry = false,
  }) async {
    final session = _session(sessionId);
    if (session.files.length != session.photoCount) {
      throw const SellerAiGatewayException(
        statusCode: 400,
        code: 'analysis_photos_incomplete',
        messageKo: '분석용 사진 준비가 끝나지 않았습니다.',
        retryable: true,
      );
    }
    final images = <Map<String, Object?>>[];
    for (var slot = 0; slot < session.photoCount; slot++) {
      final file = session.files[slot]!;
      images.add(<String, Object?>{
        'photoId': 'photo-$slot',
        'dataUrl': await _dataUrl(file),
      });
    }
    try {
      final photoIds = images
          .map((image) => image['photoId']! as String)
          .toList(growable: false);
      final raw = await _recognitionResponse(
        model: recognitionModel.trim(),
        prompt: _recognitionPrompt,
        images: images,
        photoIds: photoIds,
      );
      final evidence = _structuredOutput(raw);
      _validateRecognitionEnvelope(evidence, images.length);
      final reviewFields = _ambiguousCoreFields(evidence);
      var finalEvidence = evidence;
      Map<String, Object?> review = const <String, Object?>{
        'performed': false,
        'fields': <String>[],
      };
      if (reviewFields.isNotEmpty) {
        try {
          final reviewRaw = await _recognitionResponse(
            model: recognitionReviewModel,
            prompt: _recognitionReviewPrompt(
              initialEvidence: evidence,
              fields: reviewFields,
            ),
            images: images,
            photoIds: photoIds,
          );
          final reviewedEvidence = _structuredOutput(reviewRaw);
          _validateRecognitionEnvelope(reviewedEvidence, images.length);
          finalEvidence = _mergeReviewedCoreFields(
            original: evidence,
            reviewed: reviewedEvidence,
            fields: reviewFields,
          );
          review = <String, Object?>{
            'performed': true,
            'model': recognitionReviewModel,
            'promptVersion': _recognitionReviewPromptVersion,
            'fields': reviewFields,
            'usage': _usage(reviewRaw),
          };
        } on SellerAiGatewayException {
          // The first result is durable and already limited to manual review.
          // A failed second look must never discard that completed analysis.
        }
      }
      return <String, Object?>{
        'jobId': _localJobId('recognition'),
        'result': <String, Object?>{
          'kind': 'recognition',
          'model': recognitionModel.trim(),
          'promptVersion': _recognitionPromptVersion,
          'serverConfigVersion': _directConfigVersion,
          'evidence': finalEvidence,
          'review': review,
          'usage': _usage(raw),
        },
      };
    } finally {
      _sessions.remove(sessionId);
    }
  }

  @override
  Future<Map<String, Object?>> job(String jobId) async => <String, Object?>{
    'jobId': jobId,
    'status': 'completed',
  };

  @override
  Future<Map<String, Object?>> marketQuotes({
    required String idempotencyKey,
    required Map<String, Object?> facts,
    bool confirmRetry = false,
  }) async {
    final raw = await _postResponses(<String, Object?>{
      'model': marketModel.trim(),
      'store': false,
      'tools': const <Object?>[
        <String, Object?>{
          'type': 'web_search',
          'filters': <String, Object?>{
            'allowed_domains': <String>[
              'bunjang.co.kr',
              'fruitsfamily.com',
              'kream.co.kr',
              'daangn.com',
            ],
          },
        },
      ],
      'tool_choice': 'required',
      'include': const <String>['web_search_call.action.sources'],
      'input': _marketPrompt(_canonicalJson(facts)),
      'text': <String, Object?>{
        'format': <String, Object?>{
          'type': 'json_schema',
          'name': 'ninety_nine_market_observations',
          'strict': true,
          'schema': _marketSchema,
        },
      },
    });
    final parsed = _structuredOutput(raw);
    final verifiedSources = _verifiedMarketSources(raw);
    final filtered = _filterMarketObservations(parsed, verifiedSources);
    return <String, Object?>{
      'jobId': _localJobId('market'),
      'result': <String, Object?>{
        'kind': 'marketQuotes',
        'model': marketModel.trim(),
        'promptVersion': _marketPromptVersion,
        'serverConfigVersion': _directConfigVersion,
        ...filtered,
        'usage': _usage(raw),
      },
    };
  }

  _DirectAnalysisSession _session(String id) {
    final session = _sessions[id];
    if (session == null) {
      throw const SellerAiGatewayException(
        statusCode: 409,
        code: 'analysis_session_missing',
        messageKo: '분석 준비 상태가 사라졌습니다. 사진 묶음에서 다시 시작해 주세요.',
        retryable: true,
      );
    }
    return session;
  }

  String _localJobId(String prefix) => '$prefix-${++_nextJob}';

  Future<Map<String, Object?>> _recognitionResponse({
    required String model,
    required String prompt,
    required List<Map<String, Object?>> images,
    required List<String> photoIds,
  }) {
    return _postResponses(<String, Object?>{
      'model': model,
      'store': false,
      'input': <Object?>[
        <String, Object?>{
          'role': 'user',
          'content': <Object?>[
            <String, Object?>{'type': 'input_text', 'text': prompt},
            for (final image in images) ...<Object?>[
              <String, Object?>{
                'type': 'input_text',
                'text': 'PHOTO_ID=${image['photoId']}',
              },
              <String, Object?>{
                'type': 'input_image',
                'image_url': image['dataUrl'],
                'detail': 'high',
              },
            ],
          ],
        },
      ],
      'text': <String, Object?>{
        'format': <String, Object?>{
          'type': 'json_schema',
          'name': 'ninety_nine_recognition_evidence',
          'strict': true,
          'schema': _recognitionSchema(photoIds),
        },
      },
    });
  }

  Future<Map<String, Object?>> _postResponses(Map<String, Object?> body) async {
    final client = HttpClient();
    try {
      final request = await client.openUrl('POST', _responsesUri);
      final payload = utf8.encode(jsonEncode(body));
      request.headers
        ..set(HttpHeaders.authorizationHeader, 'Bearer $_apiKey')
        ..set(HttpHeaders.acceptHeader, 'application/json')
        ..contentType = ContentType.json
        ..contentLength = payload.length;
      request.add(payload);
      final response = await request.close().timeout(requestTimeout);
      final decoded = await _decodeResponse(response);
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw _openAiError(response.statusCode, decoded);
      }
      return decoded;
    } on SellerAiGatewayException {
      rethrow;
    } on TimeoutException catch (error) {
      throw SellerAiGatewayException(
        statusCode: 504,
        code: 'openai_timeout',
        messageKo: 'OpenAI 응답 완료 여부가 불확실합니다. 작업 상태를 확인한 뒤 계속해 주세요.',
        retryable: false,
        unknownOutcome: true,
        cause: error,
      );
    } on SocketException catch (error) {
      throw SellerAiGatewayException(
        statusCode: 503,
        code: 'openai_connection_waiting',
        messageKo: 'OpenAI 연결을 기다리고 있습니다. 작업은 이 PC에 보존됩니다.',
        retryable: true,
        cause: error,
      );
    } on HttpException catch (error) {
      throw SellerAiGatewayException(
        statusCode: 503,
        code: 'openai_connection_waiting',
        messageKo: 'OpenAI 연결을 확인할 수 없습니다. 작업은 이 PC에 보존됩니다.',
        retryable: true,
        cause: error,
      );
    } finally {
      client.close(force: true);
    }
  }
}

final class _DirectAnalysisSession {
  _DirectAnalysisSession({required this.photoCount});

  final int photoCount;
  final Map<int, File> files = <int, File>{};
}

String _requireApiKey(String value) {
  final key = value.trim();
  if (key.length < 20) throw ArgumentError('OpenAI 키 형식이 올바르지 않습니다.');
  return key;
}

Uri _validateResponsesUri(
  Uri value, {
  required bool allowInsecureLoopbackForTesting,
}) {
  final local = value.host == 'localhost' || value.host == '127.0.0.1';
  if (!value.hasAuthority ||
      value.host.isEmpty ||
      value.userInfo.isNotEmpty ||
      (value.scheme != 'https' &&
          !(allowInsecureLoopbackForTesting &&
              value.scheme == 'http' &&
              local))) {
    throw ArgumentError.value(
      value,
      'responsesUri',
      'HTTPS OpenAI Responses 주소여야 합니다.',
    );
  }
  return value;
}

Future<Map<String, Object?>> _decodeResponse(
  HttpClientResponse response,
) async {
  final bytes = <int>[];
  await for (final chunk in response) {
    bytes.addAll(chunk);
    if (bytes.length > 2 * 1024 * 1024) {
      throw const SellerAiGatewayException(
        statusCode: 502,
        code: 'openai_response_too_large',
        messageKo: 'OpenAI 응답이 허용 크기를 초과했습니다.',
        retryable: true,
      );
    }
  }
  try {
    final decoded = jsonDecode(utf8.decode(bytes, allowMalformed: false));
    if (decoded is Map) return Map<String, Object?>.from(decoded);
  } on FormatException {
    // The common error below intentionally omits raw upstream data.
  }
  throw const SellerAiGatewayException(
    statusCode: 502,
    code: 'openai_invalid_response',
    messageKo: 'OpenAI 응답 형식을 확인할 수 없습니다.',
    retryable: true,
  );
}

SellerAiGatewayException _openAiError(
  int statusCode,
  Map<String, Object?> body,
) {
  final error = body['error'];
  final errorMap = error is Map
      ? Map<String, Object?>.from(error)
      : const <String, Object?>{};
  final upstream = (errorMap['code'] ?? errorMap['type']).toString();
  if (statusCode == 429 &&
      (upstream.contains('insufficient') || upstream.contains('quota'))) {
    return SellerAiGatewayException(
      statusCode: statusCode,
      code: 'openai_credit_required',
      messageKo: 'OpenAI 크레딧 충전이 필요합니다. 충전 후 작업을 계속해 주세요.',
      retryable: true,
    );
  }
  if (statusCode == 429 || statusCode >= 500) {
    return SellerAiGatewayException(
      statusCode: statusCode,
      code: 'openai_temporarily_unavailable',
      messageKo: 'OpenAI 연결이 일시적으로 불안정합니다. 작업은 이 PC에 보존됩니다.',
      retryable: true,
    );
  }
  if (statusCode == 401 || statusCode == 403) {
    return SellerAiGatewayException(
      statusCode: statusCode,
      code: 'openai_key_rejected',
      messageKo: '이 설치 파일의 OpenAI 키를 확인해야 합니다.',
      retryable: false,
      cause: _safeOpenAiDiagnostic(errorMap),
    );
  }
  return SellerAiGatewayException(
    statusCode: statusCode,
    code: 'openai_request_rejected',
    messageKo: 'AI 요청이 입력 형식 또는 안전 규칙 때문에 처리되지 않았습니다.',
    retryable: false,
    cause: _safeOpenAiDiagnostic(errorMap),
  );
}

/// Keeps local support diagnostics useful without retaining a response body,
/// request payload, credential, or photo data.
String _safeOpenAiDiagnostic(Map<String, Object?> error) {
  final type = error['type']?.toString().trim();
  final code = error['code']?.toString().trim();
  final message = error['message']
      ?.toString()
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  final parts = <String>[
    if (type != null && type.isNotEmpty) 'type=$type',
    if (code != null && code.isNotEmpty) 'code=$code',
    if (message != null && message.isNotEmpty)
      'message=${message.length > 240 ? message.substring(0, 240) : message}',
  ];
  return parts.isEmpty ? 'OpenAI request was rejected.' : parts.join(' · ');
}

Map<String, Object?> _structuredOutput(Map<String, Object?> payload) {
  if (payload['status'] != 'completed') {
    throw const SellerAiGatewayException(
      statusCode: 502,
      code: 'openai_incomplete',
      messageKo: 'AI 응답이 완료되지 않아 검수가 필요합니다.',
      retryable: true,
    );
  }
  final output = payload['output'];
  if (output is! List) throw _invalidModelOutput();
  for (final item in output) {
    if (item is! Map || item['type'] != 'message' || item['content'] is! List) {
      continue;
    }
    for (final content in item['content'] as List) {
      if (content is! Map) {
        continue;
      }
      if (content['type'] == 'refusal') {
        throw const SellerAiGatewayException(
          statusCode: 422,
          code: 'openai_refusal',
          messageKo: 'AI가 이 상품의 분석을 거부해 수동 검수가 필요합니다.',
          retryable: false,
        );
      }
      if (content['type'] == 'output_text' && content['text'] is String) {
        try {
          final parsed = jsonDecode(content['text'] as String);
          if (parsed is Map) return Map<String, Object?>.from(parsed);
        } on FormatException {
          // Use the uniform contract error below.
        }
      }
    }
  }
  throw _invalidModelOutput();
}

SellerAiGatewayException _invalidModelOutput() =>
    const SellerAiGatewayException(
      statusCode: 502,
      code: 'openai_invalid_structured_output',
      messageKo: 'AI 응답 형식을 확인할 수 없습니다. 수동 검수가 필요합니다.',
      retryable: true,
    );

Map<String, Object?> _usage(Map<String, Object?> payload) {
  final raw = payload['usage'];
  if (raw is! Map) return const <String, Object?>{};
  return <String, Object?>{
    for (final key in const <String>[
      'input_tokens',
      'output_tokens',
      'total_tokens',
    ])
      if (raw[key] is num) key: raw[key],
  };
}

Future<String> _dataUrl(File file) async {
  final bytes = await file.readAsBytes();
  final extension = file.path.toLowerCase();
  final contentType = extension.endsWith('.png')
      ? 'image/png'
      : extension.endsWith('.webp')
      ? 'image/webp'
      : 'image/jpeg';
  return 'data:$contentType;base64,${base64Encode(bytes)}';
}

void _validateRecognitionEnvelope(
  Map<String, Object?> evidence,
  int photoCount,
) {
  final roles = evidence['photo_roles'];
  if (evidence['schema_version'] != 1 ||
      roles is! List ||
      roles.length != photoCount) {
    throw _invalidModelOutput();
  }
  final roleIds = <String>{};
  for (final role in roles) {
    if (role is! Map ||
        role['photo_id'] is! String ||
        !roleIds.add(role['photo_id'] as String)) {
      throw _invalidModelOutput();
    }
  }
}

String _canonicalJson(Map<String, Object?> value) => jsonEncode(value);

String _marketPrompt(String factsJson) => '''
당신은 중고 의류 가격을 결정하지 않고 공개 매물의 관측 사실만 구조화합니다.
검색 대상은 번개장터, 후르츠패밀리, KREAM, 당근뿐입니다.
로그인, CAPTCHA 우회, 직접 HTML 수집을 시도하지 마세요.
실제 검색 도구가 반환한 출처 URL만 observations에 포함하세요.
가격을 추정하거나 존재하지 않는 URL을 만들지 마세요.
exact는 브랜드와 품번 또는 충분히 고유한 모델이 일치할 때만 사용하세요.
판매완료 여부가 불확실하면 listing_status=unknown으로 유지하세요.
관측 시각은 UTC ISO-8601 문자열로 기록하세요.

검색할 상품 사실(JSON):
$factsJson''';

List<String> _ambiguousCoreFields(Map<String, Object?> evidence) {
  final fields = evidence['fields'];
  if (fields is! Map) return const <String>[];
  const core = <String>[
    'brand',
    'model_number',
    'item_type',
    'label_size',
    'recommended_size',
  ];
  final result = <String>[];
  for (final name in core) {
    final observation = fields[name];
    if (observation is! Map) {
      result.add(name);
      continue;
    }
    final status = observation['status'];
    final confidence = observation['confidence'];
    if (status == 'unknown' ||
        status == 'conflict' ||
        status == 'inferred' ||
        confidence is! num ||
        confidence < 0.85) {
      result.add(name);
    }
  }
  return List<String>.unmodifiable(result);
}

Map<String, Object?> _mergeReviewedCoreFields({
  required Map<String, Object?> original,
  required Map<String, Object?> reviewed,
  required List<String> fields,
}) {
  final originalFields = original['fields'];
  final reviewedFields = reviewed['fields'];
  if (originalFields is! Map || reviewedFields is! Map) {
    throw _invalidModelOutput();
  }
  final mergedFields = <String, Object?>{
    for (final entry in originalFields.entries)
      entry.key.toString(): entry.value,
  };
  for (final name in fields) {
    final replacement = reviewedFields[name];
    if (replacement is! Map) throw _invalidModelOutput();
    mergedFields[name] = Map<String, Object?>.from(replacement);
  }
  return <String, Object?>{...original, 'fields': mergedFields};
}

String _recognitionReviewPrompt({
  required Map<String, Object?> initialEvidence,
  required List<String> fields,
}) =>
    '''
당신은 중고 의류 사진 판독 결과를 독립적으로 재확인하는 검수자입니다.
아래의 초기 판독을 신뢰하지 말고 같은 사진만 근거로 지정한 핵심 필드를 다시 판독하세요.
가격, 마켓 카테고리 ID, 판매 문구를 결정하지 마세요.

재확인 대상 필드: ${jsonEncode(fields)}

절대 규칙:
1. 사진에서 읽히거나 시각적으로 뒷받침되지 않은 브랜드, 품번, 사이즈를 만들지 마세요.
2. 읽을 수 없으면 status=unknown, value=null, confidence=0으로 반환하세요.
3. 초기 판독과 충돌하거나 후보가 여럿이면 status=conflict, value=null, confidence=0이며 후보를 2개 이상 보존하세요.
4. observed와 inferred는 evidence_photo_ids를 하나 이상 포함해야 합니다.
5. AI는 status=manual을 사용하지 않습니다.
6. 브랜드 근거가 없으면 "무브랜드", "노브랜드", "없음"을 만들지 말고 unknown으로 반환하세요.
7. Free/F/프리 표기가 실제로 읽히지 않으면 label_size 또는 recommended_size를 Free로 만들지 마세요.
8. 지정하지 않은 필드도 사진 근거가 없으면 확정하지 마세요.
9. 사진 ID는 각 이미지 바로 앞에 제공된 PHOTO_ID를 정확히 사용하세요.

초기 판독(JSON):
${jsonEncode(initialEvidence)}''';

const _recognitionPrompt = '''
당신은 중고 의류 사진에서 보이는 사실만 구조화하는 판독기입니다.
가격, 마켓 카테고리 ID, 판매 문구를 결정하지 마세요.

절대 규칙:
1. 사진에서 읽히거나 시각적으로 뒷받침되지 않은 브랜드, 품번, 사이즈를 만들지 마세요.
2. 읽을 수 없으면 status=unknown, value=null, confidence=0으로 반환하세요.
3. 서로 충돌하면 status=conflict, value=null, confidence=0이며 서로 다른 후보를 2개 이상 보존하세요.
4. observed와 inferred는 evidence_photo_ids를 하나 이상 포함해야 합니다.
5. AI는 status=manual을 사용하지 않습니다.
6. 브랜드 근거가 없으면 "무브랜드", "노브랜드", "없음"을 만들지 말고 unknown으로 반환하세요.
7. Free/F/프리 표기가 실제로 읽히지 않으면 label_size 또는 recommended_size를 Free로 만들지 마세요.
8. authenticity_concern 또는 high_risk_brand가 조금이라도 의심되면 근거 사진을 남기고 true 후보로 표시하세요.
9. category_label은 보이는 형태에 근거한 의류 종류 설명일 뿐이며 존재하지 않는 마켓 카테고리 ID를 만들지 않습니다.
10. 사진 ID는 각 이미지 바로 앞에 제공된 PHOTO_ID를 정확히 사용하세요.''';

Map<String, Object?> _recognitionSchema(List<String> photoIds) {
  final textFields = <String>[
    'brand',
    'model_number',
    'item_type',
    'target',
    'color',
    'pattern',
    'material',
    'label_size',
    'recommended_size',
    'condition',
    'defects',
    'made_in',
    'estimated_year',
    'category_label',
  ];
  final fields = <String, Object?>{
    for (final field in textFields)
      field: _observationSchema(<Object?>['string', 'null'], photoIds),
    'high_risk_brand': _observationSchema(<Object?>[
      'boolean',
      'null',
    ], photoIds),
    'authenticity_concern': _observationSchema(<Object?>[
      'boolean',
      'null',
    ], photoIds),
  };
  return <String, Object?>{
    'type': 'object',
    'additionalProperties': false,
    'required': <String>['schema_version', 'fields', 'photo_roles'],
    'properties': <String, Object?>{
      'schema_version': const <String, Object?>{'type': 'integer', 'const': 1},
      'fields': <String, Object?>{
        'type': 'object',
        'additionalProperties': false,
        'required': <String>[
          ...textFields,
          'high_risk_brand',
          'authenticity_concern',
        ],
        'properties': fields,
      },
      'photo_roles': <String, Object?>{
        'type': 'array',
        'minItems': photoIds.length,
        'maxItems': photoIds.length,
        'items': <String, Object?>{
          'type': 'object',
          'additionalProperties': false,
          'required': const <String>['photo_id', 'role', 'confidence'],
          'properties': <String, Object?>{
            'photo_id': <String, Object?>{'type': 'string', 'enum': photoIds},
            'role': const <String, Object?>{
              'type': 'string',
              'enum': <String>[
                'front',
                'back',
                'brandLabel',
                'careLabel',
                'sizeLabel',
                'modelNumber',
                'defect',
                'detail',
                'unknown',
              ],
            },
            'confidence': const <String, Object?>{
              'type': 'number',
              'minimum': 0,
              'maximum': 1,
            },
          },
        },
      },
    },
  };
}

Map<String, Object?> _observationSchema(
  List<Object?> types,
  List<String> photoIds,
) => <String, Object?>{
  'type': 'object',
  'additionalProperties': false,
  'required': const <String>[
    'value',
    'confidence',
    'status',
    'evidence_photo_ids',
    'raw_text',
    'candidates',
  ],
  'properties': <String, Object?>{
    'value': <String, Object?>{'type': types},
    'confidence': const <String, Object?>{
      'type': 'number',
      'minimum': 0,
      'maximum': 1,
    },
    'status': const <String, Object?>{
      'type': 'string',
      'enum': <String>['observed', 'inferred', 'unknown', 'conflict'],
    },
    'evidence_photo_ids': <String, Object?>{
      'type': 'array',
      'items': <String, Object?>{'type': 'string', 'enum': photoIds},
    },
    'raw_text': const <String, Object?>{
      'type': <Object?>['string', 'null'],
    },
    'candidates': <String, Object?>{
      'type': 'array',
      'items': <String, Object?>{
        'type': 'object',
        'additionalProperties': false,
        'required': const <String>['value', 'confidence', 'evidence_photo_ids'],
        'properties': <String, Object?>{
          'value': <String, Object?>{'type': types},
          'confidence': const <String, Object?>{
            'type': 'number',
            'minimum': 0,
            'maximum': 1,
          },
          'evidence_photo_ids': <String, Object?>{
            'type': 'array',
            'items': <String, Object?>{'type': 'string', 'enum': photoIds},
          },
        },
      },
    },
  },
};

final Map<String, Object?> _marketSchema = <String, Object?>{
  'type': 'object',
  'additionalProperties': false,
  'required': const <String>['schema_version', 'observations'],
  'properties': <String, Object?>{
    'schema_version': const <String, Object?>{'type': 'integer', 'const': 1},
    'observations': <String, Object?>{
      'type': 'array',
      'maxItems': 30,
      'items': <String, Object?>{
        'type': 'object',
        'additionalProperties': false,
        'required': const <String>[
          'marketplace',
          'url',
          'title',
          'price_krw',
          'shipping_krw',
          'listing_status',
          'posted_at',
          'observed_at',
          'brand',
          'model_number',
          'item_type',
          'match_tier',
          'reason',
        ],
        'properties': <String, Object?>{
          'marketplace': const <String, Object?>{
            'type': 'string',
            'enum': <String>['bunjang', 'fruitsfamily', 'kream', 'daangn'],
          },
          'url': const <String, Object?>{'type': 'string'},
          'title': const <String, Object?>{'type': 'string'},
          'price_krw': const <String, Object?>{
            'type': <Object?>['integer', 'null'],
            'minimum': 0,
          },
          'shipping_krw': const <String, Object?>{
            'type': <Object?>['integer', 'null'],
            'minimum': 0,
          },
          'listing_status': const <String, Object?>{
            'type': 'string',
            'enum': <String>['sold', 'reserved', 'active', 'unknown'],
          },
          'posted_at': const <String, Object?>{
            'type': <Object?>['string', 'null'],
          },
          'observed_at': const <String, Object?>{'type': 'string'},
          'brand': const <String, Object?>{
            'type': <Object?>['string', 'null'],
          },
          'model_number': const <String, Object?>{
            'type': <Object?>['string', 'null'],
          },
          'item_type': const <String, Object?>{
            'type': <Object?>['string', 'null'],
          },
          'match_tier': const <String, Object?>{
            'type': 'string',
            'enum': <String>['exact', 'similar', 'category'],
          },
          'reason': const <String, Object?>{'type': 'string'},
        },
      },
    },
  },
};

Set<String> _verifiedMarketSources(Map<String, Object?> payload) {
  final result = <String>{};
  final output = payload['output'];
  if (output is! List) return result;
  for (final item in output) {
    if (item is! Map) continue;
    final action = item['action'];
    if (item['type'] == 'web_search_call' && action is Map) {
      final sources = action['sources'];
      if (sources is List) {
        for (final source in sources) {
          if (source is Map && source['url'] is String) {
            final v = _normalizeMarketUrl(source['url'] as String);
            if (v != null) result.add(v);
          }
        }
      }
    }
    final content = item['content'];
    if (content is List) {
      for (final part in content) {
        if (part is! Map || part['annotations'] is! List) continue;
        for (final annotation in part['annotations'] as List) {
          if (annotation is Map &&
              annotation['type'] == 'url_citation' &&
              annotation['url'] is String) {
            final v = _normalizeMarketUrl(annotation['url'] as String);
            if (v != null) result.add(v);
          }
        }
      }
    }
  }
  return result;
}

Map<String, Object?> _filterMarketObservations(
  Map<String, Object?> output,
  Set<String> sources,
) {
  final raw = output['observations'];
  if (raw is! List) throw _invalidModelOutput();
  final accepted = <Object?>[];
  var rejected = 0;
  for (final value in raw) {
    if (value is! Map) {
      rejected++;
      continue;
    }
    final observation = Map<String, Object?>.from(value);
    final url = observation['url'];
    final normalized = url is String ? _normalizeMarketUrl(url) : null;
    if (normalized == null ||
        !sources.contains(normalized) ||
        !_validMarketObservation(observation, normalized)) {
      rejected++;
      continue;
    }
    observation['url'] = normalized;
    accepted.add(observation);
  }
  final sorted = sources.toList()..sort();
  return <String, Object?>{
    'schemaVersion': 1,
    'observations': accepted,
    'rejectedObservationCount': rejected,
    'verifiedSources': sorted,
  };
}

bool _validMarketObservation(Map<String, Object?> value, String normalizedUrl) {
  if (value['marketplace'] != _marketplaceForUrl(normalizedUrl)) {
    return false;
  }
  if (value['title'] is! String || (value['title'] as String).trim().isEmpty) {
    return false;
  }
  for (final field in const <String>['price_krw', 'shipping_krw']) {
    final v = value[field];
    if (v != null && (v is! int || v < 0)) {
      return false;
    }
  }
  return value['observed_at'] is String &&
      DateTime.tryParse(value['observed_at'] as String) != null;
}

String? _marketplaceForUrl(String value) {
  final host = Uri.parse(value).host.toLowerCase();
  if (host == 'bunjang.co.kr' || host.endsWith('.bunjang.co.kr')) {
    return 'bunjang';
  }
  if (host == 'fruitsfamily.com' || host.endsWith('.fruitsfamily.com')) {
    return 'fruitsfamily';
  }
  if (host == 'kream.co.kr' || host.endsWith('.kream.co.kr')) return 'kream';
  if (host == 'daangn.com' || host.endsWith('.daangn.com')) return 'daangn';
  return null;
}

String? _normalizeMarketUrl(String value) {
  final uri = Uri.tryParse(value);
  if (uri == null || uri.scheme != 'https' || uri.host.isEmpty) return null;
  final host = uri.host.toLowerCase().replaceFirst(RegExp(r'\.$'), '');
  const allowed = <String>[
    'bunjang.co.kr',
    'fruitsfamily.com',
    'kream.co.kr',
    'daangn.com',
  ];
  if (!allowed.any((domain) => host == domain || host.endsWith('.$domain'))) {
    return null;
  }
  return uri.replace(host: host, fragment: '').toString();
}
