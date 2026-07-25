import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:ninety_nine_seller_mvp/models/product_repository.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();

  late Database database;
  late ProductRepository repository;

  setUp(() async {
    database = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
    await database.execute('''
      CREATE TABLE products (
        id TEXT PRIMARY KEY,
        review_required INTEGER NOT NULL DEFAULT 0,
        review_reason TEXT NOT NULL DEFAULT '',
        manual_approved INTEGER NOT NULL DEFAULT 0,
        reanalysis_pending INTEGER NOT NULL DEFAULT 0,
        excel_created INTEGER NOT NULL DEFAULT 0,
        created_at TEXT NOT NULL
      )
    ''');
    repository = _InMemoryProductRepository(database);
  });

  tearDown(() => database.close());

  test('updateReviewStatus changes only review status columns', () async {
    const createdAt = '2026-07-16T10:00:00.000';
    await database.insert('products', {
      'id': 'product-1',
      'review_required': 1,
      'review_reason': '추가 확인 필요',
      'manual_approved': 0,
      'reanalysis_pending': 1,
      'excel_created': 1,
      'created_at': createdAt,
    });

    await repository.updateReviewStatus(
      id: 'product-1',
      reviewRequired: false,
      reviewReason: '',
      manualApproved: true,
    );

    final row = (await database.query(
      'products',
      where: 'id = ?',
      whereArgs: ['product-1'],
    )).single;
    expect(row['review_required'], 0);
    expect(row['review_reason'], '');
    expect(row['manual_approved'], 1);
    expect(row['reanalysis_pending'], 0);
    expect(row['excel_created'], 1);
    expect(row['created_at'], createdAt);
  });

  test('updateReviewStatus fails when the product does not exist', () async {
    expect(
      () => repository.updateReviewStatus(
        id: 'missing-product',
        reviewRequired: true,
        reviewReason: '사용자 수동 보류',
        manualApproved: false,
      ),
      throwsA(isA<StateError>()),
    );
  });
}

class _InMemoryProductRepository extends ProductRepository {
  _InMemoryProductRepository(this.database);

  final Database database;

  @override
  Future<Database> get db async => database;
}
