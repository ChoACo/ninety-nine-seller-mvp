import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:ninety_nine_seller_mvp/catalog/bunjang_clothing_category.dart';
import 'package:ninety_nine_seller_mvp/config/product_auto_fill_config.dart';
import 'package:ninety_nine_seller_mvp/models/photo_asset.dart';
import 'package:ninety_nine_seller_mvp/models/product_auto_fill.dart';
import 'package:ninety_nine_seller_mvp/models/product_listing.dart';
import 'package:ninety_nine_seller_mvp/models/product_visual_facts.dart';
import 'package:ninety_nine_seller_mvp/models/seller_work_mode.dart';
import 'package:ninety_nine_seller_mvp/services/openai_credential_store.dart';
import 'package:ninety_nine_seller_mvp/services/image_processing/image_worker_pool.dart';
import 'package:ninety_nine_seller_mvp/services/product_auto_fill_advanced_service.dart';
import 'package:ninety_nine_seller_mvp/services/product_auto_fill_service.dart';
import 'package:ninety_nine_seller_mvp/services/product_visual_fact_service.dart';

void main() {
  test('a high-confidence normalized size is usable without raw size text', () {
    const result = ProductAutoFillResult(
      productGroupId: 'group-1',
      categoryId: null,
      suggestedCategoryIds: [],
      size: 'M',
      brand: null,
      primaryColor: null,
      material: null,
      recommendedSize: null,
      detectedCondition: ProductDetectedCondition.review,
      features: [],
      defects: [],
      confidence: 0.9,
      reviewReason: null,
      fieldConfidences: {'normalizedSize': 0.9},
    );

    expect(result.hasReliableNormalizedSize, isTrue);
    expect(result.reliableNormalizedSize, 'M');
  });

  test(
    'Responses request is structured, bounded and has no search tool',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final received = <String, Object?>{};
      final handled = server.first.then((request) async {
        received['authorization'] = request.headers.value(
          HttpHeaders.authorizationHeader,
        );
        received['body'] = jsonDecode(await utf8.decoder.bind(request).join());
        request.response
          ..statusCode = HttpStatus.ok
          ..headers.contentType = ContentType.json
          ..write(
            jsonEncode({
              'output': [
                {
                  'type': 'message',
                  'content': [
                    {
                      'type': 'output_text',
                      'text': jsonEncode({
                        'productGroupId': 'group-1',
                        'categoryId': '310260100',
                        'suggestedCategoryIds': ['310260100'],
                        'size': 'M',
                        'brand': 'Stone Island',
                        'rawBrand': 'STONE ISLAND',
                        'rawSize': 'M',
                        'productType': '반팔 티셔츠',
                        'gender': 'female',
                        'primaryColor': '블랙',
                        'material': 'Cotton',
                        'recommendedSize': null,
                        'condition': 'light_wear',
                        'features': ['와펜'],
                        'defects': [],
                        'confidence': 0.94,
                        'reviewReason': null,
                        'fieldConfidences': {
                          'brand': 0.98,
                          'productType': 0.92,
                          'gender': 0.88,
                          'category': 0.94,
                          'rawSize': 0.96,
                          'normalizedSize': 0.96,
                          'recommendedSize': 0.1,
                          'color': 0.9,
                        },
                        'photoRoles': ['fullGarment', 'brandLabel'],
                      }),
                    },
                  ],
                },
              ],
            }),
          );
        await request.response.close();
      });
      final api = OpenAiProductAutoFillApi(
        endpoint: Uri.parse('http://127.0.0.1:${server.port}/v1/responses'),
        allowInsecureLoopbackForTests: true,
      );
      const apiKey = 'sk-local-test-autofill-abcdefghijklmnopqrstuvwxyz123456';

      final result = await api.classify(
        ProductAutoFillRequest(
          productGroupId: 'group-1',
          model: ProductAutoFillConfig.defaultModel,
          allowedCategories: [_category],
          images: [
            ProductAutoFillImage(
              id: 'front',
              jpegBytes: Uint8List.fromList([1, 2, 3]),
              detail: 'low',
            ),
            ProductAutoFillImage(
              id: 'label',
              jpegBytes: Uint8List.fromList([4, 5, 6]),
              detail: 'high',
            ),
          ],
        ),
        apiKey: apiKey,
      );
      await handled;

      expect(result.categoryId, _category.categoryId);
      expect(result.material, 'Cotton');
      expect(result.productType, '반팔 티셔츠');
      expect(result.gender, ProductDetectedGender.female);
      expect(result.rawBrand, 'STONE ISLAND');
      expect(result.fieldConfidences['brand'], 0.98);
      expect(result.photoRoles, ['fullGarment', 'brandLabel']);
      expect(result.detectedCondition, ProductDetectedCondition.lightWear);
      expect(result.defects, isEmpty);
      expect(received['authorization'], 'Bearer $apiKey');
      final body = received['body']! as Map<String, dynamic>;
      expect(body['model'], ProductAutoFillConfig.defaultModel);
      expect(body['store'], isFalse);
      expect(
        body['max_output_tokens'],
        ProductAutoFillConfig.maximumOutputTokens,
      );
      expect(body.containsKey('tools'), isFalse);
      expect(body['reasoning'], {'effort': 'minimal'});
      final input = body['input']! as List<dynamic>;
      final developer = input.first as Map<String, dynamic>;
      final developerText =
          ((developer['content'] as List<dynamic>).first
                  as Map<String, dynamic>)['text']
              as String;
      expect(developerText, contains('${_category.categoryId}|'));
      expect(developerText, contains('가격을 계산하거나 검색하지 않는다'));
      expect(developerText, contains('실측 치수'));
      expect(developerText, contains('Stone Island=스톤아일랜드'));
      expect(developerText, contains('rawBrand와 rawSize'));
      final user = input.last as Map<String, dynamic>;
      final images = (user['content'] as List<dynamic>)
          .whereType<Map<String, dynamic>>()
          .where((entry) => entry['type'] == 'input_image')
          .toList();
      expect(images.map((entry) => entry['detail']), ['low', 'high']);
      final format =
          (body['text'] as Map<String, dynamic>)['format']
              as Map<String, dynamic>;
      expect(format['type'], 'json_schema');
      expect(format['strict'], isTrue);
      final schema = format['schema'] as Map<String, dynamic>;
      final properties = schema['properties'] as Map<String, dynamic>;
      final photoRoles = properties['photoRoles'] as Map<String, dynamic>;
      expect(photoRoles['minItems'], 2);
      expect(photoRoles['maxItems'], 2);
    },
  );

  test('HTTP 400 exposes only a safe provider error category', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final handled = server.first.then((request) async {
      await utf8.decoder.bind(request).join();
      request.response
        ..statusCode = HttpStatus.badRequest
        ..headers.contentType = ContentType.json
        ..write(
          jsonEncode({
            'error': {
              'message': 'sensitive provider diagnostic',
              'type': 'invalid_request_error',
              'param': 'reasoning.effort',
              'code': 'unsupported_value',
            },
          }),
        );
      await request.response.close();
    });
    final api = OpenAiProductAutoFillApi(
      endpoint: Uri.parse('http://127.0.0.1:${server.port}/v1/responses'),
      allowInsecureLoopbackForTests: true,
    );

    await expectLater(
      api.classify(
        const ProductAutoFillRequest(
          productGroupId: 'group-1',
          model: ProductAutoFillConfig.defaultModel,
          allowedCategories: [_category],
          images: <ProductAutoFillImage>[],
        ),
        apiKey: 'sk-local-test-autofill-abcdefghijklmnopqrstuvwxyz123456',
      ),
      throwsA(
        isA<ProductAutoFillException>()
            .having(
              (error) => error.message,
              'message',
              '상품 자동 입력 실패 (HTTP 400: 추론 옵션 호환 오류)',
            )
            .having(
              (error) => error.message,
              'redacted provider message',
              isNot(contains('sensitive provider diagnostic')),
            ),
      ),
    );
    await handled;
  });

  test(
    'an output-limit response is retried once with recovery capacity',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final receivedLimits = <int>[];
      final handled = () async {
        var attempt = 0;
        await for (final request in server.take(2)) {
          attempt++;
          final body = jsonDecode(await utf8.decoder.bind(request).join());
          receivedLimits.add(body['max_output_tokens'] as int);
          request.response.headers.contentType = ContentType.json;
          if (attempt == 1) {
            request.response.write(
              jsonEncode({
                'status': 'incomplete',
                'incomplete_details': {'reason': 'max_output_tokens'},
                'output': const <Object?>[],
                'usage': {'input_tokens': 100, 'output_tokens': 1000},
              }),
            );
          } else {
            request.response.write(
              jsonEncode({
                'status': 'completed',
                'output': [
                  {
                    'type': 'message',
                    'content': [
                      {
                        'type': 'output_text',
                        'text': jsonEncode({
                          'productGroupId': 'model-copied-wrong-id',
                          'categoryId': _category.categoryId,
                          'suggestedCategoryIds': [_category.categoryId],
                          'gender': 'female',
                          'condition': 'good',
                          'confidence': 0.9,
                          'descriptionDraft': List.filled(1300, 'x').join(),
                        }),
                      },
                    ],
                  },
                ],
                'usage': {'input_tokens': 100, 'output_tokens': 500},
              }),
            );
          }
          await request.response.close();
        }
      }();
      final api = OpenAiProductAutoFillApi(
        endpoint: Uri.parse('http://127.0.0.1:${server.port}/v1/responses'),
        allowInsecureLoopbackForTests: true,
      );

      final result = await api.classify(
        const ProductAutoFillRequest(
          productGroupId: 'group-1',
          model: ProductAutoFillConfig.defaultModel,
          allowedCategories: [_category],
          images: <ProductAutoFillImage>[],
        ),
        apiKey: 'sk-local-test-autofill-abcdefghijklmnopqrstuvwxyz123456',
      );
      await handled;

      expect(receivedLimits, [
        ProductAutoFillConfig.maximumOutputTokens,
        ProductAutoFillConfig.recoveryMaximumOutputTokens,
      ]);
      expect(result.productGroupId, 'group-1');
      expect(result.descriptionDraft, hasLength(1200));
      expect(result.categoryId, _category.categoryId);
    },
  );

  test(
    'analyzer sends only first and final two photos with two decoders',
    () async {
      final api = _RecordingApi();
      final images = _ConcurrencyImageProvider();
      final analyzer = OpenAiProductAutoFillAnalyzer(
        api: api,
        credentialReader: const _CredentialReader(),
        imageProvider: images,
        model: 'test-model',
      );

      await analyzer.analyze(_listing(photoCount: 7), const [_category]);

      expect(images.fileNames, ['photo-1.jpg', 'photo-6.jpg', 'photo-7.jpg']);
      expect(images.maximumActive, lessThanOrEqualTo(2));
      expect(api.request!.images, hasLength(3));
      expect(api.request!.userContext, '라벨 표기 여성용');
      expect(api.request!.currentCategoryId, isNull);
      expect(api.request!.userProductName, isEmpty);
      expect(api.request!.userSize, isNull);
      expect(api.request!.userCondition, isNull);
      expect(api.request!.images.map((image) => image.detail), [
        'low',
        'high',
        'high',
      ]);
    },
  );

  test(
    'local image providers route preparation through the shared worker pool',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'product-image-worker-',
      );
      addTearDown(() => directory.delete(recursive: true));
      final source = img.encodePng(img.Image(width: 4, height: 4));
      final photos = <PhotoAsset>[];
      for (var index = 0; index < 8; index++) {
        final file = File(
          '${directory.path}${Platform.pathSeparator}$index.png',
        );
        await file.writeAsBytes(source);
        photos.add(
          PhotoAsset(
            path: file.path,
            fileName: '$index.png',
            modifiedAt: await file.lastModified(),
          ),
        );
      }
      final pool = ImageWorkerPool(
        workerCount: 2,
        maximumConcurrentDecodes: 2,
        maximumQueuedTasks: 2,
      );
      addTearDown(pool.close);
      final first = LocalProductAutoFillImageProvider(workerPool: pool);
      final second = LocalProductAutoFillImageProvider(workerPool: pool);

      final prepared = await Future.wait([
        for (var index = 0; index < photos.length; index++)
          (index.isEven ? first : second).compressedImage(photos[index]),
      ]);

      expect(prepared, hasLength(8));
      expect(prepared.every((bytes) => img.decodeJpg(bytes) != null), isTrue);
      first.clearTemporaryCache();
      second.clearTemporaryCache();
    },
  );

  test('only an explicitly edited size is sent as user evidence', () async {
    final api = _RecordingApi();
    final analyzer = OpenAiProductAutoFillAnalyzer(
      api: api,
      credentialReader: const _CredentialReader(),
      imageProvider: _ConcurrencyImageProvider(),
      model: 'test-model',
    );
    final product = _listing(photoCount: 1).copyWith(
      size: ' XL ',
      manuallyEditedFields: const <ProductListingField>{
        ProductListingField.size,
      },
    );

    await analyzer.analyze(product, const [_category]);

    expect(api.request!.userSize, 'XL');
  });

  test('missing credential stops before decoding any image', () async {
    final images = _ConcurrencyImageProvider();
    final analyzer = OpenAiProductAutoFillAnalyzer(
      api: _RecordingApi(),
      credentialReader: const _MissingCredentialReader(),
      imageProvider: images,
    );

    await expectLater(
      analyzer.analyze(_listing(photoCount: 1), const [_category]),
      throwsA(isA<ProductAutoFillException>()),
    );
    expect(images.fileNames, isEmpty);
  });

  test(
    'advanced selector chooses evidence photos from the whole group',
    () async {
      final api = _RecordingApi();
      final advanced = _AdvancedApi(
        selection: const ProductPhotoRoleSelection(
          overallPhotoId: 'photo-2',
          brandPhotoId: 'photo-4',
          sizePhotoId: 'photo-6',
        ),
      );
      final images = _ContactSheetImageProvider();
      final analyzer = OpenAiProductAutoFillAnalyzer(
        api: api,
        advancedApi: advanced,
        credentialReader: const _CredentialReader(),
        imageProvider: images,
        model: 'test-model',
      );

      final result = await analyzer.analyze(_listing(photoCount: 7), const [
        _category,
      ]);

      expect(images.contactSheetFileNames, [
        for (var index = 1; index <= 7; index++) 'photo-$index.jpg',
      ]);
      expect(images.fileNames, ['photo-2.jpg', 'photo-4.jpg', 'photo-6.jpg']);
      expect(api.request!.images.map((image) => image.detail), [
        'low',
        'high',
        'high',
      ]);
      expect(advanced.selectionCount, 1);
      expect(advanced.recoveryCount, 0);
      expect(result.reliableNormalizedSize, 'M');
      expect(images.clearCount, 1);
    },
  );

  test(
    'partial role selection fills the missing role before spare photos',
    () async {
      final api = _RecordingApi();
      final advanced = _AdvancedApi(
        selection: const ProductPhotoRoleSelection(
          overallPhotoId: 'photo-2',
          brandPhotoId: 'photo-4',
          sizePhotoId: null,
        ),
      );
      final images = _ContactSheetImageProvider();
      final analyzer = OpenAiProductAutoFillAnalyzer(
        api: api,
        advancedApi: advanced,
        credentialReader: const _CredentialReader(),
        imageProvider: images,
        model: 'test-model',
      );

      await analyzer.analyze(_listing(photoCount: 7), const [_category]);

      expect(images.fileNames, ['photo-2.jpg', 'photo-4.jpg', 'photo-7.jpg']);
      expect(api.request!.images.map((image) => image.detail), [
        'low',
        'high',
        'high',
      ]);
    },
  );

  test(
    'advanced selection failure falls back without failing analysis',
    () async {
      final api = _RecordingApi();
      final advanced = _AdvancedApi(
        selection: const ProductPhotoRoleSelection(
          overallPhotoId: null,
          brandPhotoId: null,
          sizePhotoId: null,
        ),
        failSelection: true,
      );
      final images = _ContactSheetImageProvider();
      final analyzer = OpenAiProductAutoFillAnalyzer(
        api: api,
        advancedApi: advanced,
        credentialReader: const _CredentialReader(),
        imageProvider: images,
        model: 'test-model',
      );

      await analyzer.analyze(_listing(photoCount: 7), const [_category]);

      expect(images.fileNames, ['photo-1.jpg', 'photo-6.jpg', 'photo-7.jpg']);
      expect(api.request!.images, hasLength(3));
    },
  );

  test(
    'missing brand and size are recovered once from selected labels',
    () async {
      final api = _ResultApi(
        const ProductAutoFillResult(
          productGroupId: 'group-1',
          categoryId: '310260100',
          suggestedCategoryIds: ['310260100'],
          size: 'Free',
          brand: null,
          rawBrand: null,
          rawSize: null,
          productType: '반팔 티셔츠',
          gender: ProductDetectedGender.female,
          primaryColor: '네이비',
          material: '면',
          recommendedSize: null,
          detectedCondition: ProductDetectedCondition.good,
          features: ['로고'],
          defects: [],
          confidence: 0.94,
          reviewReason: null,
          fieldConfidences: {
            'brand': 0.2,
            'productType': 0.94,
            'gender': 0.9,
            'category': 0.95,
            'rawSize': 0,
            'normalizedSize': 0.4,
            'recommendedSize': 0,
            'color': 0.9,
          },
          photoRoles: ['fullGarment', 'brandLabel', 'sizeLabel'],
        ),
      );
      final advanced = _AdvancedApi(
        selection: const ProductPhotoRoleSelection(
          overallPhotoId: 'photo-1',
          brandPhotoId: 'photo-4',
          sizePhotoId: 'photo-5',
        ),
        recovery: const ProductAutoFillRecoveryResult(
          productGroupId: 'group-1',
          brand: 'eider',
          rawBrand: 'eider',
          normalizedSize: 'L',
          rawSize: '호칭: L',
          fieldConfidences: {
            'brand': 0.98,
            'rawSize': 0.99,
            'normalizedSize': 0.98,
          },
        ),
      );
      final analyzer = OpenAiProductAutoFillAnalyzer(
        api: api,
        advancedApi: advanced,
        credentialReader: const _CredentialReader(),
        imageProvider: _ContactSheetImageProvider(),
        model: 'test-model',
      );

      final result = await analyzer.analyze(_listing(photoCount: 7), const [
        _category,
      ]);

      expect(advanced.recoveryCount, 1);
      expect(advanced.lastRecovery!.recoverBrand, isTrue);
      expect(advanced.lastRecovery!.recoverSize, isTrue);
      expect(advanced.lastRecovery!.images, hasLength(2));
      expect(
        (analyzer.imageProvider as _ContactSheetImageProvider)
            .recoveryFileNames,
        ['photo-4.jpg', 'photo-5.jpg'],
      );
      expect(result.brand, 'eider');
      expect(result.rawBrand, 'eider');
      expect(result.rawSize, '호칭: L');
      expect(result.reliableNormalizedSize, 'L');
    },
  );

  test('low-confidence recovery cannot replace the initial evidence', () async {
    final api = _ResultApi(
      const ProductAutoFillResult(
        productGroupId: 'group-1',
        categoryId: '310260100',
        suggestedCategoryIds: ['310260100'],
        size: 'M',
        brand: 'Nike',
        rawBrand: 'NIKE',
        rawSize: 'M',
        primaryColor: '블랙',
        material: '면',
        recommendedSize: null,
        detectedCondition: ProductDetectedCondition.good,
        features: [],
        defects: [],
        confidence: 0.9,
        reviewReason: null,
        fieldConfidences: {'brand': 0.7, 'rawSize': 0.7, 'normalizedSize': 0.7},
        photoRoles: ['fullGarment', 'brandLabel', 'sizeLabel'],
      ),
    );
    final advanced = _AdvancedApi(
      selection: const ProductPhotoRoleSelection(
        overallPhotoId: 'photo-1',
        brandPhotoId: 'photo-4',
        sizePhotoId: 'photo-5',
      ),
      recovery: const ProductAutoFillRecoveryResult(
        productGroupId: 'group-1',
        brand: 'Adidas',
        rawBrand: 'ADIDAS',
        normalizedSize: 'L',
        rawSize: 'L',
        fieldConfidences: {'brand': 0.2, 'rawSize': 0.3, 'normalizedSize': 0.3},
      ),
    );
    final analyzer = OpenAiProductAutoFillAnalyzer(
      api: api,
      advancedApi: advanced,
      credentialReader: const _CredentialReader(),
      imageProvider: _ContactSheetImageProvider(),
      model: 'test-model',
    );

    final result = await analyzer.analyze(_listing(photoCount: 7), const [
      _category,
    ]);

    expect(advanced.recoveryCount, 1);
    expect(result.brand, 'Nike');
    expect(result.rawBrand, 'NIKE');
    expect(result.size, 'M');
    expect(result.rawSize, 'M');
    expect(result.hasReliableNormalizedSize, isFalse);
  });

  test('explicit user size skips unnecessary size recovery', () async {
    final api = _ResultApi(
      const ProductAutoFillResult(
        productGroupId: 'group-1',
        categoryId: '310260100',
        suggestedCategoryIds: ['310260100'],
        size: null,
        brand: 'Nike',
        rawBrand: 'NIKE',
        rawSize: null,
        primaryColor: '블랙',
        material: '면',
        recommendedSize: null,
        detectedCondition: ProductDetectedCondition.good,
        features: [],
        defects: [],
        confidence: 0.9,
        reviewReason: null,
        fieldConfidences: {'brand': 0.95, 'rawSize': 0, 'normalizedSize': 0},
        photoRoles: ['fullGarment', 'brandLabel', 'sizeLabel'],
      ),
    );
    final advanced = _AdvancedApi(
      selection: const ProductPhotoRoleSelection(
        overallPhotoId: 'photo-1',
        brandPhotoId: 'photo-4',
        sizePhotoId: 'photo-5',
      ),
    );
    final analyzer = OpenAiProductAutoFillAnalyzer(
      api: api,
      advancedApi: advanced,
      credentialReader: const _CredentialReader(),
      imageProvider: _ContactSheetImageProvider(),
      model: 'test-model',
    );
    final product = _listing(photoCount: 7).copyWith(
      size: 'XL',
      manuallyEditedFields: const <ProductListingField>{
        ProductListingField.size,
      },
    );

    await analyzer.analyze(product, const [_category]);

    expect(advanced.recoveryCount, 0);
  });

  test(
    'hybrid analyzer restores grounded gender and Gemini photo roles',
    () async {
      final analyzer = HybridProductAutoFillAnalyzer(
        visualFactExtractor: const _VisualFactExtractor(),
        textApi: _ResultApi(
          const ProductAutoFillResult(
            productGroupId: 'group-1',
            categoryId: null,
            suggestedCategoryIds: ['310260100'],
            size: 'M',
            brand: 'Stone Island',
            rawBrand: 'STONE ISLAND',
            rawSize: 'M 095',
            productType: '반팔 티셔츠',
            gender: ProductDetectedGender.review,
            primaryColor: '네이비',
            material: '면',
            recommendedSize: null,
            detectedCondition: ProductDetectedCondition.good,
            features: [],
            defects: [],
            confidence: 0.95,
            reviewReason: '성별 근거 부족',
            fieldConfidences: {'gender': 0.2, 'category': 0.95},
          ),
        ),
        openAiCredentialReader: const _CredentialReader(),
        contextProvider: () => const ProductAutoFillPipelineContext(
          workMode: SellerWorkMode.band,
          sellerNotice: '',
          pricingDescription: '',
        ),
        model: 'test-model',
      );

      final result = await analyzer.analyze(_listing(photoCount: 2), const [
        _category,
        _maleCategory,
      ]);

      expect(result.gender, ProductDetectedGender.male);
      expect(result.fieldConfidences['gender'], 0.49);
      expect(result.categoryId, _maleCategory.categoryId);
      expect(result.fieldConfidences['category'], 0.49);
      expect(result.confidence, 0.49);
      expect(result.strictCategoryAssignment, isTrue);
      expect(result.genderTieBreaker, isTrue);
      expect(result.photoRoles, ['fullGarment', 'sizeLabel']);
    },
  );

  test(
    'hybrid analyzer keeps grounded auto-fill when OpenAI output is invalid',
    () async {
      final analyzer = HybridProductAutoFillAnalyzer(
        visualFactExtractor: const _VisualFactExtractor(),
        textApi: const _FailingTextApi(
          ProductAutoFillException('상품 자동 입력 응답을 검증하지 못했습니다.'),
        ),
        openAiCredentialReader: const _CredentialReader(),
        contextProvider: () => const ProductAutoFillPipelineContext(
          workMode: SellerWorkMode.band,
          sellerNotice: '',
          pricingDescription: '',
        ),
        model: 'test-model',
      );

      final result = await analyzer.analyze(_listing(photoCount: 2), const [
        _category,
        _maleCategory,
      ]);

      expect(result.categoryId, _maleCategory.categoryId);
      expect(result.productType, '반팔 티셔츠');
      expect(result.rawBrand, 'STONE ISLAND');
      expect(result.rawSize, 'M 095');
      expect(result.gender, ProductDetectedGender.male);
      expect(result.strictCategoryAssignment, isTrue);
      expect(result.genderTieBreaker, isTrue);
      expect(result.reviewReason, contains('Gemini 팩트'));
    },
  );
}

