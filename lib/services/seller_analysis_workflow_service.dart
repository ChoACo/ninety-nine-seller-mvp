import 'dart:convert';
import 'dart:io';

import 'package:uuid/uuid.dart';

import '../catalog/bunjang_category_catalog.dart';
import '../catalog/bunjang_category_metadata.dart';
import '../models/product_repository.dart';
import '../models/recognition/photo_quality.dart';
import '../models/recognition/recognition_contracts.dart';
import '../models/workflow_models.dart';
import 'gateway_image_preprocessor.dart';
import 'gateway_recognition_result.dart';
import 'seller_ai_gateway.dart';

final class SellerAnalysisWorkflowResult {
  const SellerAnalysisWorkflowResult({
    required this.localJobId,
    required this.serverJobId,
    required this.recognition,
    required this.photoQuality,
  });

  final String localJobId;
  final String serverJobId;
  final GatewayRecognitionResult recognition;
  final PhotoQualityReport photoQuality;
}

class SellerAnalysisPausedException implements Exception {
  const SellerAnalysisPausedException({
    required this.jobId,
    required this.status,
    required this.message,
    required this.code,
  });

  final String jobId;
  final WorkItemStatus status;
  final String message;
  final String code;

  @override
  String toString() => message;
}

/// Runs one durable recognition job through the configured AI transport.
///
/// The local [AnalysisJob.idempotencyKey] and analysis session are preserved
/// across credit, timeout, connection and process restarts.
class SellerAnalysisWorkflowService {
  SellerAnalysisWorkflowService({
    required this.repository,
    required this.gateway,
    GatewayImagePreprocessor? imagePreprocessor,
    PhotoQualityGate? photoQualityGate,
    String Function()? runIdFactory,
    DateTime Function()? clock,
  }) : imagePreprocessor = imagePreprocessor ?? GatewayImagePreprocessor(),
       photoQualityGate = photoQualityGate ?? PhotoQualityGate(),
       _runIdFactory = runIdFactory ?? (() => const Uuid().v4()),
       _clock = clock ?? DateTime.now;

  final ProductRepository repository;
  final SellerAnalysisGateway gateway;
  final GatewayImagePreprocessor imagePreprocessor;
  final PhotoQualityGate photoQualityGate;
  final String Function() _runIdFactory;
  final DateTime Function() _clock;

