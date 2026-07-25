import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:ninety_nine_seller_mvp/config/shop_mode.dart';
import 'package:ninety_nine_seller_mvp/models/product_draft.dart';
import 'package:ninety_nine_seller_mvp/models/product_reanalysis_merge.dart';
import 'package:ninety_nine_seller_mvp/models/product_repository.dart';
import 'package:ninety_nine_seller_mvp/screens/saved_page.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();

  group('저장 상품 재검색 선택 UI', () {
    testWidgets('등록 가능과 분석 필요 탭이 선택 상태와 ID를 독립 관리한다', (tester) async {
      await _setDesktopTestSize(tester);
      final submissions = <({Set<String> ids, bool reviewRequired})>[];
      final products = [
        _draft(id: 'ready-1', reviewRequired: false),
        _draft(id: 'ready-2', reviewRequired: false),
        _draft(id: 'review-1', reviewRequired: true),
        _draft(id: 'review-2', reviewRequired: true),
      ];

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SavedPage(
              products: products,
              onEdit: (_) {},
              onDelete: (_) async {},
              onToggleReviewRequired: (_) async {},
              selectedReviewProductId: null,
              onReviewProductSelected: (_) {},
              onRegisterReviewProduct: (_) async {},
              onMoveSelectedToReview: (ids) async {
                submissions.add((
                  ids: Set<String>.of(ids),
                  reviewRequired: false,
                ));
              },
              onMoveSelectedToReady: (_) async {},
              onReanalyzeSelected: (ids) async {
                submissions.add((
                  ids: Set<String>.of(ids),
                  reviewRequired: true,
                ));
              },
            ),
          ),
        ),
      );

      await tester.tap(find.byKey(const ValueKey('ready-selection-start')));
      await tester.pump();
      await tester.tap(
        find.byKey(const ValueKey('selection-checkbox-ready-1')),
      );
      await tester.pump();
      expect(find.text('1개 선택됨'), findsOneWidget);

      await tester.tap(find.text('상품 분석 필요 2'));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('review-selection-start')),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey('review-selection-start')));
      await tester.pump();
      await tester.tap(
        find.byKey(const ValueKey('selection-checkbox-review-2')),
      );
      await tester.pump();
      expect(find.text('1개 선택됨'), findsOneWidget);

      await tester.tap(find.text('등록 가능 2'));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<Text>(find.byKey(const ValueKey('ready-selection-count')))
            .data,
        '1개 선택됨',
      );
      await tester.tap(find.byKey(const ValueKey('ready-selection-primary')));
      await tester.pumpAndSettle();

      expect(submissions, hasLength(1));
      expect(submissions.single.ids, {'ready-1'});
      expect(submissions.single.reviewRequired, isFalse);
      expect(
        find.byKey(const ValueKey('ready-selection-start')),
        findsOneWidget,
      );

      await tester.tap(find.text('상품 분석 필요 2'));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<Text>(find.byKey(const ValueKey('review-selection-count')))
            .data,
        '1개 선택됨',
      );
      await tester.tap(find.byKey(const ValueKey('review-ai-reanalysis')));
      await tester.pumpAndSettle();

      expect(submissions, hasLength(2));
      expect(submissions.last.ids, {'review-2'});
      expect(submissions.last.reviewRequired, isTrue);
    });

    testWidgets('전체 선택 checkbox가 현재 탭 상품만 토글한다', (tester) async {
      await _setDesktopTestSize(tester);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SavedPage(
              products: [
                _draft(id: 'ready-1', reviewRequired: false),
                _draft(id: 'ready-2', reviewRequired: false),
                _draft(id: 'review-1', reviewRequired: true),
              ],
              onEdit: (_) {},
              onDelete: (_) async {},
              onToggleReviewRequired: (_) async {},
              selectedReviewProductId: null,
              onReviewProductSelected: (_) {},
              onRegisterReviewProduct: (_) async {},
              onMoveSelectedToReview: (_) async {},
            ),
          ),
        ),
      );

      await tester.tap(find.byKey(const ValueKey('ready-selection-start')));
      await tester.pump();
      await tester.tap(
        find.byKey(const ValueKey('ready-selection-select-all')),
      );
      await tester.pump();

      expect(find.text('2개 선택됨'), findsOneWidget);
      expect(
        tester
            .widget<Checkbox>(
              find.byKey(const ValueKey('selection-checkbox-ready-1')),
            )
            .value,
        isTrue,
      );
      expect(
        tester
            .widget<Checkbox>(
              find.byKey(const ValueKey('selection-checkbox-ready-2')),
            )
            .value,
        isTrue,
      );

      await tester.tap(
        find.byKey(const ValueKey('ready-selection-select-all')),
      );
      await tester.pump();
      expect(find.text('0개 선택됨'), findsOneWidget);
    });

    testWidgets('재검색 callback 예외를 안내하고 현재 탭 선택 모드를 종료한다', (tester) async {
      await _setDesktopTestSize(tester);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SavedPage(
              products: [_draft(id: 'review-1', reviewRequired: true)],
              onEdit: (_) {},
              onDelete: (_) async {},
              onToggleReviewRequired: (_) async {},
              selectedReviewProductId: null,
              onReviewProductSelected: (_) {},
              onRegisterReviewProduct: (_) async {},
              onReanalyzeSelected: (_) async => throw StateError('test'),
            ),
          ),
        ),
      );

      await tester.tap(find.text('상품 분석 필요 1'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('review-selection-start')));
      await tester.pump();
      await tester.tap(
        find.byKey(const ValueKey('selection-checkbox-review-1')),
      );
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('review-ai-reanalysis')));
      await tester.pumpAndSettle();

      expect(find.textContaining('AI 재검색 실행에 실패했습니다'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('review-selection-start')),
        findsOneWidget,
      );
    });

    testWidgets('재분석 상품은 세 번째 탭에만 표시되고 실행 중에도 보류 선택할 수 있다', (tester) async {
      await _setDesktopTestSize(tester);
      Set<String>? heldIds;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SavedPage(
              products: [
                _draft(id: 'ready-1', reviewRequired: false),
                _draft(id: 'review-1', reviewRequired: true),
                _draft(
                  id: 'pending-1',
                  reviewRequired: true,
                  reanalysisPending: true,
                ),
              ],
              onEdit: (_) {},
              onDelete: (_) async {},
              onToggleReviewRequired: (_) async {},
              selectedReviewProductId: null,
              onReviewProductSelected: (_) {},
              onRegisterReviewProduct: (_) async {},
              onCancelReanalysisSelected: (ids) async {
                heldIds = Set<String>.of(ids);
              },
              reanalysisBusy: true,
              onToggleReanalysisPause: () {},
              onStopReanalysis: () {},
            ),
          ),
        ),
      );

      expect(find.text('등록 가능 1'), findsOneWidget);
      expect(find.text('상품 분석 필요 1'), findsOneWidget);
      expect(find.text('재분석 상품 1'), findsOneWidget);

      await tester.tap(find.text('재분석 상품 1'));
      await tester.pumpAndSettle();
      expect(find.text('pending-1 자켓'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('reanalysis-toggle-pause')),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('reanalysis-stop')), findsOneWidget);

      await tester.tap(
        find.byKey(const ValueKey('reanalysis-selection-start')),
      );
      await tester.pump();
      await tester.tap(
        find.byKey(const ValueKey('selection-checkbox-pending-1')),
      );
      await tester.pump();
      await tester.tap(
        find.byKey(const ValueKey('reanalysis-selection-primary')),
      );
      await tester.pumpAndSettle();

      expect(heldIds, {'pending-1'});
    });
  });

  group('재검색 결과 안전 병합', () {
    test('기존 ID·원본 사진·ShopMode를 보존하고 분석 필드를 교체한다', () {
      final existing = _draft(
        id: 'stored-id',
        reviewRequired: true,
        shopMode: ShopMode.damiShop,
        imagePaths: const ['original-1.jpg', 'original-2.jpg'],
      );
      final analyzed =
          _draft(
              id: 'new-ai-uuid',
              reviewRequired: false,
              shopMode: ShopMode.damiShop,
              imagePaths: const ['temporary.jpg'],
            )
            ..brand = '재분석 브랜드'
            ..price = 19000
            ..pricingSource = PricingSource.fallback;

      final merged = ProductReanalysisMerge.merge(
        existing: existing,
        analyzed: analyzed,
      );

      expect(merged.id, 'stored-id');
      expect(merged.imagePaths, ['original-1.jpg', 'original-2.jpg']);
      expect(merged.shopMode, ShopMode.damiShop);
      expect(merged.brand, '재분석 브랜드');
      expect(merged.price, 19000);
      expect(merged.reviewRequired, isFalse);
      expect(merged.pricingSource, PricingSource.fallback);
    });

    test('다른 ShopMode의 재분석 결과는 병합하지 않는다', () {
      expect(
        () => ProductReanalysisMerge.merge(
          existing: _draft(
            id: 'same-id',
            reviewRequired: false,
            shopMode: ShopMode.myShop,
          ),
          analyzed: _draft(
            id: 'new-id',
            reviewRequired: false,
            shopMode: ShopMode.bunjang,
          ),
        ),
        throwsStateError,
      );
    });

    test('UPDATE-only 저장은 기존 row만 갱신하고 신규 INSERT를 막는다', () async {
      final database = await databaseFactoryFfi.openDatabase(
        inMemoryDatabasePath,
      );
      addTearDown(database.close);
      final existing = _draft(
        id: 'stored-id',
        reviewRequired: true,
        shopMode: ShopMode.myShop,
        imagePaths: const ['original.jpg'],
      );
      await _createProductTable(database, existing.toDb());
      await database.insert('products', existing.toDb());
      final repository = _InMemoryProductRepository(database);
      final analyzed = _draft(
        id: 'ai-id',
        reviewRequired: false,
        shopMode: ShopMode.myShop,
        imagePaths: const ['temporary.jpg'],
      )..brand = '새 브랜드';
      final replacement = ProductReanalysisMerge.merge(
        existing: existing,
        analyzed: analyzed,
      );

      await repository.replaceExistingAnalysis(replacement);

      final rows = await database.query('products');
      expect(rows, hasLength(1));
      expect(rows.single['id'], 'stored-id');
      expect(rows.single['image_paths'], 'original.jpg');
      expect(rows.single['brand'], '새 브랜드');

      final missing = _draft(
        id: 'missing-id',
        reviewRequired: false,
        shopMode: ShopMode.myShop,
      );
      await expectLater(
        repository.replaceExistingAnalysis(missing),
        throwsStateError,
      );
      expect(await database.query('products'), hasLength(1));
    });
  });
}

