import 'package:flutter_test/flutter_test.dart';
import 'package:ninety_nine_seller_mvp/catalog/bunjang_clothing_category.dart';
import 'package:ninety_nine_seller_mvp/models/photo_asset.dart';
import 'package:ninety_nine_seller_mvp/models/product_auto_fill.dart';
import 'package:ninety_nine_seller_mvp/models/product_analysis_workspace.dart';
import 'package:ninety_nine_seller_mvp/models/product_photo_group.dart';
import 'package:ninety_nine_seller_mvp/services/fixed_product_pricing_service.dart';
import 'package:ninety_nine_seller_mvp/services/product_pricing_policy.dart';

void main() {
  test(
    'photo groups become editable products and deleted products stay out',
    () {
      final workspace = ProductAnalysisWorkspace();
      final group = _group('group-1', 1, '20260714_161040.jpg');

      workspace.syncGroups([group], sourceFolderPath: r'C:\photos');

      expect(workspace.items, hasLength(1));
      expect(workspace.items.single.productName, '상품 1');
      expect(workspace.items.single.priceKrw, 0);
      expect(workspace.items.single.categoryId, isNull);
      expect(workspace.items.single.isExportReady, isFalse);

      const category = BunjangClothingCategory(
        categoryId: '310300200',
        gender: '여성의류',
        category: '아우터',
        item: '패딩',
        displayPath: '여성의류 > 아우터 > 패딩',
      );
      final updated = workspace.items.single
          .withCategory(
            category,
            priceKrw: FixedProductPricingService.priceFor(category),
          )
          .copyWith(
            size: 'Free',
            manuallyEditedFields: const <ProductListingField>{
              ProductListingField.size,
            },
          );
      workspace.updateItem(updated);

      expect(workspace.items.single.priceKrw, 5000);
      expect(workspace.items.single.isExportReady, isTrue);

      workspace.deleteItem(group.groupId);
      expect(workspace.items, isEmpty);
      workspace.syncGroups([group], sourceFolderPath: r'C:\photos');
      expect(workspace.items, isEmpty);

      workspace.restoreDeletedGroups([group]);
      expect(workspace.items, hasLength(1));
    },
  );

  test('a new source folder resets deleted product state', () {
    final workspace = ProductAnalysisWorkspace();
    final first = _group('group-1', 1, 'first.jpg');
    workspace.syncGroups([first], sourceFolderPath: r'C:\first');
    workspace.deleteItem(first.groupId);

    final second = _group('group-2', 1, 'second.jpg');
    workspace.syncGroups([second], sourceFolderPath: r'C:\second');

    expect(workspace.items.single.id, 'group-2');
  });

  test('high-confidence auto fill applies only validated local metadata', () {
    final workspace = ProductAnalysisWorkspace()
      ..syncGroups([_group('group-1', 1, 'front.jpg')], sourceFolderPath: 'p');

    workspace.applyAutoFill(
      'group-1',
      const ProductAutoFillResult(
        productGroupId: 'group-1',
        categoryId: '310300200',
        suggestedCategoryIds: ['310300200'],
        size: 'M',
        brand: 'Stone Island',
        productType: 'padding jacket',
        gender: ProductDetectedGender.female,
        rawBrand: 'STONE ISLAND',
        rawSize: 'M',
        primaryColor: 'Black',
        material: '나일론',
        recommendedSize: null,
        detectedCondition: ProductDetectedCondition.good,
        features: ['와펜', '후드'],
        defects: [],
        confidence: 0.93,
        reviewReason: null,
        fieldConfidences: {
          'brand': 0.98,
          'productType': 0.92,
          'gender': 0.93,
          'category': 0.95,
          'rawSize': 0.96,
          'normalizedSize': 0.96,
          'recommendedSize': 0.1,
          'color': 0.9,
        },
        productNameDraft: 'AI가 임의로 작성한 상품명',
      ),
      const [_femalePadding],
    );

    final item = workspace.items.single;
    expect(item.categoryId, '310300200');
    expect(item.gender, '여성의류');
    expect(item.size, 'M');
    expect(item.priceKrw, 5000);
    expect(item.productName, '[스톤아일랜드] 블랙 패딩 M');
    expect(item.description, contains('- 상품 구분 : 여성'));
    expect(item.description, contains('- 판매가 : 5,000원'));
    expect(item.description, contains('- 소재 : 나일론'));
    expect(item.tags.split(' '), hasLength(5));
    expect(item.tags.split(' ').every((tag) => tag.runes.length <= 9), isTrue);
    expect(item.autoFillStatus, ProductAutoFillStatus.applied);
  });

  test('Bunjang workspace applies its price policy during auto fill', () {
    final workspace = ProductAnalysisWorkspace(
      pricingPolicy: const BunjangProductPricingPolicy(),
    )..syncGroups([_group('group-1', 1, 'front.jpg')], sourceFolderPath: 'p');

    workspace.applyAutoFill(
      'group-1',
      const ProductAutoFillResult(
        productGroupId: 'group-1',
        categoryId: '310300400',
        suggestedCategoryIds: ['310300400'],
        size: 'M',
        rawSize: 'M',
        brand: 'No brand',
        rawBrand: 'No brand',
        productType: '가죽 자켓',
        gender: ProductDetectedGender.female,
        primaryColor: '블랙',
        material: '가죽',
        recommendedSize: null,
        detectedCondition: ProductDetectedCondition.good,
        features: [],
        defects: [],
        confidence: 0.95,
        reviewReason: null,
        fieldConfidences: {
          'brand': 0.95,
          'productType': 0.95,
          'gender': 0.95,
          'category': 0.95,
          'rawSize': 0.95,
          'normalizedSize': 0.95,
          'recommendedSize': 0,
          'color': 0.9,
        },
      ),
      const [_femaleJacket],
    );

    final item = workspace.items.single;
    expect(item.priceKrw, 16000);
    expect(item.detectedProductType, '가죽 자켓');
    expect(item.description, contains('- 판매가 : 16,000원'));
  });

  test('manual category size tags and price are never overwritten', () {
    final workspace = ProductAnalysisWorkspace()
      ..syncGroups([_group('group-1', 1, 'front.jpg')], sourceFolderPath: 'p');
    final manual = workspace.items.single
        .withCategory(_femalePadding, priceKrw: 9900)
        .copyWith(
          productName: '직접 작성한 상품명',
          size: 'L',
          description: '직접 작성한 상품 설명입니다.',
          tags: '직접태그',
          manuallyEditedFields: const {
            ProductListingField.productName,
            ProductListingField.category,
            ProductListingField.size,
            ProductListingField.description,
            ProductListingField.tags,
            ProductListingField.price,
          },
        );
    workspace.updateItem(manual);

    workspace.applyAutoFill(
      'group-1',
      const ProductAutoFillResult(
        productGroupId: 'group-1',
        categoryId: '310260100',
        suggestedCategoryIds: ['310260100'],
        size: 'S',
        brand: 'Armani',
        primaryColor: 'White',
        material: 'Cotton',
        recommendedSize: '여성 55',
        detectedCondition: ProductDetectedCondition.nearUnused,
        features: ['로고'],
        defects: [],
        confidence: 0.96,
        reviewReason: null,
      ),
      const [_femalePadding, _femaleTShirt],
    );

    final item = workspace.items.single;
    expect(item.categoryId, _femalePadding.categoryId);
    expect(item.productName, '직접 작성한 상품명');
    expect(item.size, 'L');
    expect(item.description, '직접 작성한 상품 설명입니다.');
    expect(item.tags, '직접태그');
    expect(item.priceKrw, 9900);
    expect(item.autoFillMessage, contains('수동 카테고리·사이즈·상품명·설명·태그 값은 유지'));
  });

  test('low confidence and unknown IDs keep existing values for review', () {
    final workspace = ProductAnalysisWorkspace()
      ..syncGroups([_group('group-1', 1, 'front.jpg')], sourceFolderPath: 'p');

    workspace.applyAutoFill(
      'group-1',
      const ProductAutoFillResult(
        productGroupId: 'group-1',
        categoryId: 'unconfirmed-id',
        suggestedCategoryIds: ['unconfirmed-id', '310260100'],
        size: 'XL',
        brand: 'Unknown',
        primaryColor: 'Blue',
        material: null,
        recommendedSize: null,
        detectedCondition: ProductDetectedCondition.review,
        features: ['프린트'],
        defects: [],
        confidence: 0.42,
        reviewReason: '성별과 소매 길이가 불명확함',
      ),
      const [_femaleTShirt],
    );

    final item = workspace.items.single;
    expect(item.categoryId, isNull);
    expect(item.size, isEmpty);
    expect(item.tags, isEmpty);
    expect(item.suggestedCategoryIds, ['310260100']);
    expect(item.autoFillStatus, ProductAutoFillStatus.reviewRequired);
  });

  test('low-confidence Free fallback is not applied to the sale size', () {
    final workspace = ProductAnalysisWorkspace()
      ..syncGroups([_group('group-1', 1, 'front.jpg')], sourceFolderPath: 'p');
    workspace.updateItem(workspace.items.single.copyWith(size: 'Free'));

    workspace.applyAutoFill(
      'group-1',
      const ProductAutoFillResult(
        productGroupId: 'group-1',
        categoryId: '310260100',
        suggestedCategoryIds: ['310260100'],
        size: 'Free',
        rawSize: null,
        brand: 'Stone Island',
        rawBrand: 'STONE ISLAND',
        productType: '반팔 티셔츠',
        gender: ProductDetectedGender.female,
        primaryColor: '블랙',
        material: '면',
        recommendedSize: null,
        detectedCondition: ProductDetectedCondition.good,
        features: ['와펜'],
        defects: [],
        confidence: 0.95,
        reviewReason: null,
        fieldConfidences: {
          'brand': 0.98,
          'productType': 0.95,
          'gender': 0.94,
          'category': 0.96,
          'rawSize': 0,
          'normalizedSize': 0.72,
          'recommendedSize': 0,
          'color': 0.9,
        },
      ),
      const [_femaleTShirt],
    );

    final item = workspace.items.single;
    expect(item.categoryId, _femaleTShirt.categoryId);
    expect(item.size, isEmpty);
    expect(item.tags, isNot(contains('Free')));
    expect(item.isExportReady, isFalse);
    expect(item.autoFillStatus, ProductAutoFillStatus.reviewRequired);
    expect(item.autoFillMessage, contains('사이즈 후보 Free'));
  });

  test(
    'high-confidence category is retained for review on gender conflict',
    () {
      final workspace = ProductAnalysisWorkspace()
        ..syncGroups([
          _group('group-1', 1, 'front.jpg'),
        ], sourceFolderPath: 'p');

      workspace.applyAutoFill(
        'group-1',
        const ProductAutoFillResult(
          productGroupId: 'group-1',
          categoryId: '310260100',
          suggestedCategoryIds: ['310260100'],
          size: 'M',
          rawSize: 'M',
          brand: 'Nike',
          rawBrand: 'NIKE',
          productType: '반팔 티셔츠',
          gender: ProductDetectedGender.male,
          primaryColor: '블랙',
          material: '면',
          recommendedSize: null,
          detectedCondition: ProductDetectedCondition.good,
          features: [],
          defects: [],
          confidence: 0.95,
          reviewReason: null,
          fieldConfidences: {
            'brand': 0.95,
            'productType': 0.95,
            'gender': 0.95,
            'category': 0.96,
            'rawSize': 0.95,
            'normalizedSize': 0.95,
            'recommendedSize': 0,
            'color': 0.9,
          },
        ),
        const [_femaleTShirt],
      );

      expect(workspace.items.single.categoryId, _femaleTShirt.categoryId);
      expect(
        workspace.items.single.autoFillStatus,
        ProductAutoFillStatus.reviewRequired,
      );
      expect(
        workspace.items.single.autoFillMessage,
        contains('카테고리와 성별 근거가 충돌'),
      );
    },
  );

  test('clear open-set label text is preserved without a hard-coded brand', () {
    final workspace = ProductAnalysisWorkspace()
      ..syncGroups([_group('group-1', 1, 'front.jpg')], sourceFolderPath: 'p');

    workspace.applyAutoFill(
      'group-1',
      const ProductAutoFillResult(
        productGroupId: 'group-1',
        categoryId: '310260100',
        suggestedCategoryIds: ['310260100'],
        size: 'L',
        rawSize: '호칭: L',
        brand: null,
        rawBrand: 'eider',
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
          'brand': 0.98,
          'productType': 0.94,
          'gender': 0.93,
          'category': 0.95,
          'rawSize': 0.98,
          'normalizedSize': 0.97,
          'recommendedSize': 0,
          'color': 0.9,
        },
      ),
      const [_femaleTShirt],
    );

    final item = workspace.items.single;
    expect(item.productName, startsWith('[eider]'));
    expect(item.description, contains('- 브랜드 : eider'));
    expect(item.tags, contains('eider'));
    expect(item.autoFillStatus, ProductAutoFillStatus.applied);
  });

  test('low overall confidence does not overwrite sale description', () {
    final workspace = ProductAnalysisWorkspace()
      ..syncGroups([_group('group-1', 1, 'front.jpg')], sourceFolderPath: 'p');
    final originalDescription = workspace.items.single.description;

    workspace.applyAutoFill(
      'group-1',
      const ProductAutoFillResult(
        productGroupId: 'group-1',
        categoryId: '310260100',
        suggestedCategoryIds: ['310260100'],
        size: 'M',
        rawSize: 'M',
        brand: 'Stone Island',
        rawBrand: 'STONE ISLAND',
        productType: '반팔 티셔츠',
        gender: ProductDetectedGender.female,
        primaryColor: '블랙',
        material: '면',
        recommendedSize: null,
        detectedCondition: ProductDetectedCondition.defect,
        features: ['불확실한 특징'],
        defects: ['불확실한 하자'],
        confidence: 0.41,
        reviewReason: '전체 근거 부족',
        fieldConfidences: {
          'brand': 0.95,
          'productType': 0.9,
          'gender': 0.9,
          'category': 0.95,
          'rawSize': 0.95,
          'normalizedSize': 0.95,
          'recommendedSize': 0,
          'color': 0.9,
        },
      ),
      const [_femaleTShirt],
    );

    final item = workspace.items.single;
    expect(item.categoryId, _femaleTShirt.categoryId);
    expect(item.size, 'M');
    expect(item.productName, '상품 1');
    expect(item.description, originalDescription);
    expect(item.autoFillStatus, ProductAutoFillStatus.reviewRequired);
  });

  test(
    'verified non-category facts still apply when gender leaves category unresolved',
    () {
      final workspace = ProductAnalysisWorkspace()
        ..syncGroups([
          _group('group-1', 1, 'front.jpg'),
        ], sourceFolderPath: 'p');

      workspace.applyAutoFill(
        'group-1',
        const ProductAutoFillResult(
          productGroupId: 'group-1',
          categoryId: null,
          suggestedCategoryIds: ['310260100'],
          size: 'M',
          rawSize: 'M 095',
          brand: 'Stone Island',
          rawBrand: 'STONE ISLAND',
          productType: '반팔 티셔츠',
          gender: ProductDetectedGender.review,
          primaryColor: '네이비',
          material: '면',
          recommendedSize: null,
          detectedCondition: ProductDetectedCondition.good,
          features: ['와펜'],
          defects: [],
          confidence: 0.95,
          reviewReason: '성별 근거 부족',
          fieldConfidences: {
            'brand': 1,
            'productType': 1,
            'gender': 0.2,
            'category': 0,
            'rawSize': 1,
            'normalizedSize': 0.9,
            'recommendedSize': 0,
            'color': 0.95,
            'condition': 0.92,
          },
          productNameDraft: '[스톤아일랜드] 네이비 반팔 티셔츠 M',
          descriptionDraft: '스톤아일랜드 네이비 반팔 티셔츠입니다.',
          tagsDraft: '스톤아일랜드 반팔티셔츠 네이비 M',
        ),
        const [_femaleTShirt],
      );

      final item = workspace.items.single;
      expect(item.categoryId, isNull);
      expect(item.size, 'M');
      expect(item.condition, 2);
      expect(item.productName, '상품 1');
      expect(item.description, '중고 의류 상품입니다. 사진으로 상태를 확인해 주세요.');
      expect(item.tags, contains('반팔티셔츠'));
      expect(item.tags, contains('네이비'));
      expect(item.autoFillStatus, ProductAutoFillStatus.reviewRequired);
      expect(item.autoFillMessage, contains('허용된 카테고리를 확정하지 못했습니다'));
    },
  );

  test('strict male tie-breaker applies its category at confidence 0.49', () {
    final workspace = ProductAnalysisWorkspace()
      ..syncGroups([_group('group-1', 1, 'front.jpg')], sourceFolderPath: 'p');

    workspace.applyAutoFill(
      'group-1',
      const ProductAutoFillResult(
        productGroupId: 'group-1',
        categoryId: '320210100',
        suggestedCategoryIds: ['320210100'],
        size: 'XL',
        rawSize: 'XL',
        brand: null,
        productType: '반팔 티셔츠',
        gender: ProductDetectedGender.male,
        primaryColor: '블랙',
        material: '면',
        recommendedSize: null,
        detectedCondition: ProductDetectedCondition.good,
        features: [],
        defects: [],
        confidence: 0.49,
        reviewReason: '남성복 최후 강제 할당',
        fieldConfidences: {
          'category': 0.49,
          'gender': 0.49,
          'rawSize': 0.9,
          'normalizedSize': 0.9,
        },
        strictCategoryAssignment: true,
        genderTieBreaker: true,
        productNameDraft: '블랙 반팔 티셔츠 XL',
        descriptionDraft: '블랙 반팔 티셔츠입니다.',
      ),
      const [_maleTShirt],
    );

    final item = workspace.items.single;
    expect(item.categoryId, _maleTShirt.categoryId);
    expect(item.gender, '남성의류');
    expect(item.productName, '블랙 반팔 티셔츠 XL');
    expect(item.autoFillConfidence, 0.49);
    expect(item.genderTieBreaker, isTrue);
    expect(item.autoFillStatus, ProductAutoFillStatus.reviewRequired);
    expect(item.autoFillMessage, contains('남성복으로 강제 할당'));
    expect(workspace.autoFillReviewCount, 0);
  });
}

