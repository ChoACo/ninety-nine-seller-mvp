import '../config/shop_mode.dart';

/// Durable workflow states shared by batches, items, analysis jobs, and
/// export runs.
///
/// Values are stored by [Enum.name]. Renaming a value therefore requires a
/// numbered database migration.
enum WorkItemStatus {
  draft,
  grouping,
  queued,
  analyzing,
  paused,
  pausedCreditRequired,
  needsReview,
  ready,
  exporting,
  exported,
  failed,
  cancelled,
}

enum SaleProfile { general, fast, clearance }

enum AutomationDisposition {
  autoResolved('AUTO_RESOLVED'),
  autoRetry('AUTO_RETRY'),
  autoDeferred('AUTO_DEFERRED'),
  failedPermanent('FAILED_PERMANENT');

  const AutomationDisposition(this.storageCode);

  final String storageCode;
}

SaleProfile saleProfileFromStorage(Object? value) {
  final stored = value?.toString().trim();
  return SaleProfile.values.firstWhere(
    (profile) => profile.name == stored,
    orElse: () => SaleProfile.general,
  );
}

WorkItemStatus workItemStatusFromStorage(Object? value) {
  final stored = value?.toString().trim();
  return WorkItemStatus.values.firstWhere(
    (status) => status.name == stored,
    orElse: () => WorkItemStatus.failed,
  );
}

class WorkBatch {
  const WorkBatch({
    required this.id,
    required this.name,
    required this.shopMode,
    required this.status,
    required this.createdAt,
    required this.updatedAt,
    this.saleProfile = SaleProfile.general,
    this.sourceDirectory,
    this.completedAt,
  });

  final String id;
  final String name;
  final ShopMode shopMode;
  final WorkItemStatus status;
  final SaleProfile saleProfile;
  final String? sourceDirectory;
  final DateTime createdAt;
  final DateTime updatedAt;
  final DateTime? completedAt;

  Map<String, Object?> toDatabaseRow() => {
    'id': id,
    'name': name,
    'shop_mode': shopMode.name,
    'sale_profile': saleProfile.name,
    'status': status.name,
    'source_directory': _nullableText(sourceDirectory),
    'created_at': createdAt.toUtc().toIso8601String(),
    'updated_at': updatedAt.toUtc().toIso8601String(),
    'completed_at': completedAt?.toUtc().toIso8601String(),
  };

  factory WorkBatch.fromDatabaseRow(Map<String, Object?> row) {
    return WorkBatch(
      id: _requiredText(row, 'id'),
      name: _requiredText(row, 'name'),
      shopMode: _shopModeFromStorage(row['shop_mode']),
      saleProfile: saleProfileFromStorage(row['sale_profile']),
      status: workItemStatusFromStorage(row['status']),
      sourceDirectory: _nullableText(row['source_directory']?.toString()),
      createdAt: _dateTimeFromStorage(row['created_at']),
      updatedAt: _dateTimeFromStorage(row['updated_at']),
      completedAt: _nullableDateTimeFromStorage(row['completed_at']),
    );
  }
}

class WorkItem {
  const WorkItem({
    required this.id,
    required this.batchId,
    required this.position,
    required this.status,
    required this.createdAt,
    required this.updatedAt,
    this.productId,
    this.lastError = '',
    this.currentJobId,
    this.pauseReason = '',
    this.metadataJson = '{}',
  });

  final String id;
  final String batchId;
  final String? productId;
  final int position;
  final WorkItemStatus status;
  final String lastError;
  final String? currentJobId;
  final String pauseReason;
  final String metadataJson;
  final DateTime createdAt;
  final DateTime updatedAt;

  Map<String, Object?> toDatabaseRow() => {
    'id': id,
    'batch_id': batchId,
    'product_id': _nullableText(productId),
    'position': position,
    'status': status.name,
    'last_error': lastError,
    'current_job_id': _nullableText(currentJobId),
    'pause_reason': pauseReason,
    'metadata_json': metadataJson,
    'created_at': createdAt.toUtc().toIso8601String(),
    'updated_at': updatedAt.toUtc().toIso8601String(),
  };

