import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:image_picker/image_picker.dart';

import '../catalog/bunjang_category_metadata.dart';
import '../config/shop_mode.dart';
import '../models/product_draft.dart';
import '../models/product_repository.dart';
import '../models/workflow_models.dart';
import '../pricing_bunjang/bunjang_anchor_pricing_engine.dart';
import '../pricing_v2/pricing_models.dart';
import 'gateway_image_preprocessor.dart';
import 'gateway_product_draft_builder.dart';
import 'gateway_recognition_result.dart';
import 'direct_openai_client.dart';
import 'managed_media_service.dart';
import 'seller_analysis_workflow_service.dart';
import 'seller_ai_gateway.dart';
import 'seller_market_pricing_workflow_service.dart';
import 'seller_market_pricing_service.dart';

typedef SellerAnalysisGatewayFactory =
    FutureOr<SellerAnalysisGateway> Function();

/// Unified, durable entry point used by all shop modes.
///
/// It owns local media import, stable job identity, direct OpenAI execution and
/// safe draft creation. The OpenAI key is read from the current PC credential
/// store only when an analysis starts.
class GatewayProductAnalysisService {
  GatewayProductAnalysisService({
    SellerAnalysisGatewayFactory? gatewayFactory,
    ManagedMediaService? managedMediaService,
    GatewayImagePreprocessor? imagePreprocessor,
    GatewayProductDraftBuilder? draftBuilder,
    BunjangAnchorPricingEngine? bunjangPricingEngine,
    DateTime Function()? clock,
  }) : _gatewayFactory =
           gatewayFactory ?? (() => DirectOpenAiClient.fromCredentialStore()),
       _managedMediaService =
           managedMediaService ?? const ManagedMediaService(),
       _imagePreprocessor = imagePreprocessor ?? GatewayImagePreprocessor(),
       _draftBuilder = draftBuilder ?? const GatewayProductDraftBuilder(),
       _bunjangPricingEngine =
           bunjangPricingEngine ?? const BunjangAnchorPricingEngine(),
       _clock = clock ?? DateTime.now;

  final SellerAnalysisGatewayFactory _gatewayFactory;
  final ManagedMediaService _managedMediaService;
  final GatewayImagePreprocessor _imagePreprocessor;
  final GatewayProductDraftBuilder _draftBuilder;
  final BunjangAnchorPricingEngine _bunjangPricingEngine;
  final DateTime Function() _clock;

