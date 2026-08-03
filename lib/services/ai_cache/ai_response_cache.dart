final class AiCacheKey {
  AiCacheKey(String value) : value = _validate(value);

  final String value;

  static String _validate(String value) {
    final normalized = value.trim().toLowerCase();
    if (!RegExp(r'^[a-f0-9]{64}$').hasMatch(normalized)) {
      throw const FormatException('AI 캐시 키 형식이 올바르지 않습니다.');
    }
    return normalized;
  }

  @override
  bool operator ==(Object other) => other is AiCacheKey && value == other.value;

  @override
  int get hashCode => value.hashCode;

  @override
  String toString() => value;
}

final class AiCachedResponse {
  const AiCachedResponse({required this.payload, required this.createdAt});

  final Map<String, Object?> payload;
  final DateTime createdAt;
}

abstract interface class AiResponseCache {
  Future<AiCachedResponse?> read(AiCacheKey key);

  /// Stores an immutable content-addressed entry. If another writer has
  /// already committed the same key, the existing valid entry wins.
  Future<void> write(AiCacheKey key, Map<String, Object?> payload);

  Future<void> remove(AiCacheKey key);
}
