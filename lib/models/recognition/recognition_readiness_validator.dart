import 'recognition_contracts.dart';

final class RecognitionReadinessPolicy {
  factory RecognitionReadinessPolicy({
    double minimumCategoryConfidence = 0.90,
    double minimumCategoryLead = 0.15,
    double minimumBrandConfidence = 0.85,
    double minimumSizeConfidence = 0.85,
  }) {
    _validateThreshold(minimumCategoryConfidence, 'minimumCategoryConfidence');
    _validateThreshold(minimumCategoryLead, 'minimumCategoryLead');
    _validateThreshold(minimumBrandConfidence, 'minimumBrandConfidence');
    _validateThreshold(minimumSizeConfidence, 'minimumSizeConfidence');
    return RecognitionReadinessPolicy._(
      minimumCategoryConfidence: minimumCategoryConfidence,
      minimumCategoryLead: minimumCategoryLead,
      minimumBrandConfidence: minimumBrandConfidence,
      minimumSizeConfidence: minimumSizeConfidence,
    );
  }

  const RecognitionReadinessPolicy._({
    required this.minimumCategoryConfidence,
    required this.minimumCategoryLead,
    required this.minimumBrandConfidence,
    required this.minimumSizeConfidence,
  });

  final double minimumCategoryConfidence;
  final double minimumCategoryLead;
  final double minimumBrandConfidence;
  final double minimumSizeConfidence;
}

final class RecognitionReadiness {
  RecognitionReadiness(Iterable<ReviewIssue> issues)
    : issues = List.unmodifiable(issues);

  final List<ReviewIssue> issues;

  bool get isReady => issues.every((issue) => !issue.blocksReadiness);
  List<ReviewIssue> get blockingIssues =>
      List.unmodifiable(issues.where((issue) => issue.blocksReadiness));
}

/// Pure, deterministic safety gate between recognition and registration.
final class RecognitionReadinessValidator {
  RecognitionReadinessValidator({RecognitionReadinessPolicy? policy})
    : policy = policy ?? RecognitionReadinessPolicy();

  final RecognitionReadinessPolicy policy;

  RecognitionReadiness validate(RecognitionResult result) {
    final issues = <ReviewIssue>[...result.reviewIssues];

    _checkConflicts(result, issues);
    _checkHighRisk(result, issues);
    _checkPhotoQuality(result, issues);
    _checkCategory(result.category, issues);
    _checkBrand(result.brand, issues);
    _checkSize(
      labelSize: result.labelSize,
      recommendedSize: result.recommendedSize,
      category: result.category,
      issues: issues,
    );

    return RecognitionReadiness(_deduplicate(issues));
  }

  void _checkPhotoQuality(RecognitionResult result, List<ReviewIssue> issues) {
    for (final photo in result.photos) {
      if (photo.quality.usable) continue;
      final names = photo.quality.issues.map((issue) => issue.name).join(', ');
      issues.add(
        ReviewIssue(
          code: ReviewIssueCode.photoQuality,
          severity: ReviewSeverity.blocking,
          field: 'photos',
          message: names.isEmpty
              ? '${photo.id} 사진의 품질 확인이 필요합니다.'
              : '${photo.id} 사진 품질 문제: $names',
          evidencePhotoIds: [photo.id],
        ),
      );
    }
  }

  void _checkConflicts(RecognitionResult result, List<ReviewIssue> issues) {
    if (result.category.status == ObservationStatus.conflict) {
      issues.add(
        ReviewIssue(
          code: ReviewIssueCode.evidenceConflict,
          severity: ReviewSeverity.blocking,
          field: 'category',
          message: '카테고리 근거가 서로 충돌합니다.',
          evidencePhotoIds: result.category.evidencePhotoIds,
        ),
      );
    }
    for (final entry in result.observations.entries) {
      if (entry.value.status != ObservationStatus.conflict) continue;
      issues.add(
        ReviewIssue(
          code: ReviewIssueCode.evidenceConflict,
          severity: ReviewSeverity.blocking,
          field: entry.key,
          message: '${entry.key} 근거가 서로 충돌합니다.',
          evidencePhotoIds: entry.value.evidencePhotoIds,
        ),
      );
    }
  }