  Future<List<ProductDraft>> analyze(
    List<XFile> images,
    int productCount, {
    required ShopMode shopMode,
    ProductRepository? repository,
    SaleProfile saleProfile = SaleProfile.general,
    bool confirmUnknownOutcomeRetry = false,
    String? targetProductId,
    bool forceReanalysis = false,
  }) async {
    if (productCount != 1) {
      throw ArgumentError.value(
        productCount,
        'productCount',
        '통합 분석은 사진 묶음 한 상품씩 실행해야 합니다.',
      );
    }
    if (images.isEmpty || images.length > 8) {
      throw ArgumentError.value(images.length, 'images', '사진은 1~8장이어야 합니다.');
    }
    final normalizedTargetProductId = targetProductId?.trim();
    if (targetProductId != null && normalizedTargetProductId!.isEmpty) {
      throw ArgumentError.value(
        targetProductId,
        'targetProductId',
        '기존 상품 ID는 비어 있을 수 없습니다.',
      );
    }
    final store = repository;
    if (store == null) {
      throw ArgumentError.notNull('repository');
    }
    final sourceFiles = images.map((image) => File(image.path)).toList();
    final fingerprint = await _sourceFingerprint(sourceFiles);
    final suffix = _analysisIdentitySuffix(
      fingerprint: fingerprint,
      shopMode: shopMode,
      targetProductId: normalizedTargetProductId,
    );
    final batchId = 'batch_$suffix';
    final workItemId = 'item_$suffix';
    final jobId = 'recognition_$suffix';
    final productId = normalizedTargetProductId ?? 'product_$suffix';
    final persistNewProduct = normalizedTargetProductId == null;
    final now = _clock().toUtc();
    if (normalizedTargetProductId != null) {
      final targets = (await store.all())
          .where((product) => product.id == normalizedTargetProductId)
          .toList(growable: false);
      if (targets.length != 1) {
        throw StateError('재분석할 기존 상품을 찾을 수 없습니다: $normalizedTargetProductId');
      }
      if (targets.single.shopMode != shopMode) {
        throw StateError('재분석 대상의 판매처 모드가 현재 선택과 다릅니다.');
      }
    }
    final gateway = await _gatewayFactory();

    final existingItem = await store.getWorkItem(workItemId);
    final existingBatch = await store.getWorkBatch(batchId);
    if (!forceReanalysis && existingItem?.productId != null) {
      final existing = (await store.all())
          .where((product) => product.id == existingItem!.productId)
          .toList(growable: false);
      if (existing.length == 1 && existing.single.shopMode == shopMode) {
        final existingProduct = existing.single;
        if (shopMode == ShopMode.bunjang &&
            existingProduct.pricingSource != PricingSource.bunjangAnchor) {
          final storedRecognition = await _loadStoredRecognition(
            store,
            workItemId: workItemId,
          );
          if (storedRecognition != null) {
            final storedCategory = storedRecognition.evidence.categoryId;
            final recoveredCategoryId =
                storedCategory.confidence >=
                    BunjangCategoryMetadataCatalog.minimumAutomaticConfidence
                ? BunjangCategoryMetadataCatalog.reconcileWithRecognizedItem(
                    categoryId: storedCategory.value ?? '',
                    itemType: storedRecognition.evidence.itemType.value,
                    categoryLabel:
                        storedRecognition.evidence.categoryLabel.value,
                  )
                : null;
            final recoveredCategory = recoveredCategoryId == null
                ? null
                : BunjangCategoryMetadataCatalog.byCategoryId(
                    recoveredCategoryId,
                  );
            if (recoveredCategory != null) {
              existingProduct
                ..categorySmall = recoveredCategory.categoryId
                ..categoryLarge = recoveredCategory.displayPath;
            }
            _applyBunjangAnchorResult(
              existingProduct,
              _bunjangPricingEngine.evaluateDraft(
                existingProduct,
                highRisk:
                    storedRecognition.evidence.authenticityConcern.value ==
                    true,
              ),
            );
            await store.save(existingProduct);
            await _finalizeSuccessfulAnalysis(
              repository: store,
              workItemId: workItemId,
              batchId: batchId,
              existingBatch: existingBatch,
              shopMode: shopMode,
              saleProfile: saleProfile,
              sourceFiles: sourceFiles,
              draft: existingProduct,
              recognition: storedRecognition,
              createdAt: now,
            );
            return <ProductDraft>[existingProduct];
          }
        }
        final marketJob = await store.getAnalysisJob('market_$suffix');
        if (shopMode != ShopMode.bunjang &&
            gateway is SellerMarketGateway &&
            (marketJob == null ||
                const <WorkItemStatus>{
                  WorkItemStatus.queued,
                  WorkItemStatus.paused,
                  WorkItemStatus.pausedCreditRequired,
                  WorkItemStatus.failed,
                  WorkItemStatus.cancelled,
                }.contains(marketJob.status))) {
          final storedRecognition = await _loadStoredRecognition(
            store,
            workItemId: workItemId,
          );
          if (storedRecognition != null) {
            try {
              await _runMarketStage(
                repository: store,
                gateway: gateway as SellerMarketGateway,
                workItemId: workItemId,
                jobId: 'market_$suffix',
                idempotencyKey: 'market:${shopMode.name}:$suffix',
                recognition: storedRecognition,
                draft: existingProduct,
                saleProfile: saleProfile,
                createdAt: now,
                confirmUnknownOutcomeRetry: confirmUnknownOutcomeRetry,
                persistDraft: true,
                forceReanalysis: false,
              );
              await _finalizeSuccessfulAnalysis(
                repository: store,
                workItemId: workItemId,
                batchId: batchId,
                existingBatch: existingBatch,
                shopMode: shopMode,
                saleProfile: saleProfile,
                sourceFiles: sourceFiles,
                draft: existingProduct,
                recognition: storedRecognition,
                createdAt: now,
              );
              return <ProductDraft>[existingProduct];
            } on SellerAnalysisPausedException catch (error) {
              await _updateBatchAfterFailure(
                store,
                workItemId: workItemId,
                batchId: batchId,
                existingBatch: existingBatch,
                shopMode: shopMode,
                saleProfile: saleProfile,
                sourceFiles: sourceFiles,
                status: error.status,
                failureCode: error.code,
                failureDiagnostic: null,
                createdAt: now,
              );
              rethrow;
            } on Object catch (error) {
              await _updateBatchAfterFailure(
                store,
                workItemId: workItemId,
                batchId: batchId,
                existingBatch: existingBatch,
                shopMode: shopMode,
                saleProfile: saleProfile,
                sourceFiles: sourceFiles,
                status: WorkItemStatus.failed,
                failureCode: _analysisFailureCode(error),
                failureDiagnostic: _analysisFailureDiagnostic(error),
                createdAt: now,
              );
              rethrow;
            }
          }
        }
        return existing;
      }
    }

    if (existingBatch == null) {
      await store.saveWorkBatch(
        WorkBatch(
          id: batchId,
          name: '상품 분석 ${now.toLocal().toIso8601String().substring(0, 16)}',
          shopMode: shopMode,
          status: WorkItemStatus.grouping,
          saleProfile: saleProfile,
          sourceDirectory: _commonSourceDirectory(sourceFiles),
          createdAt: now,
          updatedAt: now,
        ),
      );
    } else if (existingBatch.shopMode != shopMode) {
      throw StateError('같은 사진 묶음이 다른 가게 작업에 이미 연결되어 있습니다.');
    }
    if (existingItem == null) {
      await store.saveWorkItem(
        WorkItem(
          id: workItemId,
          batchId: batchId,
          position: 0,
          status: WorkItemStatus.grouping,
          currentJobId: jobId,
          metadataJson: jsonEncode(<String, Object?>{
            'sourceFingerprint': fingerprint,
            'shopMode': shopMode.name,
            if (normalizedTargetProductId != null)
              'targetProductId': normalizedTargetProductId,
          }),
          createdAt: now,
          updatedAt: now,
        ),
      );
    }

    try {
      var managedPhotos = existingItem == null
          ? <WorkItemPhoto>[]
          : await store.listWorkItemPhotos(workItemId: workItemId);
      final reusableManagedPhotos =
          managedPhotos.length == sourceFiles.length &&
          managedPhotos.every(
            (photo) =>
                photo.contentHash?.trim().isNotEmpty == true &&
                File(photo.path).existsSync(),
          ) &&
          managedMediaFingerprint(
                managedPhotos.map((photo) => photo.contentHash!),
              ) ==
              fingerprint;
      if (!reusableManagedPhotos) {
        managedPhotos = <WorkItemPhoto>[];
        for (var index = 0; index < sourceFiles.length; index++) {
          // `work_item_photos.id` is a database-wide primary key. Keep the
          // OpenAI-facing slot name (`photo-0`, `photo-1`, ...) separate from
          // this durable storage identity so different products cannot collide.
          final photoId = '${workItemId}_photo_$index';
          final copy = await _managedMediaService.importOriginal(
            source: sourceFiles[index],
            batchId: batchId,
            workItemId: workItemId,
            photoId: photoId,
          );
          managedPhotos.add(
            WorkItemPhoto(
              id: photoId,
              workItemId: workItemId,
              path: copy.path,
              originalPath: copy.originalPath,
              position: index,
              isCover: index == 0,
              contentHash: copy.sha256Hex,
              fileSize: copy.fileSize,
              createdAt: now,
            ),
          );
        }
        await store.replaceWorkItemPhotos(workItemId, managedPhotos);
      }

      var job = await store.getAnalysisJob(jobId);
      if (job == null) {
        job = AnalysisJob(
          id: jobId,
          workItemId: workItemId,
          idempotencyKey: 'recognition:${shopMode.name}:$suffix:1',
          status: WorkItemStatus.queued,
          checkpoint: 'photos_persisted',
          createdAt: now,
          updatedAt: now,
        );
        await store.saveAnalysisJob(job);
      } else if (_shouldRequeue(job.status, force: forceReanalysis)) {
        job = _requeuedJob(
          job,
          idempotencyKey:
              'recognition:${shopMode.name}:$suffix:${job.attemptCount + 1}',
          checkpoint: 'photos_persisted',
          updatedAt: _clock().toUtc(),
        );
        await store.saveAnalysisJob(job);
      }

      final workflow = SellerAnalysisWorkflowService(
        repository: store,
        gateway: gateway,
        imagePreprocessor: _imagePreprocessor,
        clock: _clock,
      );
      final result = await workflow.run(
        jobId: jobId,
        sourceImages: managedPhotos.map((photo) => File(photo.path)).toList(),
        confirmUnknownOutcomeRetry: confirmUnknownOutcomeRetry,
        requireMappedCategory: shopMode == ShopMode.bunjang,
      );
      final roles = <String, String>{
        for (final role in result.recognition.evidence.photoRoles)
          role.photoId: role.storageValue,
      };
      await store.replaceWorkItemPhotos(
        workItemId,
        managedPhotos
            .map(
              (photo) => WorkItemPhoto(
                id: photo.id,
                workItemId: photo.workItemId,
                path: photo.path,
                originalPath: photo.originalPath,
                position: photo.position,
                isCover: photo.isCover,
                role: roles['photo-${photo.position}'] ?? '',
                contentHash: photo.contentHash,
                fileSize: photo.fileSize,
                createdAt: photo.createdAt,
                updatedAt: _clock().toUtc(),
              ),
            )
            .toList(growable: false),
      );
      final draft = _draftBuilder.build(
        productId: productId,
        managedImagePaths: managedPhotos.map((photo) => photo.path).toList(),
        shopMode: shopMode,
        recognition: result.recognition,
        photoQuality: result.photoQuality,
      );
      if (shopMode == ShopMode.bunjang) {
        _applyBunjangAnchorResult(
          draft,
          _bunjangPricingEngine.evaluateDraft(
            draft,
            highRisk:
                result.recognition.evidence.authenticityConcern.value == true,
          ),
        );
      }
      if (persistNewProduct) {
        await store.save(draft);
        await store.linkWorkItemProduct(
          workItemId: workItemId,
          productId: productId,
          updatedAt: _clock().toUtc(),
        );
      }
      if (shopMode != ShopMode.bunjang && gateway is SellerMarketGateway) {
        await _runMarketStage(
          repository: store,
          gateway: gateway as SellerMarketGateway,
          workItemId: workItemId,
          jobId: 'market_$suffix',
          idempotencyKey: 'market:${shopMode.name}:$suffix',
          recognition: result.recognition,
          draft: draft,
          saleProfile: saleProfile,
          createdAt: now,
          confirmUnknownOutcomeRetry: confirmUnknownOutcomeRetry,
          persistDraft: persistNewProduct,
          forceReanalysis: forceReanalysis,
        );
      }
      if (!persistNewProduct) {
        await store.linkWorkItemProduct(
          workItemId: workItemId,
          productId: productId,
          updatedAt: _clock().toUtc(),
        );
      }
      await _finalizeSuccessfulAnalysis(
        repository: store,
        workItemId: workItemId,
        batchId: batchId,
        existingBatch: existingBatch,
        shopMode: shopMode,
        saleProfile: saleProfile,
        sourceFiles: sourceFiles,
        draft: draft,
        recognition: result.recognition,
        createdAt: now,
      );
      return <ProductDraft>[draft];
    } on SellerAnalysisPausedException catch (error) {
      await _updateBatchAfterFailure(
        store,
        workItemId: workItemId,
        batchId: batchId,
        existingBatch: existingBatch,
        shopMode: shopMode,
        saleProfile: saleProfile,
        sourceFiles: sourceFiles,
        status: error.status,
        failureCode: error.code,
        failureDiagnostic: null,
        createdAt: now,
      );
      rethrow;
    } on Object catch (error) {
      await _updateBatchAfterFailure(
        store,
        workItemId: workItemId,
        batchId: batchId,
        existingBatch: existingBatch,
        shopMode: shopMode,
        saleProfile: saleProfile,
        sourceFiles: sourceFiles,
        status: WorkItemStatus.failed,
        failureCode: _analysisFailureCode(error),
        failureDiagnostic: _analysisFailureDiagnostic(error),
        createdAt: now,
      );
      rethrow;
    }
  }

