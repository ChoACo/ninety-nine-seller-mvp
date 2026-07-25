import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:ninety_nine_seller_mvp/pricing_v2/pricing_v2.dart';

const _engine = DeterministicPricingEngine();
final _asOf = DateTime.utc(2026, 7, 22, 12);

void main() {
  group('MarketUrlValidator', () {
    test('accepts only the four configured markets and their subdomains', () {
      expect(
        MarketUrlValidator.validate(
          'https://m.bunjang.co.kr/products/123',
        ).detectedSource,
        MarketSource.bunjang,
      );
      expect(
        MarketUrlValidator.sourceFor('https://fruitsfamily.com/product/abc'),
        MarketSource.fruitsFamily,
      );
      expect(
        MarketUrlValidator.isAllowed('https://kream.co.kr/products/1'),
        isTrue,
      );
      expect(
        MarketUrlValidator.isAllowed('https://www.daangn.com/articles/999'),
        isTrue,
      );
      expect(MarketUrlValidator.allowedRootDomains, {
        'bunjang.co.kr',
        'fruitsfamily.com',
        'kream.co.kr',
        'daangn.com',
      });
    });

    test('rejects insecure and deceptive URLs', () {
      expect(
        MarketUrlValidator.validate('http://bunjang.co.kr/products/1').error,
        MarketUrlValidationError.requiresHttps,
      );
      expect(
        MarketUrlValidator.validate(
          'https://bunjang.co.kr.evil.example/products/1',
        ).error,
        MarketUrlValidationError.unsupportedDomain,
      );
      expect(
        MarketUrlValidator.validate(
          'https://bunjang.co.kr@evil.example/products/1',
        ).error,
        MarketUrlValidationError.credentialsNotAllowed,
      );
      expect(
        MarketUrlValidator.validate(
          'https://bunjang.co.kr:8443/products/1',
        ).error,
        MarketUrlValidationError.portNotAllowed,
      );
      expect(
        MarketUrlValidator.validate('not a url').error,
        MarketUrlValidationError.malformed,
      );
    });

    test('detects a declared-source mismatch', () {
      final result = MarketUrlValidator.validate(
        'https://kream.co.kr/products/1',
        expectedSource: MarketSource.daangn,
      );

      expect(result.isValid, isFalse);
      expect(result.error, MarketUrlValidationError.sourceMismatch);
    });

    test('canonicalizes harmless tracking and query ordering', () {
      final left = MarketUrlValidator.validate(
        'https://m.bunjang.co.kr/products/1?utm_source=x&ref=share&b=2&a=1#photo',
      );
      final right = MarketUrlValidator.validate(
        'https://bunjang.co.kr/products/1?a=1&b=2',
      );

      expect(left.error, isNull);
      expect(left.canonicalUrl, right.canonicalUrl);
      expect(left.canonicalUrl, isNot(contains('utm_source')));
      expect(left.canonicalUrl, isNot(contains('ref=')));
      expect(left.canonicalUrl, isNot(contains('#')));
      expect(left.canonicalUrl, startsWith('https://bunjang.co.kr/'));
    });
  });

  group('weights and statistics', () {
    test('applies match, status, recency, and condition weights', () {
      final recentExactSold = _observation(
        id: 'recent',
        price: 10000,
        condition: ConditionMatch.same,
      );
      final oldSimilarActive = _observation(
        id: 'old',
        price: 10000,
        tier: MarketMatchTier.similar,
        status: MarketListingStatus.active,
        condition: ConditionMatch.nearby,
        listedAt: _asOf.subtract(const Duration(days: 181)),
      );
      final unknownDateAndCondition = _observation(
        id: 'unknown',
        price: 10000,
        tier: MarketMatchTier.category,
        status: MarketListingStatus.unknown,
        unknownListedAt: true,
      );

      expect(
        DeterministicPricingEngine.weightFor(recentExactSold, asOf: _asOf),
        1,
      );
      expect(
        DeterministicPricingEngine.weightFor(oldSimilarActive, asOf: _asOf),
        closeTo(0.8 * 0.55 * 0.5 * 0.85, 1e-12),
      );
      expect(
        DeterministicPricingEngine.weightFor(
          unknownDateAndCondition,
          asOf: _asOf,
        ),
        closeTo(0.55 * 0.35 * 0.65 * 0.70, 1e-12),
      );
    });

    test('uses the documented recency boundaries', () {
      double weightAt(int days) => DeterministicPricingEngine.weightFor(
        _observation(
          id: 'd$days',
          price: 10000,
          listedAt: _asOf.subtract(Duration(days: days)),
          condition: ConditionMatch.same,
        ),
        asOf: _asOf,
      );

      expect(weightAt(30), 1);
      expect(weightAt(31), 0.9);
      expect(weightAt(90), 0.9);
      expect(weightAt(91), 0.75);
      expect(weightAt(180), 0.75);
      expect(weightAt(181), 0.5);
    });

    test('computes inverse-CDF weighted quantiles', () {
      const points = [
        WeightedPricePoint(priceKrw: 1000, weight: 1),
        WeightedPricePoint(priceKrw: 2000, weight: 2),
        WeightedPricePoint(priceKrw: 3000, weight: 1),
      ];

      expect(DeterministicPricingEngine.weightedQuantile(points, 0), 1000);
      expect(DeterministicPricingEngine.weightedQuantile(points, 0.25), 1000);
      expect(DeterministicPricingEngine.weightedQuantile(points, 0.50), 2000);
      expect(DeterministicPricingEngine.weightedQuantile(points, 0.75), 2000);
      expect(DeterministicPricingEngine.weightedQuantile(points, 1), 3000);
    });

    test('weighted quantiles ignore invalid points and reject no evidence', () {
      expect(
        DeterministicPricingEngine.weightedQuantile(const [
          WeightedPricePoint(priceKrw: 1000, weight: 0),
          WeightedPricePoint(priceKrw: 2000, weight: 1),
        ], 0.5),
        2000,
      );
      expect(
        () => DeterministicPricingEngine.weightedQuantile(const [], 0.5),
        throwsArgumentError,
      );
      expect(
        () => DeterministicPricingEngine.weightedQuantile(const [
          WeightedPricePoint(priceKrw: 1000, weight: 1),
        ], 1.1),
        throwsRangeError,
      );
    });

    test('log-MAD removes an extreme listing but keeps ordinary variation', () {
      expect(
        DeterministicPricingEngine.logMadOutlierIndexes([
          10000,
          11000,
          12000,
          1000000,
        ]),
        {3},
      );
      expect(
        DeterministicPricingEngine.logMadOutlierIndexes([
          10000,
          10000,
          11000,
          12000,
        ]),
        isEmpty,
      );
    });

    test('rounds downward to an x,900 price', () {
      expect(DeterministicPricingEngine.roundDownToNineHundred(20999), 20900);
      expect(DeterministicPricingEngine.roundDownToNineHundred(20900), 20900);
      expect(DeterministicPricingEngine.roundDownToNineHundred(20000), 19900);
      expect(DeterministicPricingEngine.roundDownToNineHundred(899), 0);
    });
  });

  group('evidence gates and tier selection', () {
    for (final testCase in const [
      (tier: MarketMatchTier.exact, listings: 3),
      (tier: MarketMatchTier.similar, listings: 5),
      (tier: MarketMatchTier.category, listings: 8),
    ]) {
      test('${testCase.tier.name} passes its minimum evidence gate', () {
        final decision = _engine.evaluate(
          observations: _evidence(
            count: testCase.listings,
            tier: testCase.tier,
            soldCount: testCase.listings,
            priceFor: (_) => 20000,
            ownSaleCount: testCase.tier == MarketMatchTier.category ? 5 : 0,
          ),
          profile: SaleProfile.general,
          productGroup: ProductPriceGroup.top,
          asOf: _asOf,
        );

        expect(decision.isRecommended, isTrue);
        expect(decision.evidence.selectedTier, testCase.tier);
        expect(decision.evidence.selectedTierEvidence!.passed, isTrue);
      });
    }

    test('does not combine tiers to manufacture a passing sample', () {
      final observations = [
        ..._evidence(
          count: 2,
          tier: MarketMatchTier.exact,
          soldCount: 2,
          priceFor: (_) => 20000,
        ),
        ..._evidence(
          count: 4,
          tier: MarketMatchTier.similar,
          soldCount: 4,
          priceFor: (_) => 20000,
          idPrefix: 'similar',
        ),
      ];

      final decision = _engine.evaluate(
        observations: observations,
        profile: SaleProfile.general,
        productGroup: ProductPriceGroup.top,
        asOf: _asOf,
      );

      expect(decision.status, PriceDecisionStatus.needsReview);
      expect(decision.priceKrw, isNull);
      expect(decision.evidence.selectedTier, isNull);
    });

    test('selects exact over passing lower tiers without mixing prices', () {
      final observations = [
        ..._evidence(
          count: 3,
          tier: MarketMatchTier.exact,
          soldCount: 3,
          priceFor: (_) => 30000,
        ),
        ..._evidence(
          count: 8,
          tier: MarketMatchTier.category,
          soldCount: 8,
          priceFor: (_) => 10000,
          idPrefix: 'category',
          ownSaleCount: 5,
        ),
      ];

      final decision = _engine.evaluate(
        observations: observations,
        profile: SaleProfile.general,
        productGroup: ProductPriceGroup.top,
        asOf: _asOf,
      );

      expect(decision.evidence.selectedTier, MarketMatchTier.exact);
      expect(decision.recommendation!.generalKrw, 29900);
      expect(decision.evidence.usedObservations, hasLength(3));
      expect(
        decision.evidence.usedObservations.every(
          (observation) => observation.matchTier == MarketMatchTier.exact,
        ),
        isTrue,
      );
    });

    test('falls back from insufficient exact to passing similar evidence', () {
      final decision = _engine.evaluate(
        observations: [
          ..._evidence(
            count: 2,
            tier: MarketMatchTier.exact,
            soldCount: 2,
            priceFor: (_) => 50000,
          ),
          ..._evidence(
            count: 5,
            tier: MarketMatchTier.similar,
            soldCount: 5,
            priceFor: (_) => 20000,
            idPrefix: 'similar',
          ),
        ],
        profile: SaleProfile.general,
        productGroup: ProductPriceGroup.top,
        asOf: _asOf,
      );

      expect(decision.evidence.selectedTier, MarketMatchTier.similar);
      expect(decision.recommendation!.generalKrw, 19900);
    });

    test('two own exact sales replace the two-domain exact requirement', () {
      final decision = _engine.evaluate(
        observations: _evidence(
          count: 3,
          tier: EvidenceTier.exact,
          soldCount: 3,
          priceFor: (_) => 20000,
          singleSource: true,
          ownSaleCount: 2,
        ),
        profile: SaleProfile.general,
        productGroup: ProductPriceGroup.top,
        asOf: _asOf,
      );

      expect(decision.status, RecommendationStatus.recommended);
      expect(decision.evidence.selectedTier, EvidenceTier.exact);
      expect(decision.evidence.selectedTierEvidence!.sourceCount, 1);
      expect(decision.evidence.selectedTierEvidence!.ownSaleCount, 2);
    });

    test('active own listings do not count as completed own sales', () {
      final observations = _evidence(
        count: 3,
        tier: EvidenceTier.exact,
        soldCount: 1,
        priceFor: (_) => 20000,
        singleSource: true,
        ownSaleCount: 3,
      );
      final decision = _engine.evaluate(
        observations: observations,
        profile: SaleProfile.general,
        productGroup: ProductPriceGroup.top,
        asOf: _asOf,
      );

      expect(decision.status, RecommendationStatus.needsReview);
      expect(decision.evidence.tiers.first.ownSaleCount, 1);
      expect(
        decision.evidence.tiers.first.failures,
        contains(EvidenceGateFailure.insufficientSources),
      );
    });

    test(
      'category evidence requires five own sales in addition to domains',
      () {
        PriceDecision decide(int ownSaleCount) => _engine.evaluate(
          observations: _evidence(
            count: 8,
            tier: EvidenceTier.category,
            soldCount: 8,
            priceFor: (_) => 20000,
            ownSaleCount: ownSaleCount,
          ),
          profile: SaleProfile.general,
          productGroup: ProductPriceGroup.top,
          asOf: _asOf,
        );

        final fourOwnSales = decide(4);
        expect(fourOwnSales.status, RecommendationStatus.needsReview);
        expect(
          fourOwnSales.evidence.tiers.last.failures,
          contains(EvidenceGateFailure.insufficientOwnSales),
        );

        final fiveOwnSales = decide(5);
        expect(fiveOwnSales.status, RecommendationStatus.recommended);
        expect(fiveOwnSales.evidence.selectedTier, EvidenceTier.category);
      },
    );

    test('own similar sales do not replace its two-domain requirement', () {
      final decision = _engine.evaluate(
        observations: _evidence(
          count: 5,
          tier: EvidenceTier.similar,
          soldCount: 5,
          priceFor: (_) => 20000,
          singleSource: true,
          ownSaleCount: 5,
        ),
        profile: SaleProfile.general,
        productGroup: ProductPriceGroup.top,
        asOf: _asOf,
      );

      expect(decision.status, RecommendationStatus.needsReview);
      expect(
        decision.evidence.tiers[EvidenceTier.similar.index].failures,
        contains(EvidenceGateFailure.insufficientSources),
      );
    });

    test('reports each failed exact evidence requirement', () {
      final decision = _engine.evaluate(
        observations: _evidence(
          count: 3,
          tier: MarketMatchTier.exact,
          soldCount: 0,
          priceFor: (_) => 20000,
          singleSource: true,
          condition: ConditionMatch.unknown,
        ),
        profile: SaleProfile.general,
        productGroup: ProductPriceGroup.top,
        asOf: _asOf,
      );
      final exact = decision.evidence.tiers.first;

      expect(
        exact.failures,
        contains(EvidenceGateFailure.insufficientSoldListings),
      );
      expect(exact.failures, contains(EvidenceGateFailure.insufficientSources));
      expect(
        exact.failures,
        contains(EvidenceGateFailure.insufficientEffectiveWeight),
      );
      expect(decision.priceKrw, isNull);
    });

    test('blocks auto pricing when relative IQR exceeds 0.60', () {
      const prices = [10000, 11000, 12000, 15000, 18000, 22000, 25000, 30000];
      final decision = _engine.evaluate(
        observations: _evidence(
          count: prices.length,
          tier: MarketMatchTier.category,
          soldCount: prices.length,
          priceFor: (index) => prices[index],
          ownSaleCount: 5,
        ),
        profile: SaleProfile.general,
        productGroup: ProductPriceGroup.top,
        asOf: _asOf,
      );
      final category = decision.evidence.tiers.last;

      expect(category.relativeIqr, greaterThan(0.60));
      expect(
        category.failures,
        contains(EvidenceGateFailure.excessiveDispersion),
      );
      expect(decision.reasons, [PriceDecisionReason.excessiveDispersion]);
      expect(decision.recommendation, isNull);
    });
  });

  group('validation, deduplication, and outliers', () {
    test('requires a verified citation and a matching allowed domain', () {
      final invalid = [
        _observation(id: 'uncited', price: 10000, citationVerified: false),
        _observation(
          id: 'wrong-source',
          price: 10000,
          source: MarketSource.kream,
          url: 'https://daangn.com/articles/1',
        ),
        _observation(
          id: 'evil',
          price: 10000,
          url: 'https://bunjang.co.kr.evil.example/products/1',
        ),
      ];

      final decision = _engine.evaluate(
        observations: invalid,
        profile: SaleProfile.general,
        productGroup: ProductPriceGroup.top,
        asOf: _asOf,
      );

      expect(decision.recommendation, isNull);
      expect(
        decision.evidence.observations.map((value) => value.status),
        containsAll({
          ObservationUseStatus.citationUnverified,
          ObservationUseStatus.sourceMismatch,
          ObservationUseStatus.invalidUrl,
        }),
      );
    });

    test('rejects non-prices, missing titles, and disallowed listings', () {
      final invalid = [
        _observation(id: 'zero', price: 0),
        _observation(id: 'title', price: 10000, title: '  '),
        _observation(id: 'bundle', price: 10000, isBundle: true),
        _observation(id: 'shipping', price: 10000, isShippingOnly: true),
        _observation(id: 'negotiable', price: 10000, isNegotiable: true),
      ];

      final decision = _engine.evaluate(
        observations: invalid,
        profile: SaleProfile.clearance,
        productGroup: ProductPriceGroup.top,
        asOf: _asOf,
      );

      expect(decision.priceKrw, isNull);
      expect(decision.reasons, [PriceDecisionReason.noUsableObservations]);
      expect(
        decision.evidence.observations.map((value) => value.status),
        containsAll({
          ObservationUseStatus.invalidPrice,
          ObservationUseStatus.missingTitle,
          ObservationUseStatus.disallowedListing,
        }),
      );
    });

    test('deduplicates canonical URLs and listing IDs deterministically', () {
      final evidence = _evidence(
        count: 3,
        tier: MarketMatchTier.exact,
        soldCount: 3,
        priceFor: (_) => 20000,
      );
      final duplicateByUrl = _observation(
        id: 'duplicate-url',
        price: 90000,
        source: evidence.first.source,
        url: '${evidence.first.url}?utm_source=duplicate',
        listingId: evidence.first.listingId,
        fetchedAt: _asOf.subtract(const Duration(hours: 1)),
      );
      final duplicateById = _observation(
        id: 'duplicate-id',
        price: 80000,
        source: evidence[1].source,
        url: 'https://${evidence[1].source.rootDomain}/alternate/2',
        listingId: evidence[1].listingId,
        fetchedAt: _asOf.subtract(const Duration(hours: 1)),
      );

      final decision = _engine.evaluate(
        observations: [duplicateById, ...evidence, duplicateByUrl],
        profile: SaleProfile.general,
        productGroup: ProductPriceGroup.top,
        asOf: _asOf,
      );

      expect(decision.isRecommended, isTrue);
      expect(decision.evidence.usedObservations, hasLength(3));
      expect(
        decision.evidence.observations.where(
          (value) => value.status == ObservationUseStatus.duplicate,
        ),
        hasLength(2),
      );
      expect(decision.recommendation!.generalKrw, 19900);
    });

    test('removes log-MAD outliers before gates and quantiles', () {
      final prices = [10000, 11000, 12000, 1000000];
      final decision = _engine.evaluate(
        observations: _evidence(
          count: prices.length,
          tier: MarketMatchTier.exact,
          soldCount: prices.length,
          priceFor: (index) => prices[index],
        ),
        profile: SaleProfile.general,
        productGroup: ProductPriceGroup.top,
        asOf: _asOf,
      );

      expect(decision.isRecommended, isTrue);
      expect(decision.recommendation!.generalKrw, 10900);
      expect(
        decision.evidence.observations
            .singleWhere(
              (value) => value.status == ObservationUseStatus.outlier,
            )
            .observation
            .priceKrw,
        1000000,
      );
    });

    test('adds known shipping to the comparable delivered price', () {
      final decision = _engine.evaluate(
        observations: _evidence(
          count: 3,
          tier: MarketMatchTier.exact,
          soldCount: 3,
          priceFor: (_) => 19000,
          shippingFeeKrw: 1000,
        ),
        profile: SaleProfile.general,
        productGroup: ProductPriceGroup.top,
        asOf: _asOf,
      );

      expect(decision.recommendation!.generalKrw, 19900);
    });
  });

  group('profile formulas and floors', () {
    test('calculates general, fast, and clearance from selected quantiles', () {
      final decision = _engine.evaluate(
        observations: _evidence(
          count: 3,
          tier: MarketMatchTier.exact,
          soldCount: 3,
          priceFor: (_) => 20000,
        ),
        profile: SaleProfile.fast,
        productGroup: ProductPriceGroup.top,
        asOf: _asOf,
      );
      final recommendation = decision.recommendation!;

      expect(recommendation.generalKrw, 19900); // Q50
      expect(recommendation.fastKrw, 17900); // min(Q35, general * .90)
      expect(recommendation.clearanceKrw, 14900); // min(Q20, .75, .85)
      expect(decision.priceKrw, 17900);
    });

    test('bounds an upstream own-sales correction to plus or minus 15%', () {
      PriceDecision decide(double factor) => _engine.evaluate(
        observations: _evidence(
          count: 3,
          tier: EvidenceTier.exact,
          soldCount: 3,
          priceFor: (_) => 20000,
        ),
        profile: SaleProfile.general,
        productGroup: ProductPriceGroup.top,
        asOf: _asOf,
        correctionFactor: factor,
      );

      final PriceRecommendationV2 upper = decide(2).recommendation!;
      final PriceRecommendationV2 boundedUpper = decide(1.15).recommendation!;
      final PriceRecommendationV2 lower = decide(0.1).recommendation!;
      final PriceRecommendationV2 boundedLower = decide(0.85).recommendation!;

      expect(upper.generalKrw, boundedUpper.generalKrw);
      expect(lower.generalKrw, boundedLower.generalKrw);
      expect(upper.generalKrw, 22900);
      expect(lower.generalKrw, 16900);
    });

    test(
      'uses exact 3,000 and 5,000 floors when rounding would cross them',
      () {
        PriceDecision decide(ProductPriceGroup group, int price) =>
            _engine.evaluate(
              observations: _evidence(
                count: 3,
                tier: MarketMatchTier.exact,
                soldCount: 3,
                priceFor: (_) => price,
              ),
              profile: SaleProfile.clearance,
              productGroup: group,
              asOf: _asOf,
            );

        expect(decide(ProductPriceGroup.top, 4000).priceKrw, 3000);
        expect(decide(ProductPriceGroup.bottom, 4000).priceKrw, 3000);
        expect(decide(ProductPriceGroup.outerwear, 6000).priceKrw, 5000);
      },
    );

    test('never returns a guessed price when evidence is insufficient', () {
      final decision = _engine.evaluate(
        observations: [_observation(id: 'only-one', price: 20000)],
        profile: SaleProfile.clearance,
        productGroup: ProductPriceGroup.top,
        asOf: _asOf,
      );

      expect(decision.status, PriceDecisionStatus.needsReview);
      expect(decision.priceKrw, isNull);
      expect(decision.recommendation, isNull);
      expect(decision.reasons, [PriceDecisionReason.insufficientEvidence]);
    });
  });

  group('deterministic properties', () {
    test('recommendation is input-order invariant and always monotonic', () {
      final random = Random(9919);
      for (var iteration = 0; iteration < 100; iteration++) {
        final base = 10000 + random.nextInt(90000);
        final observations = _evidence(
          count: 8,
          tier: MarketMatchTier.exact,
          soldCount: 8,
          priceFor: (_) => (base * (0.90 + random.nextDouble() * 0.20)).round(),
          idPrefix: 'property-$iteration',
        );
        final shuffled = [...observations]..shuffle(random);

        final left = _engine.evaluate(
          observations: observations,
          profile: SaleProfile.general,
          productGroup: ProductPriceGroup.top,
          asOf: _asOf,
        );
        final right = _engine.evaluate(
          observations: shuffled,
          profile: SaleProfile.general,
          productGroup: ProductPriceGroup.top,
          asOf: _asOf,
        );

        expect(left.isRecommended, isTrue, reason: 'iteration $iteration');
        expect(right.isRecommended, isTrue, reason: 'iteration $iteration');
        expect(
          right.recommendation!.generalKrw,
          left.recommendation!.generalKrw,
        );
        expect(right.recommendation!.fastKrw, left.recommendation!.fastKrw);
        expect(
          right.recommendation!.clearanceKrw,
          left.recommendation!.clearanceKrw,
        );

        final recommendation = left.recommendation!;
        expect(
          recommendation.generalKrw,
          greaterThanOrEqualTo(recommendation.fastKrw),
        );
        expect(
          recommendation.fastKrw,
          greaterThanOrEqualTo(recommendation.clearanceKrw),
        );
        for (final price in [
          recommendation.generalKrw,
          recommendation.fastKrw,
          recommendation.clearanceKrw,
        ]) {
          expect(
            price == ProductPriceGroup.top.clearanceFloorKrw ||
                price % 1000 == 900,
            isTrue,
            reason: 'unexpected rounded price $price',
          );
        }
      }
    });

    test('multiplying every weight leaves the weighted quantile unchanged', () {
      final random = Random(42);
      for (var iteration = 0; iteration < 100; iteration++) {
        final points = List.generate(
          20,
          (_) => WeightedPricePoint(
            priceKrw: 1000 + random.nextInt(100000).toDouble(),
            weight: 0.1 + random.nextDouble() * 2,
          ),
        );
        final scaled = points
            .map(
              (point) => WeightedPricePoint(
                priceKrw: point.priceKrw,
                weight: point.weight * 7.25,
              ),
            )
            .toList();
        for (final quantile in const [0.20, 0.35, 0.50, 0.75]) {
          expect(
            DeterministicPricingEngine.weightedQuantile(points, quantile),
            DeterministicPricingEngine.weightedQuantile(scaled, quantile),
          );
        }
      }
    });

    test('lower-tier evidence cannot alter a passing exact price', () {
      final exact = _evidence(
        count: 3,
        tier: MarketMatchTier.exact,
        soldCount: 3,
        priceFor: (_) => 20000,
      );
      final baseline = _engine.evaluate(
        observations: exact,
        profile: SaleProfile.general,
        productGroup: ProductPriceGroup.top,
        asOf: _asOf,
      );
      final withCategory = _engine.evaluate(
        observations: [
          ...exact,
          ..._evidence(
            count: 20,
            tier: MarketMatchTier.category,
            soldCount: 20,
            priceFor: (_) => 200000,
            idPrefix: 'irrelevant-category',
            ownSaleCount: 5,
          ),
        ],
        profile: SaleProfile.general,
        productGroup: ProductPriceGroup.top,
        asOf: _asOf,
      );

      expect(withCategory.evidence.selectedTier, MarketMatchTier.exact);
      expect(withCategory.priceKrw, baseline.priceKrw);
    });
  });
}

