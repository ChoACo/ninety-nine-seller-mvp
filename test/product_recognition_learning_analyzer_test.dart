import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:ninety_nine_seller_mvp/models/product_recognition_learning.dart';
import 'package:ninety_nine_seller_mvp/services/product_recognition_learning_service.dart';

void main() {
  group('brand alias learning', () {
    test(
      'B1: three distinct direct corrections auto-apply a canonical alias',
      () {
        final result = _analyze(
          _corrections(
            field: ProductLearningField.brand,
            source: 'Slone Island',
            target: '스톤아일랜드',
            count: 3,
            prefix: 'b1',
          ),
        );

        final candidate = _candidate(
          result,
          ProductLearningField.brand,
          'Slone Island',
        );
        expect(candidate.decision, ProductLearningDecision.autoApply);
        expect(candidate.reasonCode, 'meetsAutoApplyCriteria');
        expect(candidate.distinctProductGroupCount, 3);
        expect(candidate.confirmedCorrectionCount, 3);
        expect(candidate.conflictingCorrectionCount, 0);
        expect(candidate.agreementRate, 1);

        final aliases = _patch(result, 'brandAliasesToAdd');
        expect(aliases, hasLength(1));
        expect(aliases.single, containsPair('targetCanonicalBrand', '스톤아일랜드'));
        expect(aliases.single, containsPair('evidenceCount', 3));
      },
    );

    test(
      'B2: two matching groups collect more data even at full agreement',
      () {
        final result = _analyze(
          _corrections(
            field: ProductLearningField.brand,
            source: 'Slone Island',
            target: '스톤아일랜드',
            count: 2,
            prefix: 'b2',
          ),
        );

        final candidate = _candidate(
          result,
          ProductLearningField.brand,
          'Slone Island',
        );
        expect(candidate.decision, ProductLearningDecision.collectMoreData);
        expect(candidate.reasonCode, 'insufficientEvidence');
        expect(candidate.distinctProductGroupCount, 2);
        expect(candidate.agreementRate, 1);
        expect(_patch(result, 'brandAliasesToAdd'), isEmpty);
      },
    );

    test('B4: one conflict blocks auto-apply even at 90 percent agreement', () {
      final corrections = <UserProductCorrectionLog>[
        ..._corrections(
          field: ProductLearningField.brand,
          source: 'Slone Island',
          target: '스톤아일랜드',
          count: 9,
          prefix: 'b4-winning',
        ),
        ..._corrections(
          field: ProductLearningField.brand,
          source: 'Slone Island',
          target: 'Calvin Klein',
          count: 1,
          prefix: 'b4-conflict',
        ),
      ];

      final result = _analyze(corrections);
      final candidate = _candidate(
        result,
        ProductLearningField.brand,
        'Slone Island',
      );
      expect(candidate.agreementRate, 0.9);
      expect(candidate.confirmedCorrectionCount, 9);
      expect(candidate.conflictingCorrectionCount, 1);
      expect(candidate.decision, ProductLearningDecision.manualReview);
      expect(candidate.reasonCode, 'conflictingEvidence');
      expect(result.requiresManualReview, isTrue);
      expect(_patch(result, 'brandAliasesToAdd'), isEmpty);
    });

    test(
      'B4b: a repeated product with two targets is conflicting evidence',
      () {
        final corrections = _corrections(
          field: ProductLearningField.brand,
          source: 'Slone Island',
          target: '스톤아일랜드',
          count: 3,
          prefix: 'b4b',
        );
        corrections.add(
          UserProductCorrectionLog(
            eventId: 'b4b-conflict',
            productGroupId: 'b4b-product-0',
            occurredAt: DateTime.utc(2026, 7, 2),
            source: ProductCorrectionSource.directEdit,
            corrections: const [
              ProductFieldCorrection(
                field: ProductLearningField.brand,
                beforeValue: 'Slone Island',
                afterValue: 'Calvin Klein',
                conditions: ProductCorrectionConditions(),
              ),
            ],
          ),
        );

        final candidate = _candidate(
          _analyze(corrections),
          ProductLearningField.brand,
          'Slone Island',
        );

        expect(candidate.confirmedCorrectionCount, 2);
        expect(candidate.conflictingCorrectionCount, 1);
        expect(candidate.decision, ProductLearningDecision.manualReview);
      },
    );

    test(
      'B4c: global aliases aggregate and conflict across item conditions',
      () {
        final matching = <UserProductCorrectionLog>[
          for (var index = 0; index < 3; index++)
            ..._corrections(
              field: ProductLearningField.brand,
              source: 'SL0NE',
              target: '스톤아일랜드',
              count: 1,
              prefix: 'b4c-$index',
              conditions: ProductCorrectionConditions(
                gender: index.isEven ? 'female' : 'male',
                categoryId: 'category-$index',
                productType: 'type-$index',
              ),
            ),
        ];
        final accepted = _candidate(
          _analyze(matching),
          ProductLearningField.brand,
          'SL0NE',
        );
        expect(accepted.distinctProductGroupCount, 3);
        expect(accepted.decision, ProductLearningDecision.autoApply);

        final conflicting = <UserProductCorrectionLog>[
          ...matching,
          ..._corrections(
            field: ProductLearningField.brand,
            source: 'SL0NE',
            target: 'Calvin Klein',
            count: 1,
            prefix: 'b4c-conflict',
            conditions: const ProductCorrectionConditions(
              gender: 'unisex',
              categoryId: 'other-category',
              productType: 'other-type',
            ),
          ),
        ];
        final rejected = _candidate(
          _analyze(conflicting),
          ProductLearningField.brand,
          'SL0NE',
        );
        expect(rejected.conflictingCorrectionCount, 1);
        expect(rejected.decision, ProductLearningDecision.manualReview);
      },
    );

    test('B5: an unregistered canonical brand always requires review', () {
      final result = _analyze(
        _corrections(
          field: ProductLearningField.brand,
          source: 'Unlisted OCR',
          target: '미등록브랜드',
          count: 5,
          prefix: 'b5',
        ),
      );

      final candidate = _candidate(
        result,
        ProductLearningField.brand,
        'Unlisted OCR',
      );
      expect(candidate.decision, ProductLearningDecision.manualReview);
      expect(candidate.reasonCode, 'unknownCanonicalBrand');
      expect(result.requiresManualReview, isTrue);
      expect(_patch(result, 'brandAliasesToAdd'), isEmpty);
    });

    test('B6: official Armani family names are never merged automatically', () {
      final result = _analyze(
        _corrections(
          field: ProductLearningField.brand,
          source: 'Armani',
          target: 'Emporio Armani',
          count: 5,
          prefix: 'b6',
        ),
      );

      final candidate = _candidate(
        result,
        ProductLearningField.brand,
        'Armani',
      );
      expect(candidate.decision, ProductLearningDecision.manualReview);
      expect(candidate.reasonCode, 'brandFamilyConflict');
      expect(_patch(result, 'brandAliasesToAdd'), isEmpty);
    });
  });

  group('size learning', () {
    test('S1: three distinct XI to XL corrections add a size OCR rule', () {
      final result = _analyze(
        _corrections(
          field: ProductLearningField.normalizedSize,
          source: 'XI',
          target: 'XL',
          count: 3,
          prefix: 's1',
        ),
      );

      final candidate = _candidate(
        result,
        ProductLearningField.normalizedSize,
        'XI',
      );
      expect(candidate.decision, ProductLearningDecision.autoApply);
      expect(candidate.confirmedCorrectionCount, 3);
      expect(
        _patch(result, 'ocrCorrectionsToAdd').single,
        allOf(containsPair('source', 'XI'), containsPair('target', 'XL')),
      );
    });

    test('S1b: an ambiguous display-size conversion is never an OCR rule', () {
      final result = _analyze(
        _corrections(
          field: ProductLearningField.normalizedSize,
          source: '90',
          target: '여성 66',
          count: 3,
          prefix: 's1b',
        ),
      );

      final candidate = _candidate(
        result,
        ProductLearningField.normalizedSize,
        '90',
      );
      expect(candidate.decision, ProductLearningDecision.manualReview);
      expect(candidate.reasonCode, 'ambiguousSizeCorrection');
      expect(_patch(result, 'ocrCorrectionsToAdd'), isEmpty);
    });

    test(
      'S2: five scoped female size confirmations add a recommendation rule',
      () {
        const conditions = ProductCorrectionConditions(
          gender: 'female',
          categoryId: '100',
          brand: '스톤아일랜드',
          productType: '재킷',
        );
        final result = _analyze(
          _corrections(
            field: ProductLearningField.recommendedSize,
            source: '90',
            target: '여성 66',
            count: 5,
            prefix: 's2',
            conditions: conditions,
          ),
        );

        final candidate = _candidate(
          result,
          ProductLearningField.recommendedSize,
          '90',
        );
        expect(candidate.decision, ProductLearningDecision.autoApply);
        expect(candidate.confirmedCorrectionCount, 5);
        expect(candidate.conditions.toJson(), conditions.toJson());
        expect(
          _patch(result, 'sizeRulesToAdd').single,
          allOf(
            containsPair('recommendedSize', '여성 66'),
            containsPair('gender', 'female'),
            containsPair('categoryId', '100'),
            containsPair('brand', '스톤아일랜드'),
          ),
        );
      },
    );

    test('S5: numeric sizes with unknown gender never auto-convert', () {
      final result = _analyze(
        _corrections(
          field: ProductLearningField.recommendedSize,
          source: '90',
          target: '여성 66',
          count: 5,
          prefix: 's5',
          conditions: const ProductCorrectionConditions(
            gender: 'unknown',
            categoryId: '100',
            brand: '스톤아일랜드',
            productType: '재킷',
          ),
        ),
      );

      final candidate = _candidate(
        result,
        ProductLearningField.recommendedSize,
        '90',
      );
      expect(candidate.decision, ProductLearningDecision.collectMoreData);
      expect(candidate.reasonCode, 'missingSizeConditions');
      expect(_patch(result, 'sizeRulesToAdd'), isEmpty);
    });

    test('S6: unisex products are never forced into a binary size rule', () {
      final result = _analyze(
        _corrections(
          field: ProductLearningField.recommendedSize,
          source: '90',
          target: '여성 66',
          count: 5,
          prefix: 's6',
          conditions: const ProductCorrectionConditions(
            gender: 'unisex',
            categoryId: '100',
            brand: '스톤아일랜드',
            productType: '재킷',
          ),
        ),
      );

      final candidate = _candidate(
        result,
        ProductLearningField.recommendedSize,
        '90',
      );
      expect(candidate.decision, isNot(ProductLearningDecision.autoApply));
      expect(candidate.reasonCode, 'missingSizeConditions');
      expect(_patch(result, 'sizeRulesToAdd'), isEmpty);
    });
  });

  group('gender learning', () {
    test('G1: five exactly scoped corrections add a gender rule', () {
      const conditions = ProductCorrectionConditions(
        categoryId: '100',
        brand: '스톤아일랜드',
        productType: '재킷',
      );
      final result = _analyze(
        _corrections(
          field: ProductLearningField.gender,
          source: 'male',
          target: 'unisex',
          count: 5,
          prefix: 'g1',
          conditions: conditions,
        ),
      );

      final candidate = _candidate(result, ProductLearningField.gender, 'male');
      expect(candidate.decision, ProductLearningDecision.autoApply);
      expect(candidate.confirmedCorrectionCount, 5);
      expect(candidate.conditions.toJson(), conditions.toJson());
      expect(
        _patch(result, 'genderRulesToAdd').single,
        allOf(
          containsPair('source', 'male'),
          containsPair('target', 'unisex'),
          containsPair('categoryId', '100'),
          containsPair('brand', '스톤아일랜드'),
          containsPair('productType', '재킷'),
        ),
      );
    });

    test('G2: four matching scoped corrections still collect more data', () {
      final result = _analyze(
        _corrections(
          field: ProductLearningField.gender,
          source: 'male',
          target: 'unisex',
          count: 4,
          prefix: 'g2',
          conditions: const ProductCorrectionConditions(
            categoryId: '100',
            brand: '스톤아일랜드',
            productType: '재킷',
          ),
        ),
      );

      final candidate = _candidate(result, ProductLearningField.gender, 'male');
      expect(candidate.decision, ProductLearningDecision.collectMoreData);
      expect(candidate.reasonCode, 'insufficientEvidence');
      expect(_patch(result, 'genderRulesToAdd'), isEmpty);
    });
  });

  test('a learning run adds at most twenty rules across the whole patch', () {
    final corrections = <UserProductCorrectionLog>[
      for (var rule = 0; rule < 25; rule++)
        ..._corrections(
          field: ProductLearningField.brand,
          source: 'OCR Alias ${rule.toString().padLeft(2, '0')}',
          target: '스톤아일랜드',
          count: 3,
          prefix: 'limit-$rule',
        ),
    ];

    final result = _analyze(corrections);
    final patchCount = _patchKeys.fold<int>(
      0,
      (sum, key) => sum + _patch(result, key).length,
    );

    expect(patchCount, 20);
    expect(_patch(result, 'brandAliasesToAdd'), hasLength(20));
    expect(
      _patch(
        result,
        'brandAliasesToAdd',
      ).map((entry) => entry['candidateId']).toSet(),
      hasLength(20),
    );
  });

  test('candidate ordering and JSON output do not depend on input order', () {
    final corrections = <UserProductCorrectionLog>[
      ..._corrections(
        field: ProductLearningField.brand,
        source: 'Slone Island',
        target: '스톤아일랜드',
        count: 3,
        prefix: 'order-brand',
      ),
      ..._corrections(
        field: ProductLearningField.normalizedSize,
        source: 'XI',
        target: 'XL',
        count: 3,
        prefix: 'order-size',
      ),
      ..._corrections(
        field: ProductLearningField.gender,
        source: 'male',
        target: 'unisex',
        count: 5,
        prefix: 'order-gender',
        conditions: const ProductCorrectionConditions(
          categoryId: '100',
          brand: '스톤아일랜드',
          productType: '재킷',
        ),
      ),
    ];

    final forward = _analyze(corrections);
    final reverse = _analyze(corrections.reversed.toList(growable: false));

    expect(jsonEncode(reverse.toJson()), jsonEncode(forward.toJson()));
  });

  test(
    'size confidence metrics use raw size keys and raise by at most 0.05',
    () {
      final corrections = _corrections(
        field: ProductLearningField.normalizedSize,
        source: 'XI',
        target: 'XL',
        count: 3,
        prefix: 'threshold',
      );
      final logs = <ProductRecognitionLog>[
        for (var index = 0; index < 5; index++)
          ProductRecognitionLog(
            eventId: 'threshold-recognition-$index',
            productGroupId: 'threshold-product-$index',
            occurredAt: DateTime.utc(2026, 7, 1).add(Duration(minutes: index)),
            brandRaw: null,
            normalizedBrand: null,
            productType: '티셔츠',
            gender: 'female',
            categoryId: '100',
            rawSize: 'XI',
            normalizedSize: 'XI',
            recommendedSize: null,
            primaryColor: null,
            photoRoles: const {},
            fieldConfidences: const {'rawSize': 0.95, 'normalizedSize': 0.95},
            reanalysisSucceeded: false,
            promptVersion: 'prompt-v1',
            modelVersion: 'model-v1',
          ),
      ];

      final result = _analyze(corrections, recognitionLogs: logs);
      final sizeMetric = result.fieldMetrics.singleWhere(
        (metric) => metric['field'] == 'size',
      );
      expect(sizeMetric['sampleCount'], 5);
      expect(sizeMetric['correctionCount'], 3);
      expect(sizeMetric['averageConfidence'], 0.95);
      final buckets = sizeMetric['confidenceBuckets']! as List<Object?>;
      expect(
        buckets.cast<Map<String, Object?>>().last,
        containsPair('knownCorrectionCount', 3),
      );

      final adjustments = _patch(result, 'confidenceThresholdAdjustments');
      expect(adjustments, hasLength(1));
      expect(adjustments.single['field'], 'size');
      expect(adjustments.single['currentThreshold'], 0.82);
      expect(adjustments.single['proposedThreshold'], 0.87);
    },
  );

  test('image role priority is aggregated once across product conditions', () {
    final corrections = <UserProductCorrectionLog>[
      for (var index = 0; index < 5; index++)
        ..._corrections(
          field: ProductLearningField.imageRole,
          source: 'fullGarment',
          target: 'brandLabel',
          count: 1,
          prefix: 'image-role-$index',
          conditions: ProductCorrectionConditions(
            gender: index.isEven ? 'female' : 'male',
            categoryId: 'category-$index',
            brand: 'brand-$index',
            productType: 'type-$index',
          ),
        ),
    ];

    final result = _analyze(corrections);
    final candidates = result.learningCandidates
        .where((candidate) => candidate.field == ProductLearningField.imageRole)
        .toList(growable: false);
    expect(candidates, hasLength(1));
    expect(candidates.single.distinctProductGroupCount, 5);
    expect(candidates.single.decision, ProductLearningDecision.autoApply);
    expect(candidates.single.conditions.toJson().values, everyElement(isNull));
    expect(_patch(result, 'imageRoleWeightsToAdjust'), hasLength(1));
  });

  group('sensitive input handling', () {
    test(
      'unknown secret and image fields are ignored at the JSON boundary',
      () {
        const sentinels = <String>[
          r'C:\Users\private\Pictures\item.jpg',
          'data:image/jpeg;base64,PRIVATE_IMAGE_BYTES',
          'sk-proj-PRIVATE_API_KEY',
          'Bearer PRIVATE_AUTH_TOKEN',
        ];
        final baseline = _analyze(
          _jsonCorrections(includeSensitiveFields: false),
          recognitionLogs: [_jsonRecognition(includeSensitiveFields: false)],
        );
        final withSensitiveFields = _analyze(
          _jsonCorrections(includeSensitiveFields: true),
          recognitionLogs: [_jsonRecognition(includeSensitiveFields: true)],
        );
        final baselineJson = jsonEncode(baseline.toJson());
        final sensitiveJson = jsonEncode(withSensitiveFields.toJson());

        expect(sensitiveJson, baselineJson);
        for (final sentinel in sentinels) {
          expect(sensitiveJson, isNot(contains(sentinel)));
        }
      },
    );

    test(
      'path-like correction values are never copied into analyzer output',
      () {
        const privatePath = r'C:\Users\private\Pictures\item.jpg';
        final result = _analyze(
          _corrections(
            field: ProductLearningField.brand,
            source: privatePath,
            target: '스톤아일랜드',
            count: 3,
            prefix: 'sensitive-value',
          ),
        );

        expect(_stringsIn(result.toJson()), isNot(contains(privatePath)));
        expect(_patch(result, 'brandAliasesToAdd'), isEmpty);
      },
    );

    test('sensitive scoped conditions are removed from JSON candidates', () {
      const privatePath = r'C:\Users\private\Pictures\label.jpg';
      final result = _analyze(
        _corrections(
          field: ProductLearningField.gender,
          source: 'male',
          target: 'female',
          count: 5,
          prefix: 'sensitive-condition',
          conditions: const ProductCorrectionConditions(
            gender: 'female',
            categoryId: '100',
            brand: '스톤아일랜드',
            productType: privatePath,
          ),
        ),
      );

      final candidate = _candidate(result, ProductLearningField.gender, 'male');
      expect(candidate.conditions.productType, isNull);
      expect(candidate.decision, ProductLearningDecision.collectMoreData);
      expect(_stringsIn(result.toJson()), isNot(contains(privatePath)));
    });
  });
}