  Future<String> testConnection() async {
    final gateway = await _gatewayFactory();
    if (gateway is DirectOpenAiClient) return 'OpenAI 직접 연결 준비됨';
    return '테스트 분석 연결 준비됨';
  }

  Future<void> _runMarketStage({
    required ProductRepository repository,
    required SellerMarketGateway gateway,
    required String workItemId,
    required String jobId,
    required String idempotencyKey,
    required GatewayRecognitionResult recognition,
    required ProductDraft draft,
    required SaleProfile saleProfile,
    required DateTime createdAt,
    required bool confirmUnknownOutcomeRetry,
    required bool persistDraft,
    required bool forceReanalysis,
  }) async {
    var job = await repository.getAnalysisJob(jobId);
    if (job == null) {
      job = AnalysisJob(
        id: jobId,
        workItemId: workItemId,
        stage: 'market',
        idempotencyKey: '$idempotencyKey:1',
        status: WorkItemStatus.queued,
        checkpoint: 'recognition_completed',
        createdAt: createdAt,
        updatedAt: _clock().toUtc(),
      );
      await repository.saveAnalysisJob(job);
    } else if (_shouldRequeue(job.status, force: forceReanalysis)) {
      job = _requeuedJob(
        job,
        idempotencyKey: '$idempotencyKey:${job.attemptCount + 1}',
        checkpoint: 'recognition_completed',
        updatedAt: _clock().toUtc(),
      );
      await repository.saveAnalysisJob(job);
    }
    final recognitionRequiresReview = draft.reviewReason
        .split('\n')
        .map((line) => line.trim())
        .any(
          (line) =>
              line.isNotEmpty &&
              !line.startsWith('시세 검색') &&
              !line.contains('검증된 시세'),
        );
    final result =
        await SellerMarketPricingWorkflowService(
          repository: repository,
          gateway: gateway,
          clock: _clock,
        ).run(
          jobId: jobId,
          recognition: recognition.evidence,
          profile: saleProfile,
          productGroup: _productPriceGroup(recognition.evidence),
          confirmUnknownOutcomeRetry: confirmUnknownOutcomeRetry,
          // Category selection and any recognition issues still own the final
          // ready/review decision even when a price is fully verified.
          forceReview: recognitionRequiresReview,
        );
    _applyMarketResult(draft, result);
    if (persistDraft) await repository.save(draft);
  }