  factory WorkItem.fromDatabaseRow(Map<String, Object?> row) {
    return WorkItem(
      id: _requiredText(row, 'id'),
      batchId: _requiredText(row, 'batch_id'),
      productId: _nullableText(row['product_id']?.toString()),
      position: _intFromStorage(row['position']),
      status: workItemStatusFromStorage(row['status']),
      lastError: row['last_error']?.toString() ?? '',
      currentJobId: _nullableText(row['current_job_id']?.toString()),
      pauseReason: row['pause_reason']?.toString() ?? '',
      metadataJson: row['metadata_json']?.toString() ?? '{}',
      createdAt: _dateTimeFromStorage(row['created_at']),
      updatedAt: _dateTimeFromStorage(row['updated_at']),
    );
  }
}

class WorkItemPhoto {
  const WorkItemPhoto({
    required this.id,
    required this.workItemId,
    required this.path,
    required this.position,
    required this.isCover,
    required this.createdAt,
    this.role = '',
    this.contentHash,
    this.originalPath,
    this.fileSize,
    this.updatedAt,
  });

  final String id;
  final String workItemId;
  final String path;
  final int position;
  final bool isCover;
  final String role;
  final String? contentHash;
  final String? originalPath;
  final int? fileSize;
  final DateTime createdAt;
  final DateTime? updatedAt;

  Map<String, Object?> toDatabaseRow() => {
    'id': id,
    'work_item_id': workItemId,
    'path': path,
    'position': position,
    'is_cover': isCover ? 1 : 0,
    'role': role,
    'content_hash': _nullableText(contentHash),
    'original_path': _nullableText(originalPath),
    'file_size': fileSize,
    'created_at': createdAt.toUtc().toIso8601String(),
    'updated_at': (updatedAt ?? createdAt).toUtc().toIso8601String(),
  };

  factory WorkItemPhoto.fromDatabaseRow(Map<String, Object?> row) {
    return WorkItemPhoto(
      id: _requiredText(row, 'id'),
      workItemId: _requiredText(row, 'work_item_id'),
      path: _requiredText(row, 'path'),
      position: _intFromStorage(row['position']),
      isCover: _intFromStorage(row['is_cover']) == 1,
      role: row['role']?.toString() ?? '',
      contentHash: _nullableText(row['content_hash']?.toString()),
      originalPath: _nullableText(row['original_path']?.toString()),
      fileSize: row['file_size'] == null
          ? null
          : _intFromStorage(row['file_size']),
      createdAt: _dateTimeFromStorage(row['created_at']),
      updatedAt: _nullableDateTimeFromStorage(row['updated_at']),
    );
  }
}

class AnalysisJob {
  const AnalysisJob({
    required this.id,
    required this.workItemId,
    required this.status,
    required this.createdAt,
    required this.updatedAt,
    this.attemptCount = 0,
    this.checkpoint = '',
    this.lastError = '',
    this.idempotencyKey = '',
    this.stage = 'recognition',
    this.startedAt,
    this.completedAt,
  });

  final String id;
  final String workItemId;
  final WorkItemStatus status;
  final int attemptCount;
  final String checkpoint;
  final String lastError;
  final String idempotencyKey;
  final String stage;
  final DateTime createdAt;
  final DateTime updatedAt;
  final DateTime? startedAt;
  final DateTime? completedAt;

  Map<String, Object?> toDatabaseRow() => {
    'id': id,
    'work_item_id': workItemId,
    'status': status.name,
    'attempt_count': attemptCount,
    'checkpoint': checkpoint,
    'last_error': lastError,
    'idempotency_key': idempotencyKey,
    'stage': stage,
    'created_at': createdAt.toUtc().toIso8601String(),
    'updated_at': updatedAt.toUtc().toIso8601String(),
    'started_at': startedAt?.toUtc().toIso8601String(),
    'completed_at': completedAt?.toUtc().toIso8601String(),
  };

