import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ninety_nine_seller_mvp/config/shop_mode.dart';
import 'package:ninety_nine_seller_mvp/models/product_repository.dart';
import 'package:ninety_nine_seller_mvp/models/workflow_models.dart';
import 'package:ninety_nine_seller_mvp/services/gateway_image_preprocessor.dart';
import 'package:ninety_nine_seller_mvp/services/seller_analysis_workflow_service.dart';
import 'package:ninety_nine_seller_mvp/services/seller_ai_gateway.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  test('사진을 준비하고 AI 결과와 로컬 상태를 함께 완료한다', () async {
    final fixture = await _WorkflowFixture.create();
    try {
      final gateway = _FakeGateway();
      final service = fixture.service(gateway);
      final result = await service.run(
        jobId: 'job-local',
        sourceImages: [fixture.sourceImage],
      );

      expect(result.serverJobId, 'job-server-1');
      expect(result.recognition.evidence.brand.value, 'Nike');
      expect(gateway.sessionWorkItemIds, ['item-1']);
      expect(gateway.uploadedLengths.single, lessThanOrEqualTo(600 * 1024));
      expect(gateway.idempotencyKeys, ['recognition-item-1']);

      final job = await fixture.repository.getAnalysisJob('job-local');
      expect(job?.status, WorkItemStatus.needsReview);
      expect(job?.checkpoint, 'completed');
      final item = await fixture.repository.getWorkItem('item-1');
      expect(item?.status, WorkItemStatus.needsReview);
      final run = (await fixture.repository.listAnalysisRuns(
        jobId: 'job-local',
      )).single;
      expect(run.status, AnalysisRunStatus.succeeded);
      expect(run.model, 'gpt-test-pinned');
      expect(run.promptVersion, 'recognition-v1');
      expect(run.schemaVersion, '1');
      expect(run.resultJson, contains('"kind":"recognition"'));
      final recognitionRecords = await fixture.repository
          .listRecognitionResults(workItemId: 'item-1');
      expect(recognitionRecords, hasLength(1));
      expect(recognitionRecords.single.analysisRunId, run.id);
      expect(recognitionRecords.single.model, 'gpt-test-pinned');
      expect(recognitionRecords.single.serverConfigVersion, 'config-v1');
      expect(recognitionRecords.single.evidenceJson, contains('Nike'));
      final categoryDecisions = await fixture.repository.listCategoryDecisions(
        workItemId: 'item-1',
      );
      expect(categoryDecisions, hasLength(1));
      expect(categoryDecisions.single.query, '후드티');
      expect(categoryDecisions.single.categoryId, isNull);
      expect(categoryDecisions.single.status, 'unmapped');
      expect(categoryDecisions.single.confidence, 0.95);
      expect(await fixture.preparedDirectory.list().toList(), isEmpty);
    } finally {
      await fixture.dispose();
    }
  });

  test('크레딧 부족 후 같은 로컬 작업과 멱등 키로 재개한다', () async {
    final fixture = await _WorkflowFixture.create();
    try {
      final gateway = _FakeGateway(creditRequiredOnFirstRun: true);
      final service = fixture.service(gateway);

      await expectLater(
        service.run(jobId: 'job-local', sourceImages: [fixture.sourceImage]),
        throwsA(
          isA<SellerAnalysisPausedException>()
              .having(
                (error) => error.status,
                'status',
                WorkItemStatus.pausedCreditRequired,
              )
              .having((error) => error.code, 'code', 'openai_credit_required'),
        ),
      );
      expect(
        (await fixture.repository.getAnalysisJob('job-local'))?.status,
        WorkItemStatus.pausedCreditRequired,
      );

      final resumed = await service.run(
        jobId: 'job-local',
        sourceImages: [fixture.sourceImage],
      );
      expect(resumed.serverJobId, 'job-server-1');
      expect(gateway.sessionIds, ['session-fixed', 'session-fixed']);
      expect(gateway.idempotencyKeys, [
        'recognition-item-1',
        'recognition-item-1',
      ]);
      final runs = await fixture.repository.listAnalysisRuns(
        jobId: 'job-local',
      );
      expect(runs.map((run) => run.status), [
        AnalysisRunStatus.interrupted,
        AnalysisRunStatus.succeeded,
      ]);
      expect(
        (await fixture.repository.getAnalysisJob('job-local'))?.attemptCount,
        2,
      );
    } finally {
      await fixture.dispose();
    }
  });
}

final class _WorkflowFixture {
  _WorkflowFixture._({
    required this.root,
    required this.preparedDirectory,
    required this.sourceImage,
    required this.repository,
  });

  final Directory root;
  final Directory preparedDirectory;
  final File sourceImage;
  final ProductRepository repository;
  var _runSequence = 0;

