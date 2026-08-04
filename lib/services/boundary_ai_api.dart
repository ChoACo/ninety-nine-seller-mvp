import '../models/hybrid_boundary.dart';

abstract interface class BoundaryAiApi {
  Future<BoundaryAiResponse> classify(
    BoundaryAiRequest request, {
    required String apiKey,
  });
}

final class BoundaryAiException implements Exception {
  const BoundaryAiException(this.message);
  final String message;

  @override
  String toString() => message;
}
