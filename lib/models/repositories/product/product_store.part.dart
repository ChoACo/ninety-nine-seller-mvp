part of '../../product_repository.dart';

mixin _ProductStore on _ProductDatabase {
  Future<void> save(ProductDraft product) async {
    final database = await db;
    await database.transaction((transaction) async {
      final row = product.toDb();
      final updateValues = Map<String, Object?>.of(row)
        ..remove('id')
        ..remove('created_at');
      final updated = await transaction.update(
        'products',
        updateValues,
        where: 'id = ?',
        whereArgs: [product.id],
      );
      if (updated == 0) {
        await transaction.insert(
          'products',
          row,
          conflictAlgorithm: ConflictAlgorithm.abort,
        );
      }
    });
  }

  /// Saves an existing draft and its field-level manual audit trail in one
  /// transaction. A product change is never committed without the matching
  /// previous/new value records.
  Future<void> saveWithManualOverrides(
    ProductDraft product,
    List<ManualOverrideRecord> overrides,
  ) async {
    if (overrides.isEmpty) {
      await save(product);
      return;
    }
    final workItemIds = overrides.map((record) => record.workItemId).toSet();
    if (workItemIds.length != 1) {
      throw ArgumentError('수동 수정 기록은 하나의 작업 항목만 참조해야 합니다.');
    }
    if (overrides.any((record) => record.reason.trim().isEmpty)) {
      throw ArgumentError('모든 수동 수정 기록에는 사유가 필요합니다.');
    }
    final database = await db;
    await database.transaction((transaction) async {
      final linked = Sqflite.firstIntValue(
        await transaction.rawQuery(
          '''
          SELECT COUNT(*) FROM work_items
          WHERE id = ? AND product_id = ?
          ''',
          [workItemIds.single, product.id],
        ),
      );
      if (linked != 1) {
        throw StateError('상품에 연결된 감사 작업 항목을 찾을 수 없습니다: ${product.id}');
      }
      final values = Map<String, Object?>.of(product.toDb())
        ..remove('id')
        ..remove('created_at');
      final updated = await transaction.update(
        'products',
        values,
        where: 'id = ?',
        whereArgs: [product.id],
      );
      if (updated != 1) {
        throw StateError('수동 수정할 상품을 찾을 수 없습니다: ${product.id}');
      }
      for (final record in overrides) {
        await transaction.insert(
          'manual_overrides',
          record.toDatabaseRow(),
          conflictAlgorithm: ConflictAlgorithm.abort,
        );
      }
    });
  }

  /// Updates an existing row only when both its ID and shop mode still match.
  ///
  /// Reanalysis must never turn a stale selection into a new product INSERT or
  /// overwrite a record owned by another shop mode.
  Future<void> replaceExistingAnalysis(ProductDraft product) async {
    final database = await db;
    final values = Map<String, Object?>.of(product.toDb())..remove('id');
    final affectedRows = await database.update(
      'products',
      values,
      where: 'id = ? AND shop_mode = ?',
      whereArgs: [product.id, product.shopMode.name],
    );
    if (affectedRows == 0) {
      throw StateError('재분석 결과를 갱신할 기존 상품을 찾을 수 없습니다: ${product.id}');
    }
  }

  /// Commits an AI result only while the row still belongs to the queue.
  ///
  /// A zero-row result is an expected cancellation race: a stop action moved
  /// the product out of the queue before this write reached SQLite.
  Future<bool> completePendingReanalysis(ProductDraft product) async {
    final database = await db;
    final values = Map<String, Object?>.of(product.toDb())..remove('id');
    final affectedRows = await database.update(
      'products',
      values,
      where: 'id = ? AND shop_mode = ? AND reanalysis_pending = 1',
      whereArgs: [product.id, product.shopMode.name],
    );
    return affectedRows > 0;
  }

  Future<void> updateReviewStatus({
    required String id,
    required bool reviewRequired,
    required String reviewReason,
    required bool manualApproved,
  }) async {
    final database = await db;
    final affectedRows = await database.update(
      'products',
      {
        'review_required': reviewRequired ? 1 : 0,
        'review_reason': reviewReason,
        'manual_approved': manualApproved ? 1 : 0,
        'reanalysis_pending': 0,
      },
      where: 'id = ?',
      whereArgs: [id],
    );
    if (affectedRows == 0) {
      throw StateError('상태를 변경할 상품을 찾을 수 없습니다: $id');
    }
  }

  /// Moves selected products into the dedicated reanalysis queue atomically.
  ///
  /// The shop-mode predicate prevents stale selections from another seller
  /// mode from entering the active queue.
  Future<int> markReanalysisPending({
    required Set<String> ids,
    required ShopMode shopMode,
  }) async {
    if (ids.isEmpty) return 0;
    final database = await db;
    final marks = List.filled(ids.length, '?').join(',');
    return database.rawUpdate(
      '''
      UPDATE products
      SET reanalysis_pending = 1,
          review_required = 1,
          review_reason = ?,
          manual_approved = 0
      WHERE id IN ($marks)
        AND shop_mode = ?
        AND review_required = 1
        AND reanalysis_pending = 0
      ''',
      ['AI 재분석 진행 중', ...ids, shopMode.name],
    );
  }

  /// Forces selected products back to review without touching other modes.
  ///
  /// This intentionally also matches a just-completed row so a user cancel
  /// that arrives after result commit remains the final state.
  Future<int> returnReanalysisToReview({
    required Set<String> ids,
    required ShopMode shopMode,
    required String reason,
  }) async {
    if (ids.isEmpty) return 0;
    final database = await db;
    final marks = List.filled(ids.length, '?').join(',');
    return database.rawUpdate(
      '''
      UPDATE products
      SET reanalysis_pending = 0,
          review_required = 1,
          review_reason = ?,
          manual_approved = 0
      WHERE id IN ($marks)
        AND shop_mode = ?
      ''',
      [reason, ...ids, shopMode.name],
    );
  }

  /// Moves ready products to the review tab while preserving manual approval.
  Future<int> moveProductsToReview({
    required Set<String> ids,
    required ShopMode shopMode,
  }) async {
    if (ids.isEmpty) return 0;
    final database = await db;
    final marks = List.filled(ids.length, '?').join(',');
    return database.rawUpdate(
      '''
      UPDATE products
      SET review_required = 1,
          review_reason = ?
      WHERE id IN ($marks)
        AND shop_mode = ?
        AND review_required = 0
        AND reanalysis_pending = 0
      ''',
      ['사용자 수동 분석 요청', ...ids, shopMode.name],
    );
  }

  /// Moves reviewed products to the ready tab with explicit manual approval.
  Future<int> moveProductsToReady({
    required Set<String> ids,
    required ShopMode shopMode,
  }) async {
    if (ids.isEmpty) return 0;
    final database = await db;
    final marks = List.filled(ids.length, '?').join(',');
    return database.rawUpdate(
      '''
      UPDATE products
      SET review_required = 0,
          review_reason = '',
          manual_approved = 1
      WHERE id IN ($marks)
        AND shop_mode = ?
        AND review_required = 1
        AND reanalysis_pending = 0
      ''',
      [...ids, shopMode.name],
    );
  }

  Future<List<ProductDraft>> all() async {
    final database = await db;
    final rows = await database.query(
      'products',
      where: 'deleted_at IS NULL',
      orderBy: 'created_at DESC',
    );
    return rows.map(ProductDraft.fromDb).toList();
  }

  Future<List<ProductDraft>> listTrash() async {
    final database = await db;
    final rows = await database.query(
      'products',
      where: 'deleted_at IS NOT NULL',
      orderBy: 'datetime(deleted_at) DESC, id ASC',
    );
    return rows.map(ProductDraft.fromDb).toList(growable: false);
  }

  Future<void> markExcelCreated(List<String> ids) async {
    if (ids.isEmpty) return;
    final database = await db;
    final marks = List.filled(ids.length, '?').join(',');
    await database.rawUpdate(
      'UPDATE products SET excel_created = 1 WHERE id IN ($marks)',
      ids,
    );
  }

  Future<void> delete(String id) async {
    final database = await db;
    final changed = await database.update(
      'products',
      {
        'deleted_at': DateTime.now().toUtc().toIso8601String(),
        'deletion_reason': 'userTrash',
      },
      where: 'id = ? AND deleted_at IS NULL',
      whereArgs: [id],
    );
    if (changed != 1) {
      throw StateError('휴지통으로 이동할 상품을 찾을 수 없습니다: $id');
    }
  }

  Future<void> restoreFromTrash(String id) async {
    final database = await db;
    final changed = await database.update(
      'products',
      {'deleted_at': null, 'deletion_reason': ''},
      where: 'id = ? AND deleted_at IS NOT NULL',
      whereArgs: [id],
    );
    if (changed != 1) {
      throw StateError('휴지통에서 복원할 상품을 찾을 수 없습니다: $id');
    }
  }

  Future<void> deleteMany(List<String> ids) async {
    if (ids.isEmpty) return;
    final database = await db;
    final marks = List.filled(ids.length, '?').join(',');
    await database.rawUpdate(
      '''
      UPDATE products
      SET deleted_at = ?, deletion_reason = 'userBulkTrash'
      WHERE id IN ($marks) AND deleted_at IS NULL
      ''',
      [DateTime.now().toUtc().toIso8601String(), ...ids],
    );
  }

  Future<void> clearAll() async {
    final database = await db;
    await database.rawUpdate(
      '''
      UPDATE products
      SET deleted_at = ?, deletion_reason = 'userClearAll'
      WHERE deleted_at IS NULL
      ''',
      [DateTime.now().toUtc().toIso8601String()],
    );
  }
}
