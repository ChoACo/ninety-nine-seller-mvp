import 'local_photo_grouping.dart';
import 'product_photo_group.dart';

enum ProductBoundaryDecision { sameProduct, newProduct, uncertain }

extension ProductBoundaryDecisionStorage on ProductBoundaryDecision {
  String get storageName => switch (this) {
    ProductBoundaryDecision.sameProduct => 'same_product',
    ProductBoundaryDecision.newProduct => 'new_product',
    ProductBoundaryDecision.uncertain => 'uncertain',
  };

  static ProductBoundaryDecision parse(String value) => switch (value) {
    'same_product' => ProductBoundaryDecision.sameProduct,
    'new_product' => ProductBoundaryDecision.newProduct,
    _ => ProductBoundaryDecision.uncertain,
  };
}

enum BoundaryReasonCode {
  visualSimilarity,
  newFrontView,
  labelToFront,
  insufficientEvidence,
}

extension BoundaryReasonCodeStorage on BoundaryReasonCode {
  String get storageName => switch (this) {
    BoundaryReasonCode.visualSimilarity => 'visual_similarity',
    BoundaryReasonCode.newFrontView => 'new_front_view',
    BoundaryReasonCode.labelToFront => 'label_to_front',
    BoundaryReasonCode.insufficientEvidence => 'insufficient_evidence',
  };

  static BoundaryReasonCode parse(String value) => switch (value) {
    'visual_similarity' => BoundaryReasonCode.visualSimilarity,
    'new_front_view' => BoundaryReasonCode.newFrontView,
    'label_to_front' => BoundaryReasonCode.labelToFront,
    _ => BoundaryReasonCode.insufficientEvidence,
  };
}

final class BoundaryAiImage {
  const BoundaryAiImage({required this.id, required this.jpegBytes});

  final String id;
  final List<int> jpegBytes;
}

final class BoundaryAiRequest {
  const BoundaryAiRequest({
    required this.boundaryId,
    this.boundaryIndex = 0,
    required this.localDecision,
    required this.model,
    required this.images,
  });

  final String boundaryId;
  final int boundaryIndex;
  final ProductBoundaryDecision localDecision;
  final String model;
  final List<BoundaryAiImage> images;

  BoundaryAiRequest copyWith({String? model}) => BoundaryAiRequest(
    boundaryId: boundaryId,
    boundaryIndex: boundaryIndex,
    localDecision: localDecision,
    model: model ?? this.model,
    images: images,
  );
}

final class BoundaryAiDecision {
  const BoundaryAiDecision({
    required this.boundaryId,
    required this.decision,
    required this.confidence,
    required this.reasonCode,
  });

  final String boundaryId;
  final ProductBoundaryDecision decision;
  final double confidence;
  final BoundaryReasonCode reasonCode;
}

final class BoundaryAiResponse {
  const BoundaryAiResponse({
    required this.decision,
    required this.inputTokens,
    required this.outputTokens,
  });

  final BoundaryAiDecision decision;
  final int inputTokens;
  final int outputTokens;
}

final class AiBoundaryChange {
  const AiBoundaryChange({
    required this.boundaryId,
    required this.splitBeforeIndex,
    required this.localDecision,
    required this.aiDecision,
    required this.confidence,
    required this.reasonCode,
    required this.model,
    required this.promptVersion,
    required this.inputTokens,
    required this.outputTokens,
    this.featureSimilarity,
  });

  final String boundaryId;
  final int splitBeforeIndex;
  final ProductBoundaryDecision localDecision;
  final ProductBoundaryDecision aiDecision;
  final double confidence;
  final BoundaryReasonCode reasonCode;
  final String model;
  final String promptVersion;
  final int inputTokens;
  final int outputTokens;
  final double? featureSimilarity;
}

final class HybridBoundaryUsage {
  const HybridBoundaryUsage({
    this.localConfirmedBoundaries = 0,
    this.aiModifiedBoundaries = 0,
    this.apiRequests = 0,
    this.inputTokens = 0,
    this.outputTokens = 0,
    this.retries = 0,
    this.failures = 0,
    this.http429 = 0,
    this.model,
    this.lastError,
  });

  final int localConfirmedBoundaries;
  final int aiModifiedBoundaries;
  final int apiRequests;
  final int inputTokens;
  final int outputTokens;
  final int retries;
  final int failures;
  final int http429;
  final String? model;
  final String? lastError;

  int get totalTokens => inputTokens + outputTokens;
}

final class HybridBoundaryResult {
  const HybridBoundaryResult({
    required this.groups,
    required this.boundaries,
    required this.aiChanges,
    required this.usage,
  });

  final List<ProductPhotoGroup> groups;
  final List<LocalBoundaryCandidate> boundaries;
  final List<AiBoundaryChange> aiChanges;
  final HybridBoundaryUsage usage;

  int get reviewBoundaryCount =>
      boundaries.where((boundary) => boundary.needsReview).length;
}
