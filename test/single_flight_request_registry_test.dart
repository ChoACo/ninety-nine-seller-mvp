import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:ninety_nine_seller_mvp/services/ai_cache/ai_response_cache.dart';
import 'package:ninety_nine_seller_mvp/services/ai_cache/single_flight_request_registry.dart';

void main() {
  test('same key shares one in-flight operation', () async {
    final registry = SingleFlightRequestRegistry();
    final gate = Completer<void>();
    var calls = 0;
    final key = AiCacheKey('a' * 64);

    final requests = List<Future<int>>.generate(
      20,
      (_) => registry.run(key, () async {
        calls++;
        await gate.future;
        return 42;
      }),
    );
    await Future<void>.delayed(Duration.zero);

    expect(calls, 1);
    expect(registry.activeRequestCount, 1);
    gate.complete();
    expect(await Future.wait(requests), everyElement(42));
    expect(registry.activeRequestCount, 0);
  });

  test('failure is shared but removed so a later request can retry', () async {
    final registry = SingleFlightRequestRegistry();
    final gate = Completer<void>();
    var calls = 0;
    final key = AiCacheKey('b' * 64);

    Future<int> failingOperation() async {
      calls++;
      await gate.future;
      throw TimeoutException('remote timeout');
    }

    final first = registry.run(key, failingOperation);
    final second = registry.run(key, failingOperation);
    gate.complete();
    await expectLater(first, throwsA(isA<TimeoutException>()));
    await expectLater(second, throwsA(isA<TimeoutException>()));
    expect(calls, 1);
    expect(registry.activeRequestCount, 0);

    expect(await registry.run(key, () async => 7), 7);
    expect(registry.activeRequestCount, 0);
  });

  test('different keys execute independently', () async {
    final registry = SingleFlightRequestRegistry();
    var calls = 0;

    final values = await Future.wait([
      registry.run(AiCacheKey('c' * 64), () async => ++calls),
      registry.run(AiCacheKey('d' * 64), () async => ++calls),
    ]);

    expect(calls, 2);
    expect(values.toSet(), {1, 2});
  });
}
