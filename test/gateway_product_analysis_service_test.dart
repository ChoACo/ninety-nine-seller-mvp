import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart';
import 'package:ninety_nine_seller_mvp/config/shop_mode.dart';
import 'package:ninety_nine_seller_mvp/models/product_draft.dart';
import 'package:ninety_nine_seller_mvp/models/product_repository.dart';
import 'package:ninety_nine_seller_mvp/models/workflow_models.dart';
import 'package:ninety_nine_seller_mvp/services/gateway_product_analysis_service.dart';
import 'package:ninety_nine_seller_mvp/services/gateway_image_preprocessor.dart';
import 'package:ninety_nine_seller_mvp/services/managed_media_service.dart';
import 'package:ninety_nine_seller_mvp/services/seller_analysis_workflow_service.dart';
import 'package:ninety_nine_seller_mvp/services/seller_ai_gateway.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  test('원본을 관리 폴더에 보존하고 같은 사진 재실행은 AI를 중복 호출하지 않는다', () async {
    final root = await Directory.systemTemp.createTemp('gateway-product-');
    final source = File('${root.path}${Platform.pathSeparator}source.png');
    await _writeTestPng(source);
    final repository = ProductRepository(
      databasePathOverride: '${root.path}${Platform.pathSeparator}products.db',
      databaseBackupDirectoryPathOverride:
          '${root.path}${Platform.pathSeparator}backups',
    );
    final gateway = _FakeAnalysisGateway();
    final service = GatewayProductAnalysisService(
      gatewayFactory: () => gateway,
      managedMediaService: ManagedMediaService(
        rootDirectoryOverride: Directory(
          '${root.path}${Platform.pathSeparator}media',
        ),
      ),
      imagePreprocessor: GatewayImagePreprocessor(
        temporaryDirectoryProvider: () async =>
            Directory('${root.path}${Platform.pathSeparator}prepared'),
      ),
      clock: () => DateTime.utc(2026, 7, 22, 9),
    );

    try {
      final List<ProductDraft> first = await service.analyze(
        [XFile(source.path)],
        1,
        shopMode: ShopMode.damiShop,
        repository: repository,
      );
      expect(first, hasLength(1));
      expect(first.single.shopMode, ShopMode.damiShop);
      expect(first.single.reviewRequired, isTrue);
      expect(first.single.price, 0);
      expect(first.single.imagePaths.single, isNot(source.path));
      expect(await File(first.single.imagePaths.single).exists(), isTrue);
      expect(gateway.runCalls, 1);

      final batches = await repository.listWorkBatches();
      expect(batches.single.status, WorkItemStatus.needsReview);
      final items = await repository.listWorkItems(batchId: batches.single.id);
      expect(items.single.productId, first.single.id);
      expect(items.single.status, WorkItemStatus.needsReview);
      final photos = await repository.listWorkItemPhotos(
        workItemId: items.single.id,
      );
      expect(photos.single.role, 'front');
      expect(photos.single.contentHash, matches(RegExp(r'^[A-F0-9]{64}$')));
      final issues = await repository.listReviewIssues(
        workItemId: items.single.id,
        openOnly: true,
      );
      expect(issues, isNotEmpty);
      expect(
        issues.map((issue) => issue.code),
        isNot(contains('category_unmapped')),
        reason: '일반 가게 모드는 번장 세부 카테고리 ID를 요구하지 않습니다.',
      );

      final second = await service.analyze(
        [XFile(source.path)],
        1,
        shopMode: ShopMode.damiShop,
        repository: repository,
      );
      expect(second.single.id, first.single.id);
      expect(gateway.runCalls, 1, reason: '완료된 같은 사진은 AI를 다시 호출하면 안 됩니다.');
      expect(await source.exists(), isTrue, reason: '원본은 절대 삭제하면 안 됩니다.');
    } finally {
      await repository.close();
      if (await root.exists()) await root.delete(recursive: true);
    }
  });

  test('인식 뒤 검증된 시세와 선택한 가격 모드를 실제 초안에 저장한다', () async {
    final root = await Directory.systemTemp.createTemp('gateway-priced-');
    final source = File('${root.path}${Platform.pathSeparator}source.png');
    await _writeTestPng(source);
    final repository = ProductRepository(
      databasePathOverride: '${root.path}${Platform.pathSeparator}products.db',
      databaseBackupDirectoryPathOverride:
          '${root.path}${Platform.pathSeparator}backups',
    );
    final gateway = _FakeCombinedGateway();
    final service = GatewayProductAnalysisService(
      gatewayFactory: () => gateway,
      managedMediaService: ManagedMediaService(
        rootDirectoryOverride: Directory(
          '${root.path}${Platform.pathSeparator}media',
        ),
      ),
      imagePreprocessor: GatewayImagePreprocessor(
        temporaryDirectoryProvider: () async =>
            Directory('${root.path}${Platform.pathSeparator}prepared'),
      ),
      clock: () => DateTime.utc(2026, 7, 22, 9),
    );

    try {
      final first = await service.analyze(
        [XFile(source.path)],
        1,
        shopMode: ShopMode.myShop,
        saleProfile: SaleProfile.clearance,
        repository: repository,
      );
      expect(first.single.price, 15900);
      expect(first.single.marketTypical, 21900);
      expect(first.single.pricingSource, PricingSource.marketV2);
      expect(first.single.marketEvidence, contains('검증 출처 3개'));
      expect(
        first.single.reviewRequired,
        isFalse,
        reason: '판독에 성공한 사진은 휴리스틱 품질 경고만으로 검수를 남기지 않습니다.',
      );
      expect(gateway.runCalls, 1);
      expect(gateway.marketCalls, 1);

      final batch = (await repository.listWorkBatches()).single;
      expect(batch.saleProfile, SaleProfile.clearance);
      final jobs = await repository.listAnalysisJobs();
      expect(
        jobs.map((job) => job.stage),
        containsAll(['recognition', 'market']),
      );

      final second = await service.analyze(
        [XFile(source.path)],
        1,
        shopMode: ShopMode.myShop,
        saleProfile: SaleProfile.clearance,
        repository: repository,
      );
      expect(second.single.price, 15900);
      expect(gateway.runCalls, 1);
      expect(gateway.marketCalls, 1);
    } finally {
      await repository.close();
      if (await root.exists()) await root.delete(recursive: true);
    }
  });

  test('번장은 웹 시세를 호출하지 않고 카테고리·상태·브랜드 단일 가격을 저장한다', () async {
    final root = await Directory.systemTemp.createTemp(
      'gateway-bunjang-anchor-',
    );
    final source = File('${root.path}${Platform.pathSeparator}source.png');
    await _writeTestPng(source);
    final repository = ProductRepository(
      databasePathOverride: '${root.path}${Platform.pathSeparator}products.db',
      databaseBackupDirectoryPathOverride:
          '${root.path}${Platform.pathSeparator}backups',
    );
    final gateway = _FakeCombinedGateway(
      responseFactory: () =>
          _recognitionResponse(categoryId: '320210500', highRiskBrand: true),
    );
    final service = GatewayProductAnalysisService(
      gatewayFactory: () => gateway,
      managedMediaService: ManagedMediaService(
        rootDirectoryOverride: Directory(
          '${root.path}${Platform.pathSeparator}media',
        ),
      ),
      imagePreprocessor: GatewayImagePreprocessor(
        temporaryDirectoryProvider: () async =>
            Directory('${root.path}${Platform.pathSeparator}prepared'),
      ),
      clock: () => DateTime.utc(2026, 7, 26, 9, 30),
    );

    try {
      final first = await service.analyze(
        [XFile(source.path)],
        1,
        shopMode: ShopMode.bunjang,
        saleProfile: SaleProfile.clearance,
        repository: repository,
      );

      expect(first.single.price, 17900);
      expect(first.single.marketLow, 11900);
      expect(first.single.marketTypical, 17900);
      expect(first.single.marketHigh, 32900);
      expect(first.single.pricingSource, PricingSource.bunjangAnchor);
      expect(first.single.marketEvidence, contains('번장 단일 기준'));
      expect(
        first.single.reviewReason,
        isNot(contains('고위험 브랜드')),
        reason: '브랜드 분류 표식만으로 단독 가격을 막아서는 안 됩니다.',
      );
      expect(gateway.runCalls, 1);
      expect(gateway.marketCalls, 0);
      expect(
        (await repository.listAnalysisJobs()).map((job) => job.stage),
        isNot(contains('market')),
      );

      final second = await service.analyze(
        [XFile(source.path)],
        1,
        shopMode: ShopMode.bunjang,
        saleProfile: SaleProfile.general,
        repository: repository,
      );
      expect(second.single.price, first.single.price);
      expect(gateway.runCalls, 1);
      expect(gateway.marketCalls, 0);
    } finally {
      await repository.close();
      if (await root.exists()) await root.delete(recursive: true);
    }
  });

  test('영구 실패한 시세 작업도 같은 사진 재실행에서 새 시도로 복구된다', () async {
    final root = await Directory.systemTemp.createTemp('gateway-market-retry-');
    final source = File('${root.path}${Platform.pathSeparator}source.png');
    await _writeTestPng(source);
    final repository = ProductRepository(
      databasePathOverride: '${root.path}${Platform.pathSeparator}products.db',
      databaseBackupDirectoryPathOverride:
          '${root.path}${Platform.pathSeparator}backups',
    );
    final gateway = _FakeCombinedGateway(
      failFirstMarket: true,
      pauseSecondMarket: true,
    );
    final service = GatewayProductAnalysisService(
      gatewayFactory: () => gateway,
      managedMediaService: ManagedMediaService(
        rootDirectoryOverride: Directory(
          '${root.path}${Platform.pathSeparator}media',
        ),
      ),
      imagePreprocessor: GatewayImagePreprocessor(
        temporaryDirectoryProvider: () async =>
            Directory('${root.path}${Platform.pathSeparator}prepared'),
      ),
      clock: () => DateTime.utc(2026, 7, 26, 9, 30),
    );

    try {
      await expectLater(
        service.analyze(
          [XFile(source.path)],
          1,
          shopMode: ShopMode.myShop,
          repository: repository,
        ),
        throwsA(
          isA<SellerAiGatewayException>().having(
            (error) => error.code,
            'code',
            'market_request_rejected',
          ),
        ),
      );
      final failedMarket = (await repository.listAnalysisJobs()).singleWhere(
        (job) => job.stage == 'market',
      );
      expect(failedMarket.status, WorkItemStatus.failed);

      await expectLater(
        service.analyze(
          [XFile(source.path)],
          1,
          shopMode: ShopMode.myShop,
          repository: repository,
        ),
        throwsA(isA<SellerAnalysisPausedException>()),
      );
      final pausedBatch = (await repository.listWorkBatches()).single;
      expect(pausedBatch.status, WorkItemStatus.paused);

      final recovered = await service.analyze(
        [XFile(source.path)],
        1,
        shopMode: ShopMode.myShop,
        repository: repository,
      );
      expect(recovered.single.price, 21900);
      expect(gateway.runCalls, 1, reason: '완료된 인식 결과는 재사용해야 합니다.');
      expect(gateway.marketCalls, 3);
      final market = (await repository.listAnalysisJobs()).singleWhere(
        (job) => job.stage == 'market',
      );
      expect(market.attemptCount, 3);
      expect(market.status, isNot(WorkItemStatus.failed));
    } finally {
      await repository.close();
      if (await root.exists()) await root.delete(recursive: true);
    }
  });

  test('서로 다른 상품과 가게 모드는 사진 기본키 충돌 없이 연속 분석된다', () async {
    final root = await Directory.systemTemp.createTemp('gateway-multiple-');
    final firstSource = File('${root.path}${Platform.pathSeparator}first.png');
    await _writeTestPng(firstSource, color: const ui.Color(0xff334455));
    final repository = ProductRepository(
      databasePathOverride: '${root.path}${Platform.pathSeparator}products.db',
      databaseBackupDirectoryPathOverride:
          '${root.path}${Platform.pathSeparator}backups',
    );
    final gateway = _FakeAnalysisGateway();
    final service = GatewayProductAnalysisService(
      gatewayFactory: () => gateway,
      managedMediaService: ManagedMediaService(
        rootDirectoryOverride: Directory(
          '${root.path}${Platform.pathSeparator}media',
        ),
      ),
      imagePreprocessor: GatewayImagePreprocessor(
        temporaryDirectoryProvider: () async =>
            Directory('${root.path}${Platform.pathSeparator}prepared'),
      ),
      clock: () => DateTime.utc(2026, 7, 26, 9),
    );

    try {
      await service.analyze(
        [XFile(firstSource.path)],
        1,
        shopMode: ShopMode.myShop,
        repository: repository,
      );
      await service.analyze(
        [XFile(firstSource.path)],
        1,
        shopMode: ShopMode.bunjang,
        repository: repository,
      );

      expect(gateway.runCalls, 2);
      final batches = await repository.listWorkBatches();
      expect(
        batches.map((batch) => batch.shopMode),
        containsAll(<ShopMode>[ShopMode.myShop, ShopMode.bunjang]),
      );
      final items = <WorkItem>[
        for (final batch in batches)
          ...await repository.listWorkItems(batchId: batch.id),
      ];
      final photos = <WorkItemPhoto>[
        for (final item in items)
          ...await repository.listWorkItemPhotos(workItemId: item.id),
      ];
      expect(photos, hasLength(2));
      expect(photos.map((photo) => photo.id).toSet(), hasLength(2));
      expect(
        photos.every(
          (photo) =>
              photo.id.startsWith('${photo.workItemId}_photo_') &&
              photo.role == 'front',
        ),
        isTrue,
      );
      final issues = <ReviewIssueRecord>[
        for (final item in items)
          ...await repository.listReviewIssues(workItemId: item.id),
      ];
      expect(issues.map((issue) => issue.id).toSet(), hasLength(issues.length));
    } finally {
      await repository.close();
      if (await root.exists()) await root.delete(recursive: true);
    }
  });

  test('분석 시작 전 로컬 실패도 재시도 가능한 오류 코드로 기록한다', () async {
    final root = await Directory.systemTemp.createTemp('gateway-failure-');
    final emptySource = File('${root.path}${Platform.pathSeparator}empty.jpg');
    await emptySource.writeAsBytes(const <int>[], flush: true);
    final repository = ProductRepository(
      databasePathOverride: '${root.path}${Platform.pathSeparator}products.db',
      databaseBackupDirectoryPathOverride:
          '${root.path}${Platform.pathSeparator}backups',
    );
    final service = GatewayProductAnalysisService(
      gatewayFactory: _FakeAnalysisGateway.new,
      managedMediaService: ManagedMediaService(
        rootDirectoryOverride: Directory(
          '${root.path}${Platform.pathSeparator}media',
        ),
      ),
      clock: () => DateTime.utc(2026, 7, 26, 9),
    );

    try {
      await expectLater(
        service.analyze(
          <XFile>[XFile(emptySource.path)],
          1,
          shopMode: ShopMode.myShop,
          repository: repository,
        ),
        throwsA(isA<ManagedMediaException>()),
      );
      final batch = (await repository.listWorkBatches()).single;
      final item = (await repository.listWorkItems(batchId: batch.id)).single;
      expect(batch.status, WorkItemStatus.failed);
      expect(item.status, WorkItemStatus.failed);
      expect(item.lastError, 'local_media_import_failed');
      expect(
        item.metadataJson,
        contains('"failureCode":"local_media_import_failed"'),
      );
    } finally {
      await repository.close();
      if (await root.exists()) await root.delete(recursive: true);
    }
  });

  test('실패한 인식 작업은 같은 사진으로 다시 실행하면 새 시도로 복구된다', () async {
    final root = await Directory.systemTemp.createTemp('gateway-retry-');
    final source = File('${root.path}${Platform.pathSeparator}source.png');
    await _writeTestPng(source);
    final repository = ProductRepository(
      databasePathOverride: '${root.path}${Platform.pathSeparator}products.db',
      databaseBackupDirectoryPathOverride:
          '${root.path}${Platform.pathSeparator}backups',
    );
    final gateway = _FakeAnalysisGateway(failFirstRun: true);
    final service = GatewayProductAnalysisService(
      gatewayFactory: () => gateway,
      managedMediaService: ManagedMediaService(
        rootDirectoryOverride: Directory(
          '${root.path}${Platform.pathSeparator}media',
        ),
      ),
      imagePreprocessor: GatewayImagePreprocessor(
        temporaryDirectoryProvider: () async =>
            Directory('${root.path}${Platform.pathSeparator}prepared'),
      ),
      clock: () => DateTime.utc(2026, 7, 26, 10),
    );

    try {
      await expectLater(
        service.analyze(
          [XFile(source.path)],
          1,
          shopMode: ShopMode.myShop,
          repository: repository,
        ),
        throwsA(
          isA<SellerAiGatewayException>().having(
            (error) => error.code,
            'code',
            'openai_request_rejected',
          ),
        ),
      );
      expect(
        (await repository.listAnalysisJobs()).single.status,
        WorkItemStatus.failed,
      );
      final failedBatch = (await repository.listWorkBatches()).single;
      final failedItem = (await repository.listWorkItems(
        batchId: failedBatch.id,
      )).single;
      expect(
        failedItem.metadataJson,
        contains('"failureDiagnostic":"invalid_request: model_parameter"'),
      );

      final recovered = await service.analyze(
        [XFile(source.path)],
        1,
        shopMode: ShopMode.myShop,
        repository: repository,
      );
      expect(recovered, hasLength(1));
      expect(gateway.runCalls, 2);
      final job = (await repository.listAnalysisJobs()).single;
      expect(job.attemptCount, 2);
      expect(job.status, isNot(WorkItemStatus.failed));
      expect(await repository.all(), hasLength(1));
    } finally {
      await repository.close();
      if (await root.exists()) await root.delete(recursive: true);
    }
  });

  test('명시적 재분석은 AI를 다시 호출하고 기존 상품 ID만 갱신 대상으로 돌려준다', () async {
    final root = await Directory.systemTemp.createTemp('gateway-force-');
    final source = File('${root.path}${Platform.pathSeparator}source.png');
    await _writeTestPng(source);
    final repository = ProductRepository(
      databasePathOverride: '${root.path}${Platform.pathSeparator}products.db',
      databaseBackupDirectoryPathOverride:
          '${root.path}${Platform.pathSeparator}backups',
    );
    final gateway = _FakeAnalysisGateway();
    final service = GatewayProductAnalysisService(
      gatewayFactory: () => gateway,
      managedMediaService: ManagedMediaService(
        rootDirectoryOverride: Directory(
          '${root.path}${Platform.pathSeparator}media',
        ),
      ),
      imagePreprocessor: GatewayImagePreprocessor(
        temporaryDirectoryProvider: () async =>
            Directory('${root.path}${Platform.pathSeparator}prepared'),
      ),
      clock: () => DateTime.utc(2026, 7, 26, 11),
    );

    try {
      final original = (await service.analyze(
        [XFile(source.path)],
        1,
        shopMode: ShopMode.myShop,
        repository: repository,
      )).single;
      final firstReanalysis = (await service.analyze(
        [XFile(source.path)],
        1,
        shopMode: ShopMode.myShop,
        repository: repository,
        targetProductId: original.id,
        forceReanalysis: true,
      )).single;
      expect(firstReanalysis.id, original.id);
      final targetItems = <WorkItem>[
        for (final batch in await repository.listWorkBatches())
          ...await repository.listWorkItems(batchId: batch.id),
      ];
      final targetItem = targetItems.singleWhere(
        (item) => item.metadataJson.contains('"targetProductId"'),
      );
      final firstRunIssues = await repository.listReviewIssues(
        workItemId: targetItem.id,
        openOnly: true,
      );
      expect(firstRunIssues, isNotEmpty);
      final obsoleteIssue = ReviewIssueRecord(
        id: 'issue_${targetItem.id}_obsolete',
        workItemId: targetItem.id,
        fieldName: 'legacy',
        severity: WorkflowReviewIssueSeverity.blocking,
        status: WorkflowReviewIssueStatus.open,
        code: 'obsolete_review',
        message: '이전 실행에서만 필요했던 검수',
        createdAt: DateTime.utc(2026, 7, 26, 10, 59),
      );
      await repository.saveReviewIssue(obsoleteIssue);

      final secondReanalysis = (await service.analyze(
        [XFile(source.path)],
        1,
        shopMode: ShopMode.myShop,
        repository: repository,
        targetProductId: original.id,
        forceReanalysis: true,
      )).single;
      expect(secondReanalysis.id, original.id);

      expect(gateway.runCalls, 3);
      expect(await repository.all(), hasLength(1));
      expect(await repository.listWorkBatches(), hasLength(2));
      final targetJobs = (await repository.listAnalysisJobs())
          .where((job) => job.attemptCount == 2)
          .toList(growable: false);
      expect(targetJobs, hasLength(1));
      final issues = await repository.listReviewIssues(
        workItemId: targetItem.id,
      );
      final resolvedObsolete = issues.singleWhere(
        (issue) => issue.id == obsoleteIssue.id,
      );
      expect(resolvedObsolete.status, WorkflowReviewIssueStatus.resolved);
      expect(resolvedObsolete.resolution, 'superseded_by_reanalysis');
      for (final firstIssue in firstRunIssues) {
        final preserved = issues.singleWhere(
          (issue) => issue.id == firstIssue.id,
        );
        expect(preserved.status, WorkflowReviewIssueStatus.resolved);
        expect(preserved.message, firstIssue.message);
        expect(preserved.resolution, 'superseded_by_reanalysis');
      }
      final currentIssues = issues
          .where((issue) => issue.status == WorkflowReviewIssueStatus.open)
          .toList(growable: false);
      expect(currentIssues, isNotEmpty);
      expect(
        currentIssues
            .map((issue) => issue.id)
            .toSet()
            .intersection(firstRunIssues.map((issue) => issue.id).toSet()),
        isEmpty,
      );
    } finally {
      await repository.close();
      if (await root.exists()) await root.delete(recursive: true);
    }
  });

  test('번장 확정 카테고리 ID는 경로와 판단 기록에 보존된다', () async {
    final root = await Directory.systemTemp.createTemp('gateway-category-');
    final source = File('${root.path}${Platform.pathSeparator}source.png');
    await _writeTestPng(source);
    final repository = ProductRepository(
      databasePathOverride: '${root.path}${Platform.pathSeparator}products.db',
      databaseBackupDirectoryPathOverride:
          '${root.path}${Platform.pathSeparator}backups',
    );
    final gateway = _FakeAnalysisGateway(
      responseFactory: () => _recognitionResponse(categoryId: '320210500'),
    );
    final service = GatewayProductAnalysisService(
      gatewayFactory: () => gateway,
      managedMediaService: ManagedMediaService(
        rootDirectoryOverride: Directory(
          '${root.path}${Platform.pathSeparator}media',
        ),
      ),
      imagePreprocessor: GatewayImagePreprocessor(
        temporaryDirectoryProvider: () async =>
            Directory('${root.path}${Platform.pathSeparator}prepared'),
      ),
      clock: () => DateTime.utc(2026, 7, 26, 12),
    );

    try {
      final draft = (await service.analyze(
        [XFile(source.path)],
        1,
        shopMode: ShopMode.bunjang,
        repository: repository,
      )).single;
      expect(draft.categorySmall, '320210500');
      expect(draft.categoryLarge, contains('남성의류'));
      final batch = (await repository.listWorkBatches()).single;
      final item = (await repository.listWorkItems(batchId: batch.id)).single;
      final decision = (await repository.listCategoryDecisions(
        workItemId: item.id,
      )).single;
      expect(decision.status, 'mapped');
      expect(decision.categoryId, '320210500');
      expect(decision.reason, draft.categoryLarge);
      expect(draft.reviewReason, isNot(contains('세부 카테고리')));
    } finally {
      await repository.close();
      if (await root.exists()) await root.delete(recursive: true);
    }
  });
}