  Future<SellerAnalysisWorkflowResult> run({
    required String jobId,
    required List<File> sourceImages,
    bool confirmUnknownOutcomeRetry = false,
    bool requireMappedCategory = true,
  }) async {
    final job = await repository.getAnalysisJob(jobId);
    if (job == null) {
      throw StateError('분석 작업을 찾을 수 없습니다: $jobId');
    }
    if (job.idempotencyKey.trim().isEmpty) {
      throw StateError('분석 작업에 멱등 키가 없습니다: $jobId');
    }
    if (!const <WorkItemStatus>{
      WorkItemStatus.queued,
      WorkItemStatus.paused,
      WorkItemStatus.pausedCreditRequired,
    }.contains(job.status)) {
      throw StateError('현재 상태에서는 분석을 시작할 수 없습니다: ${job.status.name}');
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
          'photoCount': sourceImages.length,
          'confirmUnknownOutcomeRetry': confirmUnknownOutcomeRetry,
        }),
      ),
    );

    var checkpoint = _checkpoint(stage: 'preparing_images');
    await repository.checkpointAnalysisJob(
      jobId: jobId,
      checkpoint: checkpoint,
      updatedAt: startedAt,
    );
    List<PreparedGatewayImage> prepared = const [];
    try {
      prepared = await imagePreprocessor.prepare(sourceImages);
      final initialQuality = photoQualityGate.evaluate(
        prepared.map((image) => image.qualitySample),
      );
      checkpoint = _checkpoint(
        stage: 'images_prepared',
        preparedCount: prepared.length,
      );
      await repository.checkpointAnalysisJob(
        jobId: jobId,
        checkpoint: checkpoint,
      );

      final session = await gateway.createAnalysisSession(
        workItemId: job.workItemId,
        photoCount: prepared.length,
      );
      final sessionId = _requiredResponseString(session, 'sessionId');
      checkpoint = _checkpoint(
        stage: 'session_created',
        sessionId: sessionId,
        preparedCount: prepared.length,
      );
      await repository.checkpointAnalysisJob(
        jobId: jobId,
        checkpoint: checkpoint,
      );

      for (var slot = 0; slot < prepared.length; slot++) {
        await gateway.uploadAnalysisImage(
          sessionId: sessionId,
          slot: slot,
          file: prepared[slot].file,
        );
        checkpoint = _checkpoint(
          stage: 'uploading',
          sessionId: sessionId,
          preparedCount: prepared.length,
          uploadedCount: slot + 1,
        );
        await repository.checkpointAnalysisJob(
          jobId: jobId,
          checkpoint: checkpoint,
        );
      }

      checkpoint = _checkpoint(
        stage: 'awaiting_recognition',
        sessionId: sessionId,
        preparedCount: prepared.length,
        uploadedCount: prepared.length,
      );
      await repository.checkpointAnalysisJob(
        jobId: jobId,
        checkpoint: checkpoint,
      );
      final response = await gateway.runAnalysis(
        sessionId: sessionId,
        idempotencyKey: job.idempotencyKey,
        confirmRetry: confirmUnknownOutcomeRetry,
      );
      final recognition = GatewayRecognitionResult.fromGatewayResponse(
        response,
      );
      _validatePhotoSet(recognition, prepared);
      final qualityWithRecognizedRoles = photoQualityGate.evaluate(
        prepared.map((image) {
          final recognizedRole = recognition.evidence.photoRoles
              .singleWhere((role) => role.photoId == image.photoId)
              .role;
          final sample = image.qualitySample;
          return PhotoQualitySample.decoded(
            photoId: sample.photoId,
            role: recognizedRole,
            contentFingerprint: sample.contentFingerprint!,
            width: sample.width,
            height: sample.height,
            sharpness: sample.sharpness,
            meanLuminance: sample.meanLuminance,
            glareFraction: sample.glareFraction,
          );
        }),
      );
      final serverJobId = _requiredResponseString(response, 'jobId');
      final resultJson = jsonEncode(response['result']);
      final category = recognition.evidence.categoryId;
      final confirmedCategoryId = _confirmedCategoryId(category);
      final categoryMetadata = confirmedCategoryId == null
          ? null
          : BunjangCategoryMetadataCatalog.byId[confirmedCategoryId];
      final alternateConfidences =
          category.candidates
              .map((candidate) => candidate.confidence)
              .toList(growable: false)
            ..sort((left, right) => right.compareTo(left));
      final recognitionRecordId = 'recognition_result_$runId';
      await repository.saveRecognitionEvidence(
        recognition: RecognitionResultRecord(
          id: recognitionRecordId,
          workItemId: job.workItemId,
          analysisRunId: runId,
          model: recognition.model,
          promptVersion: recognition.promptVersion,
          serverConfigVersion: recognition.serverConfigVersion,
          schemaVersion: recognition.evidence.schemaVersion,
          evidenceJson: resultJson,
          createdAt: _clock().toUtc(),
        ),
        categoryDecision: CategoryDecisionRecord(
          id: 'category_decision_$runId',
          workItemId: job.workItemId,
          recognitionResultId: recognitionRecordId,
          catalogVersion: BunjangCategoryCatalogLoader.defaultCatalogVersion,
          categoryId: confirmedCategoryId,
          query:
              category.value ??
              recognition.evidence.categoryLabel.value ??
              category.rawText ??
              '',
          status: categoryMetadata != null
              ? 'mapped'
              : switch (category.status) {
                  ObservationStatus.unknown => 'unknown',
                  ObservationStatus.conflict => 'conflict',
                  _ => 'unmapped',
                },
          confidence: category.confidence,
          runnerUpConfidence: alternateConfidences.isEmpty
              ? 0
              : alternateConfidences.first,
          candidatesJson: jsonEncode(
            category.candidates
                .map(
                  (candidate) =>
                      candidate.toJson(encodeValue: (value) => value),
                )
                .toList(growable: false),
          ),
          reason:
              categoryMetadata?.displayPath ?? '확정된 번장 세부 카테고리 ID를 선택하지 못했습니다.',
          decidedBy: 'aiObservation',
          createdAt: _clock().toUtc(),
        ),
      );
      await repository.completeAnalysisJob(
        jobId: jobId,
        runId: runId,
        needsReview: _requiresReview(
          initialQuality: initialQuality,
          recognizedQuality: qualityWithRecognizedRoles,
          highRisk: recognition.evidence.highRisk,
          categoryMapped: categoryMetadata != null,
          categoryRequired: requireMappedCategory,
        ),
        resultJson: resultJson,
        model: recognition.model,
        promptVersion: recognition.promptVersion,
        schemaVersion: recognition.evidence.schemaVersion.toString(),
        completedAt: _clock().toUtc(),
      );
      return SellerAnalysisWorkflowResult(
        localJobId: jobId,
        serverJobId: serverJobId,
        recognition: recognition,
        photoQuality: qualityWithRecognizedRoles,
      );
    } on SellerAiGatewayException catch (error) {
      final pauseStatus = error.creditRequired
          ? WorkItemStatus.pausedCreditRequired
          : WorkItemStatus.paused;
      if (error.creditRequired || error.retryable || error.unknownOutcome) {
        await repository.pauseAnalysisJob(
          jobId: jobId,
          reason: error.code,
          checkpoint: checkpoint,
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
    } on SellerAnalysisPausedException {
      rethrow;
    } on Object catch (error) {
      await _failWithoutMasking(jobId, _localFailureCode(error));
      rethrow;
    } finally {
      await imagePreprocessor.deletePrepared(prepared);
    }
  }

  Future<void> _failWithoutMasking(String jobId, String error) async {
    try {
      await repository.failAnalysisJob(
        jobId: jobId,
        error: error,
        failedAt: _clock().toUtc(),
      );
    } on Object {
      // Preserve the original error. Database recovery will pause any remaining
      // analyzing state on the next app start.
    }
  }
}

