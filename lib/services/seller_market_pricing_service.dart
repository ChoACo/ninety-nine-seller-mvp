import '../models/recognition/recognition_contracts.dart';
import '../pricing_v2/deterministic_pricing_engine.dart';
import '../pricing_v2/pricing_models.dart';
import 'gateway_market_quotes.dart';
import 'gateway_recognition_result.dart';
import 'seller_ai_gateway.dart';

class MarketResearchUnavailableException implements Exception {
  const MarketResearchUnavailableException(this.message);

  final String message;

  @override
  String toString() => message;
}

final class SellerMarketPricingResult {
  const SellerMarketPricingResult({
    required this.quotes,
    required this.decision,
    required this.highRisk,
  });

  final GatewayMarketQuoteResult quotes;
  final PriceDecision decision;
  final bool highRisk;

  bool get requiresManualReview => highRisk || !decision.isRecommended;

  /// Returns no price when evidence is insufficient or the product is high
  /// risk. There is deliberately no legacy price-table or AI guess fallback.
  int? get approvedAutomaticPriceKrw =>
      requiresManualReview ? null : decision.priceKrw;
}

class SellerMarketPricingService {
  const SellerMarketPricingService({
    required this.gateway,
    this.engine = const DeterministicPricingEngine(),
  });

  final SellerMarketGateway gateway;
  final DeterministicPricingEngine engine;

  Future<SellerMarketPricingResult> researchAndEvaluate({
    required String workItemId,
    required String idempotencyKey,
    required GatewayRecognitionEvidence recognition,
    required SaleProfile profile,
    required ProductPriceGroup productGroup,
    required DateTime asOf,
    double ownSalesCorrectionFactor = 1,
    bool confirmUnknownOutcomeRetry = false,
  }) async {
    final itemType = _factValue(recognition.itemType);
    if (itemType == null) {
      throw const MarketResearchUnavailableException(
        '의류 종류를 확인한 뒤 시세 검색을 실행해 주세요.',
      );
    }
    final response = await gateway.marketQuotes(
      idempotencyKey: idempotencyKey,
      confirmRetry: confirmUnknownOutcomeRetry,
      facts: <String, Object?>{
        'workItemId': workItemId,
        'brand': _factValue(recognition.brand),
        'modelNumber': _factValue(recognition.modelNumber),
        'itemType': itemType,
        'target': _factValue(recognition.target),
        'color': _factValue(recognition.color),
        'condition': _factValue(recognition.condition),
      },
    );
    final quotes = GatewayMarketQuoteResult.fromGatewayResponse(response);
    final decision = engine.evaluate(
      observations: quotes.observations,
      profile: profile,
      productGroup: productGroup,
      asOf: asOf.toUtc(),
      correctionFactor: ownSalesCorrectionFactor,
    );
    return SellerMarketPricingResult(
      quotes: quotes,
      decision: decision,
      highRisk: recognition.highRisk,
    );
  }
}

String? _factValue(FieldObservation<String> observation) {
  if (observation.status == ObservationStatus.unknown ||
      observation.status == ObservationStatus.conflict) {
    return null;
  }
  final value = observation.value?.trim();
  return value == null || value.isEmpty ? null : value;
}
