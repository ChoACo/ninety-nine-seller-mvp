import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:ninety_nine_seller_mvp/config/shop_mode.dart';
import 'package:ninety_nine_seller_mvp/models/product_draft.dart';
import 'package:ninety_nine_seller_mvp/screens/saved_page.dart';
import 'package:ninety_nine_seller_mvp/screens/saved/widgets/saved_product_tile.dart';

void main() {
  testWidgets('review tile exposes the green move-to-ready action', (
    tester,
  ) async {
    final product = _draft(reviewRequired: true);
    ProductDraft? toggledProduct;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SavedProductTile(
            product: product,
            selected: false,
            showReviewReason: true,
            statusChangePending: false,
            onToggleReviewRequired: (value) async => toggledProduct = value,
            onEdit: (_) {},
            onDelete: (_) async {},
          ),
        ),
      ),
    );

    expect(find.byTooltip('등록 가능으로 이동'), findsOneWidget);
    final icon = tester.widget<Icon>(find.byIcon(Icons.check_circle_outline));
    expect(icon.color, Colors.green);

    await tester.tap(find.byTooltip('등록 가능으로 이동'));
    await tester.pump();
    expect(toggledProduct, same(product));
  });

  testWidgets('ready tile exposes the orange move-to-review action', (
    tester,
  ) async {
    final product = _draft(reviewRequired: false);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SavedProductTile(
            product: product,
            selected: false,
            showReviewReason: false,
            statusChangePending: false,
            onToggleReviewRequired: (_) async {},
            onEdit: (_) {},
            onDelete: (_) async {},
          ),
        ),
      ),
    );

    expect(find.byTooltip('분석 필요로 보류'), findsOneWidget);
    final icon = tester.widget<Icon>(find.byIcon(Icons.pause_circle_outline));
    expect(icon.color, Colors.orange);
  });

  testWidgets('tile blocks fallback prices and labels manual approval', (
    tester,
  ) async {
    final fallbackProduct = _draft(reviewRequired: false)
      ..pricingSource = PricingSource.fallback
      ..marketLow = 0
      ..marketTypical = 0
      ..marketHigh = 0
      ..marketEvidence = '4순위 Tier-Proxy 대체 시세 적용';

    Widget tile(ProductDraft product) => MaterialApp(
      home: Scaffold(
        body: SavedProductTile(
          product: product,
          selected: false,
          showReviewReason: false,
          statusChangePending: false,
          onToggleReviewRequired: (_) async {},
          onEdit: (_) {},
          onDelete: (_) async {},
        ),
      ),
    );

    await tester.pumpWidget(tile(fallbackProduct));
    expect(find.text('검색 실패 (검증된 검색 가격 없음)'), findsOneWidget);
    expect(find.text('대체 시세 · 8,000원'), findsNothing);

    final manualProduct = _draft(reviewRequired: false)
      ..manualApproved = true
      ..pricingSource = PricingSource.manual
      ..marketLow = 0
      ..marketTypical = 0
      ..marketHigh = 0
      ..marketEvidence = '사용자 수동 승인';
    await tester.pumpWidget(tile(manualProduct));
    expect(find.text('수동 승인 가격 · 8,000원'), findsOneWidget);
  });

  testWidgets('bunjang anchor tile labels its approved standalone price', (
    tester,
  ) async {
    final product = _draft(
      shopMode: ShopMode.bunjang,
      reviewRequired: false,
      price: 3000,
      pricingSource: PricingSource.bunjangAnchor,
    );

    await tester.pumpWidget(_tile(product));

    expect(find.text('번장 단일 기준 가격 · 3,000원'), findsOneWidget);
    expect(find.textContaining('등록 보류'), findsNothing);
    expect(find.byTooltip('분석 필요로 보류'), findsOneWidget);
  });

  testWidgets('bunjang anchor tile keeps review and minimum-price gates', (
    tester,
  ) async {
    final reviewProduct = _draft(
      shopMode: ShopMode.bunjang,
      reviewRequired: true,
      price: 3000,
      pricingSource: PricingSource.bunjangAnchor,
    );

    await tester.pumpWidget(_tile(reviewProduct, showReviewReason: true));

    expect(find.text('번장 단일 기준 가격 · 3,000원'), findsOneWidget);
    expect(find.textContaining('등록 보류'), findsOneWidget);
    expect(find.byTooltip('등록 가능으로 이동'), findsOneWidget);

    final belowMinimum = _draft(
      shopMode: ShopMode.bunjang,
      reviewRequired: false,
      price: 2999,
      pricingSource: PricingSource.bunjangAnchor,
    );

    await tester.pumpWidget(_tile(belowMinimum, showReviewReason: true));
    await tester.pump();

    expect(find.textContaining('번장 단일 기준 가격'), findsNothing);
    expect(find.textContaining('등록 보류'), findsOneWidget);
    expect(find.text('가격을 3,000원 이상 입력해 주세요.'), findsOneWidget);
  });

  testWidgets('manual hold immediately moves a ready product to review', (
    tester,
  ) async {
    final product = _draft(reviewRequired: false);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SavedPage(
            products: [product],
            onEdit: (_) {},
            onDelete: (_) async {},
            onToggleReviewRequired: (value) async {
              value
                ..reviewRequired = true
                ..reviewReason = '사용자 수동 보류';
            },
            selectedReviewProductId: null,
            onReviewProductSelected: (_) {},
            onRegisterReviewProduct: (_) async {},
          ),
        ),
      ),
    );

    await tester.tap(find.byTooltip('분석 필요로 보류'));
    await tester.pumpAndSettle();

    expect(find.text('등록 가능 0'), findsOneWidget);
    expect(find.text('상품 분석 필요 1'), findsOneWidget);
    expect(product.reviewRequired, isTrue);
    expect(product.reviewReason, '사용자 수동 보류');
  });

  for (final shopMode in ShopMode.values) {
    testWidgets('status toggle immediately moves a ${shopMode.name} product', (
      tester,
    ) async {
      final product = _draft(shopMode: shopMode, reviewRequired: true);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SavedPage(
              products: [product],
              onEdit: (_) {},
              onDelete: (_) async {},
              onToggleReviewRequired: (value) async {
                value
                  ..reviewRequired = false
                  ..reviewReason = ''
                  ..manualApproved = true;
              },
              selectedReviewProductId: null,
              onReviewProductSelected: (_) {},
              onRegisterReviewProduct: (_) async {},
            ),
          ),
        ),
      );

      await tester.tap(find.text('상품 분석 필요 1'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('등록 가능으로 이동'));
      await tester.pumpAndSettle();

      expect(find.text('등록 가능 1'), findsOneWidget);
      expect(find.text('상품 분석 필요 0'), findsOneWidget);
      expect(product.reviewRequired, isFalse);
      expect(product.reviewReason, isEmpty);
      expect(product.manualApproved, isTrue);
    });
  }
}

Widget _tile(ProductDraft product, {bool showReviewReason = false}) =>
    MaterialApp(
      home: Scaffold(
        body: SavedProductTile(
          product: product,
          selected: false,
          showReviewReason: showReviewReason,
          statusChangePending: false,
          onToggleReviewRequired: (_) async {},
          onEdit: (_) {},
          onDelete: (_) async {},
        ),
      ),
    );

ProductDraft _draft({
  ShopMode shopMode = ShopMode.myShop,
  required bool reviewRequired,
  int price = 8000,
  PricingSource pricingSource = PricingSource.marketV2,
}) {
  return ProductDraft(
    id: 'test-${shopMode.name}',
    imagePaths: const [],
    brand: '테스트브랜드',
    itemName: '자켓',
    categoryLarge: '아우터',
    categorySmall: '자켓',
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
    marketLow: 7000,
    marketTypical: 8000,
    marketHigh: 9000,
    marketConfidence: 80,
    marketEvidence: '실제 검색 가격 3건',
    reviewRequired: reviewRequired,
    reviewReason: reviewRequired ? '추가 확인 필요' : '',
    shopMode: shopMode,
    pricingSource: pricingSource,
    manualApproved: false,
  );
}