const _patchKeys = <String>[
  'brandAliasesToAdd',
  'ocrCorrectionsToAdd',
  'sizeRulesToAdd',
  'genderRulesToAdd',
  'imageRoleWeightsToAdjust',
  'confidenceThresholdAdjustments',
];

ProductRecognitionLearningAnalysis _analyze(
  List<UserProductCorrectionLog> corrections, {
  List<ProductRecognitionLog> recognitionLogs = const [],
}) {
  return const ProductRecognitionLearningAnalyzer().analyze(
    currentProfile: _profile(),
    recognitionLogs: recognitionLogs,
    correctionLogs: corrections,
    canonicalBrands: const {
      '스톤아일랜드',
      'Calvin Klein',
      'Armani',
      'Emporio Armani',
      'Giorgio Armani',
      'Armani Exchange',
    },
    currentBrandAliases: const {},
    canonicalCategoryIds: const {'100'},
    now: DateTime.utc(2026, 7, 30, 4),
  );
}

ProductRecognitionLearningProfile _profile() {
  return ProductRecognitionLearningProfile(
    version: 'profile-v1',
    createdAt: DateTime.utc(2026, 7, 1),
    brandAliases: const {},
    ocrCorrections: const {},
    sizeRules: const [],
    genderRules: const [],
    imageRoleWeights: const {},
    confidenceThresholds: const {
      'brand': 0.82,
      'size': 0.82,
      'gender': 0.82,
      'category': 0.82,
    },
  );
}