  factory AnalysisJob.fromDatabaseRow(Map<String, Object?> row) {
    return AnalysisJob(
      id: _requiredText(row, 'id'),
      workItemId: _requiredText(row, 'work_item_id'),
      status: workItemStatusFromStorage(row['status']),
      attemptCount: _intFromStorage(row['attempt_count']),
      checkpoint: row['checkpoint']?.toString() ?? '',
      lastError: row['last_error']?.toString() ?? '',
      idempotencyKey: row['idempotency_key']?.toString() ?? '',
      stage: row['stage']?.toString() ?? 'recognition',
      createdAt: _dateTimeFromStorage(row['created_at']),
      updatedAt: _dateTimeFromStorage(row['updated_at']),
      startedAt: _nullableDateTimeFromStorage(row['started_at']),
      completedAt: _nullableDateTimeFromStorage(row['completed_at']),
    );
  }
}

class ExportRun {
  const ExportRun({
    required this.id,
    required this.status,
    required this.createdAt,
    required this.updatedAt,
    this.batchId,
    this.outputPath = '',
    this.itemCount = 0,
    this.validationReport = '',
    this.itemIdsJson = '[]',
    this.snapshotJson = '{}',
    this.completedAt,
    this.lastError = '',
  });

  final String id;
  final String? batchId;
  final WorkItemStatus status;
  final String outputPath;
  final int itemCount;
  final String validationReport;
  final String itemIdsJson;
  final String snapshotJson;
  final DateTime? completedAt;
  final String lastError;
  final DateTime createdAt;
  final DateTime updatedAt;

  Map<String, Object?> toDatabaseRow() => {
    'id': id,
    'batch_id': _nullableText(batchId),
    'status': status.name,
    'output_path': outputPath,
    'item_count': itemCount,
    'validation_report': validationReport,
    'item_ids_json': itemIdsJson,
    'snapshot_json': snapshotJson,
    'completed_at': completedAt?.toUtc().toIso8601String(),
    'last_error': lastError,
    'created_at': createdAt.toUtc().toIso8601String(),
    'updated_at': updatedAt.toUtc().toIso8601String(),
  };

  factory ExportRun.fromDatabaseRow(Map<String, Object?> row) {
    return ExportRun(
      id: _requiredText(row, 'id'),
      batchId: _nullableText(row['batch_id']?.toString()),
      status: workItemStatusFromStorage(row['status']),
      outputPath: row['output_path']?.toString() ?? '',
      itemCount: _intFromStorage(row['item_count']),
      validationReport: row['validation_report']?.toString() ?? '',
      itemIdsJson: row['item_ids_json']?.toString() ?? '[]',
      snapshotJson: row['snapshot_json']?.toString() ?? '{}',
      completedAt: _nullableDateTimeFromStorage(row['completed_at']),
      lastError: row['last_error']?.toString() ?? '',
      createdAt: _dateTimeFromStorage(row['created_at']),
      updatedAt: _dateTimeFromStorage(row['updated_at']),
    );
  }
}

enum AnalysisRunStatus { running, succeeded, failed, interrupted, cancelled }

class AnalysisRun {
  const AnalysisRun({
    required this.id,
    required this.analysisJobId,
    required this.attempt,
    required this.status,
    required this.startedAt,
    this.finishedAt,
    this.model = '',
    this.promptVersion = '',
    this.schemaVersion = '',
    this.catalogVersion = '',
    this.requestJson = '{}',
    this.resultJson = '{}',
    this.lastError = '',
  });

