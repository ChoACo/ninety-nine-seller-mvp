/// Thrown when a caller observes that a [CancellationToken] guarding the
/// current operation has been cancelled.
final class OperationCancelledException implements Exception {
  const OperationCancelledException([this.message = '작업이 취소되었습니다.']);

  final String message;

  @override
  String toString() => message;
}

/// Cooperative cancellation flag shared between a caller and the background
/// work it starts (AI pipeline calls, HTTP requests, etc.).
///
/// Cancelling never forcibly kills a running [Future] by itself. Every leaf
/// that performs real work must either poll [isCancelled]/[throwIfCancelled]
/// between steps, or register an [onCancel] callback that actively tears
/// down the resource it owns (for example closing an in-flight
/// `HttpClient`) as soon as [cancel] is called. This is what turns a
/// "give up waiting" timeout into a true abort of the background work.
final class CancellationToken {
  bool _cancelled = false;
  final List<void Function()> _listeners = <void Function()>[];

  bool get isCancelled => _cancelled;

  /// Registers [callback] to run as soon as the token is cancelled. Runs
  /// [callback] immediately if the token is already cancelled.
  ///
  /// Returns a function that removes the listener. Callers must invoke it
  /// once the guarded work finishes (success or failure) so cancelling the
  /// token later never touches an already-disposed resource.
  void Function() onCancel(void Function() callback) {
    if (_cancelled) {
      callback();
      return () {};
    }
    _listeners.add(callback);
    var removed = false;
    return () {
      if (removed) return;
      removed = true;
      _listeners.remove(callback);
    };
  }

  /// Marks the token as cancelled and synchronously notifies every listener
  /// registered through [onCancel]. Idempotent: calling this more than once
  /// has no additional effect.
  void cancel() {
    if (_cancelled) return;
    _cancelled = true;
    final listeners = List<void Function()>.of(_listeners);
    _listeners.clear();
    for (final listener in listeners) {
      listener();
    }
  }

  /// Throws [OperationCancelledException] if [cancel] has already been
  /// called. Intended for cooperative checkpoints between pipeline stages.
  void throwIfCancelled() {
    if (_cancelled) throw const OperationCancelledException();
  }
}
