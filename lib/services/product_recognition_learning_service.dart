import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:cryptography/cryptography.dart';
import 'package:path/path.dart' as p;

import '../catalog/bunjang_clothing_category.dart';
import '../config/product_auto_fill_config.dart';
import '../models/product_auto_fill.dart';
import '../models/product_listing.dart';
import '../models/product_recognition_learning.dart';
import 'product_description_normalizer.dart';

abstract interface class ProductRecognitionLearningRepository {
  Future<void> recordRecognition(
    ProductListing product,
    ProductAutoFillResult result,
    List<BunjangClothingCategory> categories,
  );

  Future<void> recordDirectCorrection(
    ProductListing before,
    ProductListing after,
  );

  Future<void> recordExportAttempt(List<ProductListing> products);

  Future<ProductRecognitionLearningAnalysis> analyze(
    List<BunjangClothingCategory> categories,
  );

  Future<ProductRecognitionLearningProfile> loadProfile();

  Future<ProductRecognitionLearningProfile> approveProposal(
    ProductRecognitionLearningAnalysis proposal,
  );

  Future<ProductRecognitionLearningProfile> activateProfileVersion(
    String version,
  );
}

final class NoOpProductRecognitionLearningRepository
    implements ProductRecognitionLearningRepository {
  const NoOpProductRecognitionLearningRepository();

  @override
  Future<void> recordRecognition(
    ProductListing product,
    ProductAutoFillResult result,
    List<BunjangClothingCategory> categories,
  ) async {}

  @override
  Future<void> recordDirectCorrection(
    ProductListing before,
    ProductListing after,
  ) async {}

  @override
  Future<void> recordExportAttempt(List<ProductListing> products) async {}

  @override
  Future<ProductRecognitionLearningAnalysis> analyze(
    List<BunjangClothingCategory> categories,
  ) async {
    return const ProductRecognitionLearningAnalyzer().analyze(
      currentProfile: _emptyProfile,
      recognitionLogs: const <ProductRecognitionLog>[],
      correctionLogs: const <UserProductCorrectionLog>[],
      canonicalBrands: const <String>{},
      currentBrandAliases: const <String, String>{},
      canonicalCategoryIds: const <String>{},
      now: _profileEpoch,
    );
  }

  @override
  Future<ProductRecognitionLearningProfile> loadProfile() async =>
      _emptyProfile;

  @override
  Future<ProductRecognitionLearningProfile> approveProposal(
    ProductRecognitionLearningAnalysis proposal,
  ) {
    throw UnsupportedError('비활성 학습 저장소는 프로필을 적용할 수 없습니다.');
  }

  @override
  Future<ProductRecognitionLearningProfile> activateProfileVersion(
    String version,
  ) async {
    if (version != _emptyProfile.version) {
      throw StateError('복구할 학습 프로필이 없습니다.');
    }
    return _emptyProfile;
  }
}

final class ProductRecognitionLearningAnalyzer {
  const ProductRecognitionLearningAnalyzer();

  ProductRecognitionLearningAnalysis analyze({
    required ProductRecognitionLearningProfile currentProfile,
    required List<ProductRecognitionLog> recognitionLogs,
    required List<UserProductCorrectionLog> correctionLogs,
    required Set<String> canonicalBrands,
    required Map<String, String> currentBrandAliases,
    required Set<String> canonicalCategoryIds,
    required DateTime now,
  }) {
    final effectiveDirectLogs = _effectiveDirectCorrectionLogs(correctionLogs);
    final directCorrections = <_CorrectionEvidence>[];
    for (final log in effectiveDirectLogs) {
      for (final correction in log.corrections) {
        final before = _usableText(correction.beforeValue);
        final after = _usableText(correction.afterValue);
        if (before == null || after == null || before == after) continue;
        final sanitizedCorrection = ProductFieldCorrection(
          field: correction.field,
          beforeValue: before,
          afterValue: after,
          conditions: _sanitizedConditions(correction.conditions),
          aiConfidence: _boundedConfidence(correction.aiConfidence),
        );
        directCorrections.add(
          _CorrectionEvidence(
            productGroupId: log.productGroupId,
            correction: sanitizedCorrection,
            sourceValue: before,
            targetValue: after,
          ),
        );
      }
    }

    final rejected = <Map<String, Object?>>[];
    final candidates = _buildCandidates(
      directCorrections,
      canonicalBrands: canonicalBrands,
      currentBrandAliases: currentBrandAliases,
      currentSizeNormalizations: currentProfile.ocrCorrections,
      canonicalCategoryIds: canonicalCategoryIds,
      rejected: rejected,
    );
    final selectedAutoCandidates = candidates
        .where(
          (candidate) =>
              candidate.decision == ProductLearningDecision.autoApply,
        )
        .take(20)
        .toList(growable: false);
    final thresholdAdjustments = _thresholdAdjustments(
      currentProfile,
      recognitionLogs,
      directCorrections,
      maximumCount: math.max(0, 20 - selectedAutoCandidates.length),
    );
    final acceptedCandidates = <ProductLearningCandidate>[
      ...selectedAutoCandidates,
      ...candidates.where(
        (candidate) => candidate.decision != ProductLearningDecision.autoApply,
      ),
    ];
    final hasChanges =
        selectedAutoCandidates.isNotEmpty || thresholdAdjustments.isNotEmpty;
    final profilePatch = _profilePatch(
      selectedAutoCandidates,
      thresholdAdjustments,
    );
    final manual = candidates
        .where(
          (candidate) =>
              candidate.decision == ProductLearningDecision.manualReview,
        )
        .toList(growable: false);
    final proposedVersion = hasChanges
        ? '${currentProfile.version}-proposal-${_versionStamp(now)}'
        : null;

    return ProductRecognitionLearningAnalysis(
      baseProfileVersion: currentProfile.version,
      proposedProfileVersion: proposedVersion,
      analysisSummary: _summary(
        recognitionLogs,
        correctionLogs,
        effectiveDirectLogs,
        directCorrections,
      ),
      fieldMetrics: _fieldMetrics(recognitionLogs, directCorrections),
      learningCandidates: List<ProductLearningCandidate>.unmodifiable(
        acceptedCandidates,
      ),
      profilePatch: profilePatch,
      rejectedCandidates: List<Map<String, Object?>>.unmodifiable(rejected),
      requiresManualReview: manual.isNotEmpty,
      reviewReasons: List<String>.unmodifiable(
        manual.map((candidate) => candidate.reasonCode).toSet(),
      ),
    );
  }

  List<UserProductCorrectionLog> _effectiveDirectCorrectionLogs(
    List<UserProductCorrectionLog> correctionLogs,
  ) {
    final byProduct = <String, List<UserProductCorrectionLog>>{};
    for (final log in correctionLogs) {
      if (!log.source.isDirectUserTruth) continue;
      byProduct
          .putIfAbsent(log.productGroupId, () => <UserProductCorrectionLog>[])
          .add(log);
    }
    final effective = <UserProductCorrectionLog>[];
    for (final logs in byProduct.values) {
      final confirmed = logs
          .where(
            (log) =>
                log.confirmation ==
                ProductCorrectionConfirmation.excelExportAttempt,
          )
          .toList(growable: false);
      if (confirmed.isEmpty) {
        effective.addAll(logs);
        continue;
      }
      effective.add(
        confirmed.reduce((latest, candidate) {
          final revisionOrder = (candidate.confirmationRevision ?? 0).compareTo(
            latest.confirmationRevision ?? 0,
          );
          if (revisionOrder != 0) {
            return revisionOrder > 0 ? candidate : latest;
          }
          final timeOrder = candidate.occurredAt.compareTo(latest.occurredAt);
          if (timeOrder != 0) return timeOrder > 0 ? candidate : latest;
          return candidate.eventId.compareTo(latest.eventId) > 0
              ? candidate
              : latest;
        }),
      );
    }
    effective.sort((left, right) {
      final productOrder = left.productGroupId.compareTo(right.productGroupId);
      if (productOrder != 0) return productOrder;
      final timeOrder = left.occurredAt.compareTo(right.occurredAt);
      return timeOrder != 0 ? timeOrder : left.eventId.compareTo(right.eventId);
    });
    return List<UserProductCorrectionLog>.unmodifiable(effective);
  }

