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

    test('사용자가 명시적으로 승인한 양수 가격은 등록할 수 있다', () {
      final draft = _draft(PricingSource.manual)..manualApproved = true;

      expect(draft.hasAcceptedManualPrice, isTrue);
      expect(draft.isExportReady, isTrue);
    });
  });
}

ProductDraft _draft(PricingSource source) => ProductDraft(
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
  price: 19900,
  title: '[M] Nike 후드티',
  description: 'Nike 후드티',
  tags: const ['Nike', '후드티'],
  marketLow: 18000,
  marketTypical: 20000,
  marketHigh: 24000,
  marketEvidence: '검증된 URL 3건',
  reviewRequired: false,
  shopMode: ShopMode.myShop,
  pricingSource: source,
);