const _category = BunjangClothingCategory(
  categoryId: '310260100',
  gender: '여성의류',
  category: '상의',
  item: '반팔 티셔츠',
  displayPath: '여성의류 > 상의 > 반팔 티셔츠',
);

const _maleCategory = BunjangClothingCategory(
  categoryId: '320210100',
  gender: '남성의류',
  category: '상의',
  item: '반팔 티셔츠',
  displayPath: '남성의류 > 상의 > 반팔 티셔츠',
);

ProductListing _listing({required int photoCount}) {
  return ProductListing(
    id: 'group-1',
    sourceSignature: 'signature',
    displayOrder: 1,
    photos: [
      for (var index = 1; index <= photoCount; index++)
        PhotoAsset(
          path: 'C:\\photos\\photo-$index.jpg',
          fileName: 'photo-$index.jpg',
          modifiedAt: DateTime.utc(2026, 7, 30),
        ),
    ],
    productName: '상품 1',
    categoryId: null,
    gender: null,
    category: null,
    item: null,
    categoryDisplayPath: null,
    size: 'Free',
    condition: 3,
    description: '중고 의류 상품입니다. 사진으로 상태를 확인해 주세요.',
    priceKrw: 3000,
    tags: '',
    userContext: '라벨 표기 여성용',
  );
}