String? _confirmedCategoryId(FieldObservation<String> observation) {
  if (!const <ObservationStatus>{
        ObservationStatus.observed,
        ObservationStatus.inferred,
      }.contains(observation.status) ||
      observation.confidence < 0.90) {
    return null;
  }
  final value = observation.value?.trim();
  return value != null && BunjangCategoryMetadataCatalog.byId.containsKey(value)
      ? value
      : null;
}

String _checkpoint({
  required String stage,
  String? sessionId,
  int? preparedCount,
  int? uploadedCount,
}) {
  return jsonEncode(<String, Object?>{
    'version': 1,
    'stage': stage,
    if (sessionId != null) 'sessionId': sessionId,
    if (preparedCount != null) 'preparedCount': preparedCount,
    if (uploadedCount != null) 'uploadedCount': uploadedCount,
  });
}

String _requiredResponseString(Map<String, Object?> value, String key) {
  final result = value[key];
  if (result is! String || result.trim().isEmpty) {
    throw FormatException('Gateway response is missing $key.');
  }
  return result.trim();
}

void _validatePhotoSet(
  GatewayRecognitionResult recognition,
  List<PreparedGatewayImage> prepared,
) {
  final expected = prepared.map((image) => image.photoId).toSet();
  final actual = recognition.evidence.photoRoles
      .map((photo) => photo.photoId)
      .toSet();
  if (expected.length != actual.length || !expected.containsAll(actual)) {
    throw const FormatException(
      'Recognition photo roles do not match the uploaded photos.',
    );
  }
}

String _localFailureCode(Object error) {
  if (error is GatewayImagePreparationException) {
    return 'image_preparation_failed';
  }
  if (error is FormatException || error is ArgumentError) {
    return 'invalid_recognition_result';
  }
  return 'local_analysis_failed';
}

bool _requiresReview({
  required PhotoQualityReport initialQuality,
  required PhotoQualityReport recognizedQuality,
  required bool highRisk,
  required bool categoryMapped,
  required bool categoryRequired,
}) {
  return !initialQuality.passed ||
      !recognizedQuality.passed ||
      highRisk ||
      (categoryRequired && !categoryMapped);
}
