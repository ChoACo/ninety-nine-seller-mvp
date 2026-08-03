import 'package:flutter_test/flutter_test.dart';
import 'package:ninety_nine_seller_mvp/services/boundary_escalation_policy.dart';

void main() {
  test('default escalation is disabled with zero retry budget', () {
    final policy = BoundaryEscalationPolicy();
    expect(
      policy.tryReserve(
        cacheKey: 'boundary-key',
        confidence: 0.1,
        changesGrouping: true,
        validJsonResponse: true,
      ),
      isFalse,
    );
  });

  test('retry requires every policy condition and is single-use per key', () {
    final policy = BoundaryEscalationPolicy(
      enabled: true,
      maximumRetries: 1,
      confidenceThreshold: 0.8,
      model: 'gemini-account-advanced',
    );
    expect(
      policy.tryReserve(
        cacheKey: 'same-key',
        confidence: 0.3,
        changesGrouping: false,
        validJsonResponse: true,
      ),
      isFalse,
    );
    expect(
      policy.tryReserve(
        cacheKey: 'same-key',
        confidence: 0.3,
        changesGrouping: true,
        validJsonResponse: true,
      ),
      isTrue,
    );
    expect(
      policy.tryReserve(
        cacheKey: 'same-key',
        confidence: 0.2,
        changesGrouping: true,
        validJsonResponse: true,
      ),
      isFalse,
    );
  });
}