class _FakeAnalysisGateway implements SellerAnalysisGateway {
  _FakeAnalysisGateway({
    this.failFirstRun = false,
    Map<String, Object?> Function()? responseFactory,
  }) : _responseFactory = responseFactory ?? _recognitionResponse;

  final bool failFirstRun;
  final Map<String, Object?> Function() _responseFactory;
  var runCalls = 0;

  @override
  Future<Map<String, Object?>> createAnalysisSession({
    required String workItemId,
    required int photoCount,
  }) async => <String, Object?>{
    'sessionId': 'session-stable',
    'expectedPhotoCount': photoCount,
  };

  @override
  Future<Map<String, Object?>> uploadAnalysisImage({
    required String sessionId,
    required int slot,
    required File file,
  }) async => <String, Object?>{'uploaded': true};

  @override
  Future<Map<String, Object?>> runAnalysis({
    required String sessionId,
    required String idempotencyKey,
    bool confirmRetry = false,
  }) async {
    runCalls++;
    if (failFirstRun && runCalls == 1) {
      throw const SellerAiGatewayException(
        statusCode: 400,
        code: 'openai_request_rejected',
        messageKo: '테스트 첫 분석 실패',
        retryable: false,
        cause: 'invalid_request: model_parameter',
      );
    }
    return _responseFactory();
  }