List<UserProductCorrectionLog> _corrections({
  required ProductLearningField field,
  required String source,
  required String target,
  required int count,
  required String prefix,
  ProductCorrectionConditions conditions = const ProductCorrectionConditions(),
}) {
  return List<UserProductCorrectionLog>.generate(count, (index) {
    return UserProductCorrectionLog(
      eventId: '$prefix-correction-$index',
      productGroupId: '$prefix-product-$index',
      occurredAt: DateTime.utc(2026, 7, 1).add(Duration(minutes: index)),
      source: ProductCorrectionSource.directEdit,
      corrections: [
        ProductFieldCorrection(
          field: field,
          beforeValue: source,
          afterValue: target,
          conditions: conditions,
          aiConfidence: 0.9,
        ),
      ],
    );
  });
}

ProductLearningCandidate _candidate(
  ProductRecognitionLearningAnalysis result,
  ProductLearningField field,
  String source,
) {
  return result.learningCandidates.singleWhere(
    (candidate) => candidate.field == field && candidate.sourceValue == source,
  );
}

List<Map<String, Object?>> _patch(
  ProductRecognitionLearningAnalysis result,
  String key,
) {
  return (result.profilePatch[key]! as List<Object?>)
      .cast<Map<String, Object?>>();
}

List<UserProductCorrectionLog> _jsonCorrections({
  required bool includeSensitiveFields,
}) {
  return List<UserProductCorrectionLog>.generate(3, (index) {
    return UserProductCorrectionLog.fromJson(<String, Object?>{
      'eventId': 'json-correction-$index',
      'productGroupId': 'json-product-$index',
      'occurredAt': '2026-07-01T00:0$index:00Z',
      'source': 'directEdit',
      'corrections': <Object?>[
        <String, Object?>{
          'field': 'brand',
          'beforeValue': 'Slone Island',
          'afterValue': '스톤아일랜드',
          'conditions': <String, Object?>{},
          'aiConfidence': 0.9,
          if (includeSensitiveFields)
            'imageBase64': 'data:image/jpeg;base64,PRIVATE_IMAGE_BYTES',
        },
      ],
      if (includeSensitiveFields)
        'originalPhotoPath': r'C:\Users\private\Pictures\item.jpg',
      if (includeSensitiveFields) 'apiKey': 'sk-proj-PRIVATE_API_KEY',
      if (includeSensitiveFields) 'authorization': 'Bearer PRIVATE_AUTH_TOKEN',
    });
  });
}

