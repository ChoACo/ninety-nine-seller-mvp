import 'package:flutter_test/flutter_test.dart';
import 'package:ninety_nine_seller_mvp/models/recognition/recognition_contracts.dart';
import 'package:ninety_nine_seller_mvp/models/recognition/recognition_readiness_validator.dart';

void main() {
  final validator = RecognitionReadinessValidator();

  test('accepts a result exactly on every confidence boundary', () {
    final readiness = validator.validate(
      _result(
        categoryConfidence: 0.90,
        runnerUpConfidence: 0.75,
        brandConfidence: 0.85,
        labelSizeConfidence: 0.85,
      ),
    );

    expect(readiness.isReady, isTrue);
    expect(readiness.blockingIssues, isEmpty);
  });

  test('blocks low-confidence and ambiguous categories independently', () {
    final lowConfidence = validator.validate(
      _result(categoryConfidence: 0.899, runnerUpConfidence: 0.70),
    );
    final ambiguous = validator.validate(
      _result(categoryConfidence: 0.95, runnerUpConfidence: 0.801),
    );

    expect(
      _codes(lowConfidence),
      contains(ReviewIssueCode.categoryLowConfidence),
    );
    expect(_codes(ambiguous), contains(ReviewIssueCode.categoryAmbiguous));
  });

  test('blocks an unknown brand without changing it to unbranded', () {
    final result = _result(brand: FieldObservation<String>.unknown());
    final readiness = validator.validate(result);

    expect(result.brand.value, isNull);
    expect(_codes(readiness), contains(ReviewIssueCode.brandUnknown));
    expect(readiness.isReady, isFalse);
  });

  test('blocks inferred brands even at high confidence', () {
    final readiness = validator.validate(
      _result(
        brand: FieldObservation<String>(
          status: ObservationStatus.inferred,
          confidence: 0.99,
          value: 'Nike',
          evidencePhotoIds: const ['front'],
        ),
      ),
    );

    expect(
      _codes(readiness),
      contains(ReviewIssueCode.brandRequiresConfirmation),
    );
  });

  test('blocks observed brand and size below 0.85', () {
    final readiness = validator.validate(
      _result(brandConfidence: 0.849, labelSizeConfidence: 0.849),
    );

    expect(_codes(readiness), contains(ReviewIssueCode.brandLowConfidence));
    expect(_codes(readiness), contains(ReviewIssueCode.sizeLowConfidence));
  });

  test('manual unbranded and Free confirmations are explicit and accepted', () {
    final readiness = validator.validate(
      _result(
        brand: _manual('무브랜드'),
        labelSize: FieldObservation<String>.unknown(),
        recommendedSize: _manual('Free'),
        allowedSizes: const ['Free', '기타'],
      ),
    );

    expect(readiness.isReady, isTrue);
  });

  test('blocks evidence conflict on any recognized field', () {
    final readiness = validator.validate(
      _result(
        brand: FieldObservation<String>.conflict(
          candidates: [
            ObservationCandidate(value: 'Nike', confidence: 0.9),
            ObservationCandidate(value: 'Niko', confidence: 0.8),
          ],
          evidencePhotoIds: const ['front', 'brand-label'],
        ),
      ),
    );

    expect(_codes(readiness), contains(ReviewIssueCode.evidenceConflict));
    expect(
      readiness.blockingIssues
          .singleWhere(
            (issue) => issue.code == ReviewIssueCode.evidenceConflict,
          )
          .field,
      'brand',
    );
  });

  test('blocks high-risk recognition regardless of other confidence', () {
    final readiness = validator.validate(
      _result(highRisk: true, highRiskReasons: const ['가품 위험 브랜드']),
    );

    expect(_codes(readiness), contains(ReviewIssueCode.highRisk));
  });

  test('blocks missing category mapping', () {
    final readiness = validator.validate(
      _result(mapped: false, leafCategoryId: null),
    );

    expect(_codes(readiness), contains(ReviewIssueCode.categoryUnmapped));
  });

  test('blocks size not present in the exact category catalog options', () {
    final readiness = validator.validate(
      _result(
        labelSize: _observed('XL', 0.95),
        recommendedSize: _inferred('XL'),
        allowedSizes: const ['S', 'M', 'L'],
      ),
    );

    expect(_codes(readiness), contains(ReviewIssueCode.invalidSize));
  });

  test('keeps warnings non-blocking and honors supplied blocking issues', () {
    final warningOnly = validator.validate(
      _result(
        reviewIssues: [
          ReviewIssue(
            code: ReviewIssueCode.sizeRequiresConfirmation,
            severity: ReviewSeverity.warning,
            message: '참고용 경고',
          ),
        ],
      ),
    );
    final preblocked = validator.validate(
      _result(
        reviewIssues: [
          ReviewIssue(
            code: ReviewIssueCode.highRisk,
            severity: ReviewSeverity.blocking,
            message: '운영자가 지정한 검수 사유',
          ),
        ],
      ),
    );

    expect(warningOnly.isReady, isTrue);
    expect(preblocked.isReady, isFalse);
  });

  test('keeps photo quality findings visible without blocking analysis', () {
    final readiness = validator.validate(
      _result(
        photos: [
          RecognitionPhoto(
            id: 'dark-front',
            role: PhotoRole.front,
            quality: PhotoQualityAssessment(
              usable: false,
              confidence: 1,
              issues: const [PhotoQualityIssue.tooDark],
            ),
          ),
        ],
      ),
    );

    expect(readiness.isReady, isTrue);
    expect(
      readiness.issues.map((issue) => issue.code),
      contains(ReviewIssueCode.photoQuality),
    );
  });

  test('rejects readiness thresholds outside zero to one', () {
    expect(
      () => RecognitionReadinessPolicy(minimumCategoryConfidence: -0.1),
      throwsRangeError,
    );
    expect(
      () => RecognitionReadinessPolicy(minimumSizeConfidence: 1.1),
      throwsRangeError,
    );
  });
}

