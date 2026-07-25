import '../models/product_draft.dart';
import '../services/brand_normalizer.dart';

enum BunjangAnchorGroup {
  outerPadding,
  outerJumper,
  outerCoat,
  outerJacket,
  outerCardiganVest,
  topKnit,
  topSweat,
  topWoven,
  topTee,
  bottomDenim,
  bottomTailored,
  bottomShorts,
  bottomSport,
  skirt,
  dress,
  jumpsuit,
  setSuit,
  setCasual,
}

class BunjangAnchorPriceBand {
  const BunjangAnchorPriceBand({
    required this.lowKrw,
    required this.baseKrw,
    required this.highKrw,
  }) : assert(lowKrw > 0),
       assert(lowKrw <= baseKrw),
       assert(baseKrw <= highKrw),
       assert(lowKrw % 1000 == 900),
       assert(baseKrw % 1000 == 900),
       assert(highKrw % 1000 == 900);

  final int lowKrw;
  final int baseKrw;
  final int highKrw;
}

class BunjangVerifiedBrandFactor {
  const BunjangVerifiedBrandFactor({
    required this.canonicalBrand,
    required this.factor,
    required this.sampleCount,
  }) : assert(sampleCount >= 3),
       assert(factor >= BunjangAnchorPricingEngine.minimumBrandFactor),
       assert(factor <= BunjangAnchorPricingEngine.maximumBrandFactor);

  final String canonicalBrand;
  final double factor;
  final int sampleCount;
}

enum BunjangAnchorPricingStatus { recommended, deferred }

enum BunjangAnchorDeferralReason {
  highRisk,
  unconfirmedCategory,
  unsupportedCondition,
}

class BunjangAnchorPriceDecision {
  const BunjangAnchorPriceDecision._({
    required this.status,
    required this.categoryId,
    required this.group,
    required this.band,
    required this.conditionScore,
    required this.conditionFactor,
    required this.brandFactor,
    required this.brandPolicy,
    required this.recommendedPriceKrw,
    required this.deferralReason,
  });

  factory BunjangAnchorPriceDecision.recommended({
    required String categoryId,
    required BunjangAnchorGroup group,
    required BunjangAnchorPriceBand band,
    required int conditionScore,
    required double conditionFactor,
    required double brandFactor,
    required BunjangVerifiedBrandFactor? brandPolicy,
    required int recommendedPriceKrw,
  }) {
    return BunjangAnchorPriceDecision._(
      status: BunjangAnchorPricingStatus.recommended,
      categoryId: categoryId,
      group: group,
      band: band,
      conditionScore: conditionScore,
      conditionFactor: conditionFactor,
      brandFactor: brandFactor,
      brandPolicy: brandPolicy,
      recommendedPriceKrw: recommendedPriceKrw,
      deferralReason: null,
    );
  }

  factory BunjangAnchorPriceDecision.deferred({
    required String? categoryId,
    required int conditionScore,
    required BunjangAnchorDeferralReason reason,
    BunjangAnchorGroup? group,
    BunjangAnchorPriceBand? band,
  }) {
    return BunjangAnchorPriceDecision._(
      status: BunjangAnchorPricingStatus.deferred,
      categoryId: categoryId,
      group: group,
      band: band,
      conditionScore: conditionScore,
      conditionFactor: null,
      brandFactor: 1,
      brandPolicy: null,
      recommendedPriceKrw: null,
      deferralReason: reason,
    );
  }

  final BunjangAnchorPricingStatus status;
  final String? categoryId;
  final BunjangAnchorGroup? group;
  final BunjangAnchorPriceBand? band;
  final int conditionScore;
  final double? conditionFactor;
  final double brandFactor;
  final BunjangVerifiedBrandFactor? brandPolicy;
  final int? recommendedPriceKrw;
  final BunjangAnchorDeferralReason? deferralReason;

  bool get isRecommended =>
      status == BunjangAnchorPricingStatus.recommended &&
      recommendedPriceKrw != null;
}

/// Local, single-price policy for Bunjang listings.
///
/// The policy contains only aggregated anchors and brand factors. It does not
/// bundle original database rows, timestamps, image paths, or individual
/// products.
class BunjangAnchorPricingEngine {
  const BunjangAnchorPricingEngine();