  List<ProductLearningCandidate> _buildCandidates(
    List<_CorrectionEvidence> evidence, {
    required Set<String> canonicalBrands,
    required Map<String, String> currentBrandAliases,
    required Map<String, String> currentSizeNormalizations,
    required Set<String> canonicalCategoryIds,
    required List<Map<String, Object?>> rejected,
  }) {
    final grouped = <String, List<_CorrectionEvidence>>{};
    for (final item in evidence) {
      final correction = item.correction;
      final scopedConditions = switch (correction.field) {
        ProductLearningField.recommendedSize ||
        ProductLearningField.gender => correction.conditions.stableKey,
        _ => '',
      };
      final key = <String>[
        correction.field.storageName,
        item.sourceValue.toLowerCase(),
        scopedConditions.toLowerCase(),
      ].join('|');
      grouped.putIfAbsent(key, () => <_CorrectionEvidence>[]).add(item);
    }
    final candidates = <ProductLearningCandidate>[];
    for (final entries in grouped.values) {
      final first = entries.reduce((left, right) {
        final sourceOrder = left.sourceValue.compareTo(right.sourceValue);
        if (sourceOrder != 0) return sourceOrder <= 0 ? left : right;
        return left.correction.conditions.stableKey.compareTo(
                  right.correction.conditions.stableKey,
                ) <=
                0
            ? left
            : right;
      });
      final targets = <String, Set<String>>{};
      for (final entry in entries) {
        targets
            .putIfAbsent(entry.targetValue, () => <String>{})
            .add(entry.productGroupId);
      }
      final rankedTargets = targets.entries.toList(growable: false)
        ..sort((left, right) {
          final count = right.value.length.compareTo(left.value.length);
          return count != 0 ? count : left.key.compareTo(right.key);
        });
      final winner = rankedTargets.first;
      final allGroups = entries.map((entry) => entry.productGroupId).toSet();
      final conflictingGroups = <String>{
        for (final target in targets.entries)
          if (target.key != winner.key) ...target.value,
      };
      final confirmed = winner.value.difference(conflictingGroups).length;
      final conflict = conflictingGroups.length;
      final agreement = allGroups.isEmpty ? 0.0 : confirmed / allGroups.length;
      final field = first.correction.field;
      final conditions = switch (field) {
        ProductLearningField.recommendedSize || ProductLearningField.gender =>
          _sanitizedConditions(first.correction.conditions),
        _ => const ProductCorrectionConditions(),
      };
      final minimum = switch (field) {
        ProductLearningField.brand => 3,
        ProductLearningField.rawSize ||
        ProductLearningField.normalizedSize => 3,
        ProductLearningField.recommendedSize => 5,
        ProductLearningField.gender => 5,
        ProductLearningField.imageRole => 5,
        _ => 3,
      };
      final evaluation = _decision(
        field: field,
        source: first.sourceValue,
        target: winner.key,
        conditions: conditions,
        confirmed: confirmed,
        conflicts: conflict,
        agreement: agreement,
        canonicalBrands: canonicalBrands,
        currentBrandAliases: currentBrandAliases,
        currentSizeNormalizations: currentSizeNormalizations,
        canonicalCategoryIds: canonicalCategoryIds,
        minimum: minimum,
      );
      if (evaluation.decision == ProductLearningDecision.reject) {
        rejected.add(<String, Object?>{
          'field': field.storageName,
          'sourceValue': first.sourceValue,
          'targetValue': winner.key,
          'reasonCode': evaluation.reasonCode,
        });
      }
      candidates.add(
        ProductLearningCandidate(
          candidateId: _candidateId(
            field,
            first.sourceValue,
            winner.key,
            conditions,
          ),
          field: field,
          candidateType: _candidateType(field),
          sourceValue: first.sourceValue,
          targetValue: winner.key,
          conditions: conditions,
          distinctProductGroupCount: allGroups.length,
          confirmedCorrectionCount: confirmed,
          conflictingCorrectionCount: conflict,
          agreementRate: _roundRate(agreement),
          confidence: _roundRate(agreement * math.min(1, confirmed / minimum)),
          decision: evaluation.decision,
          reasonCode: evaluation.reasonCode,
        ),
      );
    }
    candidates.sort((left, right) {
      final decision = _decisionRank(
        left.decision,
      ).compareTo(_decisionRank(right.decision));
      if (decision != 0) return decision;
      final count = right.confirmedCorrectionCount.compareTo(
        left.confirmedCorrectionCount,
      );
      return count != 0 ? count : left.candidateId.compareTo(right.candidateId);
    });
    return candidates;
  }

  _Decision _decision({
    required ProductLearningField field,
    required String source,
    required String target,
    required ProductCorrectionConditions conditions,
    required int confirmed,
    required int conflicts,
    required double agreement,
    required Set<String> canonicalBrands,
    required Map<String, String> currentBrandAliases,
    required Map<String, String> currentSizeNormalizations,
    required Set<String> canonicalCategoryIds,
    required int minimum,
  }) {
    if (field == ProductLearningField.category) {
      if (!canonicalCategoryIds.contains(target)) {
        return const _Decision(
          ProductLearningDecision.reject,
          'unknownCanonicalCategory',
        );
      }
      return const _Decision(
        ProductLearningDecision.manualReview,
        'officialCategoryIsImmutable',
      );
    }
    if (field == ProductLearningField.brand) {
      if (!canonicalBrands.contains(target)) {
        return const _Decision(
          ProductLearningDecision.manualReview,
          'unknownCanonicalBrand',
        );
      }
      if (_armaniFamilyConflict(source, target)) {
        return const _Decision(
          ProductLearningDecision.manualReview,
          'brandFamilyConflict',
        );
      }
      if (currentBrandAliases[source.toLowerCase()] == target) {
        return const _Decision(
          ProductLearningDecision.reject,
          'alreadyKnownRule',
        );
      }
    }
    if (field == ProductLearningField.rawSize ||
        field == ProductLearningField.normalizedSize) {
      final existing = _caseInsensitiveValue(currentSizeNormalizations, source);
      if (existing != null) {
        if (_normalized(existing)?.toLowerCase() == target.toLowerCase()) {
          return const _Decision(
            ProductLearningDecision.reject,
            'alreadyKnownRule',
          );
        }
        return const _Decision(
          ProductLearningDecision.manualReview,
          'existingSizeRuleConflict',
        );
      }
      if (!_isSupportedSizeOcrCorrection(source, target)) {
        return const _Decision(
          ProductLearningDecision.manualReview,
          'ambiguousSizeCorrection',
        );
      }
    }
    if (field == ProductLearningField.gender) {
      if (!const {'female', 'male', 'unisex', 'unknown'}.contains(target)) {
        return const _Decision(ProductLearningDecision.reject, 'invalidGender');
      }
      if (conditions.categoryId == null ||
          conditions.brand == null ||
          conditions.productType == null) {
        return const _Decision(
          ProductLearningDecision.collectMoreData,
          'missingScopedConditions',
        );
      }
    }
    if (field == ProductLearningField.recommendedSize) {
      final gender = conditions.gender;
      if (gender == null ||
          gender == 'unknown' ||
          gender == 'unisex' ||
          conditions.categoryId == null ||
          conditions.brand == null ||
          conditions.productType == null) {
        return const _Decision(
          ProductLearningDecision.collectMoreData,
          'missingSizeConditions',
        );
      }
    }
    if (field == ProductLearningField.color) {
      return const _Decision(
        ProductLearningDecision.reject,
        'normalizationStatisticsOnly',
      );
    }
    if (field == ProductLearningField.productType) {
      return const _Decision(
        ProductLearningDecision.manualReview,
        'manualRuleType',
      );
    }
    if (field == ProductLearningField.imageRole &&
        !const {
          'fullGarment',
          'brandLabel',
          'sizeLabel',
          'careLabel',
          'defect',
          'unknown',
        }.contains(target)) {
      return const _Decision(
        ProductLearningDecision.reject,
        'invalidImageRole',
      );
    }
    if (conflicts > 0) {
      return const _Decision(
        ProductLearningDecision.manualReview,
        'conflictingEvidence',
      );
    }
    if (confirmed < minimum) {
      return const _Decision(
        ProductLearningDecision.collectMoreData,
        'insufficientEvidence',
      );
    }
    if (agreement < 0.90) {
      return const _Decision(
        ProductLearningDecision.manualReview,
        'lowAgreement',
      );
    }
    return const _Decision(
      ProductLearningDecision.autoApply,
      'meetsAutoApplyCriteria',
    );
  }

  List<Map<String, Object?>> _thresholdAdjustments(
    ProductRecognitionLearningProfile profile,
    List<ProductRecognitionLog> recognitionLogs,
    List<_CorrectionEvidence> corrections, {
    required int maximumCount,
  }) {
    if (maximumCount <= 0) return const <Map<String, Object?>>[];
    final adjustments = <Map<String, Object?>>[];
    final fields = <ProductLearningField>[
      ProductLearningField.brand,
      ProductLearningField.rawSize,
      ProductLearningField.gender,
      ProductLearningField.category,
    ];
    for (final field in fields) {
      final name = field == ProductLearningField.rawSize
          ? 'size'
          : field.storageName;
      final current = (profile.confidenceThresholds[name] ?? 0.82).clamp(
        0.70,
        1.0,
      );
      final highConfidenceGroups = <String>{
        for (final log in recognitionLogs)
          if ((_confidenceForField(log, field) ?? -1) >= current)
            log.productGroupId,
      };
      final highConfidenceCorrectionGroups = <String>{
        for (final entry in corrections)
          if (_matchesMetricField(entry.correction.field, field) &&
              (entry.correction.aiConfidence ?? -1) >= current)
            entry.productGroupId,
      }.intersection(highConfidenceGroups);
      final highConfidenceSamples = highConfidenceGroups.length;
      final highConfidenceCorrections = highConfidenceCorrectionGroups.length;
      if (highConfidenceSamples < 5 ||
          highConfidenceCorrections < 3 ||
          highConfidenceCorrections / highConfidenceSamples < 0.20) {
        continue;
      }
      final proposed = math.min(1.0, current + 0.05);
      if (proposed <= current) continue;
      adjustments.add(<String, Object?>{
        'field': name,
        'currentThreshold': _roundRate(current),
        'proposedThreshold': _roundRate(proposed),
        'evidenceCount': highConfidenceCorrections,
        'reasonCode': 'highConfidenceCorrectionRate',
      });
      if (adjustments.length == maximumCount) break;
    }
    return adjustments;
  }