  @override
  Future<Map<String, Object?>> job(String jobId) => throw UnimplementedError();
}

final class _FakeCombinedGateway extends _FakeAnalysisGateway
    implements SellerMarketGateway {
  _FakeCombinedGateway({
    this.failFirstMarket = false,
    this.pauseSecondMarket = false,
    super.responseFactory,
  });

  final bool failFirstMarket;
  final bool pauseSecondMarket;
  var marketCalls = 0;

  @override
  Future<Map<String, Object?>> marketQuotes({
    required String idempotencyKey,
    required Map<String, Object?> facts,
    bool confirmRetry = false,
  }) async {
    marketCalls++;
    if (failFirstMarket && marketCalls == 1) {
      throw const SellerAiGatewayException(
        statusCode: 400,
        code: 'market_request_rejected',
        messageKo: '테스트 첫 시세 실패',
        retryable: false,
      );
    }
    if (pauseSecondMarket && marketCalls == 2) {
      throw const SellerAiGatewayException(
        statusCode: 503,
        code: 'market_temporarily_unavailable',
        messageKo: '테스트 시세 일시 중단',
        retryable: true,
      );
    }
    final observations = <Map<String, Object?>>[
      _marketObservation('bunjang', 'https://bunjang.co.kr/products/1', 20000),
      _marketObservation(
        'fruitsfamily',
        'https://fruitsfamily.com/product/2',
        22000,
      ),
      _marketObservation('bunjang', 'https://bunjang.co.kr/products/3', 24000),
    ];
    return <String, Object?>{
      'jobId': 'market-server-job',
      'result': <String, Object?>{
        'kind': 'marketQuotes',
        'model': 'market-test',
        'promptVersion': 'market-v1',
        'serverConfigVersion': 'config-v1',
        'schemaVersion': 1,
        'observations': observations,
        'rejectedObservationCount': 0,
        'verifiedSources': observations
            .map((observation) => observation['url'])
            .toList(),
        'usage': <String, Object?>{},
      },
    };
  }
}