  static const String policyVersion = 'bunjang-anchor-2026-07-26-v2';
  static const double minimumBrandFactor = 0.8;
  static const double maximumBrandFactor = 1.5;

  static const Map<int, double> conditionFactors = <int, double>{
    10: 1.10,
    9: 1.05,
    8: 1.00,
    7: 0.90,
    6: 0.80,
    5: 0.70,
    4: 0.60,
    3: 0.50,
    2: 0.40,
    1: 0.30,
    // Zero means the photo analysis did not classify condition. Keep the
    // personal automation moving with the conservative score-6 factor.
    0: 0.80,
  };

  static const Map<BunjangAnchorGroup, BunjangAnchorPriceBand> priceBands =
      <BunjangAnchorGroup, BunjangAnchorPriceBand>{
        BunjangAnchorGroup.outerPadding: BunjangAnchorPriceBand(
          lowKrw: 19900,
          baseKrw: 34900,
          highKrw: 59900,
        ),
        BunjangAnchorGroup.outerJumper: BunjangAnchorPriceBand(
          lowKrw: 14900,
          baseKrw: 24900,
          highKrw: 44900,
        ),
        BunjangAnchorGroup.outerCoat: BunjangAnchorPriceBand(
          lowKrw: 24900,
          baseKrw: 39900,
          highKrw: 59900,
        ),
        BunjangAnchorGroup.outerJacket: BunjangAnchorPriceBand(
          lowKrw: 19900,
          baseKrw: 29900,
          highKrw: 49900,
        ),
        BunjangAnchorGroup.outerCardiganVest: BunjangAnchorPriceBand(
          lowKrw: 12900,
          baseKrw: 21900,
          highKrw: 34900,
        ),
        BunjangAnchorGroup.topKnit: BunjangAnchorPriceBand(
          lowKrw: 12900,
          baseKrw: 21900,
          highKrw: 34900,
        ),
        BunjangAnchorGroup.topSweat: BunjangAnchorPriceBand(
          lowKrw: 11900,
          baseKrw: 19900,
          highKrw: 32900,
        ),
        BunjangAnchorGroup.topWoven: BunjangAnchorPriceBand(
          lowKrw: 9900,
          baseKrw: 18900,
          highKrw: 32900,
        ),
        BunjangAnchorGroup.topTee: BunjangAnchorPriceBand(
          lowKrw: 5900,
          baseKrw: 12900,
          highKrw: 22900,
        ),
        BunjangAnchorGroup.bottomDenim: BunjangAnchorPriceBand(
          lowKrw: 14900,
          baseKrw: 24900,
          highKrw: 39900,
        ),
        BunjangAnchorGroup.bottomTailored: BunjangAnchorPriceBand(
          lowKrw: 11900,
          baseKrw: 19900,
          highKrw: 32900,
        ),
        BunjangAnchorGroup.bottomShorts: BunjangAnchorPriceBand(
          lowKrw: 9900,
          baseKrw: 16900,
          highKrw: 26900,
        ),
        BunjangAnchorGroup.bottomSport: BunjangAnchorPriceBand(
          lowKrw: 9900,
          baseKrw: 17900,
          highKrw: 29900,
        ),
        BunjangAnchorGroup.skirt: BunjangAnchorPriceBand(
          lowKrw: 9900,
          baseKrw: 17900,
          highKrw: 29900,
        ),
        BunjangAnchorGroup.dress: BunjangAnchorPriceBand(
          lowKrw: 14900,
          baseKrw: 24900,
          highKrw: 39900,
        ),
        BunjangAnchorGroup.jumpsuit: BunjangAnchorPriceBand(
          lowKrw: 16900,
          baseKrw: 26900,
          highKrw: 42900,
        ),
        BunjangAnchorGroup.setSuit: BunjangAnchorPriceBand(
          lowKrw: 29900,
          baseKrw: 44900,
          highKrw: 69900,
        ),
        BunjangAnchorGroup.setCasual: BunjangAnchorPriceBand(
          lowKrw: 19900,
          baseKrw: 29900,
          highKrw: 49900,
        ),
      };

