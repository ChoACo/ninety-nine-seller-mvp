part of '../../product_repository.dart';

mixin _WorkflowStore on _ProductDatabase {
  Future<void> saveWorkBatch(WorkBatch batch) async {
    final database = await db;
    await database.rawInsert(
      '''
      INSERT INTO work_batches (
        id, name, shop_mode, sale_profile, status, source_directory,
        created_at, updated_at, completed_at
      ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
      ON CONFLICT(id) DO UPDATE SET
        name = excluded.name,
        shop_mode = excluded.shop_mode,
        sale_profile = excluded.sale_profile,
        status = excluded.status,
        source_directory = excluded.source_directory,
        updated_at = excluded.updated_at
        , completed_at = excluded.completed_at
      ''',
      _valuesForColumns(batch.toDatabaseRow(), const [
        'id',
        'name',
        'shop_mode',
        'sale_profile',
        'status',
        'source_directory',
        'created_at',
        'updated_at',
        'completed_at',
      ]),
    );
  }

  Future<WorkBatch?> getWorkBatch(String id) async {
    final database = await db;
    final rows = await database.query(
      'work_batches',
      where: 'id = ?',
      whereArgs: [id],
      limit: 1,
    );
    return rows.isEmpty ? null : WorkBatch.fromDatabaseRow(rows.single);
  }

  Future<List<WorkBatch>> listWorkBatches() async {
    final database = await db;
    final rows = await database.query(
      'work_batches',
      orderBy: 'datetime(updated_at) DESC, id ASC',
    );
    return rows.map(WorkBatch.fromDatabaseRow).toList(growable: false);
  }

  Future<int> deleteWorkBatch(String id) async {
    final database = await db;
    return database.delete('work_batches', where: 'id = ?', whereArgs: [id]);
  }

  Future<void> saveWorkItem(WorkItem item) async {
    if (item.position < 0) {
      throw ArgumentError.value(item.position, 'position', '0 이상이어야 합니다.');
    }
    final database = await db;
    await database.rawInsert(
      '''
      INSERT INTO work_items (
        id, batch_id, product_id, position, status, current_job_id,
        pause_reason, last_error, metadata_json, created_at, updated_at
      ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
      ON CONFLICT(id) DO UPDATE SET
        batch_id = excluded.batch_id,
        product_id = excluded.product_id,
        position = excluded.position,
        status = excluded.status,
        current_job_id = excluded.current_job_id,
        pause_reason = excluded.pause_reason,
        last_error = excluded.last_error,
        metadata_json = excluded.metadata_json,
        updated_at = excluded.updated_at
      ''',
      _valuesForColumns(item.toDatabaseRow(), const [
        'id',
        'batch_id',
        'product_id',
        'position',
        'status',
        'current_job_id',
        'pause_reason',
        'last_error',
        'metadata_json',
        'created_at',
        'updated_at',
      ]),
    );
  }

  Future<WorkItem?> getWorkItem(String id) async {
    final database = await db;
    final rows = await database.query(
      'work_items',
      where: 'id = ?',
      whereArgs: [id],
      limit: 1,
    );
    return rows.isEmpty ? null : WorkItem.fromDatabaseRow(rows.single);
  }

  Future<WorkItem?> getWorkItemByProductId(String productId) async {
    final normalized = productId.trim();
    if (normalized.isEmpty) return null;
    final database = await db;
    final rows = await database.query(
      'work_items',
      where: 'product_id = ?',
      whereArgs: [normalized],
      orderBy: 'datetime(updated_at) DESC, id ASC',
      limit: 1,
    );
    return rows.isEmpty ? null : WorkItem.fromDatabaseRow(rows.single);
  }

  Future<List<WorkItem>> listWorkItems({required String batchId}) async {
    final database = await db;
    final rows = await database.query(
      'work_items',
      where: 'batch_id = ?',
      whereArgs: [batchId],
      orderBy: 'position ASC, datetime(created_at) ASC, id ASC',
    );
    return rows.map(WorkItem.fromDatabaseRow).toList(growable: false);
  }

  Future<List<WorkItem>> listRecoverableWorkItems({ShopMode? shopMode}) async {
    final database = await db;
    final statuses = <String>[
      WorkItemStatus.queued.name,
      WorkItemStatus.paused.name,
      WorkItemStatus.pausedCreditRequired.name,
    ];
    final statusMarks = List.filled(statuses.length, '?').join(',');
    final rows = await database.rawQuery(
      '''
      SELECT w.*
      FROM work_items w
      INNER JOIN work_batches b ON b.id = w.batch_id
      WHERE w.status IN ($statusMarks)
        ${shopMode == null ? '' : 'AND b.shop_mode = ?'}
      ORDER BY datetime(w.updated_at) ASC, w.batch_id ASC, w.position ASC
      ''',
      <Object?>[...statuses, if (shopMode != null) shopMode.name],
    );
    return rows.map(WorkItem.fromDatabaseRow).toList(growable: false);
  }

  Future<void> disposeRecoverableWorkItems({
    required Set<String> workItemIds,
    required WorkItemStatus disposition,
    DateTime? changedAt,
  }) async {
    if (workItemIds.isEmpty) return;
    if (disposition != WorkItemStatus.needsReview &&
        disposition != WorkItemStatus.cancelled) {
      throw ArgumentError.value(
        disposition,
        'disposition',
        'needsReview 또는 cancelled만 허용됩니다.',
      );
    }
    final database = await db;
    final marks = List.filled(workItemIds.length, '?').join(',');
    final now = (changedAt ?? DateTime.now()).toUtc().toIso8601String();
    await database.transaction((transaction) async {
      final rows = await transaction.rawQuery(
        '''
        SELECT id, batch_id, product_id
        FROM work_items
        WHERE id IN ($marks) AND status IN (?, ?, ?)
        ''',
        <Object?>[
          ...workItemIds,
          WorkItemStatus.queued.name,
          WorkItemStatus.paused.name,
          WorkItemStatus.pausedCreditRequired.name,
        ],
      );
      final acceptedIds = rows
          .map((row) => row['id']?.toString())
          .whereType<String>()
          .toList(growable: false);
      if (acceptedIds.isEmpty) return;
      final acceptedMarks = List.filled(acceptedIds.length, '?').join(',');
      await transaction.rawUpdate(
        '''
        UPDATE work_items
        SET status = ?, pause_reason = '', last_error = ?, updated_at = ?
        WHERE id IN ($acceptedMarks)
        ''',
        <Object?>[
          disposition.name,
          disposition == WorkItemStatus.cancelled
              ? 'userCancelled'
              : 'movedToReview',
          now,
          ...acceptedIds,
        ],
      );
      await transaction.rawUpdate(
        '''
        UPDATE analysis_jobs
        SET status = ?, last_error = ?, updated_at = ?,
            completed_at = CASE WHEN ? = ? THEN ? ELSE completed_at END
        WHERE work_item_id IN ($acceptedMarks)
          AND status IN (?, ?, ?)
        ''',
        <Object?>[
          disposition.name,
          disposition == WorkItemStatus.cancelled
              ? 'userCancelled'
              : 'movedToReview',
          now,
          disposition.name,
          WorkItemStatus.cancelled.name,
          now,
          ...acceptedIds,
          WorkItemStatus.queued.name,
          WorkItemStatus.paused.name,
          WorkItemStatus.pausedCreditRequired.name,
        ],
      );
      if (disposition == WorkItemStatus.needsReview) {
        final productIds = rows
            .map((row) => row['product_id']?.toString().trim())
            .whereType<String>()
            .where((id) => id.isNotEmpty)
            .toList(growable: false);
        if (productIds.isNotEmpty) {
          final productMarks = List.filled(productIds.length, '?').join(',');
          await transaction.rawUpdate('''
            UPDATE products
            SET review_required = 1,
                review_reason = CASE WHEN review_reason = ''
                  THEN '복구 작업을 검수로 이동' ELSE review_reason END,
                reanalysis_pending = 0
            WHERE id IN ($productMarks)
            ''', productIds);
        }
      }
      final batchIds = rows
          .map((row) => row['batch_id']?.toString())
          .whereType<String>()
          .toSet();
      for (final batchId in batchIds) {
        final active =
            Sqflite.firstIntValue(
              await transaction.rawQuery(
                '''
                SELECT COUNT(*) FROM work_items
                WHERE batch_id = ? AND status IN (?, ?, ?, ?)
                ''',
                [
                  batchId,
                  WorkItemStatus.queued.name,
                  WorkItemStatus.analyzing.name,
                  WorkItemStatus.paused.name,
                  WorkItemStatus.pausedCreditRequired.name,
                ],
              ),
            ) ??
            0;
        if (active == 0) {
          await transaction.update(
            'work_batches',
            {'status': disposition.name, 'updated_at': now},
            where: 'id = ?',
            whereArgs: [batchId],
          );
        }
      }
    });
  }

  Future<void> linkWorkItemProduct({
    required String workItemId,
    required String productId,
    DateTime? updatedAt,
  }) async {
    final normalizedProductId = productId.trim();
    if (normalizedProductId.isEmpty) {
      throw ArgumentError.value(productId, 'productId', '비어 있을 수 없습니다.');
    }
    final database = await db;
    final changed = await database.update(
      'work_items',
      {
        'product_id': normalizedProductId,
        'updated_at': (updatedAt ?? DateTime.now()).toUtc().toIso8601String(),
      },
      where: 'id = ?',
      whereArgs: [workItemId],
    );
    if (changed != 1) {
      throw StateError('상품을 연결할 작업 항목이 없습니다: $workItemId');
    }
  }

  Future<void> saveWorkItemPhoto(WorkItemPhoto photo) async {
    if (photo.position < 0) {
      throw ArgumentError.value(photo.position, 'position', '0 이상이어야 합니다.');
    }
    final database = await db;
    await database.transaction((transaction) async {
      if (photo.isCover) {
        await transaction.update(
          'work_item_photos',
          {'is_cover': 0},
          where: 'work_item_id = ? AND id <> ? AND is_cover = 1',
          whereArgs: [photo.workItemId, photo.id],
        );
      }
      await _upsertWorkItemPhoto(transaction, photo);
    });
  }

  Future<void> replaceWorkItemPhotos(
    String workItemId,
    List<WorkItemPhoto> photos,
  ) async {
    final ids = <String>{};
    final positions = <int>{};
    var coverCount = 0;
    for (final photo in photos) {
      if (photo.workItemId != workItemId) {
        throw ArgumentError('모든 사진의 workItemId가 대상 상품과 같아야 합니다.');
      }
      if (photo.position < 0 || !positions.add(photo.position)) {
        throw ArgumentError('사진 position은 중복 없는 0 이상의 값이어야 합니다.');
      }
      if (!ids.add(photo.id)) {
        throw ArgumentError('사진 ID는 중복될 수 없습니다: ${photo.id}');
      }
      if (photo.isCover) coverCount++;
    }
    if (coverCount > 1) {
      throw ArgumentError('대표 사진은 하나만 지정할 수 있습니다.');
    }

    final database = await db;
    await database.transaction((transaction) async {
      await transaction.delete(
        'work_item_photos',
        where: 'work_item_id = ?',
        whereArgs: [workItemId],
      );
      for (final photo in photos) {
        await transaction.insert('work_item_photos', photo.toDatabaseRow());
      }
    });
  }

  Future<List<WorkItemPhoto>> listWorkItemPhotos({
    required String workItemId,
  }) async {
    final database = await db;
    final rows = await database.query(
      'work_item_photos',
      where: 'work_item_id = ?',
      whereArgs: [workItemId],
      orderBy: 'position ASC, id ASC',
    );
    return rows.map(WorkItemPhoto.fromDatabaseRow).toList(growable: false);
  }

  Future<void> saveAnalysisJob(AnalysisJob job) async {
    if (job.attemptCount < 0) {
      throw ArgumentError.value(
        job.attemptCount,
        'attemptCount',
        '0 이상이어야 합니다.',
      );
    }
    final database = await db;
    await database.rawInsert(
      '''
      INSERT INTO analysis_jobs (
        id, work_item_id, idempotency_key, stage, status, attempt_count,
        checkpoint, last_error, created_at, started_at, updated_at,
        completed_at
      ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
      ON CONFLICT(id) DO UPDATE SET
        work_item_id = excluded.work_item_id,
        idempotency_key = excluded.idempotency_key,
        stage = excluded.stage,
        status = excluded.status,
        attempt_count = excluded.attempt_count,
        checkpoint = excluded.checkpoint,
        last_error = excluded.last_error,
        started_at = excluded.started_at,
        updated_at = excluded.updated_at,
        completed_at = excluded.completed_at
      ''',
      _valuesForColumns(job.toDatabaseRow(), const [
        'id',
        'work_item_id',
        'idempotency_key',
        'stage',
        'status',
        'attempt_count',
        'checkpoint',
        'last_error',
        'created_at',
        'started_at',
        'updated_at',
        'completed_at',
      ]),
    );
  }

  Future<List<AnalysisJob>> listAnalysisJobs({String? workItemId}) async {
    final database = await db;
    final rows = await database.query(
      'analysis_jobs',
      where: workItemId == null ? null : 'work_item_id = ?',
      whereArgs: workItemId == null ? null : [workItemId],
      orderBy: 'datetime(updated_at) DESC, id ASC',
    );
    return rows.map(AnalysisJob.fromDatabaseRow).toList(growable: false);
  }

  Future<AnalysisJob?> getAnalysisJob(String id) async {
    final database = await db;
    final rows = await database.query(
      'analysis_jobs',
      where: 'id = ?',
      whereArgs: [id],
      limit: 1,
    );
    return rows.isEmpty ? null : AnalysisJob.fromDatabaseRow(rows.single);
  }

  Future<void> startAnalysisJob({
    required String jobId,
    required AnalysisRun run,
  }) async {
    if (run.analysisJobId != jobId) {
      throw ArgumentError('AnalysisRun.analysisJobId가 시작할 작업 ID와 다릅니다.');
    }
    if (run.attempt < 1) {
      throw ArgumentError.value(run.attempt, 'attempt', '1 이상이어야 합니다.');
    }
    final database = await db;
    await database.transaction((transaction) async {
      final rows = await transaction.query(
        'analysis_jobs',
        columns: ['work_item_id', 'status'],
        where: 'id = ?',
        whereArgs: [jobId],
        limit: 1,
      );
      if (rows.isEmpty) {
        throw StateError('시작할 분석 작업을 찾을 수 없습니다: $jobId');
      }
      final previousStatus = workItemStatusFromStorage(rows.single['status']);
      if (!const {
        WorkItemStatus.queued,
        WorkItemStatus.paused,
        WorkItemStatus.pausedCreditRequired,
      }.contains(previousStatus)) {
        throw StateError('현재 상태에서는 분석 작업을 시작할 수 없습니다: ${previousStatus.name}');
      }
      final workItemId = rows.single['work_item_id']?.toString() ?? '';
      final now = run.startedAt.toUtc().toIso8601String();
      await transaction.rawUpdate(
        '''
        UPDATE analysis_jobs
        SET status = ?, attempt_count = ?, started_at = COALESCE(started_at, ?),
            updated_at = ?, completed_at = NULL, last_error = ''
        WHERE id = ?
        ''',
        [WorkItemStatus.analyzing.name, run.attempt, now, now, jobId],
      );
      final itemRows = await transaction.rawUpdate(
        '''
        UPDATE work_items
        SET status = ?, current_job_id = ?, pause_reason = '',
            last_error = '', updated_at = ?
        WHERE id = ?
        ''',
        [WorkItemStatus.analyzing.name, jobId, now, workItemId],
      );
      if (itemRows != 1) {
        throw StateError('분석 작업의 상품을 찾을 수 없습니다: $workItemId');
      }
      await transaction.insert('analysis_runs', run.toDatabaseRow());
    });
  }

  Future<void> checkpointAnalysisJob({
    required String jobId,
    required String checkpoint,
    DateTime? updatedAt,
  }) async {
    final database = await db;
    final changed = await database.update(
      'analysis_jobs',
      {
        'checkpoint': checkpoint,
        'updated_at': (updatedAt ?? DateTime.now()).toUtc().toIso8601String(),
      },
      where: 'id = ? AND status IN (?, ?, ?, ?)',
      whereArgs: [
        jobId,
        WorkItemStatus.queued.name,
        WorkItemStatus.analyzing.name,
        WorkItemStatus.paused.name,
        WorkItemStatus.pausedCreditRequired.name,
      ],
    );
    if (changed != 1) {
      throw StateError('체크포인트를 저장할 활성 분석 작업이 없습니다: $jobId');
    }
  }

  Future<void> pauseAnalysisJob({
    required String jobId,
    String reason = 'userPaused',
    String? checkpoint,
    WorkItemStatus pauseStatus = WorkItemStatus.paused,
    DateTime? pausedAt,
  }) async {
    if (pauseStatus != WorkItemStatus.paused &&
        pauseStatus != WorkItemStatus.pausedCreditRequired) {
      throw ArgumentError.value(
        pauseStatus,
        'pauseStatus',
        'paused 또는 pausedCreditRequired만 허용됩니다.',
      );
    }
    final database = await db;
    final now = (pausedAt ?? DateTime.now()).toUtc().toIso8601String();
    await database.transaction((transaction) async {
      final rows = await transaction.query(
        'analysis_jobs',
        columns: ['work_item_id'],
        where: 'id = ? AND status IN (?, ?)',
        whereArgs: [
          jobId,
          WorkItemStatus.queued.name,
          WorkItemStatus.analyzing.name,
        ],
        limit: 1,
      );
      if (rows.isEmpty) {
        throw StateError('일시정지할 활성 분석 작업이 없습니다: $jobId');
      }
      final values = <String, Object?>{
        'status': pauseStatus.name,
        'last_error': reason,
        'updated_at': now,
      };
      if (checkpoint != null) values['checkpoint'] = checkpoint;
      await transaction.update(
        'analysis_jobs',
        values,
        where: 'id = ?',
        whereArgs: [jobId],
      );
      await transaction.update(
        'work_items',
        {
          'status': pauseStatus.name,
          'current_job_id': jobId,
          'pause_reason': reason,
          'updated_at': now,
        },
        where: 'id = ?',
        whereArgs: [rows.single['work_item_id']],
      );
      await transaction.rawUpdate(
        '''
        UPDATE analysis_runs
        SET status = ?, finished_at = COALESCE(finished_at, ?),
            last_error = CASE WHEN last_error = '' THEN ? ELSE last_error END
        WHERE analysis_job_id = ? AND status = ?
        ''',
        [
          AnalysisRunStatus.interrupted.name,
          now,
          reason,
          jobId,
          AnalysisRunStatus.running.name,
        ],
      );
    });
  }

  Future<void> resumeAnalysisJob({
    required String jobId,
    DateTime? resumedAt,
  }) async {
    final database = await db;
    final now = (resumedAt ?? DateTime.now()).toUtc().toIso8601String();
    await database.transaction((transaction) async {
      final rows = await transaction.query(
        'analysis_jobs',
        columns: ['work_item_id'],
        where: 'id = ? AND status IN (?, ?)',
        whereArgs: [
          jobId,
          WorkItemStatus.paused.name,
          WorkItemStatus.pausedCreditRequired.name,
        ],
        limit: 1,
      );
      if (rows.isEmpty) {
        throw StateError('재개할 일시정지 분석 작업이 없습니다: $jobId');
      }
      await transaction.update(
        'analysis_jobs',
        {
          'status': WorkItemStatus.queued.name,
          'last_error': '',
          'updated_at': now,
          'completed_at': null,
        },
        where: 'id = ?',
        whereArgs: [jobId],
      );
      await transaction.update(
        'work_items',
        {
          'status': WorkItemStatus.queued.name,
          'current_job_id': jobId,
          'pause_reason': '',
          'last_error': '',
          'updated_at': now,
        },
        where: 'id = ?',
        whereArgs: [rows.single['work_item_id']],
      );
    });
  }

  Future<void> completeAnalysisJob({
    required String jobId,
    required String runId,
    required bool needsReview,
    String resultJson = '{}',
    String model = '',
    String promptVersion = '',
    String schemaVersion = '',
    String catalogVersion = '',
    String? productId,
    DateTime? completedAt,
  }) async {
    final database = await db;
    final now = (completedAt ?? DateTime.now()).toUtc().toIso8601String();
    final itemStatus = needsReview
        ? WorkItemStatus.needsReview
        : WorkItemStatus.ready;
    await database.transaction((transaction) async {
      final jobs = await transaction.query(
        'analysis_jobs',
        columns: ['work_item_id'],
        where: 'id = ? AND status = ?',
        whereArgs: [jobId, WorkItemStatus.analyzing.name],
        limit: 1,
      );
      if (jobs.isEmpty) {
        throw StateError('완료할 실행 중 분석 작업이 없습니다: $jobId');
      }
      final changedRun = await transaction.update(
        'analysis_runs',
        {
          'status': AnalysisRunStatus.succeeded.name,
          'model': model,
          'prompt_version': promptVersion,
          'schema_version': schemaVersion,
          'catalog_version': catalogVersion,
          'result_json': resultJson,
          'finished_at': now,
          'last_error': '',
        },
        where: 'id = ? AND analysis_job_id = ? AND status = ?',
        whereArgs: [runId, jobId, AnalysisRunStatus.running.name],
      );
      if (changedRun != 1) {
        throw StateError('완료할 분석 실행 기록이 없습니다: $runId');
      }
      await transaction.update(
        'analysis_jobs',
        {
          'status': itemStatus.name,
          'checkpoint': 'completed',
          'last_error': '',
          'updated_at': now,
          'completed_at': now,
        },
        where: 'id = ?',
        whereArgs: [jobId],
      );
      final itemValues = <String, Object?>{
        'status': itemStatus.name,
        'current_job_id': jobId,
        'pause_reason': '',
        'last_error': '',
        'updated_at': now,
      };
      final normalizedProductId = productId?.trim();
      if (normalizedProductId != null && normalizedProductId.isNotEmpty) {
        itemValues['product_id'] = normalizedProductId;
      }
      final changedItem = await transaction.update(
        'work_items',
        itemValues,
        where: 'id = ?',
        whereArgs: [jobs.single['work_item_id']],
      );
      if (changedItem != 1) {
        throw StateError('완료할 분석 작업의 상품을 찾을 수 없습니다.');
      }
    });
  }

  Future<void> failAnalysisJob({
    required String jobId,
    required String error,
    DateTime? failedAt,
  }) async {
    final normalizedError = error.trim().isEmpty
        ? 'analysisFailed'
        : error.trim();
    final database = await db;
    final now = (failedAt ?? DateTime.now()).toUtc().toIso8601String();
    await database.transaction((transaction) async {
      final jobs = await transaction.query(
        'analysis_jobs',
        columns: ['work_item_id'],
        where: 'id = ? AND status IN (?, ?, ?, ?)',
        whereArgs: [
          jobId,
          WorkItemStatus.queued.name,
          WorkItemStatus.analyzing.name,
          WorkItemStatus.paused.name,
          WorkItemStatus.pausedCreditRequired.name,
        ],
        limit: 1,
      );
      if (jobs.isEmpty) {
        throw StateError('실패 처리할 활성 분석 작업이 없습니다: $jobId');
      }
      await transaction.update(
        'analysis_jobs',
        {
          'status': WorkItemStatus.failed.name,
          'last_error': normalizedError,
          'updated_at': now,
          'completed_at': now,
        },
        where: 'id = ?',
        whereArgs: [jobId],
      );
      await transaction.update(
        'work_items',
        {
          'status': WorkItemStatus.failed.name,
          'current_job_id': jobId,
          'pause_reason': '',
          'last_error': normalizedError,
          'updated_at': now,
        },
        where: 'id = ?',
        whereArgs: [jobs.single['work_item_id']],
      );
      await transaction.rawUpdate(
        '''
        UPDATE analysis_runs
        SET status = ?, finished_at = COALESCE(finished_at, ?), last_error = ?
        WHERE analysis_job_id = ? AND status = ?
        ''',
        [
          AnalysisRunStatus.failed.name,
          now,
          normalizedError,
          jobId,
          AnalysisRunStatus.running.name,
        ],
      );
    });
  }

  Future<void> saveAnalysisRun(AnalysisRun run) async {
    if (run.attempt < 1) {
      throw ArgumentError.value(run.attempt, 'attempt', '1 이상이어야 합니다.');
    }
    final database = await db;
    await database.rawInsert(
      '''
      INSERT INTO analysis_runs (
        id, analysis_job_id, attempt, status, model, prompt_version,
        schema_version, catalog_version, request_json, result_json,
        started_at, finished_at, last_error
      ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
      ON CONFLICT(id) DO UPDATE SET
        status = excluded.status,
        model = excluded.model,
        prompt_version = excluded.prompt_version,
        schema_version = excluded.schema_version,
        catalog_version = excluded.catalog_version,
        result_json = excluded.result_json,
        finished_at = excluded.finished_at,
        last_error = excluded.last_error
      ''',
      _valuesForColumns(run.toDatabaseRow(), const [
        'id',
        'analysis_job_id',
        'attempt',
        'status',
        'model',
        'prompt_version',
        'schema_version',
        'catalog_version',
        'request_json',
        'result_json',
        'started_at',
        'finished_at',
        'last_error',
      ]),
    );
  }

  Future<List<AnalysisRun>> listAnalysisRuns({required String jobId}) async {
    final database = await db;
    final rows = await database.query(
      'analysis_runs',
      where: 'analysis_job_id = ?',
      whereArgs: [jobId],
      orderBy: 'attempt ASC, datetime(started_at) ASC',
    );
    return rows.map(AnalysisRun.fromDatabaseRow).toList(growable: false);
  }

  Future<void> saveRecognitionEvidence({
    required RecognitionResultRecord recognition,
    required CategoryDecisionRecord categoryDecision,
  }) async {
    if (categoryDecision.workItemId != recognition.workItemId ||
        categoryDecision.recognitionResultId != recognition.id) {
      throw ArgumentError('카테고리 결정은 같은 작업의 인식 결과를 참조해야 합니다.');
    }
    final database = await db;
    await database.transaction((transaction) async {
      await transaction.insert(
        'recognition_results',
        recognition.toDatabaseRow(),
        conflictAlgorithm: ConflictAlgorithm.abort,
      );
      await transaction.insert(
        'category_decisions',
        categoryDecision.toDatabaseRow(),
        conflictAlgorithm: ConflictAlgorithm.abort,
      );
    });
  }

  Future<void> saveCategoryDecision(CategoryDecisionRecord decision) async {
    final database = await db;
    await database.insert(
      'category_decisions',
      decision.toDatabaseRow(),
      conflictAlgorithm: ConflictAlgorithm.abort,
    );
  }

  Future<List<RecognitionResultRecord>> listRecognitionResults({
    required String workItemId,
  }) async {
    final database = await db;
    final rows = await database.query(
      'recognition_results',
      where: 'work_item_id = ?',
      whereArgs: [workItemId],
      orderBy: 'datetime(created_at) ASC, id ASC',
    );
    return rows
        .map(RecognitionResultRecord.fromDatabaseRow)
        .toList(growable: false);
  }

  Future<List<CategoryDecisionRecord>> listCategoryDecisions({
    required String workItemId,
  }) async {
    final database = await db;
    final rows = await database.query(
      'category_decisions',
      where: 'work_item_id = ?',
      whereArgs: [workItemId],
      orderBy: 'datetime(created_at) ASC, id ASC',
    );
    return rows
        .map(CategoryDecisionRecord.fromDatabaseRow)
        .toList(growable: false);
  }

  Future<void> saveMarketEvidence({
    required List<MarketObservationRecord> observations,
    required PriceRecommendationRecord recommendation,
    required PriceOutcomeRecord outcome,
  }) async {
    if (outcome.workItemId != recommendation.workItemId ||
        outcome.recommendationId != recommendation.id ||
        observations.any(
          (observation) =>
              observation.workItemId != recommendation.workItemId ||
              observation.analysisRunId != recommendation.analysisRunId,
        )) {
      throw ArgumentError('시세 관측·추천·최종 결과는 같은 작업 실행을 참조해야 합니다.');
    }
    final database = await db;
    await database.transaction((transaction) async {
      for (final observation in observations) {
        await transaction.insert(
          'market_observations',
          observation.toDatabaseRow(),
          conflictAlgorithm: ConflictAlgorithm.abort,
        );
      }
      await transaction.insert(
        'price_recommendations',
        recommendation.toDatabaseRow(),
        conflictAlgorithm: ConflictAlgorithm.abort,
      );
      await transaction.insert(
        'price_outcomes',
        outcome.toDatabaseRow(),
        conflictAlgorithm: ConflictAlgorithm.abort,
      );
    });
  }

  Future<List<MarketObservationRecord>> listMarketObservations({
    required String workItemId,
  }) async {
    final database = await db;
    final rows = await database.query(
      'market_observations',
      where: 'work_item_id = ?',
      whereArgs: [workItemId],
      orderBy: 'datetime(created_at) ASC, id ASC',
    );
    return rows
        .map(MarketObservationRecord.fromDatabaseRow)
        .toList(growable: false);
  }

  Future<List<PriceRecommendationRecord>> listPriceRecommendations({
    required String workItemId,
  }) async {
    final database = await db;
    final rows = await database.query(
      'price_recommendations',
      where: 'work_item_id = ?',
      whereArgs: [workItemId],
      orderBy: 'datetime(created_at) ASC, id ASC',
    );
    return rows
        .map(PriceRecommendationRecord.fromDatabaseRow)
        .toList(growable: false);
  }

  Future<List<PriceOutcomeRecord>> listPriceOutcomes({
    required String workItemId,
  }) async {
    final database = await db;
    final rows = await database.query(
      'price_outcomes',
      where: 'work_item_id = ?',
      whereArgs: [workItemId],
      orderBy: 'datetime(created_at) ASC, id ASC',
    );
    return rows.map(PriceOutcomeRecord.fromDatabaseRow).toList(growable: false);
  }

  Future<void> saveReviewIssue(ReviewIssueRecord issue) async {
    final database = await db;
    await database.rawInsert(
      '''
      INSERT INTO review_issues (
        id, work_item_id, field_name, severity, status, code, message,
        evidence_photo_ids_json, created_at, resolved_at, resolution
      ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
      ON CONFLICT(id) DO UPDATE SET
        field_name = excluded.field_name,
        severity = excluded.severity,
        status = excluded.status,
        code = excluded.code,
        message = excluded.message,
        evidence_photo_ids_json = excluded.evidence_photo_ids_json,
        resolved_at = excluded.resolved_at,
        resolution = excluded.resolution
      ''',
      _valuesForColumns(issue.toDatabaseRow(), const [
        'id',
        'work_item_id',
        'field_name',
        'severity',
        'status',
        'code',
        'message',
        'evidence_photo_ids_json',
        'created_at',
        'resolved_at',
        'resolution',
      ]),
    );
  }

  Future<List<ReviewIssueRecord>> listReviewIssues({
    required String workItemId,
    bool openOnly = false,
  }) async {
    final database = await db;
    final rows = await database.query(
      'review_issues',
      where: openOnly ? 'work_item_id = ? AND status = ?' : 'work_item_id = ?',
      whereArgs: openOnly
          ? [workItemId, WorkflowReviewIssueStatus.open.name]
          : [workItemId],
      orderBy: 'datetime(created_at) ASC, id ASC',
    );
    return rows.map(ReviewIssueRecord.fromDatabaseRow).toList(growable: false);
  }

  Future<void> saveManualOverride(ManualOverrideRecord record) async {
    final database = await db;
    await database.insert(
      'manual_overrides',
      record.toDatabaseRow(),
      conflictAlgorithm: ConflictAlgorithm.abort,
    );
  }

  Future<List<ManualOverrideRecord>> listManualOverrides({
    required String workItemId,
  }) async {
    final database = await db;
    final rows = await database.query(
      'manual_overrides',
      where: 'work_item_id = ?',
      whereArgs: [workItemId],
      orderBy: 'datetime(created_at) ASC, id ASC',
    );
    return rows
        .map(ManualOverrideRecord.fromDatabaseRow)
        .toList(growable: false);
  }

  Future<List<MigrationRecord>> listMigrationHistory() async {
    final database = await db;
    final rows = await database.query(
      'migration_history',
      orderBy: 'version ASC',
    );
    return rows.map(MigrationRecord.fromDatabaseRow).toList(growable: false);
  }

  Future<void> saveExportRun(ExportRun run) async {
    if (run.itemCount < 0) {
      throw ArgumentError.value(run.itemCount, 'itemCount', '0 이상이어야 합니다.');
    }
    final database = await db;
    await database.rawInsert(
      '''
      INSERT INTO export_runs (
        id, batch_id, status, output_path, item_count, item_ids_json,
        snapshot_json, validation_report, last_error, created_at, updated_at,
        completed_at
      ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
      ON CONFLICT(id) DO UPDATE SET
        batch_id = excluded.batch_id,
        status = excluded.status,
        output_path = excluded.output_path,
        item_count = excluded.item_count,
        item_ids_json = excluded.item_ids_json,
        snapshot_json = excluded.snapshot_json,
        validation_report = excluded.validation_report,
        last_error = excluded.last_error,
        updated_at = excluded.updated_at,
        completed_at = excluded.completed_at
      ''',
      _valuesForColumns(run.toDatabaseRow(), const [
        'id',
        'batch_id',
        'status',
        'output_path',
        'item_count',
        'item_ids_json',
        'snapshot_json',
        'validation_report',
        'last_error',
        'created_at',
        'updated_at',
        'completed_at',
      ]),
    );
  }

  Future<List<ExportRun>> listExportRuns({String? batchId}) async {
    final database = await db;
    final rows = await database.query(
      'export_runs',
      where: batchId == null ? null : 'batch_id = ?',
      whereArgs: batchId == null ? null : [batchId],
      orderBy: 'datetime(updated_at) DESC, id ASC',
    );
    return rows.map(ExportRun.fromDatabaseRow).toList(growable: false);
  }

  Future<WorkflowRecoveryResult> recoverInterruptedWorkflow() async {
    final database = await db;
    return ProductDatabaseSchema.recoverInterruptedWorkflow(database);
  }

  Future<void> _upsertWorkItemPhoto(
    DatabaseExecutor database,
    WorkItemPhoto photo,
  ) async {
    await database.rawInsert(
      '''
      INSERT INTO work_item_photos (
        id, work_item_id, path, original_path, position, is_cover, role,
        content_hash, file_size, created_at, updated_at
      ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
      ON CONFLICT(id) DO UPDATE SET
        work_item_id = excluded.work_item_id,
        path = excluded.path,
        original_path = excluded.original_path,
        position = excluded.position,
        is_cover = excluded.is_cover,
        role = excluded.role,
        content_hash = excluded.content_hash,
        file_size = excluded.file_size,
        updated_at = excluded.updated_at
      ''',
      _valuesForColumns(photo.toDatabaseRow(), const [
        'id',
        'work_item_id',
        'path',
        'original_path',
        'position',
        'is_cover',
        'role',
        'content_hash',
        'file_size',
        'created_at',
        'updated_at',
      ]),
    );
  }
}

List<Object?> _valuesForColumns(
  Map<String, Object?> row,
  List<String> columns,
) => columns.map((column) => row[column]).toList(growable: false);
