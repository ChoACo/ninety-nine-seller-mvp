import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ninety_nine_seller_mvp/services/direct_openai_client.dart';
import 'package:ninety_nine_seller_mvp/services/gateway_market_quotes.dart';
import 'package:ninety_nine_seller_mvp/services/gateway_recognition_result.dart';

void main() {
  late Directory directory;
  late HttpServer server;
  final requests = <Map<String, Object?>>[];
  var reviewFailure = false;
  var reviewChangesNonCoreField = false;
  var settledCoreFields = false;
  double? inferredItemTypeConfidence;
  double? inferredCategoryConfidence;
  var unknownCategoryId = false;

  setUp(() async {
    requests.clear();
    reviewFailure = false;
    reviewChangesNonCoreField = false;
    settledCoreFields = false;
    inferredItemTypeConfidence = null;
    inferredCategoryConfidence = null;
    unknownCategoryId = false;
    directory = await Directory.systemTemp.createTemp('direct_openai_client_');
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    unawaited(() async {
      await for (final request in server) {
        final body = jsonDecode(await utf8.decoder.bind(request).join());
        requests.add(Map<String, Object?>.from(body as Map));
        expect(
          request.headers.value(HttpHeaders.authorizationHeader),
          'Bearer local-test-direct-key-at-least-twenty-characters',
        );
        request.response.headers.contentType = ContentType.json;
        if (reviewFailure && _isRecognitionReview(body)) {
          request.response.statusCode = HttpStatus.serviceUnavailable;
          request.response.write(
            jsonEncode(<String, Object?>{
              'error': <String, Object?>{'type': 'server_error'},
            }),
          );
        } else {
          request.response.write(
            jsonEncode(
              _responseFor(
                body,
                reviewChangesNonCoreField:
                    reviewChangesNonCoreField && _isRecognitionReview(body),
                settledCoreFields: settledCoreFields,
                inferredItemTypeConfidence: inferredItemTypeConfidence,
                inferredCategoryConfidence: inferredCategoryConfidence,
                unknownCategoryId: unknownCategoryId,
              ),
            ),
          );
        }
        await request.response.close();
      }
    }());
  });

  tearDown(() async {
    await server.close(force: true);
    await directory.delete(recursive: true);
  });

  DirectOpenAiClient client() => DirectOpenAiClient(
    apiKey: 'local-test-direct-key-at-least-twenty-characters',
    responsesUri: Uri.parse('http://127.0.0.1:${server.port}/v1/responses'),
    recognitionReviewModel: directRecognitionReviewModel,
    allowInsecureLoopbackForTesting: true,
  );

  test('재확인 호출이 실패해도 첫 인식 결과와 재시작 흐름을 보존한다', () async {
    reviewFailure = true;
    final image = File('${directory.path}${Platform.pathSeparator}photo.jpg');
    await image.writeAsBytes(<int>[0xff, 0xd8, 0xff, 0xd9]);
    final direct = client();
    final session = await direct.createAnalysisSession(
      workItemId: 'item_review_failure',
      photoCount: 1,
    );
    await direct.uploadAnalysisImage(
      sessionId: session['sessionId']! as String,
      slot: 0,
      file: image,
    );

    final result = await direct.runAnalysis(
      sessionId: session['sessionId']! as String,
      idempotencyKey: 'recognition:review-failure',
    );

    final parsed = GatewayRecognitionResult.fromGatewayResponse(result);
    expect(parsed.evidence.itemType.value, '셔츠');
    expect(parsed.review.performed, isFalse);
    expect(requests, hasLength(2));
  });

  test('재확인은 애매한 핵심 필드만 덮어쓰고 확정한 보조 필드는 보존한다', () async {
    reviewChangesNonCoreField = true;
    final image = File('${directory.path}${Platform.pathSeparator}photo.jpg');
    await image.writeAsBytes(<int>[0xff, 0xd8, 0xff, 0xd9]);
    final direct = client();
    final session = await direct.createAnalysisSession(
      workItemId: 'item_review_merge',
      photoCount: 1,
    );
    await direct.uploadAnalysisImage(
      sessionId: session['sessionId']! as String,
      slot: 0,
      file: image,
    );

    final result = await direct.runAnalysis(
      sessionId: session['sessionId']! as String,
      idempotencyKey: 'recognition:review-merge',
    );

    final parsed = GatewayRecognitionResult.fromGatewayResponse(result);
    expect(parsed.review.performed, isTrue);
    expect(parsed.evidence.color.value, '검정');
  });

  test(
    'recognition sends a data URL and returns the durable gateway shape',
    () async {
      final image = File('${directory.path}${Platform.pathSeparator}photo.jpg');
      await image.writeAsBytes(<int>[0xff, 0xd8, 0xff, 0xd9]);
      final direct = client();
      final session = await direct.createAnalysisSession(
        workItemId: 'item_1',
        photoCount: 1,
      );
      await direct.uploadAnalysisImage(
        sessionId: session['sessionId']! as String,
        slot: 0,
        file: image,
      );

      final result = await direct.runAnalysis(
        sessionId: session['sessionId']! as String,
        idempotencyKey: 'recognition:test-key',
      );

      final parsed = GatewayRecognitionResult.fromGatewayResponse(result);
      expect(parsed.evidence.photoRoles.single.photoId, 'photo-0');
      expect(parsed.evidence.itemType.value, '셔츠');
      expect(parsed.review.performed, isTrue);
      expect(
        parsed.review.fields,
        containsAll(<String>['brand', 'label_size']),
      );
      expect(parsed.review.fields, isNot(contains('model_number')));
      expect(parsed.review.fields, isNot(contains('recommended_size')));
      expect(parsed.review.model, directRecognitionReviewModel);
      expect(requests, hasLength(2));
      final input = (requests.first['input'] as List).single as Map;
      final content = input['content'] as List;
      final imagePart = content.whereType<Map>().singleWhere(
        (part) => part['type'] == 'input_image',
      );
      expect(imagePart['image_url'], startsWith('data:image/jpeg;base64,'));
      expect(requests.every((request) => request['store'] == false), isTrue);
      for (final request in requests) {
        expect((request['reasoning'] as Map)['effort'], 'low');
        expect((request['text'] as Map)['verbosity'], 'low');
      }
      final reviewContent =
          ((requests.last['input'] as List).single as Map)['content'] as List;
      expect((reviewContent.first as Map)['text'], contains('재확인 대상 필드'));
      expect(requests.last['model'], directRecognitionReviewModel);
      expect(
        reviewContent
            .whereType<Map>()
            .where((part) => part['type'] == 'input_image')
            .every((part) => part['detail'] == 'high'),
        isTrue,
      );
    },
  );

  test('recommended_size만 불확실하면 고해상도 재확인을 실행하지 않는다', () async {
    settledCoreFields = true;
    final image = File('${directory.path}${Platform.pathSeparator}photo.jpg');
    await image.writeAsBytes(<int>[0xff, 0xd8, 0xff, 0xd9]);
    final direct = client();
    final session = await direct.createAnalysisSession(
      workItemId: 'item_recommended_size_only',
      photoCount: 1,
    );
    await direct.uploadAnalysisImage(
      sessionId: session['sessionId']! as String,
      slot: 0,
      file: image,
    );

    final result = await direct.runAnalysis(
      sessionId: session['sessionId']! as String,
      idempotencyKey: 'recognition:recommended-size-only',
    );

    final parsed = GatewayRecognitionResult.fromGatewayResponse(result);
    expect(parsed.evidence.recommendedSize.status.name, 'unknown');
    expect(parsed.review.performed, isFalse);
    expect(requests, hasLength(1));
  });

  test('임계 이상 inferred는 유지하고 임계 미만 inferred만 재확인한다', () async {
    settledCoreFields = true;
    final image = File('${directory.path}${Platform.pathSeparator}photo.jpg');
    await image.writeAsBytes(<int>[0xff, 0xd8, 0xff, 0xd9]);
    final direct = client();

    Future<GatewayRecognitionResult> analyze(
      String suffix,
      double confidence,
    ) async {
      inferredItemTypeConfidence = confidence;
      final session = await direct.createAnalysisSession(
        workItemId: 'item_inferred_$suffix',
        photoCount: 1,
      );
      await direct.uploadAnalysisImage(
        sessionId: session['sessionId']! as String,
        slot: 0,
        file: image,
      );
      final result = await direct.runAnalysis(
        sessionId: session['sessionId']! as String,
        idempotencyKey: 'recognition:inferred-$suffix',
      );
      return GatewayRecognitionResult.fromGatewayResponse(result);
    }

    final accepted = await analyze('accepted', 0.85);
    expect(accepted.review.performed, isFalse);
    expect(requests, hasLength(1));

    requests.clear();
    final reviewed = await analyze('reviewed', 0.84);
    expect(reviewed.review.performed, isTrue);
    expect(reviewed.review.fields, contains('item_type'));
    expect(reviewed.review.model, directRecognitionModel);
    expect(requests, hasLength(2));
    expect(requests.last['model'], directRecognitionModel);
    final reviewContent =
        ((requests.last['input'] as List).single as Map)['content'] as List;
    expect(
      reviewContent
          .whereType<Map>()
          .where((part) => part['type'] == 'input_image')
          .every((part) => part['detail'] == 'low'),
      isTrue,
    );
  });

  test('낮은 신뢰 category_id만으로 같은 사진을 고해상도 재검수하지 않는다', () async {
    settledCoreFields = true;
    inferredCategoryConfidence = 0.84;
    final image = File('${directory.path}${Platform.pathSeparator}photo.jpg');
    await image.writeAsBytes(<int>[0xff, 0xd8, 0xff, 0xd9]);
    final direct = client();
    final session = await direct.createAnalysisSession(
      workItemId: 'item_category_deferred',
      photoCount: 1,
    );
    await direct.uploadAnalysisImage(
      sessionId: session['sessionId']! as String,
      slot: 0,
      file: image,
    );

    final result = await direct.runAnalysis(
      sessionId: session['sessionId']! as String,
      idempotencyKey: 'recognition:category-deferred',
    );

    final parsed = GatewayRecognitionResult.fromGatewayResponse(result);
    expect(parsed.evidence.categoryId.confidence, 0.84);
    expect(parsed.review.performed, isFalse);
    expect(requests, hasLength(1));
  });

  test('category_id 분류 재확인은 정밀 모델의 low 입력을 기록한다', () async {
    settledCoreFields = true;
    inferredItemTypeConfidence = 0.84;
    unknownCategoryId = true;
    final image = File('${directory.path}${Platform.pathSeparator}photo.jpg');
    await image.writeAsBytes(<int>[0xff, 0xd8, 0xff, 0xd9]);
    final direct = client();
    final session = await direct.createAnalysisSession(
      workItemId: 'item_classification_review',
      photoCount: 1,
    );
    await direct.uploadAnalysisImage(
      sessionId: session['sessionId']! as String,
      slot: 0,
      file: image,
    );

    final result = await direct.runAnalysis(
      sessionId: session['sessionId']! as String,
      idempotencyKey: 'recognition:classification-review',
    );

    final parsed = GatewayRecognitionResult.fromGatewayResponse(result);
    expect(
      parsed.review.fields,
      containsAll(<String>['item_type', 'category_id']),
    );
    expect(parsed.review.model, directRecognitionReviewModel);
    expect(requests.last['model'], directRecognitionReviewModel);
    final reviewContent =
        ((requests.last['input'] as List).single as Map)['content'] as List;
    expect(
      reviewContent
          .whereType<Map>()
          .where((part) => part['type'] == 'input_image')
          .every((part) => part['detail'] == 'low'),
      isTrue,
    );
  });

  test('재확인은 관련 사진의 원본 ID를 유지해 최대 3장만 high로 보낸다', () async {
    final direct = client();
    final images = <File>[];
    for (var index = 0; index < 5; index++) {
      final image = File(
        '${directory.path}${Platform.pathSeparator}photo-$index.jpg',
      );
      await image.writeAsBytes(<int>[0xff, 0xd8, index, 0xff, 0xd9]);
      images.add(image);
    }
    final session = await direct.createAnalysisSession(
      workItemId: 'item_review_photo_limit',
      photoCount: images.length,
    );
    for (var index = 0; index < images.length; index++) {
      await direct.uploadAnalysisImage(
        sessionId: session['sessionId']! as String,
        slot: index,
        file: images[index],
      );
    }

    final result = await direct.runAnalysis(
      sessionId: session['sessionId']! as String,
      idempotencyKey: 'recognition:review-photo-limit',
    );

    final parsed = GatewayRecognitionResult.fromGatewayResponse(result);
    expect(parsed.review.performed, isTrue);
    expect(requests, hasLength(2));
    final initialContent =
        ((requests.first['input'] as List).single as Map)['content'] as List;
    final reviewContent =
        ((requests.last['input'] as List).single as Map)['content'] as List;
    final initialImages = initialContent
        .whereType<Map>()
        .where((part) => part['type'] == 'input_image')
        .toList();
    final reviewImages = reviewContent
        .whereType<Map>()
        .where((part) => part['type'] == 'input_image')
        .toList();
    final reviewPhotoIds = reviewContent
        .whereType<Map>()
        .where((part) => part['type'] == 'input_text')
        .map((part) => part['text'])
        .whereType<String>()
        .where((text) => text.startsWith('PHOTO_ID='))
        .map((text) => text.substring('PHOTO_ID='.length))
        .toList();
    expect(initialImages, hasLength(5));
    expect(reviewImages, hasLength(3));
    expect(reviewImages.every((image) => image['detail'] == 'high'), isTrue);
    expect(reviewPhotoIds, <String>['photo-1', 'photo-2', 'photo-3']);
  });

  test(
    'market research accepts only cited, allowed marketplace URLs',
    () async {
      final direct = client();
      final result = await direct.marketQuotes(
        idempotencyKey: 'market:test-key',
        facts: const <String, Object?>{'itemType': '셔츠'},
      );

      final parsed = GatewayMarketQuoteResult.fromGatewayResponse(result);
      expect(parsed.observations, hasLength(1));
      expect(parsed.observations.single.citationVerified, isTrue);
      expect(parsed.rejectedObservationCount, 1);
      final tools = requests.single['tools'] as List;
      final filters = (tools.single as Map)['filters'] as Map;
      expect(filters['allowed_domains'], contains('bunjang.co.kr'));

      final cached = await direct.marketQuotes(
        idempotencyKey: 'market:test-key-repeat',
        facts: const <String, Object?>{'itemType': '셔츠'},
      );
      expect(cached['cached'], isTrue);
      expect(requests, hasLength(1));
    },
  );
}