  static Future<_WorkflowFixture> create() async {
    final root = await Directory.systemTemp.createTemp('seller-workflow-');
    final preparedDirectory = Directory(
      '${root.path}${Platform.pathSeparator}prepared',
    );
    await preparedDirectory.create();
    final sourceImage = File('${root.path}${Platform.pathSeparator}source.png');
    await sourceImage.writeAsBytes(
      base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk'
        '+A8AAQUBAScY42YAAAAASUVORK5CYII=',
      ),
      flush: true,
    );
    final repository = ProductRepository(
      databasePathOverride: '${root.path}${Platform.pathSeparator}products.db',
      databaseBackupDirectoryPathOverride:
          '${root.path}${Platform.pathSeparator}backups',
    );
    final now = DateTime.utc(2026, 7, 22, 8);
    await repository.saveWorkBatch(
      WorkBatch(
        id: 'batch-1',
        name: 'AI 분석',
        shopMode: ShopMode.myShop,
        status: WorkItemStatus.queued,
        createdAt: now,
        updatedAt: now,
      ),
    );
    await repository.saveWorkItem(
      WorkItem(
        id: 'item-1',
        batchId: 'batch-1',
        position: 0,
        status: WorkItemStatus.queued,
        createdAt: now,
        updatedAt: now,
      ),
    );
    await repository.saveAnalysisJob(
      AnalysisJob(
        id: 'job-local',
        workItemId: 'item-1',
        idempotencyKey: 'recognition-item-1',
        status: WorkItemStatus.queued,
        createdAt: now,
        updatedAt: now,
      ),
    );
    return _WorkflowFixture._(
      root: root,
      preparedDirectory: preparedDirectory,
      sourceImage: sourceImage,
      repository: repository,
    );
  }

  SellerAnalysisWorkflowService service(_FakeGateway gateway) {
    return SellerAnalysisWorkflowService(
      repository: repository,
      gateway: gateway,
      imagePreprocessor: GatewayImagePreprocessor(
        temporaryDirectoryProvider: () async => preparedDirectory,
      ),
      runIdFactory: () => 'test-${++_runSequence}',
      clock: () => DateTime.utc(2026, 7, 22, 8, 0, _runSequence),
    );
  }

  Future<void> dispose() async {
    await repository.close();
    if (await root.exists()) await root.delete(recursive: true);
  }
}

final class _FakeGateway implements SellerAnalysisGateway {
  _FakeGateway({this.creditRequiredOnFirstRun = false});

  final bool creditRequiredOnFirstRun;
  final List<String> sessionWorkItemIds = [];
  final List<String> sessionIds = [];
  final List<int> uploadedLengths = [];
  final List<String> idempotencyKeys = [];
  var _runCount = 0;

  @override
  Future<Map<String, Object?>> createAnalysisSession({
    required String workItemId,
    required int photoCount,
  }) async {
    sessionWorkItemIds.add(workItemId);
    sessionIds.add('session-fixed');
    expect(photoCount, 1);
    return <String, Object?>{
      'sessionId': 'session-fixed',
      'status': 'uploading',
      'expectedPhotoCount': 1,
      'reused': sessionIds.length > 1,
    };
  }

  @override
  Future<Map<String, Object?>> uploadAnalysisImage({
    required String sessionId,
    required int slot,
    required File file,
  }) async {
    expect(sessionId, 'session-fixed');
    expect(slot, 0);
    final bytes = await file.readAsBytes();
    expect(bytes.take(8), [0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]);
    uploadedLengths.add(bytes.length);
    return <String, Object?>{'uploaded': true, 'ready': true};
  }

  @override
  Future<Map<String, Object?>> runAnalysis({
    required String sessionId,
    required String idempotencyKey,
    bool confirmRetry = false,
  }) async {
    idempotencyKeys.add(idempotencyKey);
    _runCount++;
    if (creditRequiredOnFirstRun && _runCount == 1) {
      throw const SellerAiGatewayException(
        statusCode: 402,
        code: 'openai_credit_required',
        messageKo: 'OpenAI 크레딧 충전이 필요합니다.',
        retryable: false,
      );
    }
    return _recognitionResponse();
  }

  @override
  Future<Map<String, Object?>> job(String jobId) {
    throw UnimplementedError();
  }
}

Map<String, Object?> _recognitionResponse() {
  return <String, Object?>{
    'jobId': 'job-server-1',
    'cached': false,
    'result': <String, Object?>{
      'kind': 'recognition',
      'model': 'gpt-test-pinned',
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
          'material': _unknown(),
          'label_size': _observed('M'),
          'recommended_size': _observed('M'),
          'condition': _observed('사용감 있음'),
          'defects': _unknown(),
          'made_in': _unknown(),
          'estimated_year': _unknown(),
          'category_label': _observed('후드티'),
          'high_risk_brand': _unknown(),
          'authenticity_concern': _unknown(),
        },
        'photo_roles': <Object?>[
          <String, Object?>{
            'photo_id': 'photo-0',
            'role': 'front',
            'confidence': 0.95,
          },
        ],
      },
      'usage': <String, Object?>{},
    },
  };
}

Map<String, Object?> _observed(String value) => <String, Object?>{
  'value': value,
  'confidence': 0.95,
  'status': 'observed',
  'evidence_photo_ids': <Object?>['photo-0'],
  'raw_text': value,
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
