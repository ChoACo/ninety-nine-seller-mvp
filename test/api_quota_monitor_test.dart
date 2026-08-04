import 'package:flutter_test/flutter_test.dart';
import 'package:ninety_nine_seller_mvp/services/openrouter/api_quota_monitor.dart';
import 'package:ninety_nine_seller_mvp/services/openrouter/unified_llm_client.dart';

void main() {
  test('parses limit and remaining into an HP ratio', () {
    final monitor = ApiQuotaMonitor();
    addTearDown(monitor.dispose);

    monitor.update(
      const LlmRateLimitSnapshot(limitRequests: 200, remainingRequests: 142),
    );

    expect(monitor.limit, 200);
    expect(monitor.remaining, 142);
    expect(monitor.healthRatio, closeTo(142 / 200, 0.0001));
    expect(monitor.level, ApiQuotaLevel.healthy);
  });

  test('maps HP ratio onto green/amber/red levels at the 0.5 and 0.2 bounds',
      () {
    ApiQuotaLevel levelFor(int remaining, int limit) {
      final monitor = ApiQuotaMonitor();
      monitor.update(
        LlmRateLimitSnapshot(limitRequests: limit, remainingRequests: remaining),
      );
      return monitor.level;
    }

    expect(levelFor(200, 200), ApiQuotaLevel.healthy);
    expect(levelFor(100, 200), ApiQuotaLevel.healthy);
    expect(levelFor(99, 200), ApiQuotaLevel.warning);
    expect(levelFor(40, 200), ApiQuotaLevel.warning);
    expect(levelFor(39, 200), ApiQuotaLevel.critical);
    expect(levelFor(1, 200), ApiQuotaLevel.critical);
  });

  test('unknown until the first response', () {
    final monitor = ApiQuotaMonitor();
    addTearDown(monitor.dispose);

    expect(monitor.healthRatio, isNull);
    expect(monitor.level, ApiQuotaLevel.unknown);
  });

  test('credit balance drives the HP ratio when present', () {
    final monitor = ApiQuotaMonitor();
    addTearDown(monitor.dispose);

    monitor.updateCredit(
      const LlmCreditSnapshot(remaining: 87.66, limit: 100),
    );

    expect(monitor.creditRemaining, 87.66);
    expect(monitor.creditLimit, 100);
    expect(monitor.healthRatio, closeTo(87.66 / 100, 0.0001));
    expect(monitor.level, ApiQuotaLevel.healthy);
  });

  test('unlimited key with a positive balance is treated as full HP', () {
    final monitor = ApiQuotaMonitor();
    addTearDown(monitor.dispose);

    monitor.updateCredit(const LlmCreditSnapshot(remaining: 12.34));

    expect(monitor.healthRatio, 1.0);
    expect(monitor.level, ApiQuotaLevel.healthy);
  });

  test('credit takes precedence over request rate-limit HP', () {
    final monitor = ApiQuotaMonitor();
    addTearDown(monitor.dispose);

    monitor.update(
      const LlmRateLimitSnapshot(limitRequests: 20, remainingRequests: 1),
    );
    monitor.updateCredit(
      const LlmCreditSnapshot(remaining: 87.66, limit: 100),
    );

    expect(monitor.healthRatio, closeTo(0.8766, 0.0001));
  });

  test('exhausted quota (remaining <= 0) pauses the gate', () {
    final monitor = ApiQuotaMonitor();
    addTearDown(monitor.dispose);

    monitor.update(
      const LlmRateLimitSnapshot(limitRequests: 20, remainingRequests: 0),
    );

    expect(monitor.isPaused, isTrue);
  });

  test('a 429 pauses for the reset window then auto-resumes waiters', () async {
    final monitor = ApiQuotaMonitor();
    addTearDown(monitor.dispose);

    monitor.reportRateLimited(
      LlmRateLimitSnapshot(
        remainingRequests: 0,
        resetAt: DateTime.now().add(const Duration(milliseconds: 150)),
      ),
    );

    expect(monitor.isPaused, isTrue);
    expect(monitor.rateLimitHitCount, 1);
    expect(monitor.resumeAt, isNotNull);

    var resumed = false;
    final waiter = monitor.waitWhilePaused().then((_) => resumed = true);

    await Future<void>.delayed(const Duration(milliseconds: 400));

    expect(monitor.isPaused, isFalse);
    expect(resumed, isTrue);
    await waiter;
  });

  test('resume releases every waiter early', () async {
    final monitor = ApiQuotaMonitor();
    addTearDown(monitor.dispose);

    monitor.reportRateLimited(
      LlmRateLimitSnapshot(
        remainingRequests: 0,
        resetAt: DateTime.now().add(const Duration(seconds: 60)),
      ),
    );

    var resumed = false;
    final waiter = monitor.waitWhilePaused().then((_) => resumed = true);

    monitor.resume();
    await waiter;

    expect(resumed, isTrue);
    expect(monitor.isPaused, isFalse);
    expect(monitor.resumeAt, isNull);
  });

  test('resetForTesting swaps the global instance', () {
    final before = ApiQuotaMonitor.instance;

    ApiQuotaMonitor.resetForTesting();

    expect(identical(ApiQuotaMonitor.instance, before), isFalse);
    expect(ApiQuotaMonitor.instance.isPaused, isFalse);
  });
}
