import 'dart:math';

import 'market_url_validator.dart';
import 'pricing_models.dart';

class DeterministicPricingEngine {
  const DeterministicPricingEngine();

  static const double maximumRelativeIqr = 0.60;
  static const double logMadOutlierThreshold = 3.5;
  static const double minimumCorrectionFactor = 0.85;
  static const double maximumCorrectionFactor = 1.15;

  PriceDecision evaluate({
    required Iterable<MarketObservation> observations,
    required SaleProfile profile,
    required ProductPriceGroup productGroup,
    required DateTime asOf,
    double correctionFactor = 1,
  }) {
    final preliminaryDecisions = <ObservationDecision>[];
    final validCandidates = <_Candidate>[];

    for (final observation in observations) {
      final invalidStatus = _invalidStatus(observation);
      if (invalidStatus != null) {
        preliminaryDecisions.add(
          ObservationDecision(observation: observation, status: invalidStatus),
        );
        continue;
      }

      final validation = MarketUrlValidator.validate(
        observation.url,
        expectedSource: observation.source,
      );
      if (!validation.isValid) {
        preliminaryDecisions.add(
          ObservationDecision(
            observation: observation,
            status: validation.error == MarketUrlValidationError.sourceMismatch
                ? ObservationUseStatus.sourceMismatch
                : ObservationUseStatus.invalidUrl,
          ),
        );
        continue;
      }

      validCandidates.add(
        _Candidate(
          observation: observation,
          canonicalUrl: validation.canonicalUrl!,
        ),
      );
    }

    final deduplication = _deduplicate(validCandidates);
    preliminaryDecisions.addAll(deduplication.duplicates);

    final tierEvidence = <TierEvidence>[];
    final inliersByTier = <MarketMatchTier, List<_WeightedCandidate>>{};
    final outlierCandidates = <_WeightedCandidate>[];

    for (final tier in MarketMatchTier.values) {
      final candidates = deduplication.unique
          .where((candidate) => candidate.observation.matchTier == tier)
          .map(
            (candidate) => _WeightedCandidate(
              candidate: candidate,
              weight: weightFor(candidate.observation, asOf: asOf),
            ),
          )
          .toList();
      final outlierIndexes = logMadOutlierIndexes(
        candidates
            .map((candidate) => candidate.observation.deliveredPriceKrw)
            .toList(),
      );
      final inliers = <_WeightedCandidate>[];
      for (var index = 0; index < candidates.length; index++) {
        if (outlierIndexes.contains(index)) {
          outlierCandidates.add(candidates[index]);
        } else {
          inliers.add(candidates[index]);
        }
      }
      inliersByTier[tier] = inliers;
      tierEvidence.add(_evaluateTier(tier, inliers));
    }

    MarketMatchTier? selectedTier;
    for (final tier in MarketMatchTier.values) {
      if (tierEvidence.firstWhere((value) => value.tier == tier).passed) {
        selectedTier = tier;
        break;
      }
    }

    final finalDecisions = <ObservationDecision>[
      ...preliminaryDecisions,
      ...outlierCandidates.map(
        (candidate) => ObservationDecision(
          observation: candidate.observation,
          status: ObservationUseStatus.outlier,
          canonicalUrl: candidate.canonicalUrl,
          weight: candidate.weight,
        ),
      ),
    ];
    for (final entry in inliersByTier.entries) {
      final status = entry.key == selectedTier
          ? ObservationUseStatus.used
          : ObservationUseStatus.unselectedTier;
      finalDecisions.addAll(
        entry.value.map(
          (candidate) => ObservationDecision(
            observation: candidate.observation,
            status: status,
            canonicalUrl: candidate.canonicalUrl,
            weight: candidate.weight,
          ),
        ),
      );
    }
    finalDecisions.sort(_compareObservationDecision);

    final evidence = PriceEvidence(
      selectedTier: selectedTier,
      tiers: tierEvidence,
      observations: finalDecisions,
    );

    if (selectedTier == null) {
      final hasUsableObservation = deduplication.unique.isNotEmpty;
      final dispersionOnly = tierEvidence.any(
        (tier) =>
            tier.failures.length == 1 &&
            tier.failures.single == EvidenceGateFailure.excessiveDispersion,
      );
      return PriceDecision.needsReview(
        profile: profile,
        evidence: evidence,
        reasons: [
          if (!hasUsableObservation)
            PriceDecisionReason.noUsableObservations
          else if (dispersionOnly)
            PriceDecisionReason.excessiveDispersion
          else
            PriceDecisionReason.insufficientEvidence,
        ],
      );
    }

    final selectedEvidence = tierEvidence.firstWhere(
      (value) => value.tier == selectedTier,
    );
    final floor = productGroup.clearanceFloorKrw;
    final boundedCorrectionFactor = correctionFactor.clamp(
      minimumCorrectionFactor,
      maximumCorrectionFactor,
    );
    final generalRaw = selectedEvidence.q50Krw! * boundedCorrectionFactor;
    final fastRaw = min(
      selectedEvidence.q35Krw! * boundedCorrectionFactor,
      generalRaw * 0.90,
    );
    final clearanceRaw = min(
      selectedEvidence.q20Krw! * boundedCorrectionFactor,
      min(generalRaw * 0.75, fastRaw * 0.85),
    );

    final recommendation = PriceRecommendationV2(
      generalKrw: _roundedWithFloor(generalRaw, floor),
      fastKrw: _roundedWithFloor(fastRaw, floor),
      clearanceKrw: _roundedWithFloor(clearanceRaw, floor),
      basedOnTier: selectedTier,
    );
    return PriceDecision.recommended(
      profile: profile,
      recommendation: recommendation,
      evidence: evidence,
    );
  }

