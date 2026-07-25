import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ninety_nine_seller_mvp/config/shop_mode.dart';
import 'package:ninety_nine_seller_mvp/models/product_draft.dart';
import 'package:ninety_nine_seller_mvp/screens/review_workspace_page.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('넓은 화면은 사진·인식·편집 3영역과 하단 시세를 표시한다', (tester) async {
    final fixture = _ReviewFixture.create();
    tester.view.physicalSize = const Size(1500, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(fixture.app());
    await tester.pump(const Duration(seconds: 1));

    expect(find.text('사진과 역할'), findsOneWidget);
    expect(find.text('AI 인식값 · 근거 · 신뢰도'), findsOneWidget);
    expect(find.text('검증 가능한 상품 편집'), findsOneWidget);
    expect(find.text('시세 근거 · 채택/제외 · 최종 가격'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('1280×720 200% 확대 크기에서는 네 탭으로 전환하고 overflow가 없다', (tester) async {
    final fixture = _ReviewFixture.create();
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(fixture.app());
    await tester.pump(const Duration(seconds: 1));

    expect(find.text('사진'), findsOneWidget);
    expect(find.text('인식 근거'), findsOneWidget);
    expect(find.text('상품 편집'), findsOneWidget);
    expect(find.text('시세·가격'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}

final class _ReviewFixture {
  _ReviewFixture({required this.product});

  final ProductDraft product;

  static _ReviewFixture create() {
    final product = ProductDraft(
      id: 'product-review',
      imagePaths: const [],
      brand: 'Nike',
      itemName: '후드티',
      categoryLarge: '',
      categorySmall: '',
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
      price: 0,
      title: 'Nike 후드티',
      description: '검수 필요',
      tags: const [],
      shopMode: ShopMode.bunjang,
      reviewRequired: true,
      reviewReason: '카테고리 확인 필요',
    );
    return _ReviewFixture(product: product);
  }

  Widget app() => MaterialApp(
    home: Scaffold(
      body: ReviewWorkspacePage(
        products: [product],
        selectedProductId: product.id,
        onSelected: (_) {},
        onSave: (_, _, _) async {},
        onRegister: (_) async {},
        onDelete: (_) async {},
      ),
    ),
  );
}
