import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ninety_nine_seller_mvp/models/photo_asset.dart';
import 'package:ninety_nine_seller_mvp/models/product_listing.dart';
import 'package:ninety_nine_seller_mvp/services/openrouter/api_quota_monitor.dart';
import 'package:ninety_nine_seller_mvp/services/openrouter/ensemble_visual_fact_extractor.dart';
import 'package:ninety_nine_seller_mvp/services/openrouter/openrouter_credential_store.dart';
import 'package:ninety_nine_seller_mvp/services/openrouter/resilient_llm_client.dart';
import 'package:ninety_nine_seller_mvp/services/openrouter/unified_llm_client.dart';
import 'package:ninety_nine_seller_mvp/services/product_auto_fill_service.dart';

const _testKey = 'sk-or-v1-test-local-key-abcdefghijklmnopqrstuvwxyz';

final class _MemoryOpenRouterReader implements OpenRouterCredentialReader {
  const _MemoryOpenRouterReader([this.key]);

  final String? key;

  @override
  Future<String?> read() async => key;
}

final class _FakeImageProvider implements ProductAutoFillImageProvider {
  const _FakeImageProvider();

  @override
  Future<Uint8List> compressedImage(PhotoAsset photo) async =>
      Uint8List.fromList(const [1, 2, 3]);
}

ProductListing _listing() => const ProductListing(
  id: 'product-1',
  sourceSignature: 'src',
  displayOrder: 0,
  photos: [
    PhotoAsset(
      path: r'C:\tmp\photo.jpg',
      fileName: 'photo.jpg',
      modifiedAt: null,
    ),
  ],
  productName: '테스트 상품',
  categoryId: null,
  gender: null,
  category: null,
  item: null,
  categoryDisplayPath: null,
  size: 'M',
  condition: 4,
  description: '테스트 상품 설명',
  priceKrw: 10000,
  tags: '',
  userContext: '',
);

Map<String, Object?> _factsBody({
  required String rawBrand,
  required String rawSize,
  required double brandConfidence,
  required double sizeConfidence,
}) => <String, Object?>{
  'choices': [
    {
      'message': {
        'content': jsonEncode(<String, Object?>{
          'productGroupId': 'product-1',
          'rawBrand': rawBrand,
          'rawSize': rawSize,
          'productType': '반팔티셔츠',
          'gender': 'female',
          'genderEvidence': ['여성 라벨'],
          'femaleShapeSignals': ['cropped_length'],
          'primaryColor': '화이트',
          'pattern': null,
          'material': '면',
          'features': ['긴팔'],
          'defects': <Object?>[],
          'photoRoles': ['fullGarment'],
          'confidences': <String, Object?>{
            'brand': brandConfidence,
            'size': sizeConfidence,
            'productType': 0.85,
            'gender': 0.9,
            'color': 0.8,
            'material': 0.8,
            'defects': 0,
          },
        }),
      },
    },
  ],
  'usage': {'prompt_tokens': 10, 'completion_tokens': 4},
};

void main() {
  tearDown(ApiQuotaMonitor.resetForTesting);

  test('adopts only matching OCR and drops conflicting size labels', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final modelsSeen = <String>[];
    server.listen((request) async {
      final body = Map<String, Object?>.from(
        jsonDecode(await utf8.decoder.bind(request).join()) as Map,
      );
      final model = body['model'] as String;
      modelsSeen.add(model);
      request.response
        ..statusCode = HttpStatus.ok
        ..headers.contentType = ContentType.json;
      if (model.contains('qwen')) {
        request.response.write(jsonEncode(_factsBody(
          rawBrand: 'NIKE',
          rawSize: 'L',
          brandConfidence: 0.9,
          sizeConfidence: 0.8,
        )));
      } else {
        request.response.write(jsonEncode(_factsBody(
          rawBrand: 'NIKE',
          rawSize: 'M',
          brandConfidence: 0.8,
          sizeConfidence: 0.7,
        )));
      }
      await request.response.close();
    });

    final extractor = EnsembleVisualFactExtractor(
      client: ResilientLlmClient(
        client: UnifiedLlmClient(
          endpoint: Uri.parse('http://127.0.0.1:${server.port}/v1/chat/completions'),
          allowInsecureLoopbackForTests: true,
        ),
      ),
      credentialReader: const _MemoryOpenRouterReader(_testKey),
      imageProvider: const _FakeImageProvider(),
    );

    final facts = await extractor.extract(_listing());

    expect(modelsSeen.toSet(), hasLength(2));
    expect(facts.rawBrand, 'NIKE');
    expect(facts.rawSize, isNull);
    expect(facts.productType, '반팔티셔츠');
    expect(facts.gender, 'female');
    expect(facts.confidences['brand'], 0.9);
    expect(facts.confidences['size'], 0);
    expect(facts.confidences['ensembleConflict'], 0.5);
  });

  test('keeps a surviving member when the other model fails', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) async {
      final body = Map<String, Object?>.from(
        jsonDecode(await utf8.decoder.bind(request).join()) as Map,
      );
      final model = body['model'] as String;
      request.response.headers.contentType = ContentType.json;
      if (model.contains('qwen')) {
        request.response.statusCode = HttpStatus.ok;
        request.response.write(jsonEncode(_factsBody(
          rawBrand: 'NIKE',
          rawSize: 'L',
          brandConfidence: 0.9,
          sizeConfidence: 0.8,
        )));
      } else {
        request.response.statusCode = HttpStatus.internalServerError;
        request.response.write(jsonEncode({'error': {'message': 'boom'}}));
      }
      await request.response.close();
    });

    final extractor = EnsembleVisualFactExtractor(
      client: ResilientLlmClient(
        client: UnifiedLlmClient(
          endpoint: Uri.parse('http://127.0.0.1:${server.port}/v1/chat/completions'),
          allowInsecureLoopbackForTests: true,
        ),
      ),
      credentialReader: const _MemoryOpenRouterReader(_testKey),
      imageProvider: const _FakeImageProvider(),
    );

    final facts = await extractor.extract(_listing());

    expect(facts.rawBrand, 'NIKE');
    expect(facts.rawSize, 'L');
    expect(facts.confidences.containsKey('ensembleConflict'), isFalse);
  });

  test('throws a safe error when every member fails', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) async {
      await utf8.decoder.bind(request).join();
      request.response
        ..statusCode = HttpStatus.tooManyRequests
        ..headers.contentType = ContentType.json
        ..write(jsonEncode({'error': {'message': 'rate limited'}}));
      await request.response.close();
    });

    final extractor = EnsembleVisualFactExtractor(
      client: ResilientLlmClient(
        client: UnifiedLlmClient(
          endpoint: Uri.parse('http://127.0.0.1:${server.port}/v1/chat/completions'),
          allowInsecureLoopbackForTests: true,
        ),
      ),
      credentialReader: const _MemoryOpenRouterReader(_testKey),
      imageProvider: const _FakeImageProvider(),
    );

    await expectLater(
      extractor.extract(_listing()),
      throwsA(isA<ProductAutoFillException>()),
    );
  });
}