  static double weightFor(
    MarketObservation observation, {
    required DateTime asOf,
  }) {
    final matchWeight = switch (observation.matchTier) {
      MarketMatchTier.exact => 1.0,
      MarketMatchTier.similar => 0.8,
      MarketMatchTier.category => 0.55,
    };
    final statusWeight = switch (observation.status) {
      MarketListingStatus.sold => 1.0,
      MarketListingStatus.reserved => 0.8,
      MarketListingStatus.active => 0.55,
      MarketListingStatus.unknown => 0.35,
    };
    final conditionWeight = switch (observation.conditionMatch) {
      ConditionMatch.same => 1.0,
      ConditionMatch.nearby => 0.85,
      ConditionMatch.unknown => 0.70,
    };
    final recencyWeight = _recencyWeight(
      listedAt: observation.listedAt,
      asOf: asOf,
    );
    return matchWeight * statusWeight * recencyWeight * conditionWeight;
  }

  static double weightedQuantile(
    Iterable<WeightedPricePoint> points,
    double quantile,
  ) {
    if (quantile < 0 || quantile > 1) {
      throw RangeError.range(quantile, 0, 1, 'quantile');
    }
    final usable =
        points
            .where(
              (point) =>
                  point.priceKrw.isFinite &&
                  point.priceKrw > 0 &&
                  point.weight.isFinite &&
                  point.weight > 0,
            )
            .toList()
          ..sort((left, right) => left.priceKrw.compareTo(right.priceKrw));
    if (usable.isEmpty) {
      throw ArgumentError.value(points, 'points', 'no positive weighted point');
    }
    final totalWeight = usable.fold<double>(
      0,
      (sum, point) => sum + point.weight,
    );
    final target = totalWeight * quantile;
    var cumulative = 0.0;
    for (final point in usable) {
      cumulative += point.weight;
      if (cumulative >= target) return point.priceKrw;
    }
    return usable.last.priceKrw;
  }

