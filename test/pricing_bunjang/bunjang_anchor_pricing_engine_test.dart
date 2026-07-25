import 'package:flutter_test/flutter_test.dart';
import 'package:ninety_nine_seller_mvp/catalog/bunjang_category_metadata.dart';
import 'package:ninety_nine_seller_mvp/config/shop_mode.dart';
import 'package:ninety_nine_seller_mvp/models/product_draft.dart';
import 'package:ninety_nine_seller_mvp/pricing_bunjang/bunjang_anchor_pricing_engine.dart';

void main() {
  const engine = BunjangAnchorPricingEngine();

  group('번장 카테고리 앵커 정책', () {
    test('확정된 54개 category_id만 18개 그룹에 빠짐없이 명시한다', () {
      expect(BunjangAnchorPricingEngine.categoryGroups, hasLength(54));
      expect(
        BunjangAnchorPricingEngine.categoryGroups.keys.toSet(),
        BunjangCategoryMetadataCatalog.byId.keys.toSet(),
      );
      expect(
        BunjangAnchorPricingEngine.categoryGroups.values.toSet(),
        BunjangAnchorGroup.values.toSet(),
      );
    });

    test('모든 그룹은 버전된 low/base/high 900원 앵커를 가진다', () {
      expect(
        BunjangAnchorPricingEngine.priceBands.keys.toSet(),
        BunjangAnchorGroup.values.toSet(),
      );
      expect(
        BunjangAnchorPricingEngine.policyVersion,
        'bunjang-anchor-2026-07-26-v2',
      );
      for (final band in BunjangAnchorPricingEngine.priceBands.values) {
        expect(band.lowKrw, lessThanOrEqualTo(band.baseKrw));
        expect(band.baseKrw, lessThanOrEqualTo(band.highKrw));
        expect(band.lowKrw % 1000, 900);
        expect(band.baseKrw % 1000, 900);
        expect(band.highKrw % 1000, 900);
      }
    });
  });

  group('상태와 브랜드 보정', () {
    test('상태 10~1과 미판독 0의 보수적 계수를 지킨다', () {
      expect(BunjangAnchorPricingEngine.conditionFactors, <int, double>{
        10: 1.10,
        9: 1.05,
        8: 1.00,
        7: 0.90,
        6: 0.80,
        5: 0.70,
        4: 0.60,
        3: 0.50,
        2: 0.40,
        1: 0.30,
        0: 0.80,
      });

      final unknown = engine.evaluate(
        categoryId: '320210100',
        conditionScore: 0,
        brand: 'Nike',
        highRisk: false,
      );
      expect(unknown.isRecommended, isTrue);
      expect(unknown.conditionFactor, 0.80);
      expect(unknown.recommendedPriceKrw, 10900);
    });

    test('저상태 1~4도 하드앵커 최저선 안에서 단일 가격을 만든다', () {
      var previousPrice = 0;
      for (final conditionScore in <int>[1, 2, 3, 4]) {
        final decision = engine.evaluate(
          categoryId: '320210100',
          conditionScore: conditionScore,
          brand: 'Nike',
          highRisk: false,
        );
        expect(decision.isRecommended, isTrue);
        expect(decision.recommendedPriceKrw, greaterThanOrEqualTo(5900));
        expect(
          decision.recommendedPriceKrw,
          greaterThanOrEqualTo(previousPrice),
        );
        previousPrice = decision.recommendedPriceKrw!;
      }
    });

    test('번들 브랜드 계수는 표본 3건 이상이며 0.8~1.5에 제한된다', () {
      for (final policy
          in BunjangAnchorPricingEngine.verifiedBrandFactors.values) {
        expect(policy.sampleCount, greaterThanOrEqualTo(3));
        expect(policy.factor, inInclusiveRange(0.8, 1.5));
      }
    });

    test('검증 브랜드와 상태를 적용하고 가장 가까운 900원 가격 하나를 만든다', () {
      final decision = engine.evaluate(
        categoryId: '320210100',
        conditionScore: 9,
        brand: '나이키',
        highRisk: false,
      );

      expect(decision.isRecommended, isTrue);
      expect(decision.group, BunjangAnchorGroup.topTee);
      expect(decision.conditionFactor, 1.05);
      expect(decision.brandPolicy?.canonicalBrand, 'Nike');
      expect(decision.brandFactor, 1.10);
      expect(decision.recommendedPriceKrw, 14900);
      expect(decision.recommendedPriceKrw! % 1000, 900);
    });

    test('검증 표본이 없는 브랜드는 중립 계수 1.0을 사용한다', () {
      final decision = engine.evaluate(
        categoryId: '310260800',
        conditionScore: 8,
        brand: 'Unverified Small Brand',
        highRisk: false,
      );

      expect(decision.isRecommended, isTrue);
      expect(decision.brandPolicy, isNull);
      expect(decision.brandFactor, 1.0);
      expect(decision.recommendedPriceKrw, 21900);
    });

    test('보정 결과를 하드앵커 low/high 범위로 제한한다', () {
      final low = engine.evaluate(
        categoryId: '320500200',
        conditionScore: 5,
        brand: 'UNIQLO',
        highRisk: false,
      );
      final high = engine.evaluate(
        categoryId: '320300100',
        conditionScore: 10,
        brand: 'HUGO BOSS',
        highRisk: false,
      );

      expect(low.recommendedPriceKrw, low.band?.lowKrw);
      expect(low.recommendedPriceKrw, 19900);
      expect(high.recommendedPriceKrw, high.band?.highKrw);
      expect(high.recommendedPriceKrw, 59900);
    });
  });

  group('자동 보류와 호출 경계', () {
    test('고위험 상품은 확정 카테고리여도 보류한다', () {
      final decision = engine.evaluate(
        categoryId: '320300100',
        conditionScore: 9,
        brand: 'HUGO BOSS',
        highRisk: true,
      );

      expect(decision.recommendedPriceKrw, isNull);
      expect(decision.deferralReason, BunjangAnchorDeferralReason.highRisk);
    });

    test('비어 있거나 미확정인 category_id는 보류한다', () {
      for (final categoryId in <String?>[null, '', '999999999']) {
        final decision = engine.evaluate(
          categoryId: categoryId,
          conditionScore: 8,
          brand: 'Nike',
          highRisk: false,
        );
        expect(decision.isRecommended, isFalse);
        expect(
          decision.deferralReason,
          BunjangAnchorDeferralReason.unconfirmedCategory,
        );
      }
    });

    test('Gateway가 ProductDraft와 highRisk만으로 단일 가격을 요청할 수 있다', () {
      final draft = _draft(
        categoryId: '310150080',
        conditionScore: 8,
        brand: "Levi's",
      );
      final decision = engine.evaluateDraft(draft, highRisk: false);

      expect(decision.isRecommended, isTrue);
      expect(decision.group, BunjangAnchorGroup.bottomDenim);
      expect(decision.recommendedPriceKrw, 29900);
    });
  });

  test('900원 반올림은 경계 양쪽에서 가장 가까운 가격을 고른다', () {
    expect(BunjangAnchorPricingEngine.roundToNineHundred(21399), 20900);
    expect(BunjangAnchorPricingEngine.roundToNineHundred(21400), 21900);
    expect(BunjangAnchorPricingEngine.roundToNineHundred(21900), 21900);
  });
}

ProductDraft _draft({
  required String categoryId,
  required int conditionScore,
  required String brand,
}) {
  return ProductDraft(
    id: 'bunjang-anchor-test',
    imagePaths: const <String>['front.jpg'],
    brand: brand,
    itemName: '테스트 상품',
    categoryLarge: '여성의류 > 바지 > 데님/청바지',
    categorySmall: categoryId,
    target: '여성',
    color: '파랑',
    labelSize: 'M',
    recommendedSize: 'M',
    material: '면',
    conditionScore: conditionScore,
    defects: '',
    innerTagInfo: '',
    modelNo: '',
    madeIn: '',
    estimatedYear: '',
    price: 0,
    title: '테스트 상품',
    description: '테스트 상품',
    tags: const <String>[],
    shopMode: ShopMode.bunjang,
    pricingSource: PricingSource.unknown,
  );
}
