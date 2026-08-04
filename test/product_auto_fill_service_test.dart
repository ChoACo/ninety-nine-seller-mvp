import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:ninety_nine_seller_mvp/catalog/bunjang_clothing_category.dart';
import 'package:ninety_nine_seller_mvp/models/photo_asset.dart';
import 'package:ninety_nine_seller_mvp/models/product_auto_fill.dart';
import 'package:ninety_nine_seller_mvp/models/product_listing.dart';
import 'package:ninety_nine_seller_mvp/models/product_visual_facts.dart';
import 'package:ninety_nine_seller_mvp/models/seller_work_mode.dart';
import 'package:ninety_nine_seller_mvp/services/image_processing/image_worker_pool.dart';
import 'package:ninety_nine_seller_mvp/services/openrouter/openrouter_credential_store.dart';
import 'package:ninety_nine_seller_mvp/services/product_auto_fill_service.dart';
import 'package:ninety_nine_seller_mvp/services/product_visual_fact_service.dart';
import 'package:ninety_nine_seller_mvp/utils/cancellation_token.dart';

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

  test(
    'hybrid analyzer restores grounded gender and photo roles',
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
        credentialReader: const _CredentialReader(),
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
    'hybrid analyzer keeps grounded auto-fill when the text API output is invalid',
    () async {
      final analyzer = HybridProductAutoFillAnalyzer(
        visualFactExtractor: const _VisualFactExtractor(),
        textApi: const _FailingTextApi(
          ProductAutoFillException('상품 자동 입력 응답을 검증하지 못했습니다.'),
        ),
        credentialReader: const _CredentialReader(),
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
      expect(result.reviewReason, contains('시각 팩트'));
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

final class _ResultApi implements ProductAutoFillApi {
  _ResultApi(this.result);

  final ProductAutoFillResult result;

  @override
  Future<ProductAutoFillResult> classify(
    ProductAutoFillRequest request, {
    required String apiKey,
    CancellationToken? cancellationToken,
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
    CancellationToken? cancellationToken,
  }) => Future<ProductAutoFillResult>.error(error);
}

final class _VisualFactExtractor implements ProductVisualFactExtractor {
  const _VisualFactExtractor();

  @override
  Future<ProductVisualFacts> extract(
    ProductListing product, {
    CancellationToken? cancellationToken,
  }) async {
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

final class _CredentialReader implements OpenRouterCredentialReader {
  const _CredentialReader();

  @override
  Future<String?> read() async =>
      'sk-or-v1-test-local-abcdefghijklmnopqrstuvwxyz123456';
}