  static Set<int> logMadOutlierIndexes(List<num> prices) {
    if (prices.length < 3) return const <int>{};
    if (prices.any((price) => !price.isFinite || price <= 0)) {
      throw ArgumentError.value(prices, 'prices', 'prices must be positive');
    }
    final logs = prices.map((price) => log(price.toDouble())).toList();
    final medianLog = _median(logs);
    final deviations = logs.map((value) => (value - medianLog).abs()).toList();
    final mad = _median(deviations);

    if (mad <= 1e-12) {
      // A zero MAD is common for repeated asking prices. Keep ordinary price
      // variation, but still reject values more than 3x away from the median.
      const maximumLogRatio = 1.0986122886681098; // ln(3)
      return {
        for (var index = 0; index < logs.length; index++)
          if ((logs[index] - medianLog).abs() > maximumLogRatio) index,
      };
    }

    return {
      for (var index = 0; index < logs.length; index++)
        if (0.6744897501960817 * deviations[index] / mad >
            logMadOutlierThreshold)
          index,
    };
  }

  static int roundDownToNineHundred(num priceKrw) {
    if (!priceKrw.isFinite || priceKrw < 900) return 0;
    final wholePrice = priceKrw.floor();
    return ((wholePrice - 900) ~/ 1000) * 1000 + 900;
  }

  static ObservationUseStatus? _invalidStatus(MarketObservation observation) {
    if (observation.observationId.trim().isEmpty) {
      return ObservationUseStatus.invalidObservationId;
    }
    if (!observation.citationVerified) {
      return ObservationUseStatus.citationUnverified;
    }
    if (observation.priceKrw <= 0 ||
        (observation.shippingFeeKrw != null &&
            observation.shippingFeeKrw! < 0)) {
      return ObservationUseStatus.invalidPrice;
    }
    if (observation.title.trim().isEmpty) {
      return ObservationUseStatus.missingTitle;
    }
    if (observation.isBundle ||
        observation.isShippingOnly ||
        observation.isPriceNegotiable) {
      return ObservationUseStatus.disallowedListing;
    }
    return null;
  }

  static _DeduplicationResult _deduplicate(List<_Candidate> candidates) {
    if (candidates.isEmpty) {
      return const _DeduplicationResult(unique: [], duplicates: []);
    }
    final parents = List<int>.generate(candidates.length, (index) => index);

    int find(int index) {
      var root = index;
      while (parents[root] != root) {
        root = parents[root];
      }
      while (parents[index] != index) {
        final next = parents[index];
        parents[index] = root;
        index = next;
      }
      return root;
    }

    void union(int left, int right) {
      final leftRoot = find(left);
      final rightRoot = find(right);
      if (leftRoot != rightRoot) parents[rightRoot] = leftRoot;
    }

    for (var left = 0; left < candidates.length; left++) {
      for (var right = left + 1; right < candidates.length; right++) {
        if (_isSameListing(candidates[left], candidates[right])) {
          union(left, right);
        }
      }
    }

    final groups = <int, List<_Candidate>>{};
    for (var index = 0; index < candidates.length; index++) {
      groups.putIfAbsent(find(index), () => []).add(candidates[index]);
    }

    final unique = <_Candidate>[];
    final duplicates = <ObservationDecision>[];
    for (final group in groups.values) {
      group.sort(_compareCandidateQuality);
      unique.add(group.first);
      duplicates.addAll(
        group
            .skip(1)
            .map(
              (candidate) => ObservationDecision(
                observation: candidate.observation,
                status: ObservationUseStatus.duplicate,
                canonicalUrl: candidate.canonicalUrl,
              ),
            ),
      );
    }
    unique.sort(_compareCandidateIdentity);
    return _DeduplicationResult(unique: unique, duplicates: duplicates);
  }

  static bool _isSameListing(_Candidate left, _Candidate right) {
    if (left.observation.source != right.observation.source) return false;
    if (left.canonicalUrl == right.canonicalUrl) return true;
    final leftId = left.observation.listingId?.trim().toLowerCase() ?? '';
    final rightId = right.observation.listingId?.trim().toLowerCase() ?? '';
    return leftId.isNotEmpty && leftId == rightId;
  }

