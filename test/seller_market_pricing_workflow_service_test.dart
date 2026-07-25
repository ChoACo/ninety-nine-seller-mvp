import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ninety_nine_seller_mvp/config/shop_mode.dart';
import 'package:ninety_nine_seller_mvp/models/product_repository.dart';
import 'package:ninety_nine_seller_mvp/models/workflow_models.dart';
import 'package:ninety_nine_seller_mvp/pricing_v2/pricing_models.dart';
import 'package:ninety_nine_seller_mvp/services/gateway_recognition_result.dart';
import 'package:ninety_nine_seller_mvp/services/seller_analysis_workflow_service.dart';
import 'package:ninety_nine_seller_mvp/services/seller_ai_gateway.dart';
import 'package:ninety_nine_seller_mvp/services/seller_market_pricing_workflow_service.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  test('크레딧 부족 후 같은 시세 작업과 멱등 키로 재개한다', () async {
    final root = await Directory.systemTemp.createTemp('market-workflow-');
    final repository = ProductRepository(
      databasePathOverride: '${root.path}${Platform.pathSeparator}products.db',
      databaseBackupDirectoryPathOverride:
          '${root.path}${Platform.pathSeparator}backups',
    );
    final now = DateTime.utc(2026, 7, 22, 10);
    const jobId = 'market-job-1';
    const idempotencyKey = 'market:fingerprint-1';
    final gateway = _CreditThenSuccessGateway();
    try {
      await repository.saveWorkBatch(
        WorkBatch(
          id: 'batch-1',
          name: '시세 테스트',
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
          currentJobId: jobId,
          createdAt: now,
          updatedAt: now,
        ),
      );
      await repository.saveAnalysisJob(
        AnalysisJob(
          id: jobId,
          workItemId: 'item-1',
          stage: 'market',
          status: WorkItemStatus.queued,
          idempotencyKey: idempotencyKey,
          createdAt: now,
          updatedAt: now,
        ),
      );
      final service = SellerMarketPricingWorkflowService(
        repository: repository,
        gateway: gateway,
        runIdFactory: () => 'run-${gateway.calls + 1}',
        clock: () => now.add(Duration(minutes: gateway.calls)),
      );

      await expectLater(
        service.run(
          jobId: jobId,
          recognition: _recognition(),
          profile: SaleProfile.fast,
          productGroup: ProductPriceGroup.top,
        ),
        throwsA(
          isA<SellerAnalysisPausedException>().having(
            (error) => error.status,
            'status',
            WorkItemStatus.pausedCreditRequired,
          ),
        ),
      );
      expect(
        (await repository.getAnalysisJob(jobId))!.status,
        WorkItemStatus.pausedCreditRequired,
      );

      final completed = await service.run(
        jobId: jobId,
        recognition: _recognition(),
        profile: SaleProfile.fast,
        productGroup: ProductPriceGroup.top,
      );
      expect(completed.approvedAutomaticPriceKrw, 18900);
      expect(gateway.idempotencyKeys, [idempotencyKey, idempotencyKey]);
      expect(
        (await repository.getAnalysisJob(jobId))!.status,
        WorkItemStatus.needsReview,
      );
      final runs = await repository.listAnalysisRuns(jobId: jobId);
      expect(runs.map((run) => run.status), [
        AnalysisRunStatus.interrupted,
        AnalysisRunStatus.succeeded,
      ]);
      final observations = await repository.listMarketObservations(
        workItemId: 'item-1',
      );
      expect(observations, hasLength(3));
      expect(observations.every((value) => value.citationVerified), isTrue);
      expect(observations.map((value) => value.decisionStatus).toSet(), {
        'used',
      });
      final recommendations = await repository.listPriceRecommendations(
        workItemId: 'item-1',
      );
      expect(recommendations, hasLength(1));
      expect(recommendations.single.profile, SaleProfile.fast.name);
      expect(recommendations.single.generalKrw, 21900);
      expect(recommendations.single.fastKrw, 18900);
      final outcomes = await repository.listPriceOutcomes(workItemId: 'item-1');
      expect(outcomes, hasLength(1));
      expect(outcomes.single.finalPriceKrw, 18900);
      expect(outcomes.single.source, 'marketV2');
      expect(outcomes.single.requiresReview, isFalse);
    } finally {
      await repository.close();
      if (await root.exists()) await root.delete(recursive: true);
    }
  });
}

final class _CreditThenSuccessGateway implements SellerMarketGateway {
  var calls = 0;
  final idempotencyKeys = <String>[];

  @override
  Future<Map<String, Object?>> marketQuotes({
    required String idempotencyKey,
    required Map<String, Object?> facts,
    bool confirmRetry = false,
  }) async {
    idempotencyKeys.add(idempotencyKey);
    calls++;
    if (calls == 1) {
      throw const SellerAiGatewayException(
        statusCode: 402,
        code: 'openai_credit_required',
        messageKo: 'OpenAI 크레딧 충전이 필요합니다.',
        retryable: true,
        requestId: 'request-credit',
      );
    }
    return _marketResponse();
  }
}

GatewayRecognitionEvidence _recognition() =>
    GatewayRecognitionEvidence.fromJson(<String, Object?>{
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
          'confidence': 0.99,
        },
      ],
    });

Map<String, Object?> _marketResponse() {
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
    'jobId': 'server-market-job',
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