  final String id;
  final String analysisJobId;
  final int attempt;
  final AnalysisRunStatus status;
  final DateTime startedAt;
  final DateTime? finishedAt;
  final String model;
  final String promptVersion;
  final String schemaVersion;
  final String catalogVersion;
  final String requestJson;
  final String resultJson;
  final String lastError;

  Map<String, Object?> toDatabaseRow() => {
    'id': id,
    'analysis_job_id': analysisJobId,
    'attempt': attempt,
    'status': status.name,
    'model': model,
    'prompt_version': promptVersion,
    'schema_version': schemaVersion,
    'catalog_version': catalogVersion,
    'request_json': requestJson,
    'result_json': resultJson,
    'started_at': startedAt.toUtc().toIso8601String(),
    'finished_at': finishedAt?.toUtc().toIso8601String(),
    'last_error': lastError,
  };

  factory AnalysisRun.fromDatabaseRow(Map<String, Object?> row) => AnalysisRun(
    id: _requiredText(row, 'id'),
    analysisJobId: _requiredText(row, 'analysis_job_id'),
    attempt: _intFromStorage(row['attempt']),
    status: _enumFromStorage(
      AnalysisRunStatus.values,
      row['status'],
      AnalysisRunStatus.failed,
    ),
    model: row['model']?.toString() ?? '',
    promptVersion: row['prompt_version']?.toString() ?? '',
    schemaVersion: row['schema_version']?.toString() ?? '',
    catalogVersion: row['catalog_version']?.toString() ?? '',
    requestJson: row['request_json']?.toString() ?? '{}',
    resultJson: row['result_json']?.toString() ?? '{}',
    startedAt: _dateTimeFromStorage(row['started_at']),
    finishedAt: _nullableDateTimeFromStorage(row['finished_at']),
    lastError: row['last_error']?.toString() ?? '',
  );
}

/// Immutable recognition evidence captured for one analysis run.
class RecognitionResultRecord {
  const RecognitionResultRecord({
    required this.id,
    required this.workItemId,
    required this.analysisRunId,
    required this.model,
    required this.promptVersion,
    required this.serverConfigVersion,
    required this.schemaVersion,
    required this.evidenceJson,
    required this.createdAt,
  });

  final String id;
  final String workItemId;
  final String analysisRunId;
  final String model;
  final String promptVersion;
  final String serverConfigVersion;
  final int schemaVersion;
  final String evidenceJson;
  final DateTime createdAt;

  Map<String, Object?> toDatabaseRow() => {
    'id': id,
    'work_item_id': workItemId,
    'analysis_run_id': analysisRunId,
    'model': model,
    'prompt_version': promptVersion,
    'server_config_version': serverConfigVersion,
    'schema_version': schemaVersion,
    'evidence_json': evidenceJson,
    'created_at': createdAt.toUtc().toIso8601String(),
  };

  factory RecognitionResultRecord.fromDatabaseRow(Map<String, Object?> row) =>
      RecognitionResultRecord(
        id: _requiredText(row, 'id'),
        workItemId: _requiredText(row, 'work_item_id'),
        analysisRunId: _requiredText(row, 'analysis_run_id'),
        model: _requiredText(row, 'model'),
        promptVersion: _requiredText(row, 'prompt_version'),
        serverConfigVersion: _requiredText(row, 'server_config_version'),
        schemaVersion: _intFromStorage(row['schema_version']),
        evidenceJson: _requiredText(row, 'evidence_json'),
        createdAt: _dateTimeFromStorage(row['created_at']),
      );
}

/// One explicit category decision. Initial AI observations remain unmapped
/// until an exact template leaf ID is selected or validated.
class CategoryDecisionRecord {
  const CategoryDecisionRecord({
    required this.id,
    required this.workItemId,
    required this.recognitionResultId,
    required this.catalogVersion,
    required this.query,
    required this.status,
    required this.candidatesJson,
    required this.reason,
    required this.decidedBy,
    required this.createdAt,
    this.categoryId,
    this.confidence = 0,
    this.runnerUpConfidence = 0,
  });

