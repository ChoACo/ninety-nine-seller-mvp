import 'ai_response_cache.dart';

/// Coalesces concurrent work for the same content-addressed cache key.
///
/// Successful values and failures are shared only while the operation is in
/// flight. The entry is always removed afterwards, so a failed request can be
/// retried and completed requests remain the responsibility of the cache.
final class SingleFlightRequestRegistry {
  final Map<AiCacheKey, Future<Object?>> _inFlight =
      <AiCacheKey, Future<Object?>>{};

  int get activeRequestCount => _inFlight.length;

  Future<T> run<T>(
    AiCacheKey key,
    Future<T> Function() operation, {
    void Function()? onJoin,
  }) {
    final existing = _inFlight[key];
    if (existing != null) {
      onJoin?.call();
      return existing.then((value) => value as T);
    }

    late final Future<Object?> shared;
    shared = Future<T>.sync(operation)
        .then<Object?>((value) => value)
        .whenComplete(() {
          if (identical(_inFlight[key], shared)) {
            _inFlight.remove(key);
          }
        });
    _inFlight[key] = shared;
    return shared.then((value) => value as T);
  }
}