MarketObservation _observation({
  required String id,
  required int price,
  MarketSource source = MarketSource.bunjang,
  String? url,
  String title = '빈티지 의류',
  String? listingId,
  int? shippingFeeKrw,
  MarketListingStatus status = MarketListingStatus.sold,
  MarketMatchTier tier = MarketMatchTier.exact,
  ConditionMatch condition = ConditionMatch.unknown,
  DateTime? listedAt,
  bool unknownListedAt = false,
  DateTime? fetchedAt,
  bool citationVerified = true,
  bool isBundle = false,
  bool isShippingOnly = false,
  bool isNegotiable = false,
  bool isOwnSale = false,
}) {
  return MarketObservation(
    observationId: id,
    source: source,
    url: url ?? 'https://${source.rootDomain}/products/$id',
    title: title,
    priceKrw: price,
    shippingFeeKrw: shippingFeeKrw,
    status: status,
    matchTier: tier,
    conditionMatch: condition,
    listedAt: unknownListedAt
        ? null
        : listedAt ?? _asOf.subtract(const Duration(days: 10)),
    fetchedAt: fetchedAt ?? _asOf,
    citationVerified: citationVerified,
    listingId: listingId ?? id,
    isBundle: isBundle,
    isShippingOnly: isShippingOnly,
    isPriceNegotiable: isNegotiable,
    isOwnSale: isOwnSale,
  );
}

List<MarketObservation> _evidence({
  required int count,
  required MarketMatchTier tier,
  required int soldCount,
  required int Function(int index) priceFor,
  String idPrefix = 'listing',
  bool singleSource = false,
  ConditionMatch condition = ConditionMatch.same,
  int? shippingFeeKrw,
  int ownSaleCount = 0,
}) {
  return List.generate(count, (index) {
    final source = singleSource
        ? MarketSource.bunjang
        : MarketSource.values[index % MarketSource.values.length];
    return _observation(
      id: '$idPrefix-${tier.name}-$index',
      price: priceFor(index),
      source: source,
      status: index < soldCount
          ? MarketListingStatus.sold
          : MarketListingStatus.active,
      tier: tier,
      condition: condition,
      shippingFeeKrw: shippingFeeKrw,
      isOwnSale: index < ownSaleCount,
    );
  });
}
