import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ninety_nine_seller_mvp/config/shop_mode.dart';
import 'package:ninety_nine_seller_mvp/models/product_draft.dart';
import 'package:ninety_nine_seller_mvp/models/product_repository.dart';
import 'package:ninety_nine_seller_mvp/models/workflow_models.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  test('삭제는 연결 데이터를 보존한 채 휴지통으로 이동하고 복원할 수 있다', () async {
    final root = await Directory.systemTemp.createTemp('product-trash-');
    final repository = ProductRepository(
      databasePathOverride: '${root.path}${Platform.pathSeparator}products.db',
      databaseBackupDirectoryPathOverride:
          '${root.path}${Platform.pathSeparator}backups',
    );
    try {
      final now = DateTime.utc(2026, 7, 22, 13);
      final product = _product();
      await repository.save(product);
      await repository.saveWorkBatch(
        WorkBatch(
          id: 'batch-1',
          name: '휴지통 테스트',
          shopMode: ShopMode.bunjang,
          status: WorkItemStatus.needsReview,
          createdAt: now,
          updatedAt: now,
        ),
      );
      await repository.saveWorkItem(
        WorkItem(
          id: 'item-1',
          batchId: 'batch-1',
          productId: product.id,
          position: 0,
          status: WorkItemStatus.needsReview,
          createdAt: now,
          updatedAt: now,
        ),
      );

      await repository.delete(product.id);
      expect(await repository.all(), isEmpty);
      expect((await repository.listTrash()).single.id, product.id);
      expect(
        (await repository.getWorkItem('item-1'))?.productId,
        product.id,
        reason: '휴지통 이동은 분석 근거 연결을 삭제하면 안 됩니다.',
      );

      await repository.restoreFromTrash(product.id);
      expect((await repository.all()).single.id, product.id);
      expect(await repository.listTrash(), isEmpty);
    } finally {
      await repository.close();
      if (await root.exists()) await root.delete(recursive: true);
    }
  });
}

ProductDraft _product() => ProductDraft(
  id: 'product-1',
  imagePaths: const ['managed.jpg'],
  brand: 'Nike',
  itemName: '후드티',
  categoryLarge: '',
  categorySmall: '320120100',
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
  price: 21900,
  title: 'Nike 후드티',
  description: '설명',
  tags: const [],
  shopMode: ShopMode.bunjang,
  reviewRequired: true,
);
