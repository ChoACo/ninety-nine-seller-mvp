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

  test('v5를 백업하고 v6 기반과 v7 감사 스키마로 비파괴 이전한다', () async {
    final tempDirectory = await Directory.systemTemp.createTemp(
      'ninety_nine_v6_migration_',
    );
    final databasePath = _path(tempDirectory.path, 'products.db');
    final backupPath = _path(tempDirectory.path, 'backups');
    ProductRepository? repository;

    try {
      final legacyProduct = _draft(
        id: 'legacy-product',
        imagePaths: const [r'C:\photos\front.jpg', r'C:\photos\tag.jpg'],
        reanalysisPending: true,
        reviewRequired: true,
      );
      final legacyValues = legacyProduct.toDb()
        ..['created_at'] = '2026-07-20T12:34:56.000Z'
        ..['excel_created'] = 0;
      final legacyDatabase = await databaseFactoryFfi.openDatabase(
        databasePath,
        options: OpenDatabaseOptions(
          version: 5,
          singleInstance: false,
          onConfigure: (database) async {
            await database.rawQuery('PRAGMA journal_mode = WAL');
          },
          onCreate: (database, version) async {
            await _createProductTable(database, legacyValues);
            await database.execute('''
              CREATE TABLE app_settings (
                setting_key TEXT PRIMARY KEY,
                value TEXT NOT NULL,
                updated_at TEXT NOT NULL
              )
            ''');
          },
        ),
      );
      await legacyDatabase.insert('products', legacyValues);
      final before = (await legacyDatabase.query('products')).single;
      await legacyDatabase.close();

      repository = ProductRepository(
        databasePathOverride: databasePath,
        databaseBackupDirectoryPathOverride: backupPath,
      );
      final upgradedDatabase = await repository.db;
      final version = await upgradedDatabase.rawQuery('PRAGMA user_version');
      expect(
        version.single.values.single,
        ProductDatabaseSchema.currentVersion,
      );
      expect(
        (await upgradedDatabase.rawQuery(
          'PRAGMA quick_check',
        )).single.values.single,
        'ok',
      );
      expect(
        (await upgradedDatabase.rawQuery(
          'PRAGMA journal_mode',
        )).single.values.single.toString().toLowerCase(),
        'wal',
      );

      final after = (await upgradedDatabase.query('products')).single;
      for (final entry in before.entries) {
        expect(after[entry.key], entry.value, reason: '${entry.key} 보존');
      }
      expect(after['deleted_at'], isNull);
      expect(after['deletion_reason'], isEmpty);

      final batches = await repository.listWorkBatches();
      expect(batches, hasLength(1));
      expect(batches.single.name, '기존 상품');
      expect(batches.single.shopMode, ShopMode.myShop);
      expect(batches.single.status, WorkItemStatus.paused);

      final items = await repository.listWorkItems(batchId: batches.single.id);
      expect(items, hasLength(1));
      expect(items.single.id, 'legacy-product');
      expect(items.single.productId, 'legacy-product');
      expect(items.single.status, WorkItemStatus.paused);
      expect(items.single.metadataJson, '{"legacyUnverified":true}');
      final photos = await repository.listWorkItemPhotos(
        workItemId: items.single.id,
      );
      expect(photos.map((photo) => photo.path), [
        r'C:\photos\front.jpg',
        r'C:\photos\tag.jpg',
      ]);
      expect(photos.first.isCover, isTrue);
      expect(photos.last.isCover, isFalse);

      final tableNames = (await upgradedDatabase.rawQuery(
        "SELECT name FROM sqlite_master WHERE type = 'table'",
      )).map((row) => row['name']);
      expect(
        tableNames,
        containsAll([
          'work_batches',
          'work_items',
          'work_item_photos',
          'analysis_jobs',
          'analysis_runs',
          'recognition_results',
          'category_decisions',
          'market_observations',
          'price_recommendations',
          'price_outcomes',
          'review_issues',
          'manual_overrides',
          'export_runs',
          'migration_history',
          'price_cache',
          'offline_queue',
        ]),
      );
      expect(
        await upgradedDatabase.query(
          'migration_history',
          where: 'version = ?',
          whereArgs: [6],
        ),
        hasLength(1),
      );
      final migrations = await repository.listMigrationHistory();
      expect(migrations.map((migration) => migration.version), [6, 7]);
      expect(migrations.map((migration) => migration.fromVersion), [5, 6]);
      expect(migrations.first.name, 'durable_workflow_foundation');

      final backupDirectory = Directory(backupPath);
      final backupFiles = await backupDirectory
          .list()
          .where((entity) => entity is File && entity.path.endsWith('.db'))
          .cast<File>()
          .toList();
      expect(backupFiles, hasLength(1));
      expect(backupFiles.single.path, contains('pre_migration_v5_to_v7_'));
      final backupDatabase = await databaseFactoryFfi.openDatabase(
        backupFiles.single.path,
        options: OpenDatabaseOptions(readOnly: true, singleInstance: false),
      );
      try {
        final backupVersion = await backupDatabase.rawQuery(
          'PRAGMA user_version',
        );
        expect(backupVersion.single.values.single, 5);
        expect((await backupDatabase.query('products')).single, equals(before));
      } finally {
        await backupDatabase.close();
      }
    } finally {
      await repository?.close();
      if (await tempDirectory.exists()) {
        await tempDirectory.delete(recursive: true);
      }
    }
  });

  for (final legacyVersion in <int>[1, 2, 3, 4, 5]) {
    test('v$legacyVersion 실제 구형 fixture를 v7로 비파괴 이전한다', () async {
      final tempDirectory = await Directory.systemTemp.createTemp(
        'ninety_nine_v${legacyVersion}_fixture_',
      );
      final databasePath = _path(tempDirectory.path, 'products.db');
      final backupPath = _path(tempDirectory.path, 'backups');
      ProductRepository? repository;

      try {
        final legacyValues = _legacyProductValues(legacyVersion);
        final legacyDatabase = await databaseFactoryFfi.openDatabase(
          databasePath,
          options: OpenDatabaseOptions(
            version: legacyVersion,
            singleInstance: false,
            onConfigure: (database) async {
              await database.rawQuery('PRAGMA journal_mode = WAL');
            },
            onCreate: (database, version) async {
              await _createProductTable(database, legacyValues);
              if (version >= 3) {
                await database.execute('''
                  CREATE TABLE app_settings (
                    setting_key TEXT PRIMARY KEY,
                    value TEXT NOT NULL,
                    updated_at TEXT NOT NULL
                  )
                ''');
                await database.insert('app_settings', {
                  'setting_key': 'fixture-setting',
                  'value': 'v$version-preserved',
                  'updated_at': '2026-07-18T03:04:05.000Z',
                });
              }
              if (version >= 5) {
                await _createVersion5AuxiliaryTables(database);
              }
            },
          ),
        );
        await legacyDatabase.insert('products', legacyValues);
        if (legacyVersion >= 5) {
          await legacyDatabase.insert('price_cache', {
            'brand': 'v5-cache-brand',
            'category': '아우터',
            'final_price': 13900,
            'created_at': '2026-07-18T03:04:05.000Z',
          });
          await legacyDatabase.insert('offline_queue', {
            'image_path': r'C:\legacy\queued.jpg',
            'status': 'pending',
            'created_at': '2026-07-18T03:04:05.000Z',
          });
        }
        final before = (await legacyDatabase.query('products')).single;
        await legacyDatabase.close();

        repository = ProductRepository(
          databasePathOverride: databasePath,
          databaseBackupDirectoryPathOverride: backupPath,
        );
        final upgraded = await repository.db;
        expect(
          await upgraded.getVersion(),
          ProductDatabaseSchema.currentVersion,
        );
        expect(
          (await upgraded.rawQuery('PRAGMA quick_check')).single.values.single,
          'ok',
        );

        final after = (await upgraded.query('products')).single;
        for (final entry in before.entries) {
          expect(
            after[entry.key],
            entry.value,
            reason: 'v$legacyVersion ${entry.key} 보존',
          );
        }
        expect(after['deleted_at'], isNull);
        expect(after['deletion_reason'], isEmpty);
        expect(after['excel_created'], 1);
        expect(after['created_at'], '2026-07-18T03:04:05.000Z');
        expect(
          after['shop_mode'],
          legacyVersion >= 4 ? ShopMode.damiShop.name : ShopMode.myShop.name,
        );
        expect(after['market_typical'], legacyVersion >= 2 ? 12000 : 0);

        final loaded = (await repository.all()).single;
        expect(loaded.id, 'legacy-v$legacyVersion-product');
        expect(loaded.imagePaths, [
          r'C:\legacy\front.jpg',
          r'C:\legacy\tag.jpg',
        ]);
        expect(loaded.description, '보존 상품 설명');
        expect(loaded.price, 12900);

        final batches = await repository.listWorkBatches();
        expect(batches, hasLength(1));
        expect(
          batches.single.shopMode,
          legacyVersion >= 4 ? ShopMode.damiShop : ShopMode.myShop,
        );
        final items = await repository.listWorkItems(
          batchId: batches.single.id,
        );
        expect(items, hasLength(1));
        expect(items.single.productId, 'legacy-v$legacyVersion-product');
        expect(items.single.status, WorkItemStatus.exported);
        expect(items.single.metadataJson, '{"legacyUnverified":true}');
        final photos = await repository.listWorkItemPhotos(
          workItemId: items.single.id,
        );
        expect(photos.map((photo) => photo.path), [
          r'C:\legacy\front.jpg',
          r'C:\legacy\tag.jpg',
        ]);
        expect(photos.map((photo) => photo.isCover), [true, false]);

        final settings = await upgraded.query(
          'app_settings',
          where: 'setting_key = ?',
          whereArgs: ['fixture-setting'],
        );
        if (legacyVersion >= 3) {
          expect(settings.single['value'], 'v$legacyVersion-preserved');
        } else {
          expect(settings, isEmpty);
        }
        if (legacyVersion >= 5) {
          expect(
            (await upgraded.query('price_cache')).single['brand'],
            'v5-cache-brand',
          );
          expect(
            (await upgraded.query('offline_queue')).single['image_path'],
            r'C:\legacy\queued.jpg',
          );
        }

        final migrations = await repository.listMigrationHistory();
        expect(migrations.map((migration) => migration.version), [6, 7]);
        expect(migrations.map((migration) => migration.fromVersion), [
          legacyVersion,
          6,
        ]);

        final backupFiles = await Directory(backupPath)
            .list()
            .where((entity) => entity is File && entity.path.endsWith('.db'))
            .cast<File>()
            .toList();
        expect(backupFiles, hasLength(1));
        expect(
          backupFiles.single.path,
          contains('pre_migration_v${legacyVersion}_to_v7_'),
        );
        final backupDatabase = await databaseFactoryFfi.openDatabase(
          backupFiles.single.path,
          options: OpenDatabaseOptions(readOnly: true, singleInstance: false),
        );
        try {
          expect(await backupDatabase.getVersion(), legacyVersion);
          expect(
            (await backupDatabase.query('products')).single,
            equals(before),
          );
        } finally {
          await backupDatabase.close();
        }
      } finally {
        await repository?.close();
        if (await tempDirectory.exists()) {
          await tempDirectory.delete(recursive: true);
        }
      }
    });
  }

  test('v6 단계가 실패하면 user_version과 부분 스키마를 원자적으로 되돌린다', () async {
    final tempDirectory = await Directory.systemTemp.createTemp(
      'ninety_nine_v6_rollback_',
    );
    final databasePath = _path(tempDirectory.path, 'products.db');
    ProductRepository? repository;

    try {
      final legacyDatabase = await databaseFactoryFfi.openDatabase(
        databasePath,
        options: OpenDatabaseOptions(
          version: 5,
          singleInstance: false,
          onCreate: (database, version) async {
            await database.execute('''
              CREATE TABLE products (
                id TEXT PRIMARY KEY,
                image_paths TEXT NOT NULL,
                shop_mode TEXT NOT NULL DEFAULT 'myShop',
                reanalysis_pending INTEGER NOT NULL DEFAULT 0,
                excel_created INTEGER NOT NULL DEFAULT 0,
                created_at TEXT
              )
            ''');
            // This deliberately incompatible pre-existing table makes the v6
            // legacy import fail after the preceding CREATE statements.
            await database.execute(
              'CREATE TABLE work_batches (id TEXT PRIMARY KEY)',
            );
          },
        ),
      );
      await legacyDatabase.insert('products', {
        'id': 'rollback-product',
        'image_paths': 'front.jpg',
        'shop_mode': 'myShop',
        'created_at': '2026-07-20T00:00:00.000Z',
      });
      await legacyDatabase.close();

      repository = ProductRepository(
        databasePathOverride: databasePath,
        databaseBackupDirectoryPathOverride: _path(
          tempDirectory.path,
          'backups',
        ),
      );
      await expectLater(repository.db, throwsA(isA<DatabaseException>()));

      final inspected = await databaseFactoryFfi.openDatabase(
        databasePath,
        options: OpenDatabaseOptions(readOnly: true, singleInstance: false),
      );
      try {
        expect(await inspected.getVersion(), 5);
        final createdByFailedStep = await inspected.rawQuery('''
          SELECT name FROM sqlite_master
          WHERE type = 'table' AND name IN (
            'price_cache', 'offline_queue', 'analysis_runs',
            'review_issues', 'manual_overrides', 'migration_history'
          )
          ''');
        expect(createdByFailedStep, isEmpty);
        expect(
          (await inspected.query('products')).single['id'],
          'rollback-product',
        );
      } finally {
        await inspected.close();
      }
    } finally {
      await repository?.close();
      if (await tempDirectory.exists()) {
        await tempDirectory.delete(recursive: true);
      }
    }
  });

  test('워크플로 엔터티를 영속화하고 재시작 시 진행 상태만 paused로 복구한다', () async {
    final tempDirectory = await Directory.systemTemp.createTemp(
      'ninety_nine_workflow_recovery_',
    );
    final databasePath = _path(tempDirectory.path, 'products.db');
    final backupPath = _path(tempDirectory.path, 'backups');
    ProductRepository? firstRepository;
    ProductRepository? reopenedRepository;

    try {
      final now = DateTime.utc(2026, 7, 22, 1, 2, 3);
      firstRepository = ProductRepository(
        databasePathOverride: databasePath,
        databaseBackupDirectoryPathOverride: backupPath,
      );
      await firstRepository.saveWorkBatch(
        WorkBatch(
          id: 'batch-running',
          name: '재시작 테스트',
          shopMode: ShopMode.damiShop,
          status: WorkItemStatus.analyzing,
          createdAt: now,
          updatedAt: now,
        ),
      );
      await firstRepository.saveWorkBatch(
        WorkBatch(
          id: 'batch-ready',
          name: '완료 전 대기',
          shopMode: ShopMode.myShop,
          status: WorkItemStatus.ready,
          createdAt: now,
          updatedAt: now,
        ),
      );
      await firstRepository.saveWorkItem(
        WorkItem(
          id: 'item-running',
          batchId: 'batch-running',
          position: 0,
          status: WorkItemStatus.exporting,
          createdAt: now,
          updatedAt: now,
        ),
      );
      await firstRepository.replaceWorkItemPhotos('item-running', [
        WorkItemPhoto(
          id: 'photo-front',
          workItemId: 'item-running',
          path: r'C:\managed\front.jpg',
          position: 0,
          isCover: true,
          role: 'front',
          contentHash: 'abc123',
          createdAt: now,
        ),
        WorkItemPhoto(
          id: 'photo-tag',
          workItemId: 'item-running',
          path: r'C:\managed\tag.jpg',
          position: 1,
          isCover: false,
          role: 'brandTag',
          createdAt: now,
        ),
      ]);
      await firstRepository.saveAnalysisJob(
        AnalysisJob(
          id: 'analysis-running',
          workItemId: 'item-running',
          status: WorkItemStatus.analyzing,
          attemptCount: 2,
          checkpoint: 'files_uploaded',
          createdAt: now,
          updatedAt: now,
        ),
      );
      await firstRepository.saveWorkItem(
        WorkItem(
          id: 'item-analysis',
          batchId: 'batch-running',
          position: 1,
          status: WorkItemStatus.queued,
          createdAt: now,
          updatedAt: now,
        ),
      );
      await firstRepository.saveAnalysisJob(
        AnalysisJob(
          id: 'analysis-resumable',
          workItemId: 'item-analysis',
          idempotencyKey: 'analysis-resumable-key',
          status: WorkItemStatus.queued,
          checkpoint: 'photos_persisted',
          createdAt: now,
          updatedAt: now,
        ),
      );
      await firstRepository.startAnalysisJob(
        jobId: 'analysis-resumable',
        run: AnalysisRun(
          id: 'run-1',
          analysisJobId: 'analysis-resumable',
          attempt: 1,
          status: AnalysisRunStatus.running,
          startedAt: now,
          model: 'test-model',
          promptVersion: 'prompt-v1',
        ),
      );
      await firstRepository.saveReviewIssue(
        ReviewIssueRecord(
          id: 'issue-1',
          workItemId: 'item-analysis',
          fieldName: 'brand',
          severity: WorkflowReviewIssueSeverity.blocking,
          status: WorkflowReviewIssueStatus.open,
          code: 'brand_conflict',
          message: '브랜드 근거가 충돌합니다.',
          evidencePhotoIdsJson: '["photo-front"]',
          createdAt: now,
        ),
      );
      await firstRepository.saveManualOverride(
        ManualOverrideRecord(
          id: 'override-1',
          workItemId: 'item-analysis',
          fieldName: 'brand',
          previousValueJson: '"AI 브랜드"',
          newValueJson: '"수정 브랜드"',
          reason: '택 직접 확인',
          createdAt: now,
        ),
      );
      await firstRepository.saveExportRun(
        ExportRun(
          id: 'export-running',
          batchId: 'batch-running',
          status: WorkItemStatus.exporting,
          outputPath: r'C:\exports\pending',
          itemCount: 1,
          validationReport: '검증 중',
          createdAt: now,
          updatedAt: now,
        ),
      );
      final schemaBeforeRestart = await (await firstRepository.db).rawQuery('''
        SELECT type, name, tbl_name, sql
        FROM sqlite_master
        WHERE name NOT LIKE 'sqlite_%'
        ORDER BY type, name
        ''');
      await firstRepository.close();
      firstRepository = null;

      reopenedRepository = ProductRepository(
        databasePathOverride: databasePath,
        databaseBackupDirectoryPathOverride: backupPath,
      );
      final reopenedDatabase = await reopenedRepository.db;
      expect(
        await reopenedDatabase.rawQuery('''
          SELECT type, name, tbl_name, sql
          FROM sqlite_master
          WHERE name NOT LIKE 'sqlite_%'
          ORDER BY type, name
          '''),
        equals(schemaBeforeRestart),
        reason: 'onOpen은 복구 DML만 수행하고 스키마를 변경하면 안 됩니다.',
      );
      expect(
        (await reopenedRepository.getWorkBatch('batch-running'))?.status,
        WorkItemStatus.paused,
      );
      expect(
        (await reopenedRepository.getWorkBatch('batch-ready'))?.status,
        WorkItemStatus.ready,
      );
      expect(
        (await reopenedRepository.getWorkItem('item-running'))?.status,
        WorkItemStatus.paused,
      );
      expect(
        (await reopenedRepository.getWorkItem('item-analysis'))?.status,
        WorkItemStatus.paused,
      );

      final photos = await reopenedRepository.listWorkItemPhotos(
        workItemId: 'item-running',
      );
      expect(photos, hasLength(2));
      expect(photos.first.contentHash, 'abc123');
      expect(photos.first.isCover, isTrue);

      final jobs = await reopenedRepository.listAnalysisJobs(
        workItemId: 'item-running',
      );
      expect(jobs, hasLength(1));
      expect(jobs.single.status, WorkItemStatus.paused);
      expect(jobs.single.attemptCount, 2);
      expect(jobs.single.checkpoint, 'files_uploaded');

      final resumableJobs = await reopenedRepository.listAnalysisJobs(
        workItemId: 'item-analysis',
      );
      expect(resumableJobs, hasLength(1));
      expect(resumableJobs.single.id, 'analysis-resumable');
      expect(resumableJobs.single.status, WorkItemStatus.paused);
      expect(resumableJobs.single.checkpoint, 'photos_persisted');
      final runs = await reopenedRepository.listAnalysisRuns(
        jobId: 'analysis-resumable',
      );
      expect(runs, hasLength(1));
      expect(runs.single.id, 'run-1');
      expect(runs.single.status, AnalysisRunStatus.interrupted);
      expect(runs.single.lastError, 'restartRecovery');

      final issues = await reopenedRepository.listReviewIssues(
        workItemId: 'item-analysis',
        openOnly: true,
      );
      expect(issues.single.code, 'brand_conflict');
      expect(issues.single.evidencePhotoIdsJson, '["photo-front"]');
      final overrides = await reopenedRepository.listManualOverrides(
        workItemId: 'item-analysis',
      );
      expect(overrides.single.id, 'override-1');
      expect(overrides.single.newValueJson, '"수정 브랜드"');

      await reopenedRepository.resumeAnalysisJob(
        jobId: 'analysis-resumable',
        resumedAt: now.add(const Duration(minutes: 1)),
      );
      final resumedJob = (await reopenedRepository.listAnalysisJobs(
        workItemId: 'item-analysis',
      )).single;
      expect(resumedJob.id, 'analysis-resumable');
      expect(resumedJob.status, WorkItemStatus.queued);
      expect(resumedJob.checkpoint, 'photos_persisted');
      expect(
        (await reopenedRepository.getWorkItem('item-analysis'))?.status,
        WorkItemStatus.queued,
      );

      final exports = await reopenedRepository.listExportRuns(
        batchId: 'batch-running',
      );
      expect(exports, hasLength(1));
      expect(exports.single.status, WorkItemStatus.paused);
      expect(exports.single.outputPath, r'C:\exports\pending');
      expect(exports.single.validationReport, '검증 중');
    } finally {
      await firstRepository?.close();
      await reopenedRepository?.close();
      if (await tempDirectory.exists()) {
        await tempDirectory.delete(recursive: true);
      }
    }
  });

  test('분석 완료와 영구 실패를 작업·실행 기록에 원자적으로 반영한다', () async {
    final tempDirectory = await Directory.systemTemp.createTemp(
      'ninety_nine_analysis_transitions_',
    );
    final repository = ProductRepository(
      databasePathOverride: _path(tempDirectory.path, 'products.db'),
      databaseBackupDirectoryPathOverride: _path(tempDirectory.path, 'backups'),
    );

    try {
      final now = DateTime.utc(2026, 7, 22, 4, 5, 6);
      await repository.saveWorkBatch(
        WorkBatch(
          id: 'batch-transitions',
          name: '상태 전환 테스트',
          shopMode: ShopMode.myShop,
          status: WorkItemStatus.queued,
          createdAt: now,
          updatedAt: now,
        ),
      );
      await _seedAnalysisFixture(
        repository,
        now: now,
        itemId: 'item-success',
        jobId: 'job-success',
      );
      await repository.startAnalysisJob(
        jobId: 'job-success',
        run: AnalysisRun(
          id: 'run-success',
          analysisJobId: 'job-success',
          attempt: 1,
          status: AnalysisRunStatus.running,
          startedAt: now,
        ),
      );
      await repository.save(
        _draft(
          id: 'product-success',
          imagePaths: const [r'C:\managed\success.jpg'],
          reanalysisPending: false,
          reviewRequired: true,
        ),
      );
      await repository.completeAnalysisJob(
        jobId: 'job-success',
        runId: 'run-success',
        needsReview: true,
        productId: 'product-success',
        resultJson: '{"brand":"확인 필요"}',
        completedAt: now.add(const Duration(seconds: 10)),
      );

      final succeededJob = (await repository.listAnalysisJobs(
        workItemId: 'item-success',
      )).single;
      expect(succeededJob.status, WorkItemStatus.needsReview);
      expect(succeededJob.checkpoint, 'completed');
      expect(succeededJob.completedAt, isNotNull);
      final succeededItem = await repository.getWorkItem('item-success');
      expect(succeededItem?.status, WorkItemStatus.needsReview);
      expect(succeededItem?.productId, 'product-success');
      final succeededRun = (await repository.listAnalysisRuns(
        jobId: 'job-success',
      )).single;
      expect(succeededRun.status, AnalysisRunStatus.succeeded);
      expect(succeededRun.resultJson, '{"brand":"확인 필요"}');
      expect(succeededRun.finishedAt, isNotNull);

      await _seedAnalysisFixture(
        repository,
        now: now,
        itemId: 'item-failure',
        jobId: 'job-failure',
      );
      await repository.startAnalysisJob(
        jobId: 'job-failure',
        run: AnalysisRun(
          id: 'run-failure',
          analysisJobId: 'job-failure',
          attempt: 1,
          status: AnalysisRunStatus.running,
          startedAt: now,
        ),
      );
      await repository.failAnalysisJob(
        jobId: 'job-failure',
        error: 'invalidRecognitionResult',
        failedAt: now.add(const Duration(seconds: 20)),
      );

      final failedJob = (await repository.listAnalysisJobs(
        workItemId: 'item-failure',
      )).single;
      expect(failedJob.status, WorkItemStatus.failed);
      expect(failedJob.lastError, 'invalidRecognitionResult');
      final failedItem = await repository.getWorkItem('item-failure');
      expect(failedItem?.status, WorkItemStatus.failed);
      expect(failedItem?.pauseReason, isEmpty);
      expect(failedItem?.lastError, 'invalidRecognitionResult');
      final failedRun = (await repository.listAnalysisRuns(
        jobId: 'job-failure',
      )).single;
      expect(failedRun.status, AnalysisRunStatus.failed);
      expect(failedRun.lastError, 'invalidRecognitionResult');
      expect(failedRun.finishedAt, isNotNull);
    } finally {
      await repository.close();
      if (await tempDirectory.exists()) {
        await tempDirectory.delete(recursive: true);
      }
    }
  });

  test('복구 작업을 계속 목록에서 검수 또는 취소로 원자적으로 전환한다', () async {
    final tempDirectory = await Directory.systemTemp.createTemp(
      'ninety_nine_recovery_disposition_',
    );
    final repository = ProductRepository(
      databasePathOverride: _path(tempDirectory.path, 'products.db'),
      databaseBackupDirectoryPathOverride: _path(tempDirectory.path, 'backups'),
    );
    final now = DateTime.utc(2026, 7, 22, 12);
    try {
      await repository.save(
        _draft(
          id: 'product-credit',
          imagePaths: const ['managed.jpg'],
          reanalysisPending: false,
          reviewRequired: false,
        ),
      );
      await repository.saveWorkBatch(
        WorkBatch(
          id: 'batch-recovery',
          name: '복구 작업',
          shopMode: ShopMode.myShop,
          status: WorkItemStatus.paused,
          createdAt: now,
          updatedAt: now,
        ),
      );
      for (final fixture in <(String, String, WorkItemStatus, String?)>[
        (
          'item-credit',
          'job-credit',
          WorkItemStatus.pausedCreditRequired,
          'product-credit',
        ),
        ('item-paused', 'job-paused', WorkItemStatus.paused, null),
      ]) {
        await repository.saveWorkItem(
          WorkItem(
            id: fixture.$1,
            batchId: 'batch-recovery',
            productId: fixture.$4,
            position: fixture.$1 == 'item-credit' ? 0 : 1,
            status: fixture.$3,
            currentJobId: fixture.$2,
            createdAt: now,
            updatedAt: now,
          ),
        );
        await repository.saveAnalysisJob(
          AnalysisJob(
            id: fixture.$2,
            workItemId: fixture.$1,
            idempotencyKey: '${fixture.$2}-key',
            status: fixture.$3,
            createdAt: now,
            updatedAt: now,
          ),
        );
      }

      expect(
        await repository.listRecoverableWorkItems(shopMode: ShopMode.myShop),
        hasLength(2),
      );
      await repository.disposeRecoverableWorkItems(
        workItemIds: {'item-credit'},
        disposition: WorkItemStatus.needsReview,
        changedAt: now.add(const Duration(minutes: 1)),
      );
      expect(
        (await repository.getWorkItem('item-credit'))!.status,
        WorkItemStatus.needsReview,
      );
      expect(
        (await repository.getAnalysisJob('job-credit'))!.status,
        WorkItemStatus.needsReview,
      );
      final product = (await repository.all()).single;
      expect(product.reviewRequired, isTrue);

      await repository.disposeRecoverableWorkItems(
        workItemIds: {'item-paused'},
        disposition: WorkItemStatus.cancelled,
        changedAt: now.add(const Duration(minutes: 2)),
      );
      expect(
        (await repository.getWorkItem('item-paused'))!.status,
        WorkItemStatus.cancelled,
      );
      expect(
        await repository.listRecoverableWorkItems(shopMode: ShopMode.myShop),
        isEmpty,
      );
    } finally {
      await repository.close();
      if (await tempDirectory.exists()) {
        await tempDirectory.delete(recursive: true);
      }
    }
  });
}