  Map<String, Object?> _profilePatch(
    List<ProductLearningCandidate> candidates,
    List<Map<String, Object?>> thresholdAdjustments,
  ) {
    final auto = candidates.where(
      (candidate) => candidate.decision == ProductLearningDecision.autoApply,
    );
    return <String, Object?>{
      'brandAliasesToAdd': [
        for (final candidate in auto)
          if (candidate.field == ProductLearningField.brand)
            <String, Object?>{
              'candidateId': candidate.candidateId,
              'source': candidate.sourceValue,
              'targetCanonicalBrand': candidate.targetValue,
              'evidenceCount': candidate.confirmedCorrectionCount,
              'agreementRate': candidate.agreementRate,
            },
      ],
      'ocrCorrectionsToAdd': [
        for (final candidate in auto)
          if (candidate.field == ProductLearningField.rawSize ||
              candidate.field == ProductLearningField.normalizedSize)
            <String, Object?>{
              'candidateId': candidate.candidateId,
              'field': 'size',
              'source': candidate.sourceValue,
              'target': candidate.targetValue,
              'evidenceCount': candidate.confirmedCorrectionCount,
              'agreementRate': candidate.agreementRate,
            },
      ],
      'sizeRulesToAdd': [
        for (final candidate in auto)
          if (candidate.field == ProductLearningField.recommendedSize)
            <String, Object?>{
              'candidateId': candidate.candidateId,
              'rawSize': candidate.sourceValue,
              'normalizedSize': candidate.sourceValue,
              'recommendedSize': candidate.targetValue,
              ...candidate.conditions.toJson(),
              'evidenceCount': candidate.confirmedCorrectionCount,
              'agreementRate': candidate.agreementRate,
            },
      ],
      'genderRulesToAdd': [
        for (final candidate in auto)
          if (candidate.field == ProductLearningField.gender)
            <String, Object?>{
              'candidateId': candidate.candidateId,
              'source': candidate.sourceValue,
              'target': candidate.targetValue,
              ...candidate.conditions.toJson(),
              'evidenceCount': candidate.confirmedCorrectionCount,
              'agreementRate': candidate.agreementRate,
            },
      ],
      'imageRoleWeightsToAdjust': [
        for (final candidate in auto)
          if (candidate.field == ProductLearningField.imageRole)
            <String, Object?>{
              'candidateId': candidate.candidateId,
              'role': candidate.targetValue,
              'direction': 'increasePriority',
              'maximumDelta': 0.05,
              'evidenceCount': candidate.confirmedCorrectionCount,
              'agreementRate': candidate.agreementRate,
            },
      ],
      'confidenceThresholdAdjustments': thresholdAdjustments,
    };
  }

  Map<String, Object?> _summary(
    List<ProductRecognitionLog> recognitionLogs,
    List<UserProductCorrectionLog> correctionLogs,
    List<UserProductCorrectionLog> effectiveDirectLogs,
    List<_CorrectionEvidence> corrections,
  ) {
    double rate(Iterable<ProductLearningField> fields) {
      final sampleGroups = <String>{
        for (final log in recognitionLogs)
          if (fields.any((field) => log.valueFor(field) != null))
            log.productGroupId,
      };
      final correctedGroups = <String>{
        for (final entry in corrections)
          if (fields.contains(entry.correction.field)) entry.productGroupId,
      }.intersection(sampleGroups);
      return _roundRate(
        sampleGroups.isEmpty ? 0 : correctedGroups.length / sampleGroups.length,
      );
    }

    int validCorrectionCount(UserProductCorrectionLog log) {
      return log.corrections.where((correction) {
        final before = _usableText(correction.beforeValue);
        final after = _usableText(correction.afterValue);
        return before != null && after != null && before != after;
      }).length;
    }

    Iterable<UserProductCorrectionLog> logsForSource(
      ProductCorrectionSource source,
    ) {
      return source.isDirectUserTruth
          ? effectiveDirectLogs
          : correctionLogs.where((log) => log.source == source);
    }

    final evidenceBySource = <String, Object?>{
      for (final source in ProductCorrectionSource.values)
        source.storageName: <String, Object?>{
          'eventCount': logsForSource(source).length,
          'weight': source.weight,
          'weightedCorrectionCount': _roundEvidence(
            logsForSource(source).fold<double>(
              0,
              (total, log) => total + validCorrectionCount(log) * source.weight,
            ),
          ),
        },
    };

    return <String, Object?>{
      'recognitionLogCount': recognitionLogs.length,
      'userCorrectionLogCount': effectiveDirectLogs
          .where((log) => validCorrectionCount(log) > 0)
          .length,
      'recordedDirectEditEventCount': correctionLogs
          .where((log) => log.source.isDirectUserTruth)
          .length,
      'effectiveDirectCorrectionLogCount': effectiveDirectLogs.length,
      'exportAttemptConfirmedProductCount': effectiveDirectLogs
          .where(
            (log) =>
                log.confirmation ==
                    ProductCorrectionConfirmation.excelExportAttempt &&
                validCorrectionCount(log) > 0,
          )
          .map((log) => log.productGroupId)
          .toSet()
          .length,
      'distinctProductGroupCount': <String>{
        for (final log in recognitionLogs) log.productGroupId,
        for (final log in correctionLogs) log.productGroupId,
      }.length,
      'brandCorrectionRate': rate(const [ProductLearningField.brand]),
      'sizeCorrectionRate': rate(const [
        ProductLearningField.rawSize,
        ProductLearningField.normalizedSize,
        ProductLearningField.recommendedSize,
      ]),
      'genderCorrectionRate': rate(const [ProductLearningField.gender]),
      'categoryCorrectionRate': rate(const [ProductLearningField.category]),
      'colorCorrectionRate': rate(const [ProductLearningField.color]),
      'ruleEvidenceSource': ProductCorrectionSource.directEdit.storageName,
      'evidenceBySource': evidenceBySource,
    };
  }

  List<Map<String, Object?>> _fieldMetrics(
    List<ProductRecognitionLog> recognitionLogs,
    List<_CorrectionEvidence> corrections,
  ) {
    const fields = <ProductLearningField>[
      ProductLearningField.brand,
      ProductLearningField.rawSize,
      ProductLearningField.gender,
      ProductLearningField.category,
      ProductLearningField.color,
    ];
    return <Map<String, Object?>>[
      for (final field in fields)
        _metric(
          field,
          recognitionLogs,
          corrections,
          metricName: field == ProductLearningField.rawSize
              ? 'size'
              : field.storageName,
        ),
      _photoRoleMetric(recognitionLogs),
    ];
  }

  Map<String, Object?> _metric(
    ProductLearningField field,
    List<ProductRecognitionLog> recognitionLogs,
    List<_CorrectionEvidence> corrections, {
    required String metricName,
  }) {
    final latest = _latestByProductGroup(recognitionLogs);
    final samples = latest.values
        .where((log) => log.valueFor(field) != null)
        .toList(growable: false);
    final correctionGroups = <String>{
      for (final entry in corrections)
        if (_matchesMetricField(entry.correction.field, field))
          entry.productGroupId,
    }.intersection(samples.map((log) => log.productGroupId).toSet());
    final confidences = samples
        .map((log) => _confidenceForField(log, field))
        .whereType<double>()
        .toList(growable: false);
    final retries = recognitionLogs
        .where((log) => _retryOutcomeForField(log, field) != null)
        .toList(growable: false);
    return <String, Object?>{
      'field': metricName,
      'sampleCount': samples.length,
      'correctionCount': correctionGroups.length,
      'correctionRate': _roundRate(
        samples.isEmpty ? 0 : correctionGroups.length / samples.length,
      ),
      'averageConfidence': _roundRate(
        confidences.isEmpty
            ? 0
            : confidences.reduce((left, right) => left + right) /
                  confidences.length,
      ),
      'retrySuccessRate': _roundRate(
        retries.isEmpty
            ? 0
            : retries
                      .where((log) => _retryOutcomeForField(log, field) == true)
                      .length /
                  retries.length,
      ),
      'confidenceBuckets': _confidenceBuckets(field, samples, correctionGroups),
    };
  }

  List<Map<String, Object?>> _confidenceBuckets(
    ProductLearningField field,
    List<ProductRecognitionLog> samples,
    Set<String> correctionGroups,
  ) {
    const buckets = <(double, double, bool, String)>[
      (0, 0.60, false, '0.00-0.59'),
      (0.60, 0.82, false, '0.60-0.81'),
      (0.82, 1, true, '0.82-1.00'),
    ];
    return <Map<String, Object?>>[
      for (final bucket in buckets)
        (() {
          final members = samples
              .where((log) {
                final confidence = _confidenceForField(log, field);
                return confidence != null &&
                    confidence >= bucket.$1 &&
                    (bucket.$3
                        ? confidence <= bucket.$2
                        : confidence < bucket.$2);
              })
              .toList(growable: false);
          final corrected = members
              .where((log) => correctionGroups.contains(log.productGroupId))
              .length;
          return <String, Object?>{
            'range': bucket.$4,
            'sampleCount': members.length,
            'knownCorrectionCount': corrected,
            'knownCorrectionRate': _roundRate(
              members.isEmpty ? 0 : corrected / members.length,
            ),
          };
        })(),
    ];
  }

  Map<String, Object?> _photoRoleMetric(
    List<ProductRecognitionLog> recognitionLogs,
  ) {
    const roles = <String>[
      'fullGarment',
      'brandLabel',
      'sizeLabel',
      'careLabel',
      'defect',
      'unknown',
    ];
    final latest = _latestByProductGroup(recognitionLogs).values;
    return <String, Object?>{
      'field': 'photoRole',
      'roles': [
        for (final role in roles)
          (() {
            final groups = latest
                .where((log) => log.photoRoles.values.contains(role))
                .toList(growable: false);
            return <String, Object?>{
              'role': role,
              'sampleCount': groups.length,
              'brandDetectedCount': groups
                  .where((log) => log.normalizedBrand != null)
                  .length,
              'sizeDetectedCount': groups
                  .where(
                    (log) => log.rawSize != null || log.normalizedSize != null,
                  )
                  .length,
            };
          })(),
      ],
    };
  }

  Map<String, ProductRecognitionLog> _latestByProductGroup(
    List<ProductRecognitionLog> recognitionLogs,
  ) {
    final latest = <String, ProductRecognitionLog>{};
    for (final log in recognitionLogs) {
      final previous = latest[log.productGroupId];
      if (previous == null || log.occurredAt.isAfter(previous.occurredAt)) {
        latest[log.productGroupId] = log;
      }
    }
    return latest;
  }