  Future<GatewayRecognitionResult?> _loadStoredRecognition(
    ProductRepository repository, {
    required String workItemId,
  }) async {
    final jobs = await repository.listAnalysisJobs(workItemId: workItemId);
    final recognitionJobs = jobs
        .where((job) => job.stage == 'recognition')
        .toList(growable: false);
    for (final job in recognitionJobs) {
      final runs = await repository.listAnalysisRuns(jobId: job.id);
      final succeeded =
          runs
              .where((run) => run.status == AnalysisRunStatus.succeeded)
              .toList(growable: false)
            ..sort((left, right) => right.attempt.compareTo(left.attempt));
      if (succeeded.isEmpty) continue;
      try {
        final decoded = jsonDecode(succeeded.first.resultJson);
        if (decoded is! Map) continue;
        return GatewayRecognitionResult.fromGatewayResponse(<String, Object?>{
          'jobId': 'restored-${job.id}',
          'result': Map<String, Object?>.from(decoded),
        });
      } on FormatException {
        continue;
      }
    }
    return null;
  }

  Future<void> _finalizeSuccessfulAnalysis({
    required ProductRepository repository,
    required String workItemId,
    required String batchId,
    required WorkBatch? existingBatch,
    required ShopMode shopMode,
    required SaleProfile saleProfile,
    required List<File> sourceFiles,
    required ProductDraft draft,
    required GatewayRecognitionResult recognition,
    required DateTime createdAt,
  }) async {
    await _saveReviewIssues(
      repository,
      workItemId: workItemId,
      reviewReason: draft.reviewReason,
    );
    final completedItem = await repository.getWorkItem(workItemId);
    if (completedItem != null) {
      final metadata = _decodeMetadata(completedItem.metadataJson)
        ..['automationDisposition'] = draft.reviewRequired
            ? 'AUTO_DEFERRED'
            : 'AUTO_RESOLVED'
        ..['completedAtUtc'] = _clock().toUtc().toIso8601String()
        ..['recognitionModel'] = recognition.model
        ..['recognitionPromptVersion'] = recognition.promptVersion
        ..remove('failureCode')
        ..remove('failureDiagnostic')
        ..remove('failedAtUtc');
      await repository.saveWorkItem(
        WorkItem(
          id: completedItem.id,
          batchId: completedItem.batchId,
          productId: completedItem.productId,
          position: completedItem.position,
          status: draft.reviewRequired
              ? WorkItemStatus.needsReview
              : WorkItemStatus.ready,
          lastError: '',
          currentJobId: completedItem.currentJobId,
          pauseReason: '',
          metadataJson: jsonEncode(metadata),
          createdAt: completedItem.createdAt,
          updatedAt: _clock().toUtc(),
        ),
      );
    }
    await repository.saveWorkBatch(
      WorkBatch(
        id: batchId,
        name: existingBatch?.name ?? '상품 분석',
        shopMode: shopMode,
        status: draft.reviewRequired
            ? WorkItemStatus.needsReview
            : WorkItemStatus.ready,
        saleProfile: existingBatch?.saleProfile ?? saleProfile,
        sourceDirectory:
            existingBatch?.sourceDirectory ??
            _commonSourceDirectory(sourceFiles),
        createdAt: existingBatch?.createdAt ?? createdAt,
        updatedAt: _clock().toUtc(),
      ),
    );
  }