String _path(String directory, String name) =>
    '$directory${Platform.pathSeparator}$name';

Future<void> _createProductTable(
  Database database,
  Map<String, Object?> values,
) async {
  final columns = values.entries
      .map((entry) {
        if (entry.key == 'id') return 'id TEXT PRIMARY KEY';
        final type = entry.value is int ? 'INTEGER' : 'TEXT';
        final notNull = entry.key == 'image_paths' ? ' NOT NULL' : '';
        return '${entry.key} $type$notNull';
      })
      .join(', ');
  await database.execute('CREATE TABLE products ($columns)');
}

Map<String, Object?> _legacyProductValues(int version) {
  final values =
      _draft(
          id: 'legacy-v$version-product',
          imagePaths: const [r'C:\legacy\front.jpg', r'C:\legacy\tag.jpg'],
          reanalysisPending: false,
          reviewRequired: true,
        ).toDb()
        ..['shop_mode'] = ShopMode.damiShop.name
        ..['excel_created'] = 1
        ..['created_at'] = '2026-07-18T03:04:05.000Z';

  if (version < 2) {
    for (final column in ProductDatabaseSchema.marketColumns.keys) {
      values.remove(column);
    }
  }
  if (version < 4) {
    for (final column in ProductDatabaseSchema.shopModeColumns.keys) {
      values.remove(column);
    }
  }
  if (version < 5) {
    for (final column in ProductDatabaseSchema.workflowColumns.keys) {
      values.remove(column);
    }
  }
  return values;
}