  bool _matchesMetricField(
    ProductLearningField correctionField,
    ProductLearningField metricField,
  ) {
    if (metricField == ProductLearningField.rawSize) {
      return correctionField == ProductLearningField.rawSize ||
          correctionField == ProductLearningField.normalizedSize ||
          correctionField == ProductLearningField.recommendedSize;
    }
    return correctionField == metricField;
  }

  double? _confidenceForField(
    ProductRecognitionLog log,
    ProductLearningField field,
  ) {
    return switch (field) {
      ProductLearningField.rawSize =>
        log.fieldConfidences['rawSize'] ??
            log.fieldConfidences['normalizedSize'] ??
            log.fieldConfidences['size'],
      ProductLearningField.normalizedSize =>
        log.fieldConfidences['normalizedSize'] ??
            log.fieldConfidences['rawSize'] ??
            log.fieldConfidences['size'],
      ProductLearningField.recommendedSize =>
        log.fieldConfidences['recommendedSize'],
      ProductLearningField.color => log.fieldConfidences['color'],
      _ => log.fieldConfidences[field.storageName],
    };
  }

  bool? _retryOutcomeForField(
    ProductRecognitionLog log,
    ProductLearningField field,
  ) {
    final keys = field == ProductLearningField.rawSize
        ? const <String>['rawSize', 'normalizedSize', 'recommendedSize']
        : <String>[field.storageName];
    final outcomes = <bool>[
      for (final key in keys)
        if (log.reanalysisOutcomes.containsKey(key))
          log.reanalysisOutcomes[key]!,
    ];
    return outcomes.isEmpty ? null : outcomes.every((success) => success);
  }

  static String _candidateType(ProductLearningField field) => switch (field) {
    ProductLearningField.brand => 'brandAlias',
    ProductLearningField.rawSize ||
    ProductLearningField.normalizedSize => 'ocrCorrection',
    ProductLearningField.recommendedSize => 'sizeRule',
    ProductLearningField.gender => 'genderRule',
    ProductLearningField.category => 'categoryCorrection',
    ProductLearningField.color => 'colorNormalization',
    ProductLearningField.productType => 'productTypeRule',
    ProductLearningField.imageRole => 'imageRoleWeight',
  };

  static int _decisionRank(ProductLearningDecision decision) =>
      switch (decision) {
        ProductLearningDecision.autoApply => 0,
        ProductLearningDecision.manualReview => 1,
        ProductLearningDecision.collectMoreData => 2,
        ProductLearningDecision.reject => 3,
      };
}