final class _RecordingApi implements ProductAutoFillApi {
  ProductAutoFillRequest? request;

  @override
  Future<ProductAutoFillResult> classify(
    ProductAutoFillRequest request, {
    required String apiKey,
  }) async {
    this.request = request;
    return ProductAutoFillResult(
      productGroupId: request.productGroupId,
      categoryId: _category.categoryId,
      suggestedCategoryIds: [_category.categoryId],
      size: 'M',
      brand: 'Brand',
      rawBrand: 'BRAND',
      rawSize: 'M',
      primaryColor: 'Black',
      material: 'Cotton',
      recommendedSize: null,
      detectedCondition: ProductDetectedCondition.lightWear,
      features: const ['로고'],
      defects: const [],
      confidence: 0.9,
      reviewReason: null,
      fieldConfidences: const {
        'brand': 0.95,
        'rawSize': 0.96,
        'normalizedSize': 0.96,
      },
    );
  }
}

final class _ResultApi implements ProductAutoFillApi {
  _ResultApi(this.result);

  final ProductAutoFillResult result;

  @override
  Future<ProductAutoFillResult> classify(
    ProductAutoFillRequest request, {
    required String apiKey,
  }) async {
    return result;
  }
}

final class _FailingTextApi implements ProductAutoFillApi {
  const _FailingTextApi(this.error);