  void _checkHighRisk(RecognitionResult result, List<ReviewIssue> issues) {
    if (!result.highRisk) return;
    final reason = result.highRiskReasons.isEmpty
        ? '고위험 상품은 사람의 검수가 필요합니다.'
        : result.highRiskReasons.join(', ');
    issues.add(
      ReviewIssue(
        code: ReviewIssueCode.highRisk,
        severity: ReviewSeverity.blocking,
        field: 'authenticity',
        message: reason,
      ),
    );
  }

  void _checkCategory(CategoryDecision category, List<ReviewIssue> issues) {
    if (category.status == ObservationStatus.unknown) {
      issues.add(
        ReviewIssue(
          code: ReviewIssueCode.categoryUnknown,
          severity: ReviewSeverity.blocking,
          field: 'category',
          message: '세부 카테고리를 확인할 수 없습니다.',
          evidencePhotoIds: category.evidencePhotoIds,
        ),
      );
    }
    if (!category.hasUsableMapping) {
      issues.add(
        ReviewIssue(
          code: ReviewIssueCode.categoryUnmapped,
          severity: ReviewSeverity.blocking,
          field: 'category',
          message: '번개장터 카탈로그에 매핑된 세부 카테고리가 아닙니다.',
          evidencePhotoIds: category.evidencePhotoIds,
        ),
      );
    }
    if (category.confidence < policy.minimumCategoryConfidence) {
      issues.add(
        ReviewIssue(
          code: ReviewIssueCode.categoryLowConfidence,
          severity: ReviewSeverity.blocking,
          field: 'category',
          message: '카테고리 신뢰도가 자동 등록 기준보다 낮습니다.',
          evidencePhotoIds: category.evidencePhotoIds,
        ),
      );
    }
    if (category.confidenceLead + 1e-12 < policy.minimumCategoryLead) {
      issues.add(
        ReviewIssue(
          code: ReviewIssueCode.categoryAmbiguous,
          severity: ReviewSeverity.blocking,
          field: 'category',
          message: '상위 카테고리 후보 간 차이가 충분하지 않습니다.',
          evidencePhotoIds: category.evidencePhotoIds,
        ),
      );
    }
  }

  void _checkBrand(FieldObservation<String> brand, List<ReviewIssue> issues) {
    if (brand.status == ObservationStatus.conflict) return;
    if (!_hasText(brand.value) || brand.status == ObservationStatus.unknown) {
      issues.add(
        ReviewIssue(
          code: ReviewIssueCode.brandUnknown,
          severity: ReviewSeverity.blocking,
          field: 'brand',
          message: '브랜드를 확인하거나 무브랜드임을 직접 확정해 주세요.',
          evidencePhotoIds: brand.evidencePhotoIds,
        ),
      );
      return;
    }
    if (brand.status == ObservationStatus.manual) return;
    if (_isUnbrandedSentinel(brand.value!)) {
      issues.add(
        ReviewIssue(
          code: ReviewIssueCode.brandRequiresConfirmation,
          severity: ReviewSeverity.blocking,
          field: 'brand',
          message: '무브랜드 판정은 사람이 직접 확인해야 합니다.',
          evidencePhotoIds: brand.evidencePhotoIds,
        ),
      );
      return;
    }
    if (brand.status != ObservationStatus.observed) {
      issues.add(
        ReviewIssue(
          code: ReviewIssueCode.brandRequiresConfirmation,
          severity: ReviewSeverity.blocking,
          field: 'brand',
          message: '추론된 브랜드는 사람의 확인이 필요합니다.',
          evidencePhotoIds: brand.evidencePhotoIds,
        ),
      );
      return;
    }
    if (brand.confidence < policy.minimumBrandConfidence) {
      issues.add(
        ReviewIssue(
          code: ReviewIssueCode.brandLowConfidence,
          severity: ReviewSeverity.blocking,
          field: 'brand',
          message: '브랜드 판독 신뢰도가 자동 등록 기준보다 낮습니다.',
          evidencePhotoIds: brand.evidencePhotoIds,
        ),
      );
    }
  }

