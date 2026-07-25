import 'dart:convert';

import 'package:uuid/uuid.dart';

import '../models/product_repository.dart';
import '../models/workflow_models.dart';
import '../pricing_v2/pricing_models.dart';
import 'gateway_recognition_result.dart';
import 'seller_analysis_workflow_service.dart';
import 'seller_ai_gateway.dart';
import 'seller_market_pricing_service.dart';

/// Persists market research as its own resumable AI stage.
///
/// Recognition may already be complete when OpenAI credits or the network run
/// out. This stage keeps a distinct idempotency key so pressing "작업 계속하기"
/// resumes the market request without paying for recognition again.
class SellerMarketPricingWorkflowService {
  SellerMarketPricingWorkflowService({
    required this.repository,
    required this.gateway,
    String Function()? runIdFactory,
    DateTime Function()? clock,
  }) : _runIdFactory = runIdFactory ?? (() => const Uuid().v4()),
       _clock = clock ?? DateTime.now;

  final ProductRepository repository;
  final SellerMarketGateway gateway;
  final String Function() _runIdFactory;
  final DateTime Function() _clock;

  Future<SellerMarketPricingResult> run({
    required String jobId,
    required GatewayRecognitionEvidence recognition,
    required SaleProfile profile,
    required ProductPriceGroup productGroup,
    bool confirmUnknownOutcomeRetry = false,
    bool forceReview = true,
  }) async {
    final job = await repository.getAnalysisJob(jobId);
    if (job == null || job.stage != 'market') {
      throw StateError('시세 검색 작업을 찾을 수 없습니다: $jobId');
    }
    if (!const <WorkItemStatus>{
      WorkItemStatus.queued,
      WorkItemStatus.paused,
      WorkItemStatus.pausedCreditRequired,
    }.contains(job.status)) {
      throw StateError('현재 상태에서는 시세 검색을 시작할 수 없습니다: ${job.status.name}');
    }

    final runId = 'run_${_runIdFactory()}';
    final startedAt = _clock().toUtc();
    await repository.startAnalysisJob(
      jobId: jobId,
      run: AnalysisRun(
        id: runId,
        analysisJobId: jobId,
        attempt: job.attemptCount + 1,
        status: AnalysisRunStatus.running,
        startedAt: startedAt,
        requestJson: jsonEncode(<String, Object?>{
          'profile': profile.name,
          'productGroup': productGroup.name,
          'confirmUnknownOutcomeRetry': confirmUnknownOutcomeRetry,
        }),
      ),
    );

    try {
      await repository.checkpointAnalysisJob(
        jobId: jobId,
        checkpoint: jsonEncode(<String, Object?>{
          'version': 1,
          'stage': 'awaiting_market_quotes',
        }),
      );
      final result = await SellerMarketPricingService(gateway: gateway)
          .researchAndEvaluate(
            workItemId: job.workItemId,
            idempotencyKey: job.idempotencyKey,
            recognition: recognition,
            profile: profile,
            productGroup: productGroup,
            asOf: _clock().toUtc(),
            confirmUnknownOutcomeRetry: confirmUnknownOutcomeRetry,
          );
      final completedAt = _clock().toUtc();
      final resultMap = _resultJson(result);
      final resultJson = jsonEncode(resultMap);
      final recommendationId = 'price_recommendation_$runId';
      final recommendation = result.decision.recommendation;
      await repository.saveMarketEvidence(
        observations: result.decision.evidence.observations
            .map((decision) {
              final observation = decision.observation;
              return MarketObservationRecord(
                id: 'market_observation_${runId}_${observation.observationId}',
                workItemId: job.workItemId,
                analysisRunId: runId,
                observationId: observation.observationId,
                marketplace: observation.source.name,
                url: observation.url,
                canonicalUrl: decision.canonicalUrl,
                title: observation.title,
                priceKrw: observation.priceKrw,
                shippingKrw: observation.shippingFeeKrw,
                listingStatus: observation.status.name,
                postedAt: observation.listedAt,
                observedAt: observation.fetchedAt,
                brand: observation.brand,
                modelNumber: observation.modelNumber,
                itemType: observation.itemType,
                matchTier: observation.matchTier.name,
                citationVerified: observation.citationVerified,
                decisionStatus: decision.status.name,
                weight: decision.weight,
                reason: observation.sourceReason,
                createdAt: completedAt,
              );
            })
            .toList(growable: false),
        recommendation: PriceRecommendationRecord(
          id: recommendationId,
          workItemId: job.workItemId,
          analysisRunId: runId,
          profile: profile.name,
          status: result.decision.status.name,
          selectedTier: result.decision.evidence.selectedTier?.name,
          generalKrw: recommendation?.generalKrw,
          fastKrw: recommendation?.fastKrw,
          clearanceKrw: recommendation?.clearanceKrw,
          evidenceJson: resultJson,
          createdAt: completedAt,
        ),
        outcome: PriceOutcomeRecord(
          id: 'price_outcome_$runId',
          workItemId: job.workItemId,
          recommendationId: recommendationId,
          profile: profile.name,
          finalPriceKrw: result.approvedAutomaticPriceKrw,
          source: recommendation == null ? 'unknown' : 'marketV2',
          manualApproved: false,
          requiresReview: result.requiresManualReview,
          reason: result.highRisk
              ? 'highRiskManualReview'
              : result.decision.reasons.map((reason) => reason.name).join(','),
          createdAt: completedAt,
        ),
      );
      await repository.completeAnalysisJob(
        jobId: jobId,
        runId: runId,
        needsReview: forceReview || result.requiresManualReview,
        resultJson: resultJson,
        model: result.quotes.model,
        promptVersion: result.quotes.promptVersion,
        schemaVersion: result.quotes.schemaVersion.toString(),
        completedAt: completedAt,
      );
      return result;
    } on SellerAiGatewayException catch (error) {
      if (error.creditRequired || error.retryable || error.unknownOutcome) {
        final pauseStatus = error.creditRequired
            ? WorkItemStatus.pausedCreditRequired
            : WorkItemStatus.paused;
        await repository.pauseAnalysisJob(
          jobId: jobId,
          reason: error.code,
          checkpoint: jsonEncode(<String, Object?>{
            'version': 1,
            'stage': 'awaiting_market_quotes',
          }),
          pauseStatus: pauseStatus,
          pausedAt: _clock().toUtc(),
        );
        throw SellerAnalysisPausedException(
          jobId: jobId,
          status: pauseStatus,
          message: error.messageKo,
          code: error.code,
        );
      }
      await _failWithoutMasking(jobId, error.code);
      rethrow;
    } on Object catch (error) {
      await _failWithoutMasking(jobId, _localFailureCode(error));
      rethrow;
    }
  }