  final ProductAutoFillException error;

  @override
  Future<ProductAutoFillResult> classify(
    ProductAutoFillRequest request, {
    required String apiKey,
  }) => Future<ProductAutoFillResult>.error(error);
}

final class _VisualFactExtractor implements ProductVisualFactExtractor {
  const _VisualFactExtractor();

  @override
  Future<ProductVisualFacts> extract(ProductListing product) async {
    return const ProductVisualFacts(
      productGroupId: 'group-1',
      rawBrand: 'STONE ISLAND',
      rawSize: 'M 095',
      productType: '반팔 티셔츠',
      gender: 'male',
      genderEvidence: ['사이즈 라벨 095', '전체 형태'],
      primaryColor: '네이비',
      photoRoles: ['fullGarment', 'sizeLabel'],
      confidences: {'gender': 0.93},
    );
  }
}

final class _AdvancedApi implements ProductAutoFillAdvancedApi {
  _AdvancedApi({
    required this.selection,
    this.recovery,
    this.failSelection = false,
  });

  final ProductPhotoRoleSelection selection;
  final ProductAutoFillRecoveryResult? recovery;
  final bool failSelection;
  int selectionCount = 0;
  int recoveryCount = 0;
  ProductAutoFillRecoveryRequest? lastRecovery;