  /// Explicit mapping for all 54 confirmed Bunjang clothing category IDs.
  static const Map<String, BunjangAnchorGroup> categoryGroups =
      <String, BunjangAnchorGroup>{
        // Women: outerwear.
        '310300200': BunjangAnchorGroup.outerPadding,
        '310300100': BunjangAnchorGroup.outerJumper,
        '310300300': BunjangAnchorGroup.outerCoat,
        '310300400': BunjangAnchorGroup.outerJacket,
        '310300600': BunjangAnchorGroup.outerCardiganVest,
        '310300500': BunjangAnchorGroup.outerCardiganVest,
        // Women: tops.
        '310260800': BunjangAnchorGroup.topKnit,
        '310260700': BunjangAnchorGroup.topSweat,
        '310260600': BunjangAnchorGroup.topSweat,
        '310260500': BunjangAnchorGroup.topWoven,
        '310260400': BunjangAnchorGroup.topWoven,
        '310260100': BunjangAnchorGroup.topTee,
        '310260200': BunjangAnchorGroup.topTee,
        '310260300': BunjangAnchorGroup.topTee,
        // Women: bottoms.
        '310150080': BunjangAnchorGroup.bottomDenim,
        '310150010': BunjangAnchorGroup.bottomTailored,
        '310150030': BunjangAnchorGroup.bottomTailored,
        '310150090': BunjangAnchorGroup.bottomShorts,
        '310150040': BunjangAnchorGroup.bottomSport,
        '310150070': BunjangAnchorGroup.bottomSport,
        '310150999': BunjangAnchorGroup.bottomTailored,
        // Women: skirts, dresses, jumpsuits, and sets.
        '310130030': BunjangAnchorGroup.skirt,
        '310130080': BunjangAnchorGroup.skirt,
        '310130040': BunjangAnchorGroup.skirt,
        '310120030': BunjangAnchorGroup.dress,
        '310120110': BunjangAnchorGroup.dress,
        '310120020': BunjangAnchorGroup.dress,
        '310250': BunjangAnchorGroup.jumpsuit,
        '310400100': BunjangAnchorGroup.setSuit,
        '310400200': BunjangAnchorGroup.setCasual,
        '310400999': BunjangAnchorGroup.setCasual,
        // Men: outerwear.
        '320300300': BunjangAnchorGroup.outerPadding,
        '320300200': BunjangAnchorGroup.outerJumper,
        '320300100': BunjangAnchorGroup.outerCoat,
        '320300400': BunjangAnchorGroup.outerJacket,
        '320300600': BunjangAnchorGroup.outerCardiganVest,
        '320300500': BunjangAnchorGroup.outerCardiganVest,
        // Men: tops.
        '320210600': BunjangAnchorGroup.topSweat,
        '320210500': BunjangAnchorGroup.topSweat,
        '320210700': BunjangAnchorGroup.topKnit,
        '320210400': BunjangAnchorGroup.topWoven,
        '320210100': BunjangAnchorGroup.topTee,
        '320210200': BunjangAnchorGroup.topTee,
        '320210300': BunjangAnchorGroup.topTee,
        // Men: bottoms, jumpsuits, and sets.
        '320120600': BunjangAnchorGroup.bottomDenim,
        '320120100': BunjangAnchorGroup.bottomTailored,
        '320120200': BunjangAnchorGroup.bottomTailored,
        '320120300': BunjangAnchorGroup.bottomSport,
        '320120700': BunjangAnchorGroup.bottomShorts,
        '320120999': BunjangAnchorGroup.bottomTailored,
        '320400': BunjangAnchorGroup.jumpsuit,
        '320500100': BunjangAnchorGroup.setSuit,
        '320500200': BunjangAnchorGroup.setCasual,
        '320500999': BunjangAnchorGroup.setCasual,
      };