  Future<void> _saveReviewIssues(
    ProductRepository repository, {
    required String workItemId,
    required String reviewReason,
  }) async {
    final resolvedAt = _clock().toUtc();
    final allIssues = await repository.listReviewIssues(workItemId: workItemId);
    final previous = allIssues
        .where((issue) => issue.status == WorkflowReviewIssueStatus.open)
        .toList(growable: false);
    for (final issue in previous) {
      await repository.saveReviewIssue(
        ReviewIssueRecord(
          id: issue.id,
          workItemId: issue.workItemId,
          fieldName: issue.fieldName,
          severity: issue.severity,
          status: WorkflowReviewIssueStatus.resolved,
          code: issue.code,
          message: issue.message,
          evidencePhotoIdsJson: issue.evidencePhotoIdsJson,
          createdAt: issue.createdAt,
          resolvedAt: resolvedAt,
          resolution: 'superseded_by_reanalysis',
        ),
      );
    }
    final reasons = reviewReason
        .split('\n')
        .map((value) => value.trim())
        .where((value) => value.isNotEmpty)
        .toList(growable: false);
    final existingIds = allIssues.map((issue) => issue.id).toSet();
    var nextSequence = allIssues.length;
    for (var index = 0; index < reasons.length; index++) {
      var issueId = 'issue_${workItemId}_${nextSequence++}';
      while (existingIds.contains(issueId)) {
        issueId = 'issue_${workItemId}_${nextSequence++}';
      }
      existingIds.add(issueId);
      await repository.saveReviewIssue(
        ReviewIssueRecord(
          id: issueId,
          workItemId: workItemId,
          fieldName: _reviewField(reasons[index]),
          severity: WorkflowReviewIssueSeverity.blocking,
          status: WorkflowReviewIssueStatus.open,
          code: _reviewCode(reasons[index]),
          message: reasons[index],
          resolvedAt: null,
          resolution: '',
          createdAt: _clock().toUtc(),
        ),
      );
    }
  }