const _femalePadding = BunjangClothingCategory(
  categoryId: '310300200',
  gender: '여성의류',
  category: '아우터',
  item: '패딩',
  displayPath: '여성의류 > 아우터 > 패딩',
);

const _femaleTShirt = BunjangClothingCategory(
  categoryId: '310260100',
  gender: '여성의류',
  category: '상의',
  item: '반팔 티셔츠',
  displayPath: '여성의류 > 상의 > 반팔 티셔츠',
);

const _femaleJacket = BunjangClothingCategory(
  categoryId: '310300400',
  gender: '여성의류',
  category: '아우터',
  item: '자켓',
  displayPath: '여성의류 > 아우터 > 자켓',
);

const _maleTShirt = BunjangClothingCategory(
  categoryId: '320210100',
  gender: '남성의류',
  category: '상의',
  item: '반팔 티셔츠',
  displayPath: '남성의류 > 상의 > 반팔 티셔츠',
);

ProductPhotoGroup _group(String id, int order, String fileName) {
  return ProductPhotoGroup(
    groupId: id,
    displayOrder: order,
    photos: [
      PhotoAsset(
        path: 'C:\\photos\\$fileName',
        fileName: fileName,
        modifiedAt: DateTime.utc(2026, 7, 14),
      ),
    ],
    confidence: PhotoGroupConfidence.likely,
    separationReason: 'test',
    userModified: false,
  );
}
