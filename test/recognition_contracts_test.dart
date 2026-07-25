import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:ninety_nine_seller_mvp/models/recognition/recognition_contracts.dart';

void main() {
  group('FieldObservation', () {
    test('preserves an unreadable value as explicit unknown', () {
      final observation = FieldObservation<String>.unknown(
        rawText: '판독 불가',
        evidencePhotoIds: const ['size-label'],
      );

      final decoded = _roundTripObservation(observation);

      expect(decoded.status, ObservationStatus.unknown);
      expect(decoded.value, isNull);
      expect(decoded.value, isNot('Free'));
      expect(decoded.confidence, 0);
      expect(decoded.rawText, '판독 불가');
      expect(decoded.evidencePhotoIds, ['size-label']);
      expect(decoded.requiresReview, isTrue);
    });

    test('enforces unknown, conflict, and manual state invariants', () {
      expect(
        () => FieldObservation<String>(
          status: ObservationStatus.unknown,
          confidence: 0,
          value: '무브랜드',
        ),
        throwsArgumentError,
      );
      expect(
        () => FieldObservation<String>(
          status: ObservationStatus.unknown,
          confidence: 0.1,
        ),
        throwsArgumentError,
      );
      expect(
        () => FieldObservation<String>(
          status: ObservationStatus.manual,
          confidence: 0.9,
          value: 'Nike',
        ),
        throwsArgumentError,
      );
      expect(
        () => FieldObservation<String>(
          status: ObservationStatus.conflict,
          confidence: 0.8,
          value: 'Nike',
          evidencePhotoIds: const ['brand-label'],
          candidates: [
            ObservationCandidate(value: 'Nike', confidence: 0.8),
            ObservationCandidate(value: 'Niko', confidence: 0.7),
          ],
        ),
        throwsArgumentError,
      );
    });

    test(
      'observed and inferred values require positive confidence and evidence',
      () {
        expect(
          () => FieldObservation<String>.observed(
            value: 'Nike',
            confidence: 0.9,
            evidencePhotoIds: const [],
          ),
          throwsArgumentError,
        );
        expect(
          () => FieldObservation<String>.inferred(
            value: 'M',
            confidence: 0,
            evidencePhotoIds: const ['size-label'],
          ),
          throwsArgumentError,
        );
        expect(
          () => FieldObservation<String>.observed(
            value: 'Nike',
            confidence: 1.01,
            evidencePhotoIds: const ['brand-label'],
          ),
          throwsRangeError,
        );
      },
    );

    test('owns immutable evidence-aware candidates and round-trips them', () {
      final evidence = <String>['front'];
      final candidateEvidence = <String>['detail'];
      final candidates = <ObservationCandidate<String>>[
        ObservationCandidate(
          value: '셔츠',
          confidence: 0.72,
          evidencePhotoIds: candidateEvidence,
        ),
      ];
      final observation = FieldObservation<String>.observed(
        value: '블라우스',
        confidence: 0.92,
        evidencePhotoIds: evidence,
        candidates: candidates,
      );

      evidence.add('back');
      candidateEvidence.add('back');
      candidates.clear();
      final decoded = _roundTripObservation(observation);

      expect(observation.evidencePhotoIds, ['front']);
      expect(observation.candidates.single.evidencePhotoIds, ['detail']);
      expect(decoded.candidates.single.value, '셔츠');
      expect(decoded.candidates.single.confidence, 0.72);
      expect(decoded.candidates.single.evidencePhotoIds, ['detail']);
      expect(() => observation.candidates.clear(), throwsUnsupportedError);
    });

    test('conflict requires distinct candidates and photo evidence', () {
      expect(
        () => FieldObservation<String>.conflict(
          candidates: [
            ObservationCandidate(value: 'M', confidence: 0.7),
            ObservationCandidate(value: 'L', confidence: 0.6),
          ],
        ),
        throwsArgumentError,
      );
      expect(
        () => FieldObservation<String>.conflict(
          evidencePhotoIds: const ['size-label'],
          candidates: [
            ObservationCandidate(value: 'M', confidence: 0.7),
            ObservationCandidate(value: 'm', confidence: 0.6),
          ],
        ),
        throwsArgumentError,
      );

      final conflict = FieldObservation<String>.conflict(
        candidates: [
          ObservationCandidate(
            value: 'M',
            confidence: 0.7,
            evidencePhotoIds: const ['size-label'],
          ),
          ObservationCandidate(
            value: 'L',
            confidence: 0.6,
            evidencePhotoIds: const ['care-label'],
          ),
        ],
      );
      expect(conflict.value, isNull);
      expect(conflict.confidence, 0);
      expect(conflict.isConflict, isTrue);
    });
  });

  test(
    'complete recognition result survives JSON without losing candidates',
    () {
      final result = RecognitionResult(
        versions: RecognitionVersions(
          schema: 'recognition-v1',
          model: 'model-2026-07-22',
          prompt: 'garment-v3',
          catalog: 'bunjang-202604',
        ),
        brand: _observed(
          'Nike',
          0.97,
          evidence: const ['brand-label'],
          candidates: [
            ObservationCandidate(
              value: 'Niko',
              confidence: 0.31,
              evidencePhotoIds: const ['brand-label'],
            ),
          ],
        ),
        labelSize: _observed('M', 0.93, evidence: const ['size-label']),
        recommendedSize: _inferred('M', 0.91, evidence: const ['size-label']),
        category: CategoryDecision(
          status: ObservationStatus.inferred,
          confidence: 0.94,
          runnerUpConfidence: 0.70,
          mapped: true,
          leafCategoryId: '320120100',
          path: const ['패션의류', '남성의류', '상의', '티셔츠'],
          allowedSizes: const ['S', 'M', 'L'],
          evidencePhotoIds: const ['front'],
          candidates: [
            ObservationCandidate(
              value: '320120100',
              confidence: 0.94,
              evidencePhotoIds: const ['front'],
            ),
            ObservationCandidate(
              value: '320120200',
              confidence: 0.70,
              evidencePhotoIds: const ['front'],
            ),
          ],
        ),
        itemType: _observed('티셔츠', 0.95, evidence: const ['front']),
        photos: [
          RecognitionPhoto(
            id: 'front',
            role: PhotoRole.front,
            quality: PhotoQualityAssessment(usable: true, confidence: 1),
          ),
        ],
        reviewIssues: [
          ReviewIssue(
            code: ReviewIssueCode.sizeRequiresConfirmation,
            severity: ReviewSeverity.warning,
            message: '사이즈 매핑을 확인하세요.',
            field: 'recommended_size',
            evidencePhotoIds: const ['size-label'],
          ),
        ],
      );

      final wire = jsonDecode(jsonEncode(result.toJson())) as Map;
      final decoded = RecognitionResult.fromJson(
        Map<String, Object?>.from(wire),
      );

      expect(decoded.versions.schema, 'recognition-v1');
      expect(decoded.versions.model, 'model-2026-07-22');
      expect(decoded.versions.prompt, 'garment-v3');
      expect(decoded.versions.catalog, 'bunjang-202604');
      expect(decoded.brand.value, 'Nike');
      expect(decoded.brand.evidencePhotoIds, ['brand-label']);
      expect(decoded.brand.candidates.single.value, 'Niko');
      expect(decoded.brand.candidates.single.confidence, 0.31);
      expect(decoded.category.leafCategoryId, '320120100');
      expect(decoded.category.allowedSizes, ['S', 'M', 'L']);
      expect(decoded.category.candidates, hasLength(2));
      expect(decoded.photos.single.role, PhotoRole.front);
      expect(decoded.photos.single.quality.usable, isTrue);
      expect(
        decoded.reviewIssues.single.code,
        ReviewIssueCode.sizeRequiresConfirmation,
      );
    },
  );

  group('forced fallback protection', () {
    test('requires manual confirmation for an unbranded value', () {
      expect(
        () => _result(
          brand: FieldObservation<String>.inferred(
            value: '무브랜드',
            confidence: 0.9,
            evidencePhotoIds: const ['front'],
          ),
        ),
        throwsArgumentError,
      );

      expect(
        _result(
          brand: FieldObservation<String>.manual(value: '무브랜드'),
        ).brand.isManual,
        isTrue,
      );
    });

    test('does not turn an unreadable size into Free', () {
      expect(
        () => _result(
          labelSize: FieldObservation<String>.unknown(rawText: '판독 불가'),
          recommendedSize: FieldObservation<String>.inferred(
            value: 'Free',
            confidence: 0.99,
            evidencePhotoIds: const ['front'],
          ),
        ),
        throwsArgumentError,
      );
    });

    test('allows Free from visible label evidence or manual confirmation', () {
      final visible = _result(
        labelSize: _observed('FREE', 0.98, evidence: const ['size-label']),
        recommendedSize: _inferred(
          'Free',
          0.98,
          evidence: const ['size-label'],
        ),
        allowedSizes: const ['Free', '기타'],
      );
      final manual = _result(
        labelSize: FieldObservation<String>.unknown(),
        recommendedSize: FieldObservation<String>.manual(value: 'Free'),
        allowedSizes: const ['Free', '기타'],
      );

      expect(visible.recommendedSize.value, 'Free');
      expect(manual.recommendedSize.isManual, isTrue);
    });
  });

  group('CategoryDecision', () {
    test('keeps exact catalog sizes immutable', () {
      final allowedSizes = <String>['S', 'M', 'L'];
      final category = CategoryDecision(
        status: ObservationStatus.observed,
        confidence: 0.95,
        runnerUpConfidence: 0.6,
        mapped: true,
        leafCategoryId: 'tops-tshirts',
        allowedSizes: allowedSizes,
        evidencePhotoIds: const ['front'],
      );
      allowedSizes.add('XL');

      expect(category.allowedSizes, ['S', 'M', 'L']);
      expect(() => category.allowedSizes.add('XL'), throwsUnsupportedError);
    });

    test('conflict has no selected mapping and retains candidate evidence', () {
      final category = CategoryDecision(
        status: ObservationStatus.conflict,
        confidence: 0,
        runnerUpConfidence: 0.88,
        mapped: false,
        candidates: [
          ObservationCandidate(
            value: 'tops-shirts',
            confidence: 0.9,
            evidencePhotoIds: const ['front'],
          ),
          ObservationCandidate(
            value: 'tops-blouses',
            confidence: 0.88,
            evidencePhotoIds: const ['front'],
          ),
        ],
      );

      expect(category.leafCategoryId, isNull);
      expect(category.hasUsableMapping, isFalse);
      expect(category.candidates.last.confidence, 0.88);
    });
  });

  test('rejects unsupported wire enum values', () {
    expect(
      () => FieldObservation<String>.fromJson(const <String, Object?>{
        'status': 'guessed',
        'confidence': 0.8,
        'value': 'M',
      }, decodeValue: (value) => value as String),
      throwsFormatException,
    );
  });

  test('quality issues cannot be declared usable', () {
    expect(
      () => PhotoQualityAssessment(
        usable: true,
        confidence: 1,
        issues: const [PhotoQualityIssue.corrupt],
      ),
      throwsArgumentError,
    );
  });

  test('conflict and high-risk review issues must be blocking', () {
    for (final code in [
      ReviewIssueCode.evidenceConflict,
      ReviewIssueCode.highRisk,
    ]) {
      expect(
        () => ReviewIssue(
          code: code,
          severity: ReviewSeverity.warning,
          message: '검수 필요',
        ),
        throwsArgumentError,
      );
    }
  });
}