final class LocalProductRecognitionLearningService
    implements ProductRecognitionLearningRepository {
  LocalProductRecognitionLearningService({
    String? dataDirectory,
    ProductRecognitionLearningAnalyzer? analyzer,
    DateTime Function()? clock,
  }) : dataDirectory = dataDirectory ?? _defaultDataDirectory(),
       analyzer = analyzer ?? const ProductRecognitionLearningAnalyzer(),
       clock = clock ?? DateTime.now;

  final String dataDirectory;
  final ProductRecognitionLearningAnalyzer analyzer;
  final DateTime Function() clock;
  Future<void> _writeTail = Future<void>.value();
  final Map<String, Future<void>> _pendingProductOperations =
      <String, Future<void>>{};

  String get rootPath =>
      p.join(dataDirectory, 'product-recognition-learning-v1');
  String get sessionsPath => p.join(rootPath, 'sessions');
  String get profilesPath => p.join(rootPath, 'profiles');
  String get proposalsPath => p.join(rootPath, 'proposals');
  String get statePath => p.join(rootPath, 'state', 'current-profile.json');

  @override
  Future<void> recordRecognition(
    ProductListing product,
    ProductAutoFillResult result,
    List<BunjangClothingCategory> categories,
  ) {
    return _enqueueProductOperation(
      product.sourceSignature,
      () => _recordRecognition(product, result, categories),
    );
  }

  Future<void> _enqueueProductOperation(
    String sourceSignature,
    Future<void> Function() operation,
  ) async {
    final previous = _pendingProductOperations[sourceSignature];
    late final Future<void> tracked;
    tracked = _runProductOperation(previous, operation).whenComplete(() {
      if (identical(_pendingProductOperations[sourceSignature], tracked)) {
        _pendingProductOperations.remove(sourceSignature);
      }
    });
    _pendingProductOperations[sourceSignature] = tracked;
    return tracked;
  }

  Future<void> _runProductOperation(
    Future<void>? previous,
    Future<void> Function() operation,
  ) async {
    if (previous != null) {
      try {
        await previous;
      } on Object {
        // A failed earlier event must not block later events for the product.
      }
    }
    await operation();
  }

  Future<void> _recordRecognition(
    ProductListing product,
    ProductAutoFillResult result,
    List<BunjangClothingCategory> categories,
  ) async {
    final productKey = await _productKey(product.sourceSignature);
    final category = categories.cast<BunjangClothingCategory?>().firstWhere(
      (candidate) => candidate?.categoryId == result.categoryId,
      orElse: () => null,
    );
    final normalizedBrand = _usableText(
      ProductDescriptionNormalizer.brand(result.brand),
    );
    final brandRaw = _usableText(result.rawBrand);
    final productType = _usableText(result.productType);
    final gender = switch (result.gender) {
      ProductDetectedGender.female => 'female',
      ProductDetectedGender.male => 'male',
      ProductDetectedGender.unisex => 'unisex',
      ProductDetectedGender.review => 'unknown',
    };
    final categoryId = _usableText(category?.categoryId);
    final rawSize = _usableText(result.rawSize);
    final normalizedSize = _usableText(result.size);
    final recommendedSize = _usableText(result.recommendedSize);
    final primaryColor = _usableText(result.primaryColor);
    final photoRoles = <String, String>{
      for (
        var index = 0;
        index < math.min(3, result.photoRoles.length);
        index++
      )
        if (_allowedPhotoRoles.contains(result.photoRoles[index]))
          '${index + 1}': result.photoRoles[index],
    };
    final fieldConfidences = <String, double>{};
    for (final entry in result.fieldConfidences.entries) {
      final confidence = _boundedConfidence(entry.value);
      if (_allowedFieldConfidenceNames.contains(entry.key) &&
          confidence != null) {
        fieldConfidences[entry.key] = confidence;
      }
    }
    final categoryConfidence = _boundedConfidence(
      result.fieldConfidences['category'] ?? result.confidence,
    );
    if (categoryConfidence != null) {
      fieldConfidences['category'] = categoryConfidence;
    }
    final now = clock().toUtc();
    final previousRecognition = await _latestRecognition(productKey);
    final correctedFields = previousRecognition == null
        ? const <ProductFieldCorrection>[]
        : await _correctionsForRecognition(
            productKey,
            previousRecognition.eventId,
          );
    Object? recognizedValue(ProductLearningField field) => switch (field) {
      ProductLearningField.brand => normalizedBrand ?? brandRaw,
      ProductLearningField.productType => productType,
      ProductLearningField.gender => gender,
      ProductLearningField.category => categoryId,
      ProductLearningField.rawSize => normalizedSize ?? rawSize,
      ProductLearningField.normalizedSize => normalizedSize,
      ProductLearningField.recommendedSize => recommendedSize,
      ProductLearningField.color => primaryColor,
      ProductLearningField.imageRole => photoRoles,
    };
    final reanalysisOutcomes = <String, bool>{};
    for (final correction in correctedFields) {
      final expected = _usableText(correction.afterValue);
      final recognized = recognizedValue(correction.field);
      final success =
          expected != null &&
          (correction.field == ProductLearningField.imageRole
              ? photoRoles.values.contains(expected)
              : _learningValuesEqual(recognized?.toString(), expected));
      reanalysisOutcomes[correction.field.storageName] = success;
    }
    final log = ProductRecognitionLog(
      eventId: 'recognition-${now.microsecondsSinceEpoch}',
      productGroupId: productKey,
      occurredAt: now,
      brandRaw: brandRaw,
      normalizedBrand: normalizedBrand,
      productType: productType,
      gender: gender,
      categoryId: categoryId,
      rawSize: rawSize,
      normalizedSize: normalizedSize,
      recommendedSize: recommendedSize,
      primaryColor: primaryColor,
      photoRoles: photoRoles,
      fieldConfidences: Map<String, double>.unmodifiable(fieldConfidences),
      isReanalysis: previousRecognition != null,
      reanalysisSucceeded:
          reanalysisOutcomes.isNotEmpty &&
          reanalysisOutcomes.values.every((success) => success),
      reanalysisOutcomes: Map<String, bool>.unmodifiable(reanalysisOutcomes),
      promptVersion: ProductAutoFillConfig.promptVersion,
      modelVersion: ProductAutoFillConfig.model,
    );
    await _appendSessionLine(
      productKey,
      fileName: 'recognition.jsonl',
      value: log.toJson(),
      occurredAt: now,
    );
  }

  @override
  Future<void> recordDirectCorrection(
    ProductListing before,
    ProductListing after,
  ) {
    if (before.sourceSignature != after.sourceSignature) {
      return Future<void>.value();
    }
    return _enqueueProductOperation(
      before.sourceSignature,
      () => _recordDirectCorrection(before, after),
    );
  }

  Future<void> _recordDirectCorrection(
    ProductListing before,
    ProductListing after,
  ) async {
    if (before.sourceSignature != after.sourceSignature ||
        before.autoFillConfidence == null ||
        (before.autoFillStatus != ProductAutoFillStatus.applied &&
            before.autoFillStatus != ProductAutoFillStatus.reviewRequired)) {
      return;
    }
    await _writeTail;
    final productKey = await _productKey(before.sourceSignature);
    final latest = await _latestRecognition(productKey);
    if (latest == null) return;
    final conditions = ProductCorrectionConditions(
      gender: latest.gender,
      categoryId: latest.categoryId,
      brand: latest.normalizedBrand,
      productType: latest.productType,
    );
    final corrections = <ProductFieldCorrection>[];
    if (before.categoryId != after.categoryId &&
        !before.manuallyEditedFields.contains(ProductListingField.category)) {
      final beforeCategory = _usableText(latest.categoryId);
      final afterCategory = _usableText(after.categoryId);
      if (afterCategory != null) {
        corrections.add(
          ProductFieldCorrection(
            field: ProductLearningField.category,
            beforeValue: beforeCategory,
            afterValue: afterCategory,
            conditions: conditions,
            aiConfidence: latest.fieldConfidences['category'],
          ),
        );
      }
    }
    if (_normalized(before.size) != _normalized(after.size) &&
        !before.manuallyEditedFields.contains(ProductListingField.size)) {
      final rawSize = _usableText(latest.rawSize);
      final normalizedSize = _usableText(latest.normalizedSize);
      final afterSize = _usableText(after.size);
      if (afterSize != null) {
        corrections.add(
          ProductFieldCorrection(
            field: rawSize == null
                ? ProductLearningField.normalizedSize
                : ProductLearningField.rawSize,
            beforeValue: rawSize ?? normalizedSize,
            afterValue: afterSize,
            conditions: conditions,
            aiConfidence: rawSize == null
                ? latest.fieldConfidences['normalizedSize']
                : latest.fieldConfidences['rawSize'],
          ),
        );
      }
    }
    if (corrections.isEmpty) return;
    final now = clock().toUtc();
    final log = UserProductCorrectionLog(
      eventId: 'correction-${now.microsecondsSinceEpoch}',
      productGroupId: productKey,
      occurredAt: now,
      source: ProductCorrectionSource.directEdit,
      recognitionEventId: latest.eventId,
      corrections: corrections,
    );
    await _appendSessionLine(
      productKey,
      fileName: 'corrections.jsonl',
      value: log.toJson(),
      occurredAt: now,
    );
  }

  @override
  Future<void> recordExportAttempt(List<ProductListing> products) async {
    final editedProducts = List<ProductListing>.unmodifiable(
      products.where((product) => product.manuallyEditedFields.isNotEmpty),
    );
    await Future.wait<void>([
      for (final product in editedProducts)
        _enqueueProductOperation(
          product.sourceSignature,
          () => _recordExportAttempt(product),
        ),
    ]);
  }

  Future<void> _recordExportAttempt(ProductListing product) async {
    if (product.manuallyEditedFields.isEmpty) return;
    await _writeTail;
    final productKey = await _productKey(product.sourceSignature);
    final latest = await _latestRecognition(productKey);
    final conditions = _sanitizedConditions(
      ProductCorrectionConditions(
        gender: latest?.gender,
        categoryId: latest?.categoryId,
        brand: latest?.normalizedBrand,
        productType: latest?.productType,
      ),
    );
    final corrections = <ProductFieldCorrection>[];
    if (product.manuallyEditedFields.contains(ProductListingField.category)) {
      final beforeCategory = _usableText(latest?.categoryId);
      final afterCategory = _usableText(product.categoryId);
      if (afterCategory != null && beforeCategory != afterCategory) {
        corrections.add(
          ProductFieldCorrection(
            field: ProductLearningField.category,
            beforeValue: beforeCategory,
            afterValue: afterCategory,
            conditions: conditions,
            aiConfidence: _boundedConfidence(
              latest?.fieldConfidences['category'],
            ),
          ),
        );
      }
    }
    if (product.manuallyEditedFields.contains(ProductListingField.size)) {
      final rawSize = _usableText(latest?.rawSize);
      final normalizedSize = _usableText(latest?.normalizedSize);
      final beforeSize = rawSize ?? normalizedSize;
      final afterSize = _usableText(product.size);
      if (afterSize != null && beforeSize != afterSize) {
        corrections.add(
          ProductFieldCorrection(
            field: rawSize == null
                ? ProductLearningField.normalizedSize
                : ProductLearningField.rawSize,
            beforeValue: beforeSize,
            afterValue: afterSize,
            conditions: conditions,
            aiConfidence: _boundedConfidence(
              latest?.fieldConfidences[rawSize == null
                  ? 'normalizedSize'
                  : 'rawSize'],
            ),
          ),
        );
      }
    }
    final confirmedFields = <String>[
      if (product.manuallyEditedFields.contains(ProductListingField.category))
        ProductLearningField.category.storageName,
      if (product.manuallyEditedFields.contains(ProductListingField.size))
        ProductLearningField.normalizedSize.storageName,
    ]..sort();
    final fingerprintPayload = jsonEncode(
      _canonicalJsonValue(<String, Object?>{
        'productGroupId': productKey,
        'recognitionEventId': latest?.eventId,
        'confirmedFields': confirmedFields,
        'corrections': [
          for (final correction in corrections) correction.toJson(),
        ],
      }),
    );
    final stateFingerprint = await _productKey(fingerprintPayload);
    final previousConfirmation = await _latestExportConfirmation(productKey);
    if (previousConfirmation?.log.stateFingerprint == stateFingerprint) return;
    final confirmationRevision = (previousConfirmation?.revision ?? 0) + 1;
    final eventId =
        'export-attempt-$confirmationRevision-'
        '${stateFingerprint.substring(0, 16)}';
    final now = clock().toUtc();
    final log = UserProductCorrectionLog(
      eventId: eventId,
      productGroupId: productKey,
      occurredAt: now,
      source: ProductCorrectionSource.directEdit,
      recognitionEventId: latest?.eventId,
      confirmation: ProductCorrectionConfirmation.excelExportAttempt,
      confirmationRevision: confirmationRevision,
      stateFingerprint: stateFingerprint,
      corrections: List<ProductFieldCorrection>.unmodifiable(corrections),
    );
    await _appendSessionLine(
      productKey,
      fileName: 'corrections.jsonl',
      value: log.toJson(),
      occurredAt: now,
    );
  }

  @override
  Future<ProductRecognitionLearningAnalysis> analyze(
    List<BunjangClothingCategory> categories,
  ) async {
    final pending = _pendingProductOperations.values.toList(growable: false);
    for (final operation in pending) {
      try {
        await operation;
      } on Object {
        // Failed optional log events are excluded from this analysis.
      }
    }
    await _writeTail;
    final profile = await loadProfile();
    final recognitionLogs = await _loadRecognitionLogs();
    final correctionLogs = await _loadCorrectionLogs();
    final result = analyzer.analyze(
      currentProfile: profile,
      recognitionLogs: recognitionLogs,
      correctionLogs: correctionLogs,
      canonicalBrands: ProductDescriptionNormalizer
          .canonicalBrandDictionary
          .values
          .toSet(),
      currentBrandAliases: <String, String>{
        ...ProductDescriptionNormalizer.brandAliases,
        ...profile.brandAliases,
      },
      canonicalCategoryIds: categories
          .map((category) => category.categoryId)
          .toSet(),
      now: clock().toUtc(),
    );
    final version = result.proposedProfileVersion;
    if (version != null) {
      await _writeImmutableJson(
        File(p.join(proposalsPath, '${_safeName(version)}.json')),
        result.toJson(),
      );
    }
    return result;
  }

  @override
  Future<ProductRecognitionLearningProfile> loadProfile() async {
    final builtIn = _builtInProfile();
    try {
      final state = File(statePath);
      if (!await state.exists()) {
        await _ensureProfileFile(builtIn);
        return builtIn;
      }
      final decoded = jsonDecode(await state.readAsString());
      if (decoded is! Map || decoded['schemaVersion'] != 1) return builtIn;
      final version = decoded['version']?.toString() ?? '';
      if (!_isSafeVersion(version)) return builtIn;
      final profileFile = File(
        p.join(profilesPath, '${_safeName(version)}.json'),
      );
      final profileJson = jsonDecode(await profileFile.readAsString());
      if (profileJson is! Map || profileJson['schemaVersion'] != 1) {
        return builtIn;
      }
      return _validatedProfile(
        ProductRecognitionLearningProfile.fromJson(profileJson),
        expectedVersion: version,
      );
    } on Object {
      return builtIn;
    }
  }

  @override
  Future<ProductRecognitionLearningProfile> approveProposal(
    ProductRecognitionLearningAnalysis proposal,
  ) async {
    return _serialize(() async {
      final current = await loadProfile();
      if (current.version != proposal.baseProfileVersion) {
        throw StateError('학습 프로필 기준 버전이 변경되었습니다.');
      }
      final version = proposal.proposedProfileVersion;
      if (version == null) throw StateError('적용할 학습 변경이 없습니다.');
      if (!_isSafeVersion(version)) {
        throw StateError('학습 프로필 버전이 올바르지 않습니다.');
      }
      await _verifyStoredProposal(proposal, version);
      await _verifyProposalEvidence(current, proposal);
      final validated = _applyValidatedPatch(current, proposal, version);
      await _ensureProfileFile(validated);
      await _activate(validated.version);
      return validated;
    });
  }

  @override
  Future<ProductRecognitionLearningProfile> activateProfileVersion(
    String version,
  ) async {
    return _serialize(() async {
      if (!_isSafeVersion(version)) {
        throw StateError('학습 프로필 버전이 올바르지 않습니다.');
      }
      final file = File(p.join(profilesPath, '${_safeName(version)}.json'));
      if (!await file.exists()) throw StateError('복구할 학습 프로필이 없습니다.');
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is! Map || decoded['schemaVersion'] != 1) {
        throw StateError('학습 프로필 형식이 올바르지 않습니다.');
      }
      final profile = _validatedProfile(
        ProductRecognitionLearningProfile.fromJson(decoded),
        expectedVersion: version,
      );
      await _activate(profile.version);
      return profile;
    });
  }

  Future<void> _verifyStoredProposal(
    ProductRecognitionLearningAnalysis proposal,
    String version,
  ) async {
    final file = File(p.join(proposalsPath, '${_safeName(version)}.json'));
    if (!await file.exists()) {
      throw StateError('저장된 학습 제안을 찾을 수 없습니다.');
    }
    final decoded = jsonDecode(await file.readAsString());
    if (decoded is! Map ||
        decoded['schemaVersion'] != 1 ||
        !_jsonEquivalent(decoded, proposal.toJson())) {
      throw StateError('저장된 학습 제안과 승인 요청이 일치하지 않습니다.');
    }
  }

  Future<void> _verifyProposalEvidence(
    ProductRecognitionLearningProfile current,
    ProductRecognitionLearningAnalysis proposal,
  ) async {
    final recognitionLogs = await _loadRecognitionLogs();
    final correctionLogs = await _loadCorrectionLogs();
    final knownCategoryIds = <String>{
      for (final log in recognitionLogs)
        if (log.categoryId case final categoryId?) categoryId,
      for (final log in correctionLogs)
        for (final correction in log.corrections)
          if (correction.conditions.categoryId case final categoryId?)
            categoryId,
    };
    final verified = analyzer.analyze(
      currentProfile: current,
      recognitionLogs: recognitionLogs,
      correctionLogs: correctionLogs,
      canonicalBrands: ProductDescriptionNormalizer
          .canonicalBrandDictionary
          .values
          .toSet(),
      currentBrandAliases: <String, String>{
        ...ProductDescriptionNormalizer.brandAliases,
        ...current.brandAliases,
      },
      canonicalCategoryIds: knownCategoryIds,
      now: clock().toUtc(),
    );
    final verifiedAuto = <String, ProductLearningCandidate>{
      for (final candidate in verified.learningCandidates)
        if (candidate.decision == ProductLearningDecision.autoApply)
          candidate.candidateId: candidate,
    };
    for (final candidate in proposal.learningCandidates.where(
      (candidate) => candidate.decision == ProductLearningDecision.autoApply,
    )) {
      final evidenceCandidate = verifiedAuto[candidate.candidateId];
      if (evidenceCandidate == null ||
          !_jsonEquivalent(evidenceCandidate.toJson(), candidate.toJson())) {
        throw StateError('학습 후보를 원본 교정 로그에서 재검증하지 못했습니다.');
      }
    }
    final proposedAdjustments =
        proposal.profilePatch['confidenceThresholdAdjustments'];
    final verifiedAdjustments =
        verified.profilePatch['confidenceThresholdAdjustments'];
    if (proposedAdjustments is! List || verifiedAdjustments is! List) {
      if (proposedAdjustments != null) {
        throw StateError('신뢰도 기준 변경 근거를 재검증하지 못했습니다.');
      }
      return;
    }
    for (final adjustment in proposedAdjustments) {
      if (!verifiedAdjustments.any(
        (verifiedAdjustment) => _jsonEquivalent(verifiedAdjustment, adjustment),
      )) {
        throw StateError('신뢰도 기준 변경 근거를 재검증하지 못했습니다.');
      }
    }
  }

  ProductRecognitionLearningProfile _validatedProfile(
    ProductRecognitionLearningProfile profile, {
    required String expectedVersion,
  }) {
    if (!_isSafeVersion(profile.version) ||
        profile.version != expectedVersion) {
      throw StateError('학습 프로필 버전이 일치하지 않습니다.');
    }
    final canonicalBrands = ProductDescriptionNormalizer
        .canonicalBrandDictionary
        .values
        .toSet();
    for (final entry in profile.brandAliases.entries) {
      if (_usableText(entry.key) != entry.key ||
          _usableText(entry.value) != entry.value ||
          !canonicalBrands.contains(entry.value) ||
          _armaniFamilyConflict(entry.key, entry.value)) {
        throw StateError('학습 프로필의 브랜드 별칭이 올바르지 않습니다.');
      }
    }
    for (final entry in profile.ocrCorrections.entries) {
      if (_usableText(entry.key) != entry.key ||
          _usableText(entry.value) != entry.value) {
        throw StateError('학습 프로필의 사이즈 변환이 올바르지 않습니다.');
      }
    }
    if (profile.imageRoleWeights.keys
            .toSet()
            .difference(_allowedPhotoRoles)
            .isNotEmpty ||
        profile.imageRoleWeights.length != _allowedPhotoRoles.length ||
        profile.imageRoleWeights.values.any(
          (value) => !value.isFinite || value < 1 || value > 1.25,
        )) {
      throw StateError('학습 프로필의 사진 역할 가중치가 올바르지 않습니다.');
    }
    const thresholdFields = <String>{'brand', 'size', 'gender', 'category'};
    if (profile.confidenceThresholds.keys
            .toSet()
            .difference(thresholdFields)
            .isNotEmpty ||
        profile.confidenceThresholds.length != thresholdFields.length ||
        profile.confidenceThresholds.values.any(
          (value) => !value.isFinite || value < 0.70 || value > 1,
        )) {
      throw StateError('학습 프로필의 신뢰도 기준이 올바르지 않습니다.');
    }
    _validateRuleList(
      profile.sizeRules,
      allowedKeys: const <String>{
        'candidateId',
        'rawSize',
        'normalizedSize',
        'recommendedSize',
        'gender',
        'categoryId',
        'brand',
        'productType',
      },
      requiredKeys: const <String>{'candidateId', 'rawSize', 'recommendedSize'},
    );
    _validateRuleList(
      profile.genderRules,
      allowedKeys: const <String>{
        'candidateId',
        'source',
        'target',
        'gender',
        'categoryId',
        'brand',
        'productType',
      },
      requiredKeys: const <String>{'candidateId', 'source', 'target'},
      allowedTargets: const <String>{'female', 'male', 'unisex', 'unknown'},
    );
    return profile;
  }

  void _validateRuleList(
    List<Map<String, Object?>> rules, {
    required Set<String> allowedKeys,
    required Set<String> requiredKeys,
    Set<String>? allowedTargets,
  }) {
    for (final rule in rules) {
      if (rule.keys.toSet().difference(allowedKeys).isNotEmpty ||
          !rule.keys.toSet().containsAll(requiredKeys)) {
        throw StateError('학습 프로필 규칙 구조가 올바르지 않습니다.');
      }
      for (final value in rule.values.whereType<String>()) {
        if (_usableText(value) != value) {
          throw StateError('학습 프로필 규칙 값이 올바르지 않습니다.');
        }
      }
      if (allowedTargets != null &&
          !allowedTargets.contains(rule['target']?.toString())) {
        throw StateError('학습 프로필 규칙 대상 값이 올바르지 않습니다.');
      }
    }
  }

  ProductRecognitionLearningProfile _applyValidatedPatch(
    ProductRecognitionLearningProfile current,
    ProductRecognitionLearningAnalysis proposal,
    String version,
  ) {
    final auto = proposal.learningCandidates
        .where(
          (candidate) =>
              candidate.decision == ProductLearningDecision.autoApply,
        )
        .toList(growable: false);
    final rawAdjustments =
        proposal.profilePatch['confidenceThresholdAdjustments'];
    final adjustmentCount = rawAdjustments is List ? rawAdjustments.length : 0;
    if (auto.length + adjustmentCount > 20) {
      throw StateError('한 번에 적용할 수 있는 학습 변경은 최대 20개입니다.');
    }
    for (final candidate in auto) {
      if (candidate.confirmedCorrectionCount !=
              candidate.distinctProductGroupCount ||
          candidate.distinctProductGroupCount < 3 ||
          candidate.conflictingCorrectionCount != 0 ||
          candidate.agreementRate < 0.90) {
        throw StateError('학습 후보의 자동 적용 근거가 부족합니다.');
      }
      final source = _usableText(candidate.sourceValue);
      final target = _usableText(candidate.targetValue);
      final conditions = _sanitizedConditions(candidate.conditions);
      if (source == null ||
          target == null ||
          !_jsonEquivalent(
            conditions.toJson(),
            candidate.conditions.toJson(),
          ) ||
          candidate.candidateId !=
              _candidateId(candidate.field, source, target, conditions)) {
        throw StateError('학습 후보의 값 또는 식별자가 올바르지 않습니다.');
      }
    }
    final aliases = Map<String, String>.of(current.brandAliases);
    final ocr = Map<String, String>.of(current.ocrCorrections);
    final sizeRules = <Map<String, Object?>>[...current.sizeRules];
    final genderRules = <Map<String, Object?>>[...current.genderRules];
    final imageRoleWeights = Map<String, double>.of(current.imageRoleWeights);
    for (final candidate in auto) {
      final source = candidate.sourceValue;
      final target = candidate.targetValue;
      if (source == null || target == null) continue;
      switch (candidate.field) {
        case ProductLearningField.brand:
          if (!ProductDescriptionNormalizer.canonicalBrandDictionary.values
                  .contains(target) ||
              _armaniFamilyConflict(source, target)) {
            throw StateError('공식 브랜드가 아닌 학습 후보입니다.');
          }
          aliases[source.toLowerCase()] = target;
        case ProductLearningField.rawSize:
        case ProductLearningField.normalizedSize:
          if (_caseInsensitiveValue(ocr, source) != null) {
            throw StateError('기존 사이즈 변환 규칙과 충돌합니다.');
          }
          ocr[source] = target;
        case ProductLearningField.recommendedSize:
          final conditions = candidate.conditions;
          if (candidate.distinctProductGroupCount < 5 ||
              conditions.gender == null ||
              conditions.gender == 'unknown' ||
              conditions.gender == 'unisex' ||
              conditions.categoryId == null ||
              conditions.brand == null ||
              conditions.productType == null) {
            throw StateError('추천 사이즈 근거가 부족합니다.');
          }
          sizeRules.add(<String, Object?>{
            'candidateId': candidate.candidateId,
            'rawSize': source,
            'recommendedSize': target,
            ...candidate.conditions.toJson(),
          });
        case ProductLearningField.gender:
          final conditions = candidate.conditions;
          if (candidate.distinctProductGroupCount < 5 ||
              !const {'female', 'male', 'unisex', 'unknown'}.contains(target) ||
              conditions.categoryId == null ||
              conditions.brand == null ||
              conditions.productType == null) {
            throw StateError('성별 규칙 근거가 부족합니다.');
          }
          genderRules.add(<String, Object?>{
            'candidateId': candidate.candidateId,
            'source': source,
            'target': target,
            ...candidate.conditions.toJson(),
          });
        case ProductLearningField.category:
        case ProductLearningField.productType:
        case ProductLearningField.color:
          throw StateError('자동 적용할 수 없는 학습 후보입니다.');
        case ProductLearningField.imageRole:
          if (candidate.distinctProductGroupCount < 5 ||
              !_allowedPhotoRoles.contains(target) ||
              !imageRoleWeights.containsKey(target)) {
            throw StateError('사진 역할 우선순위 근거가 부족합니다.');
          }
          imageRoleWeights[target] = math.min(
            1.25,
            (imageRoleWeights[target] ?? 1) + 0.05,
          );
      }
    }
    final thresholds = Map<String, double>.of(current.confidenceThresholds);
    if (rawAdjustments is List) {
      for (final raw in rawAdjustments) {
        if (raw is! Map) {
          throw StateError('신뢰도 기준 변경 형식이 올바르지 않습니다.');
        }
        final field = raw['field']?.toString() ?? '';
        final currentValue = (raw['currentThreshold'] as num?)?.toDouble();
        final proposedValue = (raw['proposedThreshold'] as num?)?.toDouble();
        final evidenceCount = (raw['evidenceCount'] as num?)?.toInt();
        final stored = thresholds[field];
        if (stored == null ||
            currentValue == null ||
            proposedValue == null ||
            !currentValue.isFinite ||
            !proposedValue.isFinite ||
            evidenceCount == null ||
            evidenceCount < 3 ||
            (stored - currentValue).abs() > 0.000001 ||
            proposedValue < 0.70 ||
            proposedValue < currentValue ||
            (proposedValue - currentValue).abs() > 0.050001) {
          throw StateError('신뢰도 기준 변경이 안전 범위를 벗어났습니다.');
        }
        thresholds[field] = proposedValue.clamp(0.70, 1.0);
      }
    }
    return ProductRecognitionLearningProfile(
      version: version,
      createdAt: clock().toUtc(),
      brandAliases: Map<String, String>.unmodifiable(aliases),
      ocrCorrections: Map<String, String>.unmodifiable(ocr),
      sizeRules: List<Map<String, Object?>>.unmodifiable(sizeRules),
      genderRules: List<Map<String, Object?>>.unmodifiable(genderRules),
      imageRoleWeights: Map<String, double>.unmodifiable(imageRoleWeights),
      confidenceThresholds: Map<String, double>.unmodifiable(thresholds),
    );
  }

  Future<List<ProductRecognitionLog>> _loadRecognitionLogs() async {
    final logs = <ProductRecognitionLog>[];
    await _forEachSessionLine('recognition.jsonl', (decoded) {
      try {
        logs.add(ProductRecognitionLog.fromJson(decoded));
      } on Object {
        // Corrupt or future-schema records do not participate in learning.
      }
    });
    return List<ProductRecognitionLog>.unmodifiable(logs);
  }

  Future<List<UserProductCorrectionLog>> _loadCorrectionLogs() async {
    final logs = <UserProductCorrectionLog>[];
    await _forEachSessionLine('corrections.jsonl', (decoded) {
      try {
        logs.add(UserProductCorrectionLog.fromJson(decoded));
      } on Object {
        // Corrupt or future-schema records do not participate in learning.
      }
    });
    return List<UserProductCorrectionLog>.unmodifiable(logs);
  }

  Future<ProductRecognitionLog?> _latestRecognition(String productKey) async {
    final file = File(
      p.join(sessionsPath, _safeName(productKey), 'recognition.jsonl'),
    );
    try {
      if (!await file.exists()) return null;
      ProductRecognitionLog? latest;
      for (final line in await file.readAsLines()) {
        if (line.trim().isEmpty) continue;
        final decoded = jsonDecode(line);
        if (decoded is! Map || decoded['schemaVersion'] != 1) continue;
        final parsed = ProductRecognitionLog.fromJson(decoded);
        if (latest == null || parsed.occurredAt.isAfter(latest.occurredAt)) {
          latest = parsed;
        }
      }
      return latest;
    } on Object {
      return null;
    }
  }

  Future<List<ProductFieldCorrection>> _correctionsForRecognition(
    String productKey,
    String recognitionEventId,
  ) async {
    final file = File(
      p.join(sessionsPath, _safeName(productKey), 'corrections.jsonl'),
    );
    try {
      if (!await file.exists()) return const <ProductFieldCorrection>[];
      final corrections = <ProductFieldCorrection>[];
      for (final line in await file.readAsLines()) {
        if (line.trim().isEmpty) continue;
        try {
          final decoded = jsonDecode(line);
          if (decoded is! Map || decoded['schemaVersion'] != 1) continue;
          final log = UserProductCorrectionLog.fromJson(decoded);
          if (!log.source.isDirectUserTruth ||
              log.recognitionEventId != recognitionEventId) {
            continue;
          }
          corrections.addAll(log.corrections);
        } on Object {
          // Ignore one corrupt or future-schema correction record.
        }
      }
      return List<ProductFieldCorrection>.unmodifiable(corrections);
    } on Object {
      return const <ProductFieldCorrection>[];
    }
  }

  Future<_StoredExportConfirmation?> _latestExportConfirmation(
    String productKey,
  ) async {
    final file = File(
      p.join(sessionsPath, _safeName(productKey), 'corrections.jsonl'),
    );
    try {
      if (!await file.exists()) return null;
      _StoredExportConfirmation? latest;
      var observedRevision = 0;
      for (final line in await file.readAsLines()) {
        if (line.trim().isEmpty) continue;
        try {
          final decoded = jsonDecode(line);
          if (decoded is! Map || decoded['schemaVersion'] != 1) continue;
          final log = UserProductCorrectionLog.fromJson(decoded);
          if (log.confirmation !=
              ProductCorrectionConfirmation.excelExportAttempt) {
            continue;
          }
          final revision = log.confirmationRevision ?? observedRevision + 1;
          observedRevision = math.max(observedRevision, revision);
          if (latest == null || revision >= latest.revision) {
            latest = _StoredExportConfirmation(log, revision);
          }
        } on Object {
          // A corrupt line cannot hide a later valid confirmation.
        }
      }
      return latest;
    } on Object {
      return null;
    }
  }

  Future<void> _forEachSessionLine(
    String fileName,
    void Function(Map<dynamic, dynamic> value) visitor,
  ) async {
    final root = Directory(sessionsPath);
    if (!await root.exists()) return;
    await for (final entity in root.list(followLinks: false)) {
      if (entity is! Directory) continue;
      final manifest = File(p.join(entity.path, 'session.json'));
      final file = File(p.join(entity.path, fileName));
      try {
        final metadata = jsonDecode(await manifest.readAsString());
        if (metadata is! Map ||
            metadata['schemaVersion'] != 1 ||
            metadata['completed'] != true ||
            !await file.exists()) {
          continue;
        }
        for (final line in await file.readAsLines()) {
          if (line.trim().isEmpty) continue;
          try {
            final decoded = jsonDecode(line);
            if (decoded is! Map || decoded['schemaVersion'] != 1) continue;
            visitor(decoded);
          } on Object {
            // One corrupt line must not hide later valid records.
          }
        }
      } on Object {
        // Incomplete or corrupt sessions are ignored as a whole.
      }
    }
  }

  Future<void> _appendSessionLine(
    String productKey, {
    required String fileName,
    required Map<String, Object?> value,
    required DateTime occurredAt,
  }) {
    return _serialize(() async {
      final session = Directory(p.join(sessionsPath, _safeName(productKey)));
      await session.create(recursive: true);
      await File(p.join(session.path, fileName)).writeAsString(
        '${jsonEncode(value)}\n',
        mode: FileMode.append,
        flush: true,
      );
      await _atomicWrite(
        File(p.join(session.path, 'session.json')),
        jsonEncode(<String, Object?>{
          'schemaVersion': 1,
          'sessionId': productKey,
          'updatedAt': occurredAt.toUtc().toIso8601String(),
          'completed': true,
        }),
      );
    });
  }

  Future<T> _serialize<T>(Future<T> Function() action) async {
    final previous = _writeTail;
    final completer = Completer<void>();
    _writeTail = completer.future;
    try {
      try {
        await previous;
      } on Object {
        // A failed earlier write must not permanently block later writes.
      }
      return await action();
    } finally {
      completer.complete();
    }
  }

  Future<void> _ensureProfileFile(
    ProductRecognitionLearningProfile profile,
  ) async {
    await _writeImmutableJson(
      File(p.join(profilesPath, '${_safeName(profile.version)}.json')),
      profile.toJson(),
    );
  }

  Future<void> _activate(String version) async {
    final now = clock().toUtc();
    await _atomicWrite(
      File(statePath),
      jsonEncode(<String, Object?>{
        'schemaVersion': 1,
        'version': version,
        'activatedAt': now.toIso8601String(),
      }),
    );
    await _writeImmutableJson(
      File(
        p.join(
          rootPath,
          'activations',
          '${now.microsecondsSinceEpoch}-${_safeName(version)}.json',
        ),
      ),
      <String, Object?>{
        'schemaVersion': 1,
        'version': version,
        'activatedAt': now.toIso8601String(),
      },
    );
  }

  static Future<void> _writeImmutableJson(
    File file,
    Map<String, Object?> value,
  ) async {
    final encoded = const JsonEncoder.withIndent('  ').convert(value);
    if (await file.exists()) {
      final existing = await file.readAsString();
      if (existing == encoded) return;
      throw StateError('같은 버전의 학습 데이터가 이미 존재합니다.');
    }
    await _atomicWrite(file, encoded);
  }

  static ProductRecognitionLearningProfile _builtInProfile() {
    return ProductRecognitionLearningProfile(
      version: '1.0.0',
      createdAt: DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
      brandAliases: const <String, String>{},
      ocrCorrections: const <String, String>{},
      sizeRules: const <Map<String, Object?>>[],
      genderRules: const <Map<String, Object?>>[],
      imageRoleWeights: const <String, double>{
        'fullGarment': 1,
        'brandLabel': 1,
        'sizeLabel': 1,
        'careLabel': 1,
        'defect': 1,
        'unknown': 1,
      },
      confidenceThresholds: const <String, double>{
        'brand': 0.82,
        'size': 0.82,
        'gender': 0.82,
        'category': 0.82,
      },
    );
  }

  static String _defaultDataDirectory() {
    final localAppData = Platform.environment['LOCALAPPDATA']?.trim();
    final root = localAppData == null || localAppData.isEmpty
        ? Directory.systemTemp.path
        : localAppData;
    return p.join(root, 'NinetyNineSeller', 'data');
  }
}