  Future<void> _failWithoutMasking(String jobId, String code) async {
    try {
      await repository.failAnalysisJob(jobId: jobId, error: code);
    } on Object {
      // Startup recovery will repair a remaining analyzing row.
    }
  }
}

Map<String, Object?> _resultJson(SellerMarketPricingResult result) {
  final recommendation = result.decision.recommendation;
  return <String, Object?>{
    'kind': 'marketPricingDecision',
    'serverJobId': result.quotes.serverJobId,
    'serverConfigVersion': result.quotes.serverConfigVersion,
    'highRisk': result.highRisk,
    'status': result.decision.status.name,
    'reasons': result.decision.reasons.map((reason) => reason.name).toList(),
    'selectedTier': result.decision.evidence.selectedTier?.name,
    'verifiedSources': result.quotes.verifiedSources,
    'rejectedObservationCount': result.quotes.rejectedObservationCount,
    'usedObservationIds': result.decision.evidence.usedObservations
        .map((observation) => observation.observationId)
        .toList(),
    if (recommendation != null) ...<String, Object?>{
      'generalKrw': recommendation.generalKrw,
      'fastKrw': recommendation.fastKrw,
      'clearanceKrw': recommendation.clearanceKrw,
    },
  };
}

String _localFailureCode(Object error) {
  if (error is MarketResearchUnavailableException) {
    return 'market_facts_incomplete';
  }
  if (error is FormatException || error is ArgumentError) {
    return 'invalid_market_result';
  }
  return 'local_market_research_failed';
}