FieldObservation<String> _roundTripObservation(
  FieldObservation<String> observation,
) {
  final encoded = observation.toJson(encodeValue: (value) => value);
  return FieldObservation<String>.fromJson(
    Map<String, Object?>.from(jsonDecode(jsonEncode(encoded)) as Map),
    decodeValue: (value) => value as String,
  );
}

RecognitionResult _result({
  FieldObservation<String>? brand,
  FieldObservation<String>? labelSize,
  FieldObservation<String>? recommendedSize,
  List<String> allowedSizes = const ['S', 'M', 'L'],
}) {
  return RecognitionResult(
    versions: RecognitionVersions(
      schema: 'recognition-v1',
      model: 'model-test',
      prompt: 'prompt-test',
      catalog: 'catalog-test',
    ),
    brand: brand ?? _observed('Nike', 0.95, evidence: const ['brand-label']),
    labelSize:
        labelSize ?? _observed('M', 0.95, evidence: const ['size-label']),
    recommendedSize:
        recommendedSize ?? _inferred('M', 0.95, evidence: const ['size-label']),
    category: CategoryDecision(
      status: ObservationStatus.inferred,
      confidence: 0.95,
      runnerUpConfidence: 0.70,
      mapped: true,
      leafCategoryId: 'tops-tshirts',
      allowedSizes: allowedSizes,
      evidencePhotoIds: const ['front'],
    ),
  );
}

FieldObservation<String> _observed(
  String value,
  double confidence, {
  required List<String> evidence,
  List<ObservationCandidate<String>> candidates = const [],
}) {
  return FieldObservation<String>.observed(
    value: value,
    confidence: confidence,
    evidencePhotoIds: evidence,
    candidates: candidates,
  );
}

FieldObservation<String> _inferred(
  String value,
  double confidence, {
  required List<String> evidence,
}) {
  return FieldObservation<String>.inferred(
    value: value,
    confidence: confidence,
    evidencePhotoIds: evidence,
  );
}