  /// Aggregated factors only; no original product row is bundled.
  static const Map<String, BunjangVerifiedBrandFactor> verifiedBrandFactors =
      <String, BunjangVerifiedBrandFactor>{
        'nike': BunjangVerifiedBrandFactor(
          canonicalBrand: 'Nike',
          factor: 1.10,
          sampleCount: 15,
        ),
        'adidas': BunjangVerifiedBrandFactor(
          canonicalBrand: 'Adidas',
          factor: 1.00,
          sampleCount: 8,
        ),
        'polo ralph lauren': BunjangVerifiedBrandFactor(
          canonicalBrand: 'Polo Ralph Lauren',
          factor: 1.20,
          sampleCount: 6,
        ),
        'ralph lauren': BunjangVerifiedBrandFactor(
          canonicalBrand: 'Ralph Lauren',
          factor: 1.20,
          sampleCount: 5,
        ),
        'the north face': BunjangVerifiedBrandFactor(
          canonicalBrand: 'The North Face',
          factor: 1.15,
          sampleCount: 5,
        ),
        'eider': BunjangVerifiedBrandFactor(
          canonicalBrand: 'Eider',
          factor: 0.85,
          sampleCount: 4,
        ),
        'lacoste': BunjangVerifiedBrandFactor(
          canonicalBrand: 'Lacoste',
          factor: 1.15,
          sampleCount: 4,
        ),
        "levi's": BunjangVerifiedBrandFactor(
          canonicalBrand: "Levi's",
          factor: 1.20,
          sampleCount: 4,
        ),
        'columbia': BunjangVerifiedBrandFactor(
          canonicalBrand: 'Columbia',
          factor: 0.90,
          sampleCount: 3,
        ),
        'hugo boss': BunjangVerifiedBrandFactor(
          canonicalBrand: 'HUGO BOSS',
          factor: 1.50,
          sampleCount: 3,
        ),
        'uniqlo': BunjangVerifiedBrandFactor(
          canonicalBrand: 'Uniqlo',
          factor: 0.80,
          sampleCount: 3,
        ),
      };

  BunjangAnchorPriceDecision evaluateDraft(
    ProductDraft draft, {
    required bool highRisk,
  }) {
    return evaluate(
      categoryId: draft.categorySmall,
      conditionScore: draft.conditionScore,
      brand: draft.brand,
      highRisk: highRisk,
    );
  }

  BunjangAnchorPriceDecision evaluate({
    required String? categoryId,
    required int conditionScore,
    required String? brand,
    required bool highRisk,
  }) {
    final normalizedCategoryId = categoryId?.trim();
    if (highRisk) {
      return BunjangAnchorPriceDecision.deferred(
        categoryId: normalizedCategoryId,
        conditionScore: conditionScore,
        reason: BunjangAnchorDeferralReason.highRisk,
      );
    }

    final group = normalizedCategoryId == null
        ? null
        : categoryGroups[normalizedCategoryId];
    if (group == null) {
      return BunjangAnchorPriceDecision.deferred(
        categoryId: normalizedCategoryId,
        conditionScore: conditionScore,
        reason: BunjangAnchorDeferralReason.unconfirmedCategory,
      );
    }
    final band = priceBands[group]!;

    final conditionFactor = conditionFactors[conditionScore];
    if (conditionFactor == null) {
      return BunjangAnchorPriceDecision.deferred(
        categoryId: normalizedCategoryId,
        conditionScore: conditionScore,
        group: group,
        band: band,
        reason: BunjangAnchorDeferralReason.unsupportedCondition,
      );
    }

    final brandPolicy = verifiedBrandFactors[_brandKey(brand)];
    final brandFactor = (brandPolicy?.factor ?? 1.0)
        .clamp(minimumBrandFactor, maximumBrandFactor)
        .toDouble();
    final rawPrice = band.baseKrw * conditionFactor * brandFactor;
    final boundedPrice = rawPrice
        .clamp(band.lowKrw.toDouble(), band.highKrw.toDouble())
        .toDouble();
    final roundedPrice = roundToNineHundred(
      boundedPrice,
    ).clamp(band.lowKrw, band.highKrw).toInt();

    return BunjangAnchorPriceDecision.recommended(
      categoryId: normalizedCategoryId!,
      group: group,
      band: band,
      conditionScore: conditionScore,
      conditionFactor: conditionFactor,
      brandFactor: brandFactor,
      brandPolicy: brandPolicy,
      recommendedPriceKrw: roundedPrice,
    );
  }

  static int roundToNineHundred(num priceKrw) {
    if (!priceKrw.isFinite || priceKrw <= 0) {
      throw ArgumentError.value(priceKrw, 'priceKrw', '가격은 양수여야 합니다.');
    }
    final rounded = ((priceKrw - 900) / 1000).round() * 1000 + 900;
    return rounded < 900 ? 900 : rounded;
  }
}

String? _brandKey(String? brand) {
  final normalized = const BrandNormalizer().normalize(brand);
  if (normalized == null) return null;
  final key = normalized
      .toLowerCase()
      .replaceAll(RegExp(r'[®™©]'), '')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  return key.isEmpty ? null : key;
}