final class _CorrectionEvidence {
  const _CorrectionEvidence({
    required this.productGroupId,
    required this.correction,
    required this.sourceValue,
    required this.targetValue,
  });

  final String productGroupId;
  final ProductFieldCorrection correction;
  final String sourceValue;
  final String targetValue;
}

final class _StoredExportConfirmation {
  const _StoredExportConfirmation(this.log, this.revision);

  final UserProductCorrectionLog log;
  final int revision;
}

final class _Decision {
  const _Decision(this.decision, this.reasonCode);

  final ProductLearningDecision decision;
  final String reasonCode;
}

String? _normalized(String? source) {
  final value = source?.replaceAll(RegExp(r'\s+'), ' ').trim();
  return value == null || value.isEmpty ? null : value;
}

String? _usableText(String? source) {
  final value = _normalized(source);
  if (value == null ||
      value == '확인 필요' ||
      value.contains('확인 필요') ||
      value.toLowerCase() == 'unknown' ||
      _containsSensitiveLearningText(value)) {
    return null;
  }
  return value.length <= 120 ? value : value.substring(0, 120);
}

const Set<String> _allowedPhotoRoles = <String>{
  'fullGarment',
  'brandLabel',
  'sizeLabel',
  'careLabel',
  'defect',
  'unknown',
};