  @override
  Future<ProductPhotoRoleSelection> selectPhotoRoles(
    ProductPhotoRoleSelectionRequest request, {
    required String apiKey,
  }) async {
    selectionCount++;
    if (failSelection) throw StateError('selection failed');
    return selection;
  }

  @override
  Future<ProductAutoFillRecoveryResult> recoverMissingFields(
    ProductAutoFillRecoveryRequest request, {
    required String apiKey,
  }) async {
    recoveryCount++;
    lastRecovery = request;
    final value = recovery;
    if (value == null) throw StateError('recovery should not run');
    return value;
  }
}

final class _ContactSheetImageProvider
    implements
        ProductAutoFillImageProvider,
        ProductAutoFillContactSheetProvider,
        ProductAutoFillRecoveryImageProvider,
        ProductAutoFillTemporaryCache {
  final List<String> fileNames = <String>[];
  final List<String> contactSheetFileNames = <String>[];
  final List<String> recoveryFileNames = <String>[];
  int clearCount = 0;

  @override
  Future<Uint8List> buildContactSheet(List<PhotoAsset> photos) async {
    contactSheetFileNames.addAll(photos.map((photo) => photo.fileName));
    return Uint8List.fromList([9, 8, 7]);
  }

  @override
  Future<Uint8List> compressedImage(PhotoAsset photo) async {
    fileNames.add(photo.fileName);
    return Uint8List.fromList([1, 2, 3]);
  }

  @override
  Future<Uint8List> recoveryImage(PhotoAsset photo) async {
    recoveryFileNames.add(photo.fileName);
    return Uint8List.fromList([4, 5, 6]);
  }

  @override
  void clearTemporaryCache() {
    clearCount++;
  }
}

final class _ConcurrencyImageProvider implements ProductAutoFillImageProvider {
  final List<String> fileNames = <String>[];
  int active = 0;
  int maximumActive = 0;

  @override
  Future<Uint8List> compressedImage(PhotoAsset photo) async {
    fileNames.add(photo.fileName);
    active++;
    if (active > maximumActive) maximumActive = active;
    await Future<void>.delayed(const Duration(milliseconds: 5));
    active--;
    return Uint8List.fromList([1, 2, 3]);
  }
}

final class _CredentialReader implements OpenAiCredentialReader {
  const _CredentialReader();

  @override
  Future<String?> read() async =>
      'sk-local-test-autofill-abcdefghijklmnopqrstuvwxyz123456';
}

final class _MissingCredentialReader implements OpenAiCredentialReader {
  const _MissingCredentialReader();

  @override
  Future<String?> read() async => null;
}