  static int _compareCandidateQuality(_Candidate left, _Candidate right) {
    int compare(int leftValue, int rightValue) =>
        rightValue.compareTo(leftValue);

    var result = compare(
      _matchQuality(left.observation.matchTier),
      _matchQuality(right.observation.matchTier),
    );
    if (result != 0) return result;
    result = compare(
      _statusQuality(left.observation.status),
      _statusQuality(right.observation.status),
    );
    if (result != 0) return result;
    result = compare(
      _conditionQuality(left.observation.conditionMatch),
      _conditionQuality(right.observation.conditionMatch),
    );
    if (result != 0) return result;
    result = compare(
      left.observation.listedAt == null ? 0 : 1,
      right.observation.listedAt == null ? 0 : 1,
    );
    if (result != 0) return result;
    result = right.observation.fetchedAt.compareTo(left.observation.fetchedAt);
    if (result != 0) return result;
    return _compareCandidateIdentity(left, right);
  }

  static int _compareCandidateIdentity(_Candidate left, _Candidate right) {
    var result = left.observation.source.index.compareTo(
      right.observation.source.index,
    );
    if (result != 0) return result;
    result = left.canonicalUrl.compareTo(right.canonicalUrl);
    if (result != 0) return result;
    return left.observation.observationId.compareTo(
      right.observation.observationId,
    );
  }

  static int _compareObservationDecision(
    ObservationDecision left,
    ObservationDecision right,
  ) {
    var result = left.observation.observationId.compareTo(
      right.observation.observationId,
    );
    if (result != 0) return result;
    result = left.observation.url.compareTo(right.observation.url);
    if (result != 0) return result;
    return left.status.index.compareTo(right.status.index);
  }

  static int _matchQuality(MarketMatchTier tier) => switch (tier) {
    MarketMatchTier.exact => 3,
    MarketMatchTier.similar => 2,
    MarketMatchTier.category => 1,
  };

  static int _statusQuality(MarketListingStatus status) => switch (status) {
    MarketListingStatus.sold => 4,
    MarketListingStatus.reserved => 3,
    MarketListingStatus.active => 2,
    MarketListingStatus.unknown => 1,
  };

  static int _conditionQuality(ConditionMatch condition) => switch (condition) {
    ConditionMatch.same => 3,
    ConditionMatch.nearby => 2,
    ConditionMatch.unknown => 1,
  };

  static TierEvidence _evaluateTier(
    MarketMatchTier tier,
    List<_WeightedCandidate> candidates,
  ) {
    final failures = <EvidenceGateFailure>[];
    if (candidates.isEmpty) failures.add(EvidenceGateFailure.noObservations);

    final soldCount = candidates
        .where(
          (candidate) =>
              candidate.observation.status == MarketListingStatus.sold,
        )
        .length;
    final sourceCount = candidates
        .map((candidate) => candidate.observation.source)
        .toSet()
        .length;
    final ownSaleCount = candidates
        .where(
          (candidate) =>
              candidate.observation.isOwnSale &&
              candidate.observation.status == MarketListingStatus.sold,
        )
        .length;
    final effectiveWeight = candidates.fold<double>(
      0,
      (sum, candidate) => sum + candidate.weight,
    );
    final thresholds = _thresholdFor(tier);
    if (candidates.length < thresholds.minimumListings) {
      failures.add(EvidenceGateFailure.insufficientListings);
    }
    if (soldCount < thresholds.minimumSoldListings) {
      failures.add(EvidenceGateFailure.insufficientSoldListings);
    }
    final hasEnoughSources = tier == EvidenceTier.exact
        ? sourceCount >= thresholds.minimumSources || ownSaleCount >= 2
        : sourceCount >= thresholds.minimumSources;
    if (!hasEnoughSources) {
      failures.add(EvidenceGateFailure.insufficientSources);
    }
    if (effectiveWeight + 1e-9 < thresholds.minimumEffectiveWeight) {
      failures.add(EvidenceGateFailure.insufficientEffectiveWeight);
    }
    if (tier == EvidenceTier.category && ownSaleCount < 5) {
      failures.add(EvidenceGateFailure.insufficientOwnSales);
    }

    double? q20;
    double? q25;
    double? q35;
    double? q50;
    double? q75;
    double? relativeIqr;
    if (candidates.isNotEmpty) {
      final points = candidates
          .map(
            (candidate) => WeightedPricePoint(
              priceKrw: candidate.observation.deliveredPriceKrw.toDouble(),
              weight: candidate.weight,
            ),
          )
          .toList();
      q20 = weightedQuantile(points, 0.20);
      q25 = weightedQuantile(points, 0.25);
      q35 = weightedQuantile(points, 0.35);
      q50 = weightedQuantile(points, 0.50);
      q75 = weightedQuantile(points, 0.75);
      relativeIqr = (q75 - q25) / q50;
      if (relativeIqr > maximumRelativeIqr) {
        failures.add(EvidenceGateFailure.excessiveDispersion);
      }
    }

    return TierEvidence(
      tier: tier,
      uniqueListingCount: candidates.length,
      soldListingCount: soldCount,
      sourceCount: sourceCount,
      ownSaleCount: ownSaleCount,
      effectiveWeight: effectiveWeight,
      q20Krw: q20,
      q25Krw: q25,
      q35Krw: q35,
      q50Krw: q50,
      q75Krw: q75,
      relativeIqr: relativeIqr,
      failures: failures,
    );
  }