  Future<void> _updateBatchAfterFailure(
    ProductRepository repository, {
    required String workItemId,
    required String batchId,
    required WorkBatch? existingBatch,
    required ShopMode shopMode,
    required SaleProfile saleProfile,
    required List<File> sourceFiles,
    required WorkItemStatus status,
    required String failureCode,
    required String? failureDiagnostic,
    required DateTime createdAt,
  }) async {
    final item = await repository.getWorkItem(workItemId);
    if (item != null) {
      final retrying =
          status == WorkItemStatus.paused ||
          status == WorkItemStatus.pausedCreditRequired;
      final metadata = _decodeMetadata(item.metadataJson)
        ..['automationDisposition'] = retrying
            ? AutomationDisposition.autoRetry.storageCode
            : AutomationDisposition.failedPermanent.storageCode
        ..['failureCode'] = failureCode
        ..remove('failureDiagnostic')
        ..['failedAtUtc'] = _clock().toUtc().toIso8601String();
      if (failureDiagnostic != null) {
        metadata['failureDiagnostic'] = failureDiagnostic;
      }
      await repository.saveWorkItem(
        WorkItem(
          id: item.id,
          batchId: item.batchId,
          productId: item.productId,
          position: item.position,
          status: status,
          lastError: failureCode,
          currentJobId: item.currentJobId,
          pauseReason: item.pauseReason,
          metadataJson: jsonEncode(metadata),
          createdAt: item.createdAt,
          updatedAt: _clock().toUtc(),
        ),
      );
    }
    await repository.saveWorkBatch(
      WorkBatch(
        id: batchId,
        name: existingBatch?.name ?? '상품 분석',
        shopMode: shopMode,
        saleProfile: existingBatch?.saleProfile ?? saleProfile,
        status: status,
        sourceDirectory:
            existingBatch?.sourceDirectory ??
            _commonSourceDirectory(sourceFiles),
        createdAt: existingBatch?.createdAt ?? createdAt,
        updatedAt: _clock().toUtc(),
      ),
    );
  }
}

Map<String, Object?> _decodeMetadata(String value) {
  try {
    final decoded = jsonDecode(value);
    if (decoded is Map) return Map<String, Object?>.from(decoded);
  } on FormatException {
    // Replace malformed legacy metadata with a valid automation record.
  }
  return <String, Object?>{};
}

ProductPriceGroup _productPriceGroup(GatewayRecognitionEvidence evidence) {
  final value = <String>[
    evidence.itemType.value ?? '',
    evidence.categoryLabel.value ?? '',
  ].join(' ').toLowerCase();
  if (RegExp(r'코트|재킷|자켓|점퍼|패딩|아우터|블레이저').hasMatch(value)) {
    return ProductPriceGroup.outerwear;
  }
  if (RegExp(r'바지|팬츠|스커트|치마|데님|청바지|쇼츠|반바지').hasMatch(value)) {
    return ProductPriceGroup.bottom;
  }
  return ProductPriceGroup.top;
}