  final String id;
  final String workItemId;
  final String recognitionResultId;
  final String catalogVersion;
  final String query;
  final String? categoryId;
  final String status;
  final double confidence;
  final double runnerUpConfidence;
  final String candidatesJson;
  final String reason;
  final String decidedBy;
  final DateTime createdAt;

  Map<String, Object?> toDatabaseRow() => {
    'id': id,
    'work_item_id': workItemId,
    'recognition_result_id': recognitionResultId,
    'catalog_version': catalogVersion,
    'query_text': query,
    'category_id': _nullableText(categoryId),
    'status': status,
    'confidence': confidence,
    'runner_up_confidence': runnerUpConfidence,
    'candidates_json': candidatesJson,
    'reason': reason,
    'decided_by': decidedBy,
    'created_at': createdAt.toUtc().toIso8601String(),
  };

  factory CategoryDecisionRecord.fromDatabaseRow(Map<String, Object?> row) =>
      CategoryDecisionRecord(
        id: _requiredText(row, 'id'),
        workItemId: _requiredText(row, 'work_item_id'),
        recognitionResultId: _requiredText(row, 'recognition_result_id'),
        catalogVersion: _requiredText(row, 'catalog_version'),
        query: row['query_text']?.toString() ?? '',
        categoryId: _nullableText(row['category_id']?.toString()),
        status: _requiredText(row, 'status'),
        confidence: _doubleFromStorage(row['confidence']),
        runnerUpConfidence: _doubleFromStorage(row['runner_up_confidence']),
        candidatesJson: row['candidates_json']?.toString() ?? '[]',
        reason: row['reason']?.toString() ?? '',
        decidedBy: _requiredText(row, 'decided_by'),
        createdAt: _dateTimeFromStorage(row['created_at']),
      );
}

/// Persisted market listing with its deterministic include/exclude decision.
class MarketObservationRecord {
  const MarketObservationRecord({
    required this.id,
    required this.workItemId,
    required this.analysisRunId,
    required this.observationId,
    required this.marketplace,
    required this.url,
    required this.title,
    required this.priceKrw,
    required this.listingStatus,
    required this.matchTier,
    required this.observedAt,
    required this.citationVerified,
    required this.decisionStatus,
    required this.reason,
    required this.createdAt,
    this.shippingKrw,
    this.postedAt,
    this.brand,
    this.modelNumber,
    this.itemType,
    this.canonicalUrl,
    this.weight,
  });

  final String id;
  final String workItemId;
  final String analysisRunId;
  final String observationId;
  final String marketplace;
  final String url;
  final String title;
  final int priceKrw;
  final int? shippingKrw;
  final String listingStatus;
  final DateTime? postedAt;
  final DateTime observedAt;
  final String? brand;
  final String? modelNumber;
  final String? itemType;
  final String matchTier;
  final bool citationVerified;
  final String decisionStatus;
  final String? canonicalUrl;
  final double? weight;
  final String reason;
  final DateTime createdAt;

  Map<String, Object?> toDatabaseRow() => {
    'id': id,
    'work_item_id': workItemId,
    'analysis_run_id': analysisRunId,
    'observation_id': observationId,
    'marketplace': marketplace,
    'url': url,
    'title': title,
    'price_krw': priceKrw,
    'shipping_krw': shippingKrw,
    'listing_status': listingStatus,
    'posted_at': postedAt?.toUtc().toIso8601String(),
    'observed_at': observedAt.toUtc().toIso8601String(),
    'brand': _nullableText(brand),
    'model_number': _nullableText(modelNumber),
    'item_type': _nullableText(itemType),
    'match_tier': matchTier,
    'citation_verified': citationVerified ? 1 : 0,
    'decision_status': decisionStatus,
    'canonical_url': _nullableText(canonicalUrl),
    'weight': weight,
    'reason': reason,
    'created_at': createdAt.toUtc().toIso8601String(),
  };