  static _GateThreshold _thresholdFor(MarketMatchTier tier) => switch (tier) {
    MarketMatchTier.exact => const _GateThreshold(
      minimumListings: 3,
      minimumSoldListings: 1,
      minimumSources: 2,
      minimumEffectiveWeight: 2,
    ),
    MarketMatchTier.similar => const _GateThreshold(
      minimumListings: 5,
      minimumSoldListings: 2,
      minimumSources: 2,
      minimumEffectiveWeight: 3,
    ),
    MarketMatchTier.category => const _GateThreshold(
      minimumListings: 8,
      minimumSoldListings: 3,
      minimumSources: 2,
      minimumEffectiveWeight: 4,
    ),
  };

  static double _recencyWeight({
    required DateTime? listedAt,
    required DateTime asOf,
  }) {
    if (listedAt == null) return 0.65;
    final age = asOf.toUtc().difference(listedAt.toUtc());
    if (age <= const Duration(days: 30)) return 1.0;
    if (age <= const Duration(days: 90)) return 0.9;
    if (age <= const Duration(days: 180)) return 0.75;
    return 0.5;
  }

  static double _median(List<double> values) {
    final sorted = [...values]..sort();
    final middle = sorted.length ~/ 2;
    if (sorted.length.isOdd) return sorted[middle];
    return (sorted[middle - 1] + sorted[middle]) / 2;
  }

  static int _roundedWithFloor(double rawPrice, int floor) {
    if (rawPrice <= floor) return floor;
    return max(floor, roundDownToNineHundred(rawPrice)).toInt();
  }
}

class _Candidate {
  const _Candidate({required this.observation, required this.canonicalUrl});

  final MarketObservation observation;
  final String canonicalUrl;
}

class _WeightedCandidate {
  const _WeightedCandidate({required this.candidate, required this.weight});

  final _Candidate candidate;
  final double weight;

  MarketObservation get observation => candidate.observation;
  String get canonicalUrl => candidate.canonicalUrl;
}

class _DeduplicationResult {
  const _DeduplicationResult({required this.unique, required this.duplicates});

  final List<_Candidate> unique;
  final List<ObservationDecision> duplicates;
}

class _GateThreshold {
  const _GateThreshold({
    required this.minimumListings,
    required this.minimumSoldListings,
    required this.minimumSources,
    required this.minimumEffectiveWeight,
  });

  final int minimumListings;
  final int minimumSoldListings;
  final int minimumSources;
  final double minimumEffectiveWeight;
}