bool _isRecognitionReview(Object? body) {
  final request = body is Map ? body : const <Object?, Object?>{};
  final input = request['input'];
  if (input is! List || input.isEmpty || input.first is! Map) return false;
  final content = (input.first as Map)['content'];
  if (content is! List || content.isEmpty || content.first is! Map) {
    return false;
  }
  final text = (content.first as Map)['text'];
  return text is String && text.contains('재확인 대상 필드');
}

Map<String, Object?> _responseFor(
  Object? body, {
  bool reviewChangesNonCoreField = false,
  bool settledCoreFields = false,
  double? inferredItemTypeConfidence,
  double? inferredCategoryConfidence,
  bool unknownCategoryId = false,
}) {
  final request = Map<String, Object?>.from(body as Map);
  if (request.containsKey('tools')) {
    return <String, Object?>{
      'status': 'completed',
      'output': <Object?>[
        <String, Object?>{
          'type': 'web_search_call',
          'action': <String, Object?>{
            'sources': <Object?>[
              <String, Object?>{
                'url': 'https://m.bunjang.co.kr/products/123?foo=bar',
              },
            ],
          },
        },
        <String, Object?>{
          'type': 'message',
          'content': <Object?>[
            <String, Object?>{
              'type': 'output_text',
              'text': jsonEncode(<String, Object?>{
                'schema_version': 1,
                'observations': <Object?>[
                  _marketObservation(
                    'https://m.bunjang.co.kr/products/123?foo=bar#ignored',
                  ),
                  _marketObservation('https://example.invalid/not-cited'),
                ],
              }),
            },
          ],
        },
      ],
      'usage': const <String, Object?>{'total_tokens': 123},
    };
  }
  final photoIds = _requestPhotoIds(request);
  final evidencePhotoId = photoIds.first;
  final textFields = <String, Object?>{
    for (final field in _textFields) field: _unknown(),
  };
  if (settledCoreFields) {
    textFields
      ..['brand'] = _observed('테스트 브랜드', evidencePhotoId)
      ..['model_number'] = _observed('MODEL-1', evidencePhotoId)
      ..['item_type'] = inferredItemTypeConfidence == null
          ? _observed('셔츠', evidencePhotoId)
          : _inferred('셔츠', evidencePhotoId, inferredItemTypeConfidence)
      ..['label_size'] = _observed('M', evidencePhotoId);
  } else {
    textFields['item_type'] = _observed('셔츠', evidencePhotoId);
  }
  textFields['color'] = _observed(
    reviewChangesNonCoreField ? '빨강' : '검정',
    evidencePhotoId,
  );
  if (inferredCategoryConfidence != null) {
    textFields['category_id'] = _inferred(
      '320210100',
      evidencePhotoId,
      inferredCategoryConfidence,
    );
  } else if (unknownCategoryId) {
    textFields['category_id'] = _unknown();
  }
  return <String, Object?>{
    'status': 'completed',
    'output': <Object?>[
      <String, Object?>{
        'type': 'message',
        'content': <Object?>[
          <String, Object?>{
            'type': 'output_text',
            'text': jsonEncode(<String, Object?>{
              'schema_version': 1,
              'fields': <String, Object?>{
                ...textFields,
                'high_risk_brand': _unknown(),
                'authenticity_concern': _unknown(),
              },
              'photo_roles': <Object?>[
                for (final photoId in photoIds)
                  <String, Object?>{
                    'photo_id': photoId,
                    'roles': <String>[_testPhotoRole(photoId)],
                    'quality_issues': const <String>[],
                    'visible_text': null,
                    'confidence': 0.95,
                  },
              ],
            }),
          },
        ],
      },
    ],
  };
}

