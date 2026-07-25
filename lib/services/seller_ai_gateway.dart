import 'dart:io';

/// Error contract shared by the local durable workflow and its AI transport.
///
/// It is intentionally transport-neutral: the current implementation calls
/// OpenAI directly, while the workflow still needs to distinguish retryable,
/// credit, and unknown-outcome failures from parsing failures.
class SellerAiGatewayException implements Exception {
  const SellerAiGatewayException({
    required this.statusCode,
    required this.code,
    required this.messageKo,
    required this.retryable,
    this.requestId,
    this.unknownOutcome = false,
    this.cause,
  });

  final int statusCode;
  final String code;
  final String messageKo;
  final bool retryable;
  final String? requestId;
  final bool unknownOutcome;
  final Object? cause;

  bool get creditRequired => code == 'openai_credit_required';

  @override
  String toString() => messageKo;
}

/// Local-workflow contract for a photo recognition request.
abstract interface class SellerAnalysisGateway {
  Future<Map<String, Object?>> createAnalysisSession({
    required String workItemId,
    required int photoCount,
  });

  Future<Map<String, Object?>> uploadAnalysisImage({
    required String sessionId,
    required int slot,
    required File file,
  });

  Future<Map<String, Object?>> runAnalysis({
    required String sessionId,
    required String idempotencyKey,
    bool confirmRetry,
  });

  Future<Map<String, Object?>> job(String jobId);
}

/// Local-workflow contract for a price-market research request.
abstract interface class SellerMarketGateway {
  Future<Map<String, Object?>> marketQuotes({
    required String idempotencyKey,
    required Map<String, Object?> facts,
    bool confirmRetry,
  });
}