Map<String, Object?> _marketObservation(
  String marketplace,
  String url,
  int price,
) => <String, Object?>{
  'marketplace': marketplace,
  'url': url,
  'title': 'Nike 후드티',
  'price_krw': price,
  'shipping_krw': 0,
  'listing_status': 'sold',
  'posted_at': '2026-07-20T00:00:00Z',
  'observed_at': '2026-07-22T00:00:00Z',
  'brand': 'Nike',
  'model_number': null,
  'item_type': '후드티',
  'match_tier': 'exact',
  'reason': '브랜드와 품목 일치',
};

Map<String, Object?> _recognitionResponse({
  String? categoryId,
  bool highRiskBrand = false,
  bool authenticityConcern = false,
}) => <String, Object?>{
  'jobId': 'server-job',
  'result': <String, Object?>{
    'kind': 'recognition',
    'model': 'gpt-test',
    'promptVersion': 'recognition-v1',
    'serverConfigVersion': 'config-v1',
    'evidence': <String, Object?>{
      'schema_version': 1,
      'fields': <String, Object?>{
        'brand': _observed('Nike'),
        'model_number': _unknown(),
        'item_type': _observed('후드티'),
        'target': _observed('남성'),
        'color': _observed('검정'),
        'pattern': _unknown(),
        'material': _observed('면'),
        'label_size': _observed('M'),
        'recommended_size': _observed('M'),
        'condition': _observed('사용감 있음'),
        'defects': _unknown(),
        'made_in': _unknown(),
        'estimated_year': _unknown(),
        'category_label': _observed('후드티'),
        if (categoryId != null) 'category_id': _observed(categoryId),
        'high_risk_brand': highRiskBrand ? _observedBool(true) : _unknown(),
        'authenticity_concern': authenticityConcern
            ? _observedBool(true)
            : _unknown(),
      },
      'photo_roles': <Object?>[
        <String, Object?>{
          'photo_id': 'photo-0',
          'role': 'front',
          'confidence': 0.99,
        },
      ],
    },
    'usage': <String, Object?>{},
  },
};

