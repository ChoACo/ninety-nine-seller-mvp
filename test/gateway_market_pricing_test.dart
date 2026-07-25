import 'package:flutter_test/flutter_test.dart';
import 'package:ninety_nine_seller_mvp/pricing_v2/pricing_models.dart';
import 'package:ninety_nine_seller_mvp/services/gateway_market_quotes.dart';
import 'package:ninety_nine_seller_mvp/services/gateway_recognition_result.dart';
import 'package:ninety_nine_seller_mvp/services/seller_ai_gateway.dart';
import 'package:ninety_nine_seller_mvp/services/seller_market_pricing_service.dart';

void main() {
  test('검증된 AI 출처만 관측값으로 변환하고 가격 V2를 결정한다', () async {
    final response = _marketResponse();
    final parsed = GatewayMarketQuoteResult.fromGatewayResponse(response);

    expect(parsed.observations, hasLength(3));
    expect(parsed.observations.every((item) => item.citationVerified), isTrue);
    expect(parsed.observations.first.sourceReason, '브랜드와 품목 일치');
    expect(parsed.observations.first.brand, 'Nike');

    final gateway = _FakeMarketGateway(response);
    final service = SellerMarketPricingService(gateway: gateway);
    final result = await service.researchAndEvaluate(
      workItemId: 'item-1',
      idempotencyKey: 'market-item-1',
      recognition: _recognitionEvidence(),
      profile: SaleProfile.general,
      productGroup: ProductPriceGroup.top,
      asOf: DateTime.utc(2026, 7, 22),
    );

    expect(gateway.lastFacts?['itemType'], '후드티');
    expect(gateway.lastFacts?['brand'], 'Nike');
    expect(gateway.lastIdempotencyKey, 'market-item-1');
    expect(result.requiresManualReview, isFalse);
    expect(result.approvedAutomaticPriceKrw, 21900);
    expect(result.decision.recommendation?.fastKrw, 18900);
    expect(result.decision.recommendation?.clearanceKrw, 15900);
  });

  test('근거가 부족하면 기존 가격표나 AI 추정가로 대체하지 않는다', () async {
    final response = _marketResponse(observationCount: 1);
    final service = SellerMarketPricingService(
      gateway: _FakeMarketGateway(response),
    );
    final result = await service.researchAndEvaluate(
      workItemId: 'item-1',
      idempotencyKey: 'market-item-1',
      recognition: _recognitionEvidence(),
      profile: SaleProfile.general,
      productGroup: ProductPriceGroup.top,
      asOf: DateTime.utc(2026, 7, 22),
    );

    expect(result.decision.isRecommended, isFalse);
    expect(result.approvedAutomaticPriceKrw, isNull);
    expect(
      result.decision.reasons,
      contains(PriceDecisionReason.insufficientEvidence),
    );
  });

  test('응답 sources에 없는 URL은 citation 미검증으로 유지되어 가격에서 제외된다', () {
    final response = _marketResponse();
    final result = Map<String, Object?>.from(response['result']! as Map);
    result['verifiedSources'] = <Object?>[
      'https://bunjang.co.kr/products/not-the-listing',
    ];
    response['result'] = result;

    final parsed = GatewayMarketQuoteResult.fromGatewayResponse(response);
    expect(parsed.observations.every((item) => !item.citationVerified), isTrue);
  });
}

final class _FakeMarketGateway implements SellerMarketGateway {
  _FakeMarketGateway(this.response);

  final Map<String, Object?> response;
  Map<String, Object?>? lastFacts;
  String? lastIdempotencyKey;

  @override
  Future<Map<String, Object?>> marketQuotes({
    required String idempotencyKey,
    required Map<String, Object?> facts,
    bool confirmRetry = false,
  }) async {
    lastIdempotencyKey = idempotencyKey;
    lastFacts = Map<String, Object?>.from(facts);
    return response;
  }
}

Map<String, Object?> _marketResponse({int observationCount = 3}) {
  final observations = <Map<String, Object?>>[
    _marketObservation(
      marketplace: 'bunjang',
      url: 'https://bunjang.co.kr/products/1',
      price: 20000,
    ),
    _marketObservation(
      marketplace: 'fruitsfamily',
      url: 'https://fruitsfamily.com/product/2',
      price: 22000,
    ),
    _marketObservation(
      marketplace: 'bunjang',
      url: 'https://bunjang.co.kr/products/3',
      price: 24000,
    ),
  ].take(observationCount).toList(growable: false);
  return <String, Object?>{
    'jobId': 'market-server-job-1',
    'cached': false,
    'result': <String, Object?>{
      'kind': 'marketQuotes',
      'model': 'gpt-search-test',
      'promptVersion': 'market-v1',
      'serverConfigVersion': 'config-v1',
      'schemaVersion': 1,
      'observations': observations,
      'rejectedObservationCount': 0,
      'verifiedSources': observations
          .map((observation) => observation['url'])
          .toList(growable: false),
      'usage': <String, Object?>{'total_tokens': 200},
    },
  };
}

Map<String, Object?> _marketObservation({
  required String marketplace,
  required String url,
  required int price,
}) => <String, Object?>{
  'marketplace': marketplace,
  'url': url,
  'title': 'Nike 후드티',
  'price_krw': price,
  'shipping_krw': 0,
  'listing_status': 'sold',
  'posted_at': '2026-07-20T00:00:00Z',
  'observed_at': '2026-07-22T00:00:00Z',
  'brand': 'Nike',
  'model_number': null,
  'item_type': '후드티',
  'match_tier': 'exact',
  'reason': '브랜드와 품목 일치',
};

GatewayRecognitionEvidence _recognitionEvidence() {
  return GatewayRecognitionEvidence.fromJson(<String, Object?>{
    'schema_version': 1,
    'fields': <String, Object?>{
      'brand': _observed('Nike'),
      'model_number': _unknown(),
      'item_type': _observed('후드티'),
      'target': _observed('남성'),
      'color': _observed('검정'),
      'pattern': _unknown(),
      'material': _unknown(),
      'label_size': _observed('M'),
      'recommended_size': _observed('M'),
      'condition': _observed('사용감 있음'),
      'defects': _unknown(),
      'made_in': _unknown(),
      'estimated_year': _unknown(),
      'category_label': _observed('후드티'),
      'high_risk_brand': _unknown(),
      'authenticity_concern': _unknown(),
    },
    'photo_roles': <Object?>[
      <String, Object?>{
        'photo_id': 'photo-0',
        'role': 'front',
        'confidence': 0.95,
      },
    ],
  });
}

Map<String, Object?> _observed(String value) => <String, Object?>{
  'value': value,
  'confidence': 0.95,
  'status': 'observed',
  'evidence_photo_ids': <Object?>['photo-0'],
  'raw_text': value,
  'candidates': <Object?>[],
};

Map<String, Object?> _unknown() => <String, Object?>{
  'value': null,
  'confidence': 0.0,
  'status': 'unknown',
  'evidence_photo_ids': <Object?>[],
  'raw_text': null,
  'candidates': <Object?>[],
};
