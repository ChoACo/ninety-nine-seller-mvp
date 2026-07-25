import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:ninety_nine_seller_mvp/config/shop_mode.dart';
import 'package:ninety_nine_seller_mvp/models/product_draft.dart';
import 'package:ninety_nine_seller_mvp/services/bunjang_listing_text.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('ShopModeStorage', () {
    setUp(() => SharedPreferences.setMockInitialValues({}));

    test('uses myShop when no mode has been saved', () async {
      expect(await const ShopModeStorage().load(), ShopMode.myShop);
    });

    test('exposes the Ninety Nine Vintage display name', () {
      expect(ShopMode.myShop.displayName, '나인티나인 빈티지');
      expect(ShopMode.myShop.label, '나인티나인 빈티지');
    });

    test('persists and restores the selected mode', () async {
      const storage = ShopModeStorage();

      await storage.save(ShopMode.damiShop);

      expect(await storage.load(), ShopMode.damiShop);
    });
  });

  test('ProductDraft preserves v3 isolation metadata in DB rows', () {
    final original = _draft(
      shopMode: ShopMode.bunjang,
      pricingSource: PricingSource.manual,
      manualApproved: true,
    );

    final restored = ProductDraft.fromDb(original.toDb());

    expect(restored.shopMode, ShopMode.bunjang);
    expect(restored.pricingSource, PricingSource.manual);
    expect(restored.manualApproved, isTrue);
  });

  test('each shop mode accepts only its intended automatic price path', () {
    final legacy = _draft(
      shopMode: ShopMode.myShop,
      pricingSource: PricingSource.marketV2,
      marketLow: 5000,
      marketTypical: 7000,
      marketHigh: 9000,
      marketEvidence: '실제 검색 가격 3건',
    );
    final bunjangAnchor = _draft(
      shopMode: ShopMode.bunjang,
      pricingSource: PricingSource.bunjangAnchor,
      price: 3000,
    );
    final manualBunjang = _draft(
      shopMode: ShopMode.bunjang,
      pricingSource: PricingSource.manual,
      manualApproved: false,
    );

    expect(legacy.isExportReady, isTrue);
    expect(bunjangAnchor.hasAcceptedBunjangPrice, isTrue);
    expect(bunjangAnchor.isExportReady, isTrue);
    expect(manualBunjang.isExportReady, isFalse);

    manualBunjang.manualApproved = true;
    expect(manualBunjang.isExportReady, isTrue);
  });

  test('bunjang anchor remains isolated after a DB round trip', () {
    final bunjang = _draft(
      shopMode: ShopMode.bunjang,
      pricingSource: PricingSource.bunjangAnchor,
      price: 3000,
    );
    final general = _draft(
      shopMode: ShopMode.myShop,
      pricingSource: PricingSource.bunjangAnchor,
      price: 3000,
    );

    final restoredBunjang = ProductDraft.fromDb(bunjang.toDb());
    final restoredGeneral = ProductDraft.fromDb(general.toDb());

    expect(restoredBunjang.pricingSource, PricingSource.bunjangAnchor);
    expect(restoredBunjang.isExportReady, isTrue);
    expect(restoredGeneral.hasVerifiedSearchPrice, isFalse);
    expect(restoredGeneral.isExportReady, isFalse);
  });

  test('fallback prices remain review-only without verified evidence', () {
    final fallback = _draft(
      shopMode: ShopMode.myShop,
      pricingSource: PricingSource.fallback,
      marketEvidence: '4순위 Tier-Proxy 대체 시세 적용',
    );

    expect(fallback.hasVerifiedSearchPrice, isFalse);
    expect(fallback.hasAcceptedFallbackPrice, isFalse);
    expect(fallback.isExportReady, isFalse);
    expect(fallback.priceFailureMessage, isNotEmpty);
    expect(
      ProductDraft.fromDb(fallback.toDb()).pricingSource,
      PricingSource.fallback,
    );
  });

  test('existing Tier-Proxy and temporary prices both require review', () {
    final existingTierProxy = _draft(
      shopMode: ShopMode.damiShop,
      pricingSource: PricingSource.legacySearch,
      marketEvidence: '4순위 티어 기반 대체 평가 적용',
    );
    final temporary = _draft(
      shopMode: ShopMode.damiShop,
      pricingSource: PricingSource.legacySearch,
      marketEvidence: '실제 시세 근거 부족: 브랜드·카테고리 기본가로 임시 산정',
    );

    expect(existingTierProxy.hasAcceptedFallbackPrice, isFalse);
    expect(existingTierProxy.isExportReady, isFalse);
    expect(existingTierProxy.priceFailureMessage, isNotEmpty);
    expect(temporary.hasAcceptedFallbackPrice, isFalse);
    expect(temporary.isExportReady, isFalse);
  });

  test('manual approval accepts a positive legacy price for registration', () {
    final manuallyApproved = _draft(
      shopMode: ShopMode.myShop,
      pricingSource: PricingSource.legacySearch,
      manualApproved: true,
    );

    expect(manuallyApproved.hasAcceptedManualPrice, isTrue);
    expect(manuallyApproved.isExportReady, isTrue);
    expect(manuallyApproved.priceFailureMessage, isEmpty);
  });

  test('v3 body stays concise and has no legacy shop header', () {
    final body = generateBunjangBodyText(
      name: '테스트 자켓',
      size: 'M',
      color: '블랙',
      price: 8000,
    );

    expect(body, contains('상품명 : 테스트 자켓'));
    expect(body, contains('가격 : 8,000원'));
    expect(body, contains('주의사항 :'));
    expect(body, isNot(contains('#Ninety_nine')));
    expect(body, isNot(contains('#다미네_옷가게')));
  });
}

ProductDraft _draft({
  required ShopMode shopMode,
  required PricingSource pricingSource,
  bool manualApproved = false,
  int price = 8000,
  int marketLow = 0,
  int marketTypical = 0,
  int marketHigh = 0,
  String marketEvidence = '',
}) {
  return ProductDraft(
    id: 'test-product',
    imagePaths: const [r'C:\photos\test.jpg'],
    brand: '테스트브랜드',
    itemName: '자켓',
    categoryLarge: '아우터',
    categorySmall: '아우터',
    target: '남녀공용',
    color: '블랙',
    labelSize: 'M',
    recommendedSize: 'M',
    material: '면',
    conditionScore: 8,
    defects: '없음',
    innerTagInfo: '확인',
    modelNo: 'TEST',
    madeIn: '확인',
    estimatedYear: '확인',
    price: price,
    title: '테스트 자켓',
    description: '테스트 본문',
    tags: const ['테스트'],
    marketLow: marketLow,
    marketTypical: marketTypical,
    marketHigh: marketHigh,
    marketConfidence: 80,
    marketEvidence: marketEvidence,
    shopMode: shopMode,
    pricingSource: pricingSource,
    manualApproved: manualApproved,
  );
}