Future<void> _createVersion5AuxiliaryTables(Database database) async {
  await database.execute('''
    CREATE TABLE price_cache (
      brand TEXT,
      category TEXT,
      size TEXT,
      season TEXT,
      color TEXT,
      design TEXT,
      fit TEXT,
      condition TEXT,
      final_price INTEGER,
      created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP
    )
  ''');
  await database.execute('''
    CREATE TABLE offline_queue (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      image_path TEXT NOT NULL,
      status TEXT NOT NULL DEFAULT 'pending',
      created_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP
    )
  ''');
}

ProductDraft _draft({
  required String id,
  required List<String> imagePaths,
  required bool reanalysisPending,
  required bool reviewRequired,
}) {
  return ProductDraft(
    id: id,
    imagePaths: imagePaths,
    brand: '보존브랜드',
    itemName: '보존상품',
    categoryLarge: '의류',
    categorySmall: '아우터',
    target: '여성',
    color: '네이비',
    labelSize: 'M',
    recommendedSize: 'M',
    material: '면',
    conditionScore: 8,
    defects: '없음',
    innerTagInfo: '케어택 확인',
    modelNo: 'LEGACY-1',
    madeIn: '대한민국',
    estimatedYear: '2020',
    price: 12900,
    title: '보존 상품 제목',
    description: '보존 상품 설명',
    tags: const ['보존', '테스트'],
    marketLow: 10000,
    marketTypical: 12000,
    marketHigh: 15000,
    marketConfidence: 80,
    marketEvidence: '기존 근거',
    reviewRequired: reviewRequired,
    reviewReason: '기존 검수 사유',
    reanalysisPending: reanalysisPending,
    shopMode: ShopMode.myShop,
    pricingSource: PricingSource.legacySearch,
  );
}

Future<void> _seedAnalysisFixture(
  ProductRepository repository, {
  required DateTime now,
  required String itemId,
  required String jobId,
}) async {
  await repository.saveWorkItem(
    WorkItem(
      id: itemId,
      batchId: 'batch-transitions',
      position: itemId == 'item-success' ? 0 : 1,
      status: WorkItemStatus.queued,
      createdAt: now,
      updatedAt: now,
    ),
  );
  await repository.saveAnalysisJob(
    AnalysisJob(
      id: jobId,
      workItemId: itemId,
      idempotencyKey: '$jobId-key',
      status: WorkItemStatus.queued,
      checkpoint: 'photos_persisted',
      createdAt: now,
      updatedAt: now,
    ),
  );
}
