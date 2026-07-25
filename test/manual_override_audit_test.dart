import 'dart:convert';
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

  test('상품 수정과 이전값·새값·사유를 한 트랜잭션으로 저장한다', () async {
    final fixture = await _AuditFixture.create();
    try {
      final updated = fixture.product.copy()
        ..brand = 'Nike'
        ..price = 21900;
      final changedAt = DateTime.utc(2026, 7, 22, 12);
      await fixture.repository.saveWithManualOverrides(updated, [
        ManualOverrideRecord(
          id: 'override-brand',
          workItemId: 'item-1',
          fieldName: 'brand',
          previousValueJson: jsonEncode(''),
          newValueJson: jsonEncode('Nike'),
          reason: '브랜드 택 확대 확인',
          createdAt: changedAt,
        ),
        ManualOverrideRecord(
          id: 'override-price',
          workItemId: 'item-1',
          fieldName: 'price',
          previousValueJson: jsonEncode(0),
          newValueJson: jsonEncode(21900),
          reason: '브랜드 택 확대 확인',
          createdAt: changedAt,
        ),
      ]);

      final stored = (await fixture.repository.all()).single;
      expect(stored.brand, 'Nike');
      expect(stored.price, 21900);
      final overrides = await fixture.repository.listManualOverrides(
        workItemId: 'item-1',
      );
      expect(overrides, hasLength(2));
      expect(overrides.map((value) => value.fieldName).toSet(), {
        'brand',
        'price',
      });
      expect(overrides.every((value) => value.reason == '브랜드 택 확대 확인'), isTrue);
    } finally {
      await fixture.dispose();
    }
  });

  test('사유가 빈 수동 수정은 상품과 감사 기록을 모두 거부한다', () async {
    final fixture = await _AuditFixture.create();
    try {
      final updated = fixture.product.copy()..brand = 'Nike';
      await expectLater(
        fixture.repository.saveWithManualOverrides(updated, [
          ManualOverrideRecord(
            id: 'override-invalid',
            workItemId: 'item-1',
            fieldName: 'brand',
            previousValueJson: jsonEncode(''),
            newValueJson: jsonEncode('Nike'),
            reason: '   ',
            createdAt: DateTime.utc(2026, 7, 22, 12),
          ),
        ]),
        throwsArgumentError,
      );
      expect((await fixture.repository.all()).single.brand, isEmpty);
      expect(
        await fixture.repository.listManualOverrides(workItemId: 'item-1'),
        isEmpty,
      );
    } finally {
      await fixture.dispose();
    }
  });
}

final class _AuditFixture {
  _AuditFixture({
    required this.root,
    required this.repository,
    required this.product,
  });

  final Directory root;
  final ProductRepository repository;
  final ProductDraft product;

  static Future<_AuditFixture> create() async {
    final root = await Directory.systemTemp.createTemp('manual-audit-');
    final repository = ProductRepository(
      databasePathOverride: '${root.path}${Platform.pathSeparator}products.db',
      databaseBackupDirectoryPathOverride:
          '${root.path}${Platform.pathSeparator}backups',
    );
    final now = DateTime.utc(2026, 7, 22, 11);
    final product = ProductDraft(
      id: 'product-1',
      imagePaths: const [],
      brand: '',
      itemName: '후드티',
      categoryLarge: '',
      categorySmall: '',
      target: '남성',
      color: '검정',
      labelSize: 'M',
      recommendedSize: 'M',
      material: '',
      conditionScore: 8,
      defects: '',
      innerTagInfo: '',
      modelNo: '',
      madeIn: '',
      estimatedYear: '',
      price: 0,
      title: '후드티',
      description: '설명',
      tags: const [],
      shopMode: ShopMode.bunjang,
    );
    await repository.save(product);
    await repository.saveWorkBatch(
      WorkBatch(
        id: 'batch-1',
        name: '감사 테스트',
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
    return _AuditFixture(root: root, repository: repository, product: product);
  }

  Future<void> dispose() async {
    await repository.close();
    if (await root.exists()) await root.delete(recursive: true);
  }
}
