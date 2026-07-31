import 'package:flutter_test/flutter_test.dart';
import 'package:ninety_nine_seller_mvp/catalog/bunjang_clothing_category.dart';
import 'package:ninety_nine_seller_mvp/models/product_auto_fill.dart';
import 'package:ninety_nine_seller_mvp/models/product_listing.dart';
import 'package:ninety_nine_seller_mvp/services/product_description_composer.dart';

void main() {
  test('builds the required Korean listing format with unchanged price', () {
    final draft = ProductDescriptionComposer.compose(
      product: _product(
        size: '90 (여성 66)',
        priceKrw: 5000,
        manuallyEditedFields: const {ProductListingField.size},
      ),
      result: const ProductAutoFillResult(
        productGroupId: 'group-1',
        categoryId: '310260400',
        suggestedCategoryIds: ['310260400'],
        size: null,
        brand: 'KIM SEO',
        rawBrand: 'KIM SEO',
        productType: 'shirt',
        gender: ProductDetectedGender.female,
        primaryColor: '브라운',
        material: '면 100%',
        recommendedSize: null,
        detectedCondition: ProductDetectedCondition.normalWear,
        features: ['체크 패턴', '버튼 여밈', '가슴단면 50cm'],
        defects: ['오른쪽 소매 끝부분 미세 오염', '하자 없음'],
        confidence: 0.95,
        reviewReason: null,
        fieldConfidences: {'brand': 0.95},
      ),
      category: _shirt,
      sellerNotice: '주말 발송은 어렵습니다.',
    );

    expect(draft.productName, '[KIM SEO] 브라운 셔츠 90');
    expect(draft.description, startsWith('[상품명]\n[KIM SEO] 브라운 셔츠 90'));
    expect(draft.description, contains('- 상품 구분 : 여성'));
    expect(draft.description, contains('- 표기 사이즈 : 90'));
    expect(draft.description, contains('- 추천 사이즈 : 여성 66'));
    expect(draft.description, contains('- 판매가 : 5,000원'));
    expect(draft.description, contains('- 상태 : 일반적인 사용감'));
    expect(draft.description, contains('오른쪽 소매 끝부분 미세 오염'));
    expect(draft.description, endsWith('주말 발송은 어렵습니다.'));
    expect(draft.description, isNot(contains('가슴단면')));
    expect(draft.description, isNot(contains('50cm')));
    expect(draft.description, isNot(contains('하자 없음')));
  });

  test('unknown facts remain reviewable and no defect is overclaimed', () {
    final draft = ProductDescriptionComposer.compose(
      product: _product(size: '', priceKrw: 3000),
      result: const ProductAutoFillResult(
        productGroupId: 'group-1',
        categoryId: '310260400',
        suggestedCategoryIds: ['310260400'],
        size: null,
        brand: null,
        productType: null,
        primaryColor: null,
        material: null,
        recommendedSize: null,
        detectedCondition: ProductDetectedCondition.review,
        features: [],
        defects: [],
        confidence: 0.9,
        reviewReason: null,
      ),
      category: _shirt,
      sellerNotice: '',
    );

    expect(draft.productName, '색상 확인 필요 셔츠');
    expect(draft.description, contains('- 브랜드 : 브랜드 확인 필요'));
    expect(draft.description, contains('- 색상 : 색상 확인 필요'));
    expect(draft.description, contains('- 소재 : 확인 필요'));
    expect(draft.description, contains('- 표기 사이즈 : 확인 필요'));
    expect(draft.description, contains('- 추천 사이즈 : 확인 필요'));
    expect(draft.description, contains('- 상태 : 상태 확인 필요'));
    expect(draft.description, contains('사진상 뚜렷한 오염이나 손상은 확인되지 않습니다.'));
    expect(
      draft.description,
      endsWith(ProductDescriptionComposer.purchaseNotice),
    );
    expect(draft.description, isNot(contains('하자 없음')));
  });

  test('manual price changes keep the generated PRICE line synchronized', () {
    const source = 'DETAIL\n- 상태 : 상태 좋음\n\nPRICE\n- 판매가 : 3,000원\n\nNOTICE';

    final updated = ProductDescriptionComposer.replacePrice(source, 5000);

    expect(updated, contains('- 판매가 : 5,000원'));
    expect(updated, isNot(contains('- 판매가 : 3,000원')));
  });

  test('keeps the bracketed title structure within forty characters', () {
    final draft = ProductDescriptionComposer.compose(
      product: _product(size: 'XXXL', priceKrw: 3000),
      result: const ProductAutoFillResult(
        productGroupId: 'group-1',
        categoryId: '310260400',
        suggestedCategoryIds: ['310260400'],
        size: 'XXXL',
        brand: 'LONG BRAND LABEL',
        rawBrand: 'LONG BRAND LABEL',
        productType: '아주 긴 이름의 오버핏 반팔 티셔츠',
        primaryColor: '네이비/화이트/브라운',
        material: null,
        recommendedSize: null,
        detectedCondition: ProductDetectedCondition.review,
        features: [],
        defects: [],
        confidence: 0.9,
        reviewReason: null,
        fieldConfidences: {'brand': 0.95},
      ),
      category: _shirt,
      sellerNotice: '',
    );

    expect(draft.productName.runes.length, lessThanOrEqualTo(40));
    expect(draft.productName, startsWith('['));
    expect(draft.productName, contains('] '));
    expect(draft.productName, endsWith(' XXXL'));
  });

  test('normalizes common English brand and color without changing price', () {
    final draft = ProductDescriptionComposer.compose(
      product: _product(size: 'XL', priceKrw: 3000),
      result: const ProductAutoFillResult(
        productGroupId: 'group-1',
        categoryId: '310260400',
        suggestedCategoryIds: ['310260400'],
        size: 'XL',
        brand: 'Calvin Klein',
        rawBrand: 'CALVIN KLEIN',
        productType: 'short sleeve T-shirt',
        gender: ProductDetectedGender.unisex,
        primaryColor: 'navy / white',
        material: '면',
        recommendedSize: null,
        detectedCondition: ProductDetectedCondition.good,
        features: ['로고 프린팅'],
        defects: [],
        confidence: 0.95,
        reviewReason: null,
        fieldConfidences: {'brand': 0.95},
      ),
      category: _shirt,
      sellerNotice: '',
    );

    expect(draft.productName, '[캘빈클라인] 네이비/화이트 반팔 티셔츠 XL');
    expect(draft.description, contains('- 브랜드 : 캘빈클라인'));
    expect(draft.description, contains('- 상품 구분 : 공용'));
    expect(draft.description, contains('- 판매가 : 3,000원'));
  });

  test(
    'preserves clear open-set raw brand text when canonical name is absent',
    () {
      final draft = ProductDescriptionComposer.compose(
        product: _product(size: 'L', priceKrw: 3000),
        result: const ProductAutoFillResult(
          productGroupId: 'group-1',
          categoryId: '310260400',
          suggestedCategoryIds: ['310260400'],
          size: 'L',
          brand: null,
          rawBrand: 'eider',
          rawSize: '호칭: L',
          productType: '셔츠',
          gender: ProductDetectedGender.unisex,
          primaryColor: '네이비',
          material: '면',
          recommendedSize: null,
          detectedCondition: ProductDetectedCondition.good,
          features: ['로고'],
          defects: [],
          confidence: 0.95,
          reviewReason: null,
          fieldConfidences: {
            'brand': 0.98,
            'rawSize': 0.98,
            'normalizedSize': 0.96,
            'recommendedSize': 0,
          },
        ),
        category: _shirt,
        sellerNotice: '',
      );

      expect(draft.productName, '[eider] 네이비 셔츠 L');
      expect(draft.description, contains('- 브랜드 : eider'));
    },
  );

  test('unreliable brand evidence is excluded from sale text', () {
    final draft = ProductDescriptionComposer.compose(
      product: _product(size: 'L', priceKrw: 3000),
      result: const ProductAutoFillResult(
        productGroupId: 'group-1',
        categoryId: '310260400',
        suggestedCategoryIds: ['310260400'],
        size: 'L',
        brand: 'Stone Island',
        rawBrand: 'LACOSTE',
        productType: '셔츠',
        primaryColor: '네이비',
        material: '면',
        recommendedSize: null,
        detectedCondition: ProductDetectedCondition.good,
        features: [],
        defects: [],
        confidence: 0.95,
        reviewReason: null,
        fieldConfidences: {'brand': 0.99},
      ),
      category: _shirt,
      sellerNotice: '',
    );

    expect(draft.productName, isNot(contains('Stone Island')));
    expect(draft.productName, isNot(contains('LACOSTE')));
    expect(draft.description, contains('- 브랜드 : 브랜드 확인 필요'));
  });

  test('recommended size needs reliable label or explicit user size', () {
    final draft = ProductDescriptionComposer.compose(
      product: _product(size: '', priceKrw: 3000),
      result: const ProductAutoFillResult(
        productGroupId: 'group-1',
        categoryId: '310260400',
        suggestedCategoryIds: ['310260400'],
        size: 'M',
        rawSize: null,
        brand: null,
        productType: '셔츠',
        primaryColor: '네이비',
        material: null,
        recommendedSize: '여성 66',
        detectedCondition: ProductDetectedCondition.review,
        features: [],
        defects: [],
        confidence: 0.9,
        reviewReason: null,
        fieldConfidences: {
          'rawSize': 0,
          'normalizedSize': 0.4,
          'recommendedSize': 0.99,
        },
      ),
      category: _shirt,
      sellerNotice: '',
    );

    expect(draft.description, contains('- 추천 사이즈 : 확인 필요'));
  });

  test('manual size synchronization updates title and SIZE lines', () {
    const source =
        '[상품명]\n[브랜드] 네이비 셔츠 M\n\nSIZE\n'
        '- 표기 사이즈 : M\n- 추천 사이즈 : 여성 66';

    final description = ProductDescriptionComposer.replaceSize(
      source,
      previousSize: 'M',
      newSize: 'L',
    );
    final title = ProductDescriptionComposer.replaceTitleSize(
      '[브랜드] 네이비 셔츠 M',
      previousSize: 'M',
      newSize: 'L',
    );

    expect(title, '[브랜드] 네이비 셔츠 L');
    expect(description, contains('[브랜드] 네이비 셔츠 L'));
    expect(description, contains('- 표기 사이즈 : L'));
    expect(description, contains('- 추천 사이즈 : 확인 필요'));
    expect(description, isNot(contains('셔츠 M')));
  });
}

const _shirt = BunjangClothingCategory(
  categoryId: '310260400',
  gender: '여성의류',
  category: '상의',
  item: '셔츠',
  displayPath: '여성의류 > 상의 > 셔츠',
);

ProductListing _product({
  required String size,
  required int priceKrw,
  Set<ProductListingField> manuallyEditedFields = const {},
}) {
  return ProductListing(
    id: 'group-1',
    sourceSignature: 'signature',
    displayOrder: 1,
    photos: const [],
    productName: '상품 1',
    categoryId: _shirt.categoryId,
    gender: _shirt.gender,
    category: _shirt.category,
    item: _shirt.item,
    categoryDisplayPath: _shirt.displayPath,
    size: size,
    condition: 3,
    description: '기존 설명입니다.',
    priceKrw: priceKrw,
    tags: '',
    manuallyEditedFields: manuallyEditedFields,
  );
}