void _applyMarketResult(ProductDraft draft, SellerMarketPricingResult result) {
  final recommendation = result.decision.recommendation;
  final selectedTier = result.decision.evidence.selectedTier;
  final reviewLines = draft.reviewReason
      .split('\n')
      .map((line) => line.trim())
      .where(
        (line) =>
            line.isNotEmpty &&
            !line.contains('검증된 시세') &&
            !line.startsWith('시세 검색'),
      )
      .toList();
  final used = result.decision.evidence.usedObservations;
  final sourceCount = used
      .map((observation) => observation.source)
      .toSet()
      .length;
  final evidenceGrade = switch (selectedTier) {
    EvidenceTier.exact => 'A',
    EvidenceTier.similar => 'B',
    EvidenceTier.category => 'C',
    null => '부족',
  };

  if (recommendation != null) {
    draft
      ..marketLow = recommendation.clearanceKrw
      ..marketTypical = recommendation.generalKrw
      ..marketHigh = recommendation.generalKrw
      ..marketConfidence = switch (selectedTier) {
        EvidenceTier.exact => 95,
        EvidenceTier.similar => 85,
        EvidenceTier.category => 70,
        null => 0,
      }
      ..pricingSource = PricingSource.marketV2
      ..manualApproved = false
      ..marketEvidence =
          '근거 신뢰 $evidenceGrade · '
          '검증 출처 ${result.quotes.verifiedSources.length}개 · '
          '채택 매물 ${used.length}개/$sourceCount개 마켓 · '
          '${selectedTier?.name ?? 'none'} 일치';
  }

  final automaticPrice = result.approvedAutomaticPriceKrw;
  if (automaticPrice != null) {
    draft.price = automaticPrice;
  } else {
    draft.price = 0;
    if (recommendation == null) draft.pricingSource = PricingSource.unknown;
    final reason = result.highRisk
        ? '고위험 브랜드는 검증된 시세가 있어도 가격을 직접 승인해 주세요.'
        : '시세 검색 근거가 부족하여 가격을 직접 승인해 주세요.';
    reviewLines.add(reason);
    if (recommendation == null) {
      draft.marketEvidence =
          '검색 실패 (검증된 근거 부족: '
          '${result.decision.reasons.map((value) => value.name).join(', ')})';
    }
  }
  draft
    ..reviewReason = reviewLines.toSet().join('\n')
    ..reviewRequired = draft.reviewReason.isNotEmpty;
}

void _applyBunjangAnchorResult(
  ProductDraft draft,
  BunjangAnchorPriceDecision decision,
) {
  final reviewLines = draft.reviewReason
      .split('\n')
      .map((line) => line.trim())
      .where(
        (line) =>
            line.isNotEmpty &&
            !line.startsWith('시세 검색') &&
            !line.contains('검증된 시세') &&
            !line.contains('번장 기준 가격'),
      )
      .toList();
  final band = decision.band;
  final recommendedPrice = decision.recommendedPriceKrw;

  if (decision.isRecommended && band != null && recommendedPrice != null) {
    final brandPolicy = decision.brandPolicy;
    draft
      ..price = recommendedPrice
      ..marketLow = band.lowKrw
      ..marketTypical = recommendedPrice
      ..marketHigh = band.highKrw
      ..marketConfidence = brandPolicy == null ? 85 : 95
      ..marketEvidence =
          '번장 단일 기준 ${BunjangAnchorPricingEngine.policyVersion} · '
          '${decision.group!.name} ${band.lowKrw}-${band.highKrw}원 · '
          '상태 ${decision.conditionScore}점 x${decision.conditionFactor!.toStringAsFixed(2)} · '
          '브랜드 x${decision.brandFactor.toStringAsFixed(2)}'
          '${brandPolicy == null ? '' : ' (${brandPolicy.canonicalBrand}, 집계 ${brandPolicy.sampleCount}건)'}'
      ..seasonDiscountPercent = 0
      ..pricingSource = PricingSource.bunjangAnchor
      ..manualApproved = false;
  } else {
    final reason = switch (decision.deferralReason) {
      BunjangAnchorDeferralReason.highRisk =>
        'AUTO_DEFERRED: 실제 정품 우려가 확인되어 번장 기준 가격을 자동 편성하지 않습니다.',
      BunjangAnchorDeferralReason.unconfirmedCategory =>
        'AUTO_DEFERRED: 확정된 번장 세부 카테고리가 없어 기준 가격을 편성하지 못했습니다.',
      BunjangAnchorDeferralReason.unsupportedCondition =>
        'AUTO_DEFERRED: 상품 상태를 확인할 수 없어 번장 기준 가격을 편성하지 못했습니다.',
      null => 'AUTO_DEFERRED: 번장 기준 가격을 편성하지 못했습니다.',
    };
    reviewLines.add(reason);
    draft
      ..price = 0
      ..marketLow = band?.lowKrw ?? 0
      ..marketTypical = 0
      ..marketHigh = band?.highKrw ?? 0
      ..marketConfidence = 0
      ..marketEvidence =
          '번장 기준 가격 보류 (${decision.deferralReason?.name ?? 'unknown'})'
      ..seasonDiscountPercent = 0
      ..pricingSource = PricingSource.unknown
      ..manualApproved = false;
  }
  draft
    ..reviewReason = reviewLines.toSet().join('\n')
    ..reviewRequired = reviewLines.isNotEmpty;
}

