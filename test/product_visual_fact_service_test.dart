import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ninety_nine_seller_mvp/models/photo_asset.dart';
import 'package:ninety_nine_seller_mvp/models/product_listing.dart';
import 'package:ninety_nine_seller_mvp/services/openai_credential_store.dart';
import 'package:ninety_nine_seller_mvp/services/image_processing/image_processing_models.dart';
import 'package:ninety_nine_seller_mvp/services/product_auto_fill_service.dart';
import 'package:ninety_nine_seller_mvp/services/product_visual_fact_service.dart';

void main() {
  test('cost policy selects first and last photo at a 384px ceiling', () {
    final photos = List<PhotoAsset>.generate(
      5,
      (index) => PhotoAsset(
        path: 'photo-$index.jpg',
        fileName: 'photo-$index.jpg',
        modifiedAt: DateTime.utc(2026, 8, index + 1),
      ),
    );
    final selected = ProductVisualFactImageSelector.select(
      _listing().copyWith(photos: photos),
    );
    final policy = ImageProcessingPolicy.forPurpose(
      ImageProcessingPurpose.aiAnalysis,
    );

    expect(selected.map((entry) => entry.$1), [0, 4]);
    expect(policy.maximumDimension, 384);
    expect(policy.cropPolicy, ImageCropPolicy.smartSubject);
  });

  test(
    'Gemini request uses nullable schema without exposing provider body',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      Map<String, dynamic>? received;
      final handled = server.first.then((request) async {
        received =
            jsonDecode(await utf8.decoder.bind(request).join())
                as Map<String, dynamic>;
        expect(request.headers.value('x-goog-api-key'), _GoogleKeyReader.key);
        request.response
          ..statusCode = HttpStatus.badRequest
          ..headers.contentType = ContentType.json
          ..write(
            jsonEncode({
              'error': {
                'message': 'Invalid value at responseSchema.rawBrand.type',
              },
            }),
          );
        await request.response.close();
      });
      final extractor = GeminiProductVisualFactExtractor(
        credentialReader: const _GoogleKeyReader(),
        imageProvider: const _ImageProvider(),
        endpoint: Uri.parse('http://127.0.0.1:${server.port}/v1beta/models'),
        model: 'gemini-3.6-flash',
        allowInsecureLoopbackForTests: true,
      );

      await expectLater(
        extractor.extract(_listing()),
        throwsA(
          isA<ProductAutoFillException>().having(
            (error) => error.message,
            'message',
            allOf(contains('HTTP 400'), isNot(contains('responseSchema'))),
          ),
        ),
      );
      await handled;

      final generation = received!['generationConfig'] as Map<String, dynamic>;
      final schema = generation['responseSchema'] as Map<String, dynamic>;
      final properties = schema['properties'] as Map<String, dynamic>;
      expect(properties['rawBrand'], {'type': 'STRING', 'nullable': true});
      expect((properties['gender'] as Map)['enum'], [
        'female',
        'male',
        'unisex',
        'unknown',
      ]);
      expect(properties, contains('genderEvidence'));
      expect(properties, contains('femaleShapeSignals'));
      final confidences = properties['confidences'] as Map<String, dynamic>;
      final confidenceProperties =
          confidences['properties'] as Map<String, dynamic>;
      expect(confidenceProperties, contains('gender'));
      final prompt =
          (((received!['contents'] as List).first as Map)['parts'] as List)
                  .first
              as Map;
      expect(prompt['text'], contains('추가 정보=검정색 여성용 숄더백'));
      expect(prompt['text'], contains('genderEvidence'));
    },
  );

  test('HTTP 503 is retried with bounded backoff and then succeeds', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    var requests = 0;
    server.listen((request) async {
      await request.drain<void>();
      requests++;
      request.response.headers.contentType = ContentType.json;
      if (requests < 3) {
        request.response.statusCode = HttpStatus.serviceUnavailable;
        request.response.write('{"error":{"message":"temporarily busy"}}');
      } else {
        request.response.statusCode = HttpStatus.ok;
        request.response.write(jsonEncode(_successResponse));
      }
      await request.response.close();
    });
    final delays = <Duration>[];
    final extractor = GeminiProductVisualFactExtractor(
      credentialReader: const _GoogleKeyReader(),
      imageProvider: const _ImageProvider(),
      endpoint: Uri.parse('http://127.0.0.1:${server.port}/v1beta/models'),
      model: 'gemini-3-flash-preview',
      retryDelay: (delay) async => delays.add(delay),
      allowInsecureLoopbackForTests: true,
    );

    final result = await extractor.extract(_listing());

    expect(result.productGroupId, 'group-1');
    expect(requests, 3);
    expect(delays, const [
      Duration(milliseconds: 700),
      Duration(milliseconds: 1400),
    ]);
  });

  test(
    'HTTP 404 reports the unavailable model without exposing body',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final handled = server.first.then((request) async {
        await request.drain<void>();
        request.response
          ..statusCode = HttpStatus.notFound
          ..write('{"error":{"message":"private provider detail"}}');
        await request.response.close();
      });
      final extractor = GeminiProductVisualFactExtractor(
        credentialReader: const _GoogleKeyReader(),
        imageProvider: const _ImageProvider(),
        endpoint: Uri.parse('http://127.0.0.1:${server.port}/v1beta/models'),
        model: 'gemini-account-unavailable',
        allowInsecureLoopbackForTests: true,
      );

      await expectLater(
        extractor.extract(_listing()),
        throwsA(
          isA<ProductAutoFillException>().having(
            (error) => error.message,
            'message',
            allOf(
              contains('gemini-account-unavailable'),
              contains('HTTP 404'),
              isNot(contains('private provider detail')),
            ),
          ),
        ),
      );
      await handled;
    },
  );

  test('recoverable Gemini JSON variations are normalized safely', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final payload = jsonEncode({
      'facts': {
        'productGroupId': 'model-changed-this-id',
        'brand': '테스트 브랜드',
        'size': 'M',
        'category': '반팔 티셔츠',
        'gender': '남성복',
        'gender_evidence': '사이즈와 형태',
        'primary_color': '검정',
        'pattern': '무지',
        'fabric': '면',
        'features': '라운드넥',
        'flaws': null,
        'photo_roles': 'overall',
        'confidences': {'brand': 85, 'productType': 90, 'color': 0.8},
      },
    });
    server.listen((request) async {
      await request.drain<void>();
      request.response.headers.contentType = ContentType.json;
      request.response.write(
        jsonEncode({
          'candidates': [
            {
              'content': {
                'parts': [
                  {
                    'text':
                        '```json\n${payload.substring(0, payload.length ~/ 2)}',
                  },
                  {'text': '${payload.substring(payload.length ~/ 2)}\n```'},
                ],
              },
            },
          ],
        }),
      );
      await request.response.close();
    });
    final extractor = GeminiProductVisualFactExtractor(
      credentialReader: const _GoogleKeyReader(),
      imageProvider: const _ImageProvider(),
      endpoint: Uri.parse('http://127.0.0.1:${server.port}/v1beta/models'),
      model: 'gemini-3-flash-preview',
      allowInsecureLoopbackForTests: true,
    );

    final result = await extractor.extract(_listing());

    expect(result.productGroupId, 'group-1');
    expect(result.rawBrand, '테스트 브랜드');
    expect(result.productType, '반팔 티셔츠');
    expect(result.gender, 'male');
    expect(result.genderEvidence, ['사이즈와 형태']);
    expect(result.features, ['라운드넥']);
    expect(result.photoRoles, ['overall']);
    expect(result.confidences['brand'], 0.85);
    expect(result.confidences['size'], 0);
  });
}

