import 'package:flutter_test/flutter_test.dart';
import 'package:ninety_nine_seller_mvp/utils/cancellation_token.dart';

void main() {
  test('isCancelled flips exactly once and throwIfCancelled reacts to it', () {
    final token = CancellationToken();
    expect(token.isCancelled, isFalse);
    expect(token.throwIfCancelled, returnsNormally);

    token.cancel();

    expect(token.isCancelled, isTrue);
    expect(token.throwIfCancelled, throwsA(isA<OperationCancelledException>()));
  });

  test('onCancel notifies a listener registered before cancel', () {
    final token = CancellationToken();
    var notified = 0;
    token.onCancel(() => notified++);

    token.cancel();
    token.cancel(); // idempotent: no double notification.

    expect(notified, 1);
  });

  test('onCancel runs immediately when the token is already cancelled', () {
    final token = CancellationToken()..cancel();
    var notified = 0;
    token.onCancel(() => notified++);

    expect(notified, 1);
  });

  test('the unregister function returned by onCancel stops notifications', () {
    final token = CancellationToken();
    var notified = 0;
    final unregister = token.onCancel(() => notified++);

    unregister();
    token.cancel();

    expect(notified, 0);
  });

  test('multiple listeners are all notified on cancel', () {
    final token = CancellationToken();
    final calls = <String>[];
    token.onCancel(() => calls.add('a'));
    token.onCancel(() => calls.add('b'));

    token.cancel();

    expect(calls, <String>['a', 'b']);
  });
}