  void _checkSize({
    required FieldObservation<String> labelSize,
    required FieldObservation<String> recommendedSize,
    required CategoryDecision category,
    required List<ReviewIssue> issues,
  }) {
    if (labelSize.status == ObservationStatus.conflict ||
        recommendedSize.status == ObservationStatus.conflict) {
      return;
    }

    final selectedSize = recommendedSize.value?.trim();
    if (selectedSize == null || selectedSize.isEmpty) {
      issues.add(
        ReviewIssue(
          code: ReviewIssueCode.sizeUnknown,
          severity: ReviewSeverity.blocking,
          field: 'recommended_size',
          message: '등록할 사이즈를 확인할 수 없습니다.',
          evidencePhotoIds: _combinedEvidence(labelSize, recommendedSize),
        ),
      );
      return;
    }

    final manuallyConfirmed =
        recommendedSize.status == ObservationStatus.manual;
    final labelObserved =
        labelSize.status == ObservationStatus.observed &&
        _hasText(labelSize.value) &&
        labelSize.confidence >= policy.minimumSizeConfidence;

    if (!manuallyConfirmed && !labelObserved) {
      final hasLowConfidenceObservation =
          (recommendedSize.status == ObservationStatus.observed &&
              recommendedSize.confidence < policy.minimumSizeConfidence) ||
          (labelSize.status == ObservationStatus.observed &&
              labelSize.confidence < policy.minimumSizeConfidence);
      issues.add(
        ReviewIssue(
          code: hasLowConfidenceObservation
              ? ReviewIssueCode.sizeLowConfidence
              : ReviewIssueCode.sizeRequiresConfirmation,
          severity: ReviewSeverity.blocking,
          field: 'recommended_size',
          message: hasLowConfidenceObservation
              ? '사이즈 판독 신뢰도가 자동 등록 기준보다 낮습니다.'
              : '추론된 사이즈는 사람의 확인이 필요합니다.',
          evidencePhotoIds: _combinedEvidence(labelSize, recommendedSize),
        ),
      );
    }

    if (!category.allowedSizes.contains(selectedSize)) {
      issues.add(
        ReviewIssue(
          code: ReviewIssueCode.invalidSize,
          severity: ReviewSeverity.blocking,
          field: 'recommended_size',
          message: '선택한 사이즈가 해당 카테고리의 허용값이 아닙니다.',
          evidencePhotoIds: _combinedEvidence(labelSize, recommendedSize),
        ),
      );
    }
  }

  List<String> _combinedEvidence(
    FieldObservation<String> first,
    FieldObservation<String> second,
  ) {
    return <String>{
      ...first.evidencePhotoIds,
      ...second.evidencePhotoIds,
    }.toList(growable: false);
  }

  bool _hasText(String? value) => value != null && value.trim().isNotEmpty;

  bool _isUnbrandedSentinel(String value) {
    return const <String>{
      '무브랜드',
      '브랜드 없음',
      'unbranded',
      'no brand',
      'none',
    }.contains(value.trim().toLowerCase());
  }

  List<ReviewIssue> _deduplicate(List<ReviewIssue> issues) {
    final seen = <String>{};
    return issues
        .where((issue) {
          final key =
              '${issue.code.name}|${issue.field ?? ''}|${issue.message}';
          return seen.add(key);
        })
        .toList(growable: false);
  }
}

void _validateThreshold(double value, String name) {
  if (!value.isFinite || value < 0 || value > 1) {
    throw RangeError.range(value, 0, 1, name);
  }
}