const Set<String> _allowedFieldConfidenceNames = <String>{
  'brand',
  'productType',
  'gender',
  'category',
  'rawSize',
  'normalizedSize',
  'recommendedSize',
  'color',
};

double? _boundedConfidence(num? value) {
  final confidence = value?.toDouble();
  if (confidence == null || !confidence.isFinite) return null;
  return confidence.clamp(0, 1);
}

String? _caseInsensitiveValue(Map<String, String> values, String key) {
  final normalizedKey = key.toLowerCase();
  for (final entry in values.entries) {
    if (entry.key.toLowerCase() == normalizedKey) return entry.value;
  }
  return null;
}

bool _isSupportedSizeOcrCorrection(String source, String target) {
  String compact(String value) =>
      value.replaceAll(RegExp(r'[\s_-]+'), '').toUpperCase();
  final before = compact(source);
  final after = compact(target);
  if (before == after) return true;
  return const <String, String>{
        'XI': 'XL',
        'X1': 'XL',
        'L1': 'L',
        '9O': '90',
        'I00': '100',
        'L05': '105',
        'O': '0',
      }[before] ==
      after;
}

bool _learningValuesEqual(String? left, String? right) {
  final normalizedLeft = _usableText(left)?.toLowerCase();
  final normalizedRight = _usableText(right)?.toLowerCase();
  return normalizedLeft != null &&
      normalizedRight != null &&
      normalizedLeft == normalizedRight;
}