List<String> _requestPhotoIds(Map<String, Object?> request) {
  final input = request['input'];
  if (input is! List || input.isEmpty || input.first is! Map) {
    return const <String>['photo-0'];
  }
  final content = (input.first as Map)['content'];
  if (content is! List) return const <String>['photo-0'];
  final photoIds = content
      .whereType<Map>()
      .where((part) => part['type'] == 'input_text')
      .map((part) => part['text'])
      .whereType<String>()
      .where((text) => text.startsWith('PHOTO_ID='))
      .map((text) => text.substring('PHOTO_ID='.length))
      .toList(growable: false);
  return photoIds.isEmpty ? const <String>['photo-0'] : photoIds;
}

String _testPhotoRole(String photoId) {
  final slot = int.tryParse(photoId.split('-').last) ?? 0;
  return switch (slot) {
    1 => 'brandLabel',
    2 => 'careLabel',
    3 => 'sizeLabel',
    4 => 'careLabel',
    _ => 'front',
  };
}

const _textFields = <String>[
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

Map<String, Object?> _unknown() => const <String, Object?>{
  'value': null,
  'confidence': 0,
  'status': 'unknown',
  'evidence_photo_ids': <String>[],
  'raw_text': null,
  'candidates': <Object?>[],
};

Map<String, Object?> _observed(String value, [String photoId = 'photo-0']) =>
    <String, Object?>{
      'value': value,
      'confidence': 0.95,
      'status': 'observed',
      'evidence_photo_ids': <String>[photoId],
      'raw_text': value,
      'candidates': const <Object?>[],
    };

Map<String, Object?> _inferred(
  String value,
  String photoId,
  double confidence,
) => <String, Object?>{
  'value': value,
  'confidence': confidence,
  'status': 'inferred',
  'evidence_photo_ids': <String>[photoId],
  'raw_text': value,
  'candidates': const <Object?>[],
};

Map<String, Object?> _marketObservation(String url) => <String, Object?>{
  'marketplace': 'bunjang',
  'url': url,
  'title': '테스트 셔츠',
  'price_krw': 12900,
  'shipping_krw': 0,
  'listing_status': 'sold',
  'posted_at': null,
  'observed_at': '2026-07-22T00:00:00.000Z',
  'brand': null,
  'model_number': null,
  'item_type': '셔츠',
  'match_tier': 'category',
  'reason': '테스트 출처',
};