final _successResponse = <String, Object?>{
  'candidates': [
    {
      'content': {
        'parts': [
          {
            'text': jsonEncode({
              'productGroupId': 'group-1',
              'rawBrand': null,
              'rawSize': null,
              'productType': '가방',
              'gender': 'female',
              'genderEvidence': ['사용자 추가 정보'],
              'femaleShapeSignals': [],
              'primaryColor': '검정',
              'pattern': '무지',
              'material': null,
              'features': [],
              'defects': [],
              'photoRoles': ['overall'],
              'confidences': {
                'brand': 0,
                'size': 0,
                'productType': 0.9,
                'gender': 0.8,
                'color': 0.9,
                'material': 0,
                'defects': 0.7,
              },
            }),
          },
        ],
      },
    },
  ],
  'usageMetadata': {'promptTokenCount': 10, 'candidatesTokenCount': 5},
};

ProductListing _listing() => ProductListing(
  id: 'group-1',
  sourceSignature: 'signature',
  displayOrder: 1,
  photos: [
    PhotoAsset(
      path: r'C:\photos\bag.jpg',
      fileName: 'bag.jpg',
      modifiedAt: DateTime.utc(2026),
    ),
  ],
  productName: '상품 1',
  categoryId: null,
  gender: null,
  category: null,
  item: null,
  categoryDisplayPath: null,
  size: '',
  condition: 3,
  description: '',
  priceKrw: 3000,
  tags: '',
  userContext: '검정색 여성용 숄더백',
);

final class _GoogleKeyReader implements GoogleAiCredentialReader {
  const _GoogleKeyReader();
  static const key = 'AQ-google-test-key-12345678901234567890';
  @override
  Future<String?> read() async => key;
}

final class _ImageProvider implements ProductAutoFillImageProvider {
  const _ImageProvider();
  @override
  Future<Uint8List> compressedImage(PhotoAsset photo) async =>
      Uint8List.fromList([1, 2, 3]);
}