ProductCorrectionConditions _sanitizedConditions(
  ProductCorrectionConditions conditions,
) {
  return ProductCorrectionConditions(
    gender: _usableText(conditions.gender),
    categoryId: _usableText(conditions.categoryId),
    brand: _usableText(conditions.brand),
    productType: _usableText(conditions.productType),
  );
}

bool _containsSensitiveLearningText(String value) {
  final lower = value.toLowerCase();
  return p.isAbsolute(value) ||
      RegExp(r'[A-Za-z]:[\\/]').hasMatch(value) ||
      value.startsWith(r'\\') ||
      value.startsWith('/') ||
      lower.startsWith('file:') ||
      lower.startsWith('http://') ||
      lower.startsWith('https://') ||
      lower.contains('data:image') ||
      lower.contains('base64,') ||
      RegExp(r'\bbearer\s+\S+', caseSensitive: false).hasMatch(value) ||
      RegExp(
        r'\b(?:api[-_ ]?key|openai_api_key)\b',
        caseSensitive: false,
      ).hasMatch(value) ||
      RegExp(
        r'\bsk-(?:proj-)?[A-Za-z0-9_-]{8,}',
        caseSensitive: false,
      ).hasMatch(value);
}

String _candidateId(
  ProductLearningField field,
  String source,
  String target,
  ProductCorrectionConditions conditions,
) {
  final value =
      '${field.storageName}|${source.toLowerCase()}|'
      '${target.toLowerCase()}|${conditions.stableKey.toLowerCase()}';
  var hash = 0x811c9dc5;
  for (final byte in utf8.encode(value)) {
    hash ^= byte;
    hash = (hash * 0x01000193) & 0xffffffff;
  }
  return 'candidate-${hash.toRadixString(16).padLeft(8, '0')}';
}

bool _armaniFamilyConflict(String source, String target) {
  String family(String value) {
    final lower = value.toLowerCase();
    if (lower.contains('emporio') || value.contains('엠포리오')) {
      return 'emporio';
    }
    if (lower.contains('giorgio') || value.contains('조르지오')) {
      return 'giorgio';
    }
    if (lower.contains('exchange') ||
        lower.contains('a/x') ||
        value.contains('익스체인지')) {
      return 'exchange';
    }
    if (lower.contains('armani') || value.contains('아르마니')) return 'armani';
    return '';
  }

  final left = family(source);
  final right = family(target);
  return left.isNotEmpty && right.isNotEmpty && left != right;
}

double _roundRate(num value) =>
    (value.toDouble().clamp(0, 1) * 10000).round() / 10000;

double _roundEvidence(num value) => (value.toDouble() * 100).round() / 100;

String _versionStamp(DateTime value) {
  final utc = value.toUtc();
  String two(int number) => number.toString().padLeft(2, '0');
  return '${utc.year}${two(utc.month)}${two(utc.day)}'
      '${two(utc.hour)}${two(utc.minute)}${two(utc.second)}'
      '${utc.microsecond.toString().padLeft(6, '0')}';
}

String _safeName(String value) {
  final safe = value.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
  return safe.isEmpty ? 'unknown' : safe;
}

bool _isSafeVersion(String value) {
  return value.length <= 96 &&
      RegExp(r'^[A-Za-z0-9][A-Za-z0-9._-]*$').hasMatch(value) &&
      !value.contains('..');
}

bool _jsonEquivalent(Object? left, Object? right) {
  return jsonEncode(_canonicalJsonValue(left)) ==
      jsonEncode(_canonicalJsonValue(right));
}

Object? _canonicalJsonValue(Object? value) {
  if (value is Map) {
    final keys = value.keys.map((key) => key.toString()).toList()..sort();
    return <String, Object?>{
      for (final key in keys) key: _canonicalJsonValue(value[key]),
    };
  }
  if (value is List) {
    return <Object?>[for (final item in value) _canonicalJsonValue(item)];
  }
  return value;
}

final DateTime _profileEpoch = DateTime.fromMillisecondsSinceEpoch(
  0,
  isUtc: true,
);

final ProductRecognitionLearningProfile _emptyProfile =
    ProductRecognitionLearningProfile(
      version: '1.0.0',
      createdAt: _profileEpoch,
      brandAliases: const <String, String>{},
      ocrCorrections: const <String, String>{},
      sizeRules: const <Map<String, Object?>>[],
      genderRules: const <Map<String, Object?>>[],
      imageRoleWeights: const <String, double>{
        'fullGarment': 1,
        'brandLabel': 1,
        'sizeLabel': 1,
        'careLabel': 1,
        'defect': 1,
        'unknown': 1,
      },
      confidenceThresholds: const <String, double>{
        'brand': 0.82,
        'size': 0.82,
        'gender': 0.82,
        'category': 0.82,
      },
    );

Future<String> _productKey(String sourceSignature) async {
  final hash = await Sha256().hash(utf8.encode(sourceSignature));
  return hash.bytes
      .map((byte) => byte.toRadixString(16).padLeft(2, '0'))
      .join();
}

Future<void> _atomicWrite(File target, String contents) async {
  await target.parent.create(recursive: true);
  final temporary = File(
    '${target.path}.${DateTime.now().microsecondsSinceEpoch}.tmp',
  );
  await temporary.writeAsString(contents, flush: true);
  if (await target.exists()) await target.delete();
  await temporary.rename(target.path);
}
