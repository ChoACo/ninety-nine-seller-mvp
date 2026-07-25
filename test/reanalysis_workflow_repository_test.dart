import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:ninety_nine_seller_mvp/config/shop_mode.dart';
import 'package:ninety_nine_seller_mvp/models/product_draft.dart';
import 'package:ninety_nine_seller_mvp/models/product_reanalysis_merge.dart';
import 'package:ninety_nine_seller_mvp/models/product_repository.dart';
import 'package:ninety_nine_seller_mvp/models/reanalysis_workflow_policy.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();

  late Database database;
  late _InMemoryProductRepository repository;

  setUp(() async {
    database = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
    final template = _draft(id: 'schema');
    await _createProductTable(database, template.toDb());
    repository = _InMemoryProductRepository(database);
  });

  tearDown(() => database.close());

  test('재분석 pending 이동과 보류 복귀는 ID와 ShopMode 교집합만 변경한다', () async {
    final mine = _draft(id: 'mine', reviewRequired: true, manualApproved: true);
    final ready = _draft(id: 'ready');
    final otherMode = _draft(
      id: 'other',
      shopMode: ShopMode.damiShop,
      reviewRequired: true,
    );
    await database.insert('products', mine.toDb());
    await database.insert('products', ready.toDb());
    await database.insert('products', otherMode.toDb());

    final marked = await repository.markReanalysisPending(
      ids: {'mine', 'ready', 'other', 'missing'},
      shopMode: ShopMode.myShop,
    );

    expect(marked, 1);
    var mineRow = (await database.query(
      'products',
      where: 'id = ?',
      whereArgs: ['mine'],
    )).single;
    final otherRow = (await database.query(
      'products',
      where: 'id = ?',
      whereArgs: ['other'],
    )).single;
    expect(mineRow['reanalysis_pending'], 1);
    expect(mineRow['review_required'], 1);
    expect(mineRow['review_reason'], 'AI 재분석 진행 중');
    expect(mineRow['manual_approved'], 0);
    final readyRow = (await database.query(
      'products',
      where: 'id = ?',
      whereArgs: ['ready'],
    )).single;
    expect(readyRow['reanalysis_pending'], 0);
    expect(readyRow['review_required'], 0);
    expect(otherRow['reanalysis_pending'], 0);

    final returned = await repository.returnReanalysisToReview(
      ids: {'mine', 'other'},
      shopMode: ShopMode.myShop,
      reason: '사용자 재분석 중단',
    );

    expect(returned, 1);
    mineRow = (await database.query(
      'products',
      where: 'id = ?',
      whereArgs: ['mine'],
    )).single;
    expect(mineRow['reanalysis_pending'], 0);
    expect(mineRow['review_required'], 1);
    expect(mineRow['review_reason'], '사용자 재분석 중단');
  });

  test('등록 가능에서 보류로 이동할 때 수동 승인을 보존한다', () async {
    final ready = _draft(id: 'ready', manualApproved: true);
    final wrongMode = _draft(id: 'wrong-mode', shopMode: ShopMode.bunjang);
    await database.insert('products', ready.toDb());
    await database.insert('products', wrongMode.toDb());

    final affected = await repository.moveProductsToReview(
      ids: {'ready', 'wrong-mode'},
      shopMode: ShopMode.myShop,
    );

    expect(affected, 1);
    final row = (await database.query(
      'products',
      where: 'id = ?',
      whereArgs: ['ready'],
    )).single;
    expect(row['review_required'], 1);
    expect(row['review_reason'], '사용자 수동 분석 요청');
    expect(row['manual_approved'], 1);
  });

  test('상품 분석 필요에서 등록 가능 이동은 수동 승인과 빈 사유를 기록한다', () async {
    final review = _draft(id: 'review', reviewRequired: true);
    await database.insert('products', review.toDb());

    final affected = await repository.moveProductsToReady(
      ids: {'review'},
      shopMode: ShopMode.myShop,
    );

    expect(affected, 1);
    final row = (await database.query(
      'products',
      where: 'id = ?',
      whereArgs: ['review'],
    )).single;
    expect(row['review_required'], 0);
    expect(row['review_reason'], '');
    expect(row['manual_approved'], 1);
    expect(row['reanalysis_pending'], 0);
  });

  test('취소와 완료 SQL 순서와 무관하게 사용자 보류가 최종 승리한다', () async {
    final cancelFirst = _draft(id: 'cancel-first', reviewRequired: true);
    final completeFirst = _draft(id: 'complete-first', reviewRequired: true);
    await database.insert('products', cancelFirst.toDb());
    await database.insert('products', completeFirst.toDb());
    await repository.markReanalysisPending(
      ids: {'cancel-first', 'complete-first'},
      shopMode: ShopMode.myShop,
    );

    await repository.returnReanalysisToReview(
      ids: {'cancel-first'},
      shopMode: ShopMode.myShop,
      reason: '사용자 재분석 중단',
    );
    final staleCompletionApplied = await repository.completePendingReanalysis(
      _draft(id: 'cancel-first')..brand = '취소 뒤 도착한 결과',
    );

    expect(staleCompletionApplied, isFalse);
    var row = (await database.query(
      'products',
      where: 'id = ?',
      whereArgs: ['cancel-first'],
    )).single;
    expect(row['reanalysis_pending'], 0);
    expect(row['review_required'], 1);
    expect(row['review_reason'], '사용자 재분석 중단');
    expect(row['brand'], '테스트브랜드');

    final completionApplied = await repository.completePendingReanalysis(
      _draft(id: 'complete-first')..brand = '먼저 저장된 결과',
    );
    await repository.returnReanalysisToReview(
      ids: {'complete-first'},
      shopMode: ShopMode.myShop,
      reason: '사용자 재분석 중단',
    );

    expect(completionApplied, isTrue);
    row = (await database.query(
      'products',
      where: 'id = ?',
      whereArgs: ['complete-first'],
    )).single;
    expect(row['brand'], '먼저 저장된 결과');
    expect(row['reanalysis_pending'], 0);
    expect(row['review_required'], 1);
    expect(row['review_reason'], '사용자 재분석 중단');
  });

  test('시작 mark보다 정지가 먼저 도착해도 finally 복구 후 pending이 남지 않는다', () async {
    final product = _draft(id: 'startup-stop', reviewRequired: true);
    await database.insert('products', product.toDb());

    // Stop request wins the UI race before the asynchronous queue mark lands.
    await repository.returnReanalysisToReview(
      ids: {'startup-stop'},
      shopMode: ShopMode.myShop,
      reason: '사용자 재분석 중단',
    );
    await repository.markReanalysisPending(
      ids: {'startup-stop'},
      shopMode: ShopMode.myShop,
    );
    // The orchestration finally block retains the active ID and cleans it up.
    await repository.returnReanalysisToReview(
      ids: {'startup-stop'},
      shopMode: ShopMode.myShop,
      reason: '사용자 재분석 중단',
    );

    final row = (await database.query(
      'products',
      where: 'id = ?',
      whereArgs: ['startup-stop'],
    )).single;
    expect(row['reanalysis_pending'], 0);
    expect(row['review_required'], 1);
    expect(row['review_reason'], '사용자 재분석 중단');
  });

  test('재분석 결과의 정상 보류 판정과 사유를 병합 시 보존한다', () {
    final existing = _draft(id: 'existing', reviewRequired: true)
      ..reanalysisPending = true;
    final analyzed = _draft(id: 'ai-result', reviewRequired: true)
      ..reviewReason = '상품 형태 완전 인식 불가'
      ..price = 0;

    final merged = ProductReanalysisMerge.merge(
      existing: existing,
      analyzed: analyzed,
    );

    expect(merged.reanalysisPending, isFalse);
    expect(merged.reviewRequired, isTrue);
    expect(merged.reviewReason, '상품 형태 완전 인식 불가');
    expect(merged.price, 0);
  });

  test('실행 중 stale 타일은 active ID만 취소할 수 있고 idle crash 행은 복구 가능하다', () {
    expect(
      ReanalysisWorkflowPolicy.canCancel(
        pending: true,
        workflowBusy: true,
        active: true,
      ),
      isTrue,
    );
    expect(
      ReanalysisWorkflowPolicy.canCancel(
        pending: true,
        workflowBusy: true,
        active: false,
      ),
      isFalse,
    );
    expect(
      ReanalysisWorkflowPolicy.canCancel(
        pending: true,
        workflowBusy: false,
        active: false,
      ),
      isTrue,
    );
    expect(
      ReanalysisWorkflowPolicy.canCancel(
        pending: false,
        workflowBusy: false,
        active: false,
      ),
      isFalse,
    );
    expect(
      ReanalysisWorkflowPolicy.shouldStopAfterCancellation(
        workflowBusy: true,
        remainingActiveCount: 0,
      ),
      isTrue,
    );
    expect(
      ReanalysisWorkflowPolicy.shouldStopAfterCancellation(
        workflowBusy: true,
        remainingActiveCount: 1,
      ),
      isFalse,
    );
    expect(
      ReanalysisWorkflowPolicy.shouldStopAfterCancellation(
        workflowBusy: false,
        remainingActiveCount: 0,
      ),
      isFalse,
    );
  });

  test('pending 상품은 다른 필드가 등록 가능해도 export 대상이 아니다', () {
    final product = _draft(id: 'pending', manualApproved: true)
      ..reanalysisPending = true;

    expect(product.isExportReady, isFalse);
  });

  test('기존 products DB에는 reanalysis_pending 컬럼을 안전하게 추가한다', () async {
    await database.execute('DROP TABLE products');
    await database.execute('CREATE TABLE products (id TEXT PRIMARY KEY)');

    await ProductDatabaseSchema.ensureWorkflowColumns(database);
    await ProductDatabaseSchema.ensureWorkflowColumns(database);

    final columns = await database.rawQuery('PRAGMA table_info(products)');
    expect(
      columns.where((row) => row['name'] == 'reanalysis_pending'),
      hasLength(1),
    );
  });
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
  ShopMode shopMode = ShopMode.myShop,
  bool reviewRequired = false,
  bool manualApproved = false,
}) {
  return ProductDraft(
    id: id,
    imagePaths: const ['original.jpg'],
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
    shopMode: shopMode,
    pricingSource: PricingSource.legacySearch,
    manualApproved: manualApproved,
  );
}