Map<String, Object?> _observed(String value) => <String, Object?>{
  'value': value,
  'confidence': 0.95,
  'status': 'observed',
  'evidence_photo_ids': <Object?>['photo-0'],
  'raw_text': value,
  'candidates': <Object?>[],
};

Map<String, Object?> _observedBool(bool value) => <String, Object?>{
  'value': value,
  'confidence': 0.95,
  'status': 'observed',
  'evidence_photo_ids': <Object?>['photo-0'],
  'raw_text': value.toString(),
  'candidates': <Object?>[],
};

Map<String, Object?> _unknown() => <String, Object?>{
  'value': null,
  'confidence': 0.0,
  'status': 'unknown',
  'evidence_photo_ids': <Object?>[],
  'raw_text': null,
  'candidates': <Object?>[],
};

Future<void> _writeTestPng(
  File file, {
  ui.Color color = const ui.Color(0xff334455),
}) async {
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder);
  canvas.drawRect(
    const ui.Rect.fromLTWH(0, 0, 800, 800),
    ui.Paint()..color = color,
  );
  final image = await recorder.endRecording().toImage(800, 800);
  try {
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    if (data == null) throw StateError('테스트 PNG 생성 실패');
    await file.writeAsBytes(
      data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
      flush: true,
    );
  } finally {
    image.dispose();
  }
}