  factory MarketObservationRecord.fromDatabaseRow(Map<String, Object?> row) =>
      MarketObservationRecord(
        id: _requiredText(row, 'id'),
        workItemId: _requiredText(row, 'work_item_id'),
        analysisRunId: _requiredText(row, 'analysis_run_id'),
        observationId: _requiredText(row, 'observation_id'),
        marketplace: _requiredText(row, 'marketplace'),
        url: _requiredText(row, 'url'),
        title: _requiredText(row, 'title'),
        priceKrw: _intFromStorage(row['price_krw']),
        shippingKrw: row['shipping_krw'] == null
            ? null
            : _intFromStorage(row['shipping_krw']),
        listingStatus: _requiredText(row, 'listing_status'),
        postedAt: _nullableDateTimeFromStorage(row['posted_at']),
        observedAt: _dateTimeFromStorage(row['observed_at']),
        brand: _nullableText(row['brand']?.toString()),
        modelNumber: _nullableText(row['model_number']?.toString()),
        itemType: _nullableText(row['item_type']?.toString()),
        matchTier: _requiredText(row, 'match_tier'),
        citationVerified: _intFromStorage(row['citation_verified']) == 1,
        decisionStatus: _requiredText(row, 'decision_status'),
        canonicalUrl: _nullableText(row['canonical_url']?.toString()),
        weight: row['weight'] == null
            ? null
            : _doubleFromStorage(row['weight']),
        reason: row['reason']?.toString() ?? '',
        createdAt: _dateTimeFromStorage(row['created_at']),
      );
}

class PriceRecommendationRecord {
  const PriceRecommendationRecord({
    required this.id,
    required this.workItemId,
    required this.analysisRunId,
    required this.profile,
    required this.status,
    required this.evidenceJson,
    required this.createdAt,
    this.selectedTier,
    this.generalKrw,
    this.fastKrw,
    this.clearanceKrw,
  });

  final String id;
  final String workItemId;
  final String analysisRunId;
  final String profile;
  final String status;
  final String? selectedTier;
  final int? generalKrw;
  final int? fastKrw;
  final int? clearanceKrw;
  final String evidenceJson;
  final DateTime createdAt;

  Map<String, Object?> toDatabaseRow() => {
    'id': id,
    'work_item_id': workItemId,
    'analysis_run_id': analysisRunId,
    'profile': profile,
    'status': status,
    'selected_tier': _nullableText(selectedTier),
    'general_krw': generalKrw,
    'fast_krw': fastKrw,
    'clearance_krw': clearanceKrw,
    'evidence_json': evidenceJson,
    'created_at': createdAt.toUtc().toIso8601String(),
  };

  factory PriceRecommendationRecord.fromDatabaseRow(Map<String, Object?> row) =>
      PriceRecommendationRecord(
        id: _requiredText(row, 'id'),
        workItemId: _requiredText(row, 'work_item_id'),
        analysisRunId: _requiredText(row, 'analysis_run_id'),
        profile: _requiredText(row, 'profile'),
        status: _requiredText(row, 'status'),
        selectedTier: _nullableText(row['selected_tier']?.toString()),
        generalKrw: row['general_krw'] == null
            ? null
            : _intFromStorage(row['general_krw']),
        fastKrw: row['fast_krw'] == null
            ? null
            : _intFromStorage(row['fast_krw']),
        clearanceKrw: row['clearance_krw'] == null
            ? null
            : _intFromStorage(row['clearance_krw']),
        evidenceJson: _requiredText(row, 'evidence_json'),
        createdAt: _dateTimeFromStorage(row['created_at']),
      );
}

class PriceOutcomeRecord {
  const PriceOutcomeRecord({
    required this.id,
    required this.workItemId,
    required this.recommendationId,
    required this.profile,
    required this.source,
    required this.manualApproved,
    required this.requiresReview,
    required this.reason,
    required this.createdAt,
    this.finalPriceKrw,
  });

