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

  setUp(() async {
    requests.clear();
    reviewFailure = false;
    reviewChangesNonCoreField = false;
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
        containsAll(<String>[
          'brand',
          'model_number',
          'label_size',
          'recommended_size',
        ]),
      );
      expect(requests, hasLength(2));
      final input = (requests.first['input'] as List).single as Map;
      final content = input['content'] as List;
      final imagePart = content.whereType<Map>().singleWhere(
        (part) => part['type'] == 'input_image',
      );
      expect(imagePart['image_url'], startsWith('data:image/jpeg;base64,'));
      expect(requests.every((request) => request['store'] == false), isTrue);
      final reviewContent =
          ((requests.last['input'] as List).single as Map)['content'] as List;
      expect((reviewContent.first as Map)['text'], contains('재확인 대상 필드'));
    },
  );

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
                for (final field in _textFields) field: _unknown(),
                'item_type': _observed('셔츠'),
                'color': _observed(reviewChangesNonCoreField ? '빨강' : '검정'),
                'high_risk_brand': _unknown(),
                'authenticity_concern': _unknown(),
              },
              'photo_roles': const <Object?>[
                <String, Object?>{
                  'photo_id': 'photo-0',
                  'role': 'front',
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

Map<String, Object?> _observed(String value) => <String, Object?>{
  'value': value,
  'confidence': 0.95,
  'status': 'observed',
  'evidence_photo_ids': const <String>['photo-0'],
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