ProductRecognitionLog _jsonRecognition({required bool includeSensitiveFields}) {
  return ProductRecognitionLog.fromJson(<String, Object?>{
    'eventId': 'json-recognition',
    'productGroupId': 'json-product-0',
    'occurredAt': '2026-07-01T00:00:00Z',
    'brandRaw': 'Slone Island',
    'normalizedBrand': 'Slone Island',
    'productType': '재킷',
    'gender': 'female',
    'categoryId': '100',
    'rawSize': '90',
    'normalizedSize': '90',
    'recommendedSize': '여성 66',
    'primaryColor': '블랙',
    'photoRoles': <String, Object?>{'opaque-photo-1': 'brandLabel'},
    'fieldConfidences': <String, Object?>{'brand': 0.9},
    'reanalysisSucceeded': false,
    'promptVersion': 'prompt-v1',
    'modelVersion': 'model-v1',
    if (includeSensitiveFields)
      'originalPhotoPath': r'C:\Users\private\Pictures\item.jpg',
    if (includeSensitiveFields)
      'imageBase64': 'data:image/jpeg;base64,PRIVATE_IMAGE_BYTES',
    if (includeSensitiveFields) 'apiKey': 'sk-proj-PRIVATE_API_KEY',
    if (includeSensitiveFields) 'authorization': 'Bearer PRIVATE_AUTH_TOKEN',
  });
}

Iterable<String> _stringsIn(Object? value) sync* {
  if (value is String) {
    yield value;
  } else if (value is Map) {
    for (final entry in value.entries) {
      yield* _stringsIn(entry.key);
      yield* _stringsIn(entry.value);
    }
  } else if (value is Iterable) {
    for (final entry in value) {
      yield* _stringsIn(entry);
    }
  }
}
