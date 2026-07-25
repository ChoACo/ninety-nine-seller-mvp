import 'package:flutter_test/flutter_test.dart';
import 'package:ninety_nine_seller_mvp/config/shop_mode.dart';
import 'package:ninety_nine_seller_mvp/models/product_draft.dart';

void main() {
  group('자동 가격 승인 정책', () {
    test('검증된 market V2 근거만 자동 등록 가격으로 승인한다', () {
      final draft = _draft(PricingSource.marketV2);

      expect(draft.hasVerifiedSearchPrice, isTrue);
      expect(draft.isExportReady, isTrue);
    });

    test('Tier-Proxy와 기존 검색 가격은 조용히 대체 가격으로 승인하지 않는다', () {
      final fallback = _draft(PricingSource.fallback)
        ..marketEvidence = '4순위 Tier-Proxy 대체 시세 적용';
      final legacy = _draft(PricingSource.legacySearch);

      expect(fallback.hasAcceptedFallbackPrice, isFalse);
      expect(fallback.isExportReady, isFalse);
      expect(legacy.hasVerifiedSearchPrice, isFalse);
      expect(legacy.isExportReady, isFalse);
    });

    test('번장 기준가는 3,000원 이상이고 검수 사유가 없을 때 자동 승인한다', () {
      final approved = _draft(
        PricingSource.bunjangAnchor,
        shopMode: ShopMode.bunjang,
        price: 3000,
      );
      final belowMinimum = _draft(
        PricingSource.bunjangAnchor,
        shopMode: ShopMode.bunjang,
        price: 2999,
      );
      final reviewRequired = _draft(
        PricingSource.bunjangAnchor,
        shopMode: ShopMode.bunjang,
        price: 3000,
        reviewRequired: true,
      );

      expect(approved.hasAcceptedBunjangPrice, isTrue);
      expect(approved.isExportReady, isTrue);
      expect(approved.priceFailureMessage, isEmpty);
      expect(belowMinimum.hasAcceptedBunjangPrice, isFalse);
      expect(belowMinimum.isExportReady, isFalse);
      expect(reviewRequired.hasAcceptedBunjangPrice, isTrue);
      expect(reviewRequired.isExportReady, isFalse);
    });

    test('번장 기준가는 일반 모드의 검증 시세를 대체하지 않는다', () {
      final draft = _draft(
        PricingSource.bunjangAnchor,
        shopMode: ShopMode.myShop,
      );

      expect(draft.hasVerifiedSearchPrice, isFalse);
      expect(draft.hasAcceptedFallbackPrice, isFalse);
      expect(draft.isExportReady, isFalse);
    });

    test('사용자 수동 승인은 일반·번장 모드에서 기존 경로를 유지한다', () {
      final general = _draft(PricingSource.manual, manualApproved: true);
      final bunjang = _draft(
        PricingSource.manual,
        shopMode: ShopMode.bunjang,
        price: 3000,
        manualApproved: true,
      );

      expect(general.hasAcceptedManualPrice, isTrue);
      expect(general.isExportReady, isTrue);
      expect(bunjang.hasAcceptedManualPrice, isTrue);
      expect(bunjang.hasAcceptedBunjangPrice, isTrue);
      expect(bunjang.isExportReady, isTrue);
    });
  });
}

ProductDraft _draft(
  PricingSource source, {
  ShopMode shopMode = ShopMode.myShop,
  int price = 19900,
  bool reviewRequired = false,
  bool manualApproved = false,
}) => ProductDraft(
  id: 'price-policy',
  imagePaths: const ['front.jpg'],
  brand: 'Nike',
  itemName: '후드티',
  categoryLarge: '의류',
  categorySmall: '상의',
  target: '남성',
  color: '검정',
  labelSize: 'M',
  recommendedSize: 'M',
  material: '면',
  conditionScore: 8,
  defects: '',
  innerTagInfo: '',
  modelNo: '',
  madeIn: '',
  estimatedYear: '',
  price: price,
  title: '[M] Nike 후드티',
  description: 'Nike 후드티',
  tags: const ['Nike', '후드티'],
  marketLow: 18000,
  marketTypical: 20000,
  marketHigh: 24000,
  marketEvidence: '검증된 URL 3건',
  reviewRequired: reviewRequired,
  shopMode: shopMode,
  pricingSource: source,
  manualApproved: manualApproved,
);