Future<void> _setDesktopTestSize(WidgetTester tester) async {
  tester.view.physicalSize = const Size(1200, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

Future<void> _createProductTable(
  Database database,
  Map<String, Object?> values,
) async {
  final columns = values.entries
      .map((entry) {
        if (entry.key == 'id') return 'id TEXT PRIMARY KEY';
        final type = entry.value is int ? 'INTEGER' : 'TEXT';
        return '${entry.key} $type';
      })
      .join(', ');
  await database.execute('CREATE TABLE products ($columns)');
}

class _InMemoryProductRepository extends ProductRepository {
  _InMemoryProductRepository(this.database);

  final Database database;

  @override
  Future<Database> get db async => database;
}

ProductDraft _draft({
  required String id,
  required bool reviewRequired,
  bool reanalysisPending = false,
  ShopMode shopMode = ShopMode.myShop,
  List<String> imagePaths = const [],
}) {
  return ProductDraft(
    id: id,
    imagePaths: imagePaths,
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
    price: 8000,
    title: '$id 자켓',
    description: '테스트 본문',
    tags: const ['테스트'],
    marketLow: 7000,
    marketTypical: 8000,
    marketHigh: 9000,
    marketConfidence: 80,
    marketEvidence: '실제 검색 가격 3건',
    reviewRequired: reviewRequired,
    reviewReason: reviewRequired ? '추가 확인 필요' : '',
    reanalysisPending: reanalysisPending,
    shopMode: shopMode,
    pricingSource: shopMode == ShopMode.bunjang
        ? PricingSource.bunjangAnchor
        : PricingSource.legacySearch,
  );
}