Future<String> _sourceFingerprint(List<File> files) async {
  final hashes = <String>[];
  for (final file in files) {
    if (!await file.exists()) {
      throw FileSystemException('사진 파일을 찾을 수 없습니다.', file.path);
    }
    hashes.add((await sha256.bind(file.openRead()).first).toString());
  }
  return managedMediaFingerprint(hashes);
}

String? _commonSourceDirectory(List<File> files) {
  if (files.isEmpty) return null;
  final parent = files.first.parent.absolute.path;
  return files.every((file) => file.parent.absolute.path == parent)
      ? parent
      : null;
}

String _reviewField(String reason) {
  if (reason.contains('카테고리')) return 'category';
  if (reason.contains('브랜드') || reason.contains('정품')) return 'brand';
  if (reason.contains('사이즈')) return 'recommended_size';
  if (reason.contains('사진')) return 'photos';
  if (reason.contains('시세') || reason.contains('가격')) return 'price';
  return 'product';
}

String _reviewCode(String reason) {
  if (reason.contains('카테고리')) return 'category_unmapped';
  if (reason.contains('브랜드') || reason.contains('정품')) {
    return 'brand_review_required';
  }
  if (reason.contains('사이즈')) return 'size_review_required';
  if (reason.contains('사진')) return 'photo_quality';
  if (reason.contains('시세') || reason.contains('가격')) {
    return 'price_review_required';
  }
  return 'manual_review_required';
}

String _analysisFailureCode(Object error) {
  if (error is SellerAiGatewayException) return error.code;
  if (error is ManagedMediaException || error is FileSystemException) {
    return 'local_media_import_failed';
  }
  final message = error.toString();
  if (message.contains('UNIQUE constraint failed: work_item_photos.id')) {
    return 'photo_record_conflict';
  }
  if (error is ArgumentError ||
      error is StateError ||
      error is FormatException) {
    return 'local_workflow_contract_failed';
  }
  return 'local_analysis_failed';
}

String? _analysisFailureDiagnostic(Object error) {
  if (error is! SellerAiGatewayException) return null;
  final cause = error.cause;
  if (cause is! String) return null;
  final diagnostic = cause.trim();
  if (diagnostic.isEmpty) return null;
  return diagnostic.length <= 500 ? diagnostic : diagnostic.substring(0, 500);
}

String _analysisIdentitySuffix({
  required String fingerprint,
  required ShopMode shopMode,
  required String? targetProductId,
}) {
  final identity = <String>[
    shopMode.name,
    targetProductId ?? 'new-product',
    fingerprint,
  ].join('\n');
  return sha256.convert(utf8.encode(identity)).toString().substring(0, 32);
}

bool _shouldRequeue(WorkItemStatus status, {bool force = false}) {
  if (status == WorkItemStatus.failed || status == WorkItemStatus.cancelled) {
    return true;
  }
  return force &&
      const <WorkItemStatus>{
        WorkItemStatus.needsReview,
        WorkItemStatus.ready,
        WorkItemStatus.exported,
      }.contains(status);
}

AnalysisJob _requeuedJob(
  AnalysisJob job, {
  required String idempotencyKey,
  required String checkpoint,
  required DateTime updatedAt,
}) {
  return AnalysisJob(
    id: job.id,
    workItemId: job.workItemId,
    status: WorkItemStatus.queued,
    attemptCount: job.attemptCount,
    checkpoint: checkpoint,
    idempotencyKey: idempotencyKey,
    stage: job.stage,
    createdAt: job.createdAt,
    startedAt: job.startedAt,
    updatedAt: updatedAt,
  );
}