  final String id;
  final String workItemId;
  final String recommendationId;
  final String profile;
  final int? finalPriceKrw;
  final String source;
  final bool manualApproved;
  final bool requiresReview;
  final String reason;
  final DateTime createdAt;

  Map<String, Object?> toDatabaseRow() => {
    'id': id,
    'work_item_id': workItemId,
    'recommendation_id': recommendationId,
    'profile': profile,
    'final_price_krw': finalPriceKrw,
    'source': source,
    'manual_approved': manualApproved ? 1 : 0,
    'requires_review': requiresReview ? 1 : 0,
    'reason': reason,
    'created_at': createdAt.toUtc().toIso8601String(),
  };

  factory PriceOutcomeRecord.fromDatabaseRow(Map<String, Object?> row) =>
      PriceOutcomeRecord(
        id: _requiredText(row, 'id'),
        workItemId: _requiredText(row, 'work_item_id'),
        recommendationId: _requiredText(row, 'recommendation_id'),
        profile: _requiredText(row, 'profile'),
        finalPriceKrw: row['final_price_krw'] == null
            ? null
            : _intFromStorage(row['final_price_krw']),
        source: _requiredText(row, 'source'),
        manualApproved: _intFromStorage(row['manual_approved']) == 1,
        requiresReview: _intFromStorage(row['requires_review']) == 1,
        reason: row['reason']?.toString() ?? '',
        createdAt: _dateTimeFromStorage(row['created_at']),
      );
}

enum WorkflowReviewIssueSeverity { info, warning, blocking }

enum WorkflowReviewIssueStatus { open, resolved, dismissed }

class ReviewIssueRecord {
  const ReviewIssueRecord({
    required this.id,
    required this.workItemId,
    required this.fieldName,
    required this.severity,
    required this.status,
    required this.code,
    required this.message,
    required this.createdAt,
    this.evidencePhotoIdsJson = '[]',
    this.resolvedAt,
    this.resolution = '',
  });

  final String id;
  final String workItemId;
  final String fieldName;
  final WorkflowReviewIssueSeverity severity;
  final WorkflowReviewIssueStatus status;
  final String code;
  final String message;
  final String evidencePhotoIdsJson;
  final DateTime createdAt;
  final DateTime? resolvedAt;
  final String resolution;

  Map<String, Object?> toDatabaseRow() => {
    'id': id,
    'work_item_id': workItemId,
    'field_name': fieldName,
    'severity': severity.name,
    'status': status.name,
    'code': code,
    'message': message,
    'evidence_photo_ids_json': evidencePhotoIdsJson,
    'created_at': createdAt.toUtc().toIso8601String(),
    'resolved_at': resolvedAt?.toUtc().toIso8601String(),
    'resolution': resolution,
  };

  factory ReviewIssueRecord.fromDatabaseRow(Map<String, Object?> row) =>
      ReviewIssueRecord(
        id: _requiredText(row, 'id'),
        workItemId: _requiredText(row, 'work_item_id'),
        fieldName: _requiredText(row, 'field_name'),
        severity: _enumFromStorage(
          WorkflowReviewIssueSeverity.values,
          row['severity'],
          WorkflowReviewIssueSeverity.blocking,
        ),
        status: _enumFromStorage(
          WorkflowReviewIssueStatus.values,
          row['status'],
          WorkflowReviewIssueStatus.open,
        ),
        code: _requiredText(row, 'code'),
        message: _requiredText(row, 'message'),
        evidencePhotoIdsJson:
            row['evidence_photo_ids_json']?.toString() ?? '[]',
        createdAt: _dateTimeFromStorage(row['created_at']),
        resolvedAt: _nullableDateTimeFromStorage(row['resolved_at']),
        resolution: row['resolution']?.toString() ?? '',
      );
}