RecognitionResult _result({
  double categoryConfidence = 0.95,
  double runnerUpConfidence = 0.70,
  double brandConfidence = 0.95,
  double labelSizeConfidence = 0.95,
  FieldObservation<String>? brand,
  FieldObservation<String>? labelSize,
  FieldObservation<String>? recommendedSize,
  bool mapped = true,
  String? leafCategoryId = 'tops-tshirts',
  List<String> allowedSizes = const ['S', 'M', 'L'],
  bool highRisk = false,
  List<String> highRiskReasons = const [],
  List<ReviewIssue> reviewIssues = const [],
  List<RecognitionPhoto> photos = const [],
}) {
  final categoryIsUnknown = leafCategoryId == null;
  return RecognitionResult(
    versions: RecognitionVersions(
      schema: 'recognition-v1',
      model: 'model-test',
      prompt: 'prompt-v1',
      catalog: 'catalog-test',
    ),
    brand: brand ?? _observed('Nike', brandConfidence),
    labelSize: labelSize ?? _observed('M', labelSizeConfidence),
    recommendedSize: recommendedSize ?? _inferred('M'),
    category: CategoryDecision(
      status: categoryIsUnknown
          ? ObservationStatus.unknown
          : ObservationStatus.inferred,
      confidence: categoryIsUnknown ? 0 : categoryConfidence,
      runnerUpConfidence: categoryIsUnknown ? 0 : runnerUpConfidence,
      mapped: mapped,
      leafCategoryId: leafCategoryId,
      path: const ['패션의류', '상의', '티셔츠'],
      allowedSizes: allowedSizes,
      evidencePhotoIds: const ['front'],
    ),
    highRisk: highRisk,
    highRiskReasons: highRiskReasons,
    reviewIssues: reviewIssues,
    photos: photos,
  );
}

FieldObservation<String> _observed(String value, double confidence) {
  return FieldObservation<String>.observed(
    confidence: confidence,
    value: value,
    evidencePhotoIds: const ['test-photo'],
  );
}

FieldObservation<String> _inferred(String value) {
  return FieldObservation<String>.inferred(
    confidence: 0.95,
    value: value,
    evidencePhotoIds: const ['test-photo'],
  );
}

FieldObservation<String> _manual(String value) {
  return FieldObservation<String>.manual(value: value);
}

Set<ReviewIssueCode> _codes(RecognitionReadiness readiness) {
  return readiness.blockingIssues.map((issue) => issue.code).toSet();
}
