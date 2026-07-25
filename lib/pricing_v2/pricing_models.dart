export '../models/workflow_models.dart' show SaleProfile;

import '../models/workflow_models.dart' show SaleProfile;

enum MarketSource {
  bunjang('bunjang.co.kr'),
  fruitsFamily('fruitsfamily.com'),
  kream('kream.co.kr'),
  daangn('daangn.com');

  const MarketSource(this.rootDomain);

  final String rootDomain;
}

enum MarketListingStatus { sold, reserved, active, unknown }

enum EvidenceTier { exact, similar, category }

typedef MarketMatchTier = EvidenceTier;

enum ConditionMatch { same, nearby, unknown }

enum ProductPriceGroup {
  top(clearanceFloorKrw: 3000),
  bottom(clearanceFloorKrw: 3000),
  outerwear(clearanceFloorKrw: 5000);

  const ProductPriceGroup({required this.clearanceFloorKrw});

  final int clearanceFloorKrw;
}

/// A single, auditable listing returned by market research.
///
/// Deliberately invalid values can be represented here: the deterministic
/// engine rejects them and records why instead of silently repairing evidence.
class MarketObservation {
  const MarketObservation({
    required this.observationId,
    required this.source,
    required this.url,
    required this.title,
    required this.priceKrw,
    required this.status,
    required this.matchTier,
    required this.fetchedAt,
    required this.citationVerified,
    this.listingId,
    this.shippingFeeKrw,
    this.listedAt,
    this.conditionMatch = ConditionMatch.unknown,
    this.isBundle = false,
    this.isShippingOnly = false,
    this.isPriceNegotiable = false,
    this.isOwnSale = false,
    this.brand,
    this.modelNumber,
    this.itemType,
    this.sourceReason = '',
    this.searchStage = 1,
    this.overallMatchScore,
    this.brandMatchScore,
    this.categoryMatchScore,
    this.modelMatchScore,
    this.exclusionReason,
  });

  final String observationId;
  final MarketSource source;
  final String url;
  final String title;
  final int priceKrw;
  final int? shippingFeeKrw;
  final MarketListingStatus status;
  final MarketMatchTier matchTier;
  final ConditionMatch conditionMatch;
  final DateTime? listedAt;
  final DateTime fetchedAt;
  final bool citationVerified;
  final String? listingId;
  final bool isBundle;
  final bool isShippingOnly;
  final bool isPriceNegotiable;
  final bool isOwnSale;
  final String? brand;
  final String? modelNumber;
  final String? itemType;
  final String sourceReason;
  final int searchStage;
  final double? overallMatchScore;
  final double? brandMatchScore;
  final double? categoryMatchScore;
  final double? modelMatchScore;
  final String? exclusionReason;

  int get deliveredPriceKrw => priceKrw + (shippingFeeKrw ?? 0);
}

enum ObservationUseStatus {
  used,
  invalidObservationId,
  invalidUrl,
  sourceMismatch,
  citationUnverified,
  invalidPrice,
  missingTitle,
  disallowedListing,
  duplicate,
  outlier,
  unselectedTier,
}

class ObservationDecision {
  const ObservationDecision({
    required this.observation,
    required this.status,
    this.canonicalUrl,
    this.weight,
  });

  final MarketObservation observation;
  final ObservationUseStatus status;
  final String? canonicalUrl;
  final double? weight;
}

enum EvidenceGateFailure {
  noObservations,
  insufficientListings,
  insufficientSoldListings,
  insufficientSources,
  insufficientEffectiveWeight,
  insufficientOwnSales,
  excessiveDispersion,
}

class TierEvidence {
  TierEvidence({
    required this.tier,
    required this.uniqueListingCount,
    required this.soldListingCount,
    required this.sourceCount,
    required this.ownSaleCount,
    required this.effectiveWeight,
    required this.q20Krw,
    required this.q25Krw,
    required this.q35Krw,
    required this.q50Krw,
    required this.q75Krw,
    required this.relativeIqr,
    required List<EvidenceGateFailure> failures,
  }) : failures = List.unmodifiable(failures);

  final MarketMatchTier tier;
  final int uniqueListingCount;
  final int soldListingCount;
  final int sourceCount;
  final int ownSaleCount;
  final double effectiveWeight;
  final double? q20Krw;
  final double? q25Krw;
  final double? q35Krw;
  final double? q50Krw;
  final double? q75Krw;
  final double? relativeIqr;
  final List<EvidenceGateFailure> failures;

  bool get passed => failures.isEmpty;
}

class PriceEvidence {
  PriceEvidence({
    required this.selectedTier,
    required List<TierEvidence> tiers,
    required List<ObservationDecision> observations,
  }) : tiers = List.unmodifiable(tiers),
       observations = List.unmodifiable(observations);

  final MarketMatchTier? selectedTier;
  final List<TierEvidence> tiers;
  final List<ObservationDecision> observations;

  List<MarketObservation> get usedObservations => List.unmodifiable(
    observations
        .where((decision) => decision.status == ObservationUseStatus.used)
        .map((decision) => decision.observation),
  );

  TierEvidence? get selectedTierEvidence {
    final selected = selectedTier;
    if (selected == null) return null;
    for (final evidence in tiers) {
      if (evidence.tier == selected) return evidence;
    }
    return null;
  }
}

class PriceRecommendationV2 {
  const PriceRecommendationV2({
    required this.generalKrw,
    required this.fastKrw,
    required this.clearanceKrw,
    required this.basedOnTier,
  }) : assert(generalKrw >= fastKrw),
       assert(fastKrw >= clearanceKrw);

  final int generalKrw;
  final int fastKrw;
  final int clearanceKrw;
  final MarketMatchTier basedOnTier;

  int forProfile(SaleProfile profile) => switch (profile) {
    SaleProfile.general => generalKrw,
    SaleProfile.fast => fastKrw,
    SaleProfile.clearance => clearanceKrw,
  };
}

typedef PriceRecommendation = PriceRecommendationV2;

enum RecommendationStatus { recommended, needsReview }

typedef PriceDecisionStatus = RecommendationStatus;

enum PriceDecisionReason {
  noUsableObservations,
  insufficientEvidence,
  excessiveDispersion,
}

class PriceDecision {
  PriceDecision._({
    required this.profile,
    required this.status,
    required this.recommendation,
    required this.evidence,
    required List<PriceDecisionReason> reasons,
  }) : reasons = List.unmodifiable(reasons);

  factory PriceDecision.recommended({
    required SaleProfile profile,
    required PriceRecommendation recommendation,
    required PriceEvidence evidence,
  }) {
    return PriceDecision._(
      profile: profile,
      status: PriceDecisionStatus.recommended,
      recommendation: recommendation,
      evidence: evidence,
      reasons: const [],
    );
  }

  factory PriceDecision.needsReview({
    required SaleProfile profile,
    required PriceEvidence evidence,
    required List<PriceDecisionReason> reasons,
  }) {
    return PriceDecision._(
      profile: profile,
      status: PriceDecisionStatus.needsReview,
      recommendation: null,
      evidence: evidence,
      reasons: reasons,
    );
  }

  final SaleProfile profile;
  final RecommendationStatus status;
  final PriceRecommendationV2? recommendation;
  final PriceEvidence evidence;
  final List<PriceDecisionReason> reasons;

  int? get priceKrw => recommendation?.forProfile(profile);
  bool get isRecommended => status == PriceDecisionStatus.recommended;
}

class WeightedPricePoint {
  const WeightedPricePoint({required this.priceKrw, required this.weight});

  final double priceKrw;
  final double weight;
}