class ManualOverrideRecord {
  const ManualOverrideRecord({
    required this.id,
    required this.workItemId,
    required this.fieldName,
    required this.previousValueJson,
    required this.newValueJson,
    required this.reason,
    required this.createdAt,
  });

  final String id;
  final String workItemId;
  final String fieldName;
  final String previousValueJson;
  final String newValueJson;
  final String reason;
  final DateTime createdAt;

  Map<String, Object?> toDatabaseRow() => {
    'id': id,
    'work_item_id': workItemId,
    'field_name': fieldName,
    'previous_value_json': previousValueJson,
    'new_value_json': newValueJson,
    'reason': reason,
    'created_at': createdAt.toUtc().toIso8601String(),
  };

  factory ManualOverrideRecord.fromDatabaseRow(Map<String, Object?> row) =>
      ManualOverrideRecord(
        id: _requiredText(row, 'id'),
        workItemId: _requiredText(row, 'work_item_id'),
        fieldName: _requiredText(row, 'field_name'),
        previousValueJson: row['previous_value_json']?.toString() ?? 'null',
        newValueJson: row['new_value_json']?.toString() ?? 'null',
        reason: row['reason']?.toString() ?? '',
        createdAt: _dateTimeFromStorage(row['created_at']),
      );
}

class MigrationRecord {
  const MigrationRecord({
    required this.version,
    required this.name,
    required this.fromVersion,
    required this.appliedAt,
  });

  final int version;
  final String name;
  final int fromVersion;
  final DateTime appliedAt;

  factory MigrationRecord.fromDatabaseRow(Map<String, Object?> row) =>
      MigrationRecord(
        version: _intFromStorage(row['version']),
        name: _requiredText(row, 'name'),
        fromVersion: _intFromStorage(row['from_version']),
        appliedAt: _dateTimeFromStorage(row['applied_at']),
      );
}

class WorkflowRecoveryResult {
  const WorkflowRecoveryResult({
    required this.workItemIds,
    required this.pausedJobCount,
    required this.interruptedRunCount,
  });

  final List<String> workItemIds;
  final int pausedJobCount;
  final int interruptedRunCount;

  bool get recoveredAnything =>
      workItemIds.isNotEmpty || pausedJobCount > 0 || interruptedRunCount > 0;
}

String _requiredText(Map<String, Object?> row, String key) {
  final value = row[key]?.toString().trim() ?? '';
  if (value.isEmpty) {
    throw FormatException('$key 값이 비어 있습니다.');
  }
  return value;
}

String? _nullableText(String? value) {
  final cleaned = value?.trim();
  return cleaned == null || cleaned.isEmpty ? null : cleaned;
}

int _intFromStorage(Object? value) {
  if (value is int) return value;
  if (value is num) return value.toInt();
  return int.tryParse(value?.toString() ?? '') ?? 0;
}

double _doubleFromStorage(Object? value) {
  if (value is num) return value.toDouble();
  return double.tryParse(value?.toString() ?? '') ?? 0;
}

DateTime _dateTimeFromStorage(Object? value) {
  final parsed = DateTime.tryParse(value?.toString() ?? '');
  if (parsed == null) {
    throw FormatException('날짜 형식이 올바르지 않습니다: $value');
  }
  return parsed;
}

DateTime? _nullableDateTimeFromStorage(Object? value) {
  final text = value?.toString().trim() ?? '';
  return text.isEmpty ? null : _dateTimeFromStorage(text);
}

T _enumFromStorage<T extends Enum>(
  List<T> values,
  Object? storedValue,
  T fallback,
) {
  final stored = storedValue?.toString().trim();
  return values.firstWhere(
    (value) => value.name == stored,
    orElse: () => fallback,
  );
}

ShopMode _shopModeFromStorage(Object? value) {
  final stored = value?.toString().trim();
  return ShopMode.values.firstWhere(
    (mode) => mode.name == stored,
    orElse: () => ShopMode.myShop,
  );
}
