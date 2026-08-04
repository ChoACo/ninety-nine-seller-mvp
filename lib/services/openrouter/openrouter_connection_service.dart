// ignore_for_file: curly_braces_in_flow_control_structures

import 'openrouter_credential_store.dart';
import 'unified_llm_client.dart';

/// Outcome of a lightweight OpenRouter connection + credit probe. The credit
/// snapshot is fed back into [ApiQuotaMonitor] so the HP bar updates instantly.
final class OpenRouterConnectionResult {
  const OpenRouterConnectionResult({
    required this.succeeded,
    this.summary,
    this.rateLimit = LlmRateLimitSnapshot.empty,
    this.credit = LlmCreditSnapshot.empty,
    this.error,
  });

  final bool succeeded;
  final String? summary;
  final LlmRateLimitSnapshot rateLimit;
  final LlmCreditSnapshot credit;
  final String? error;
}

/// Runs the probe for one master key and normalizes success/failure into an
/// [OpenRouterConnectionResult] without leaking the raw key.
typedef OpenRouterConnectionTester =
    Future<OpenRouterConnectionResult> Function(String apiKey);

/// Default [OpenRouterConnectionTester] backed by [UnifiedLlmClient].
///
/// Validates the key and reads the remaining credit balance through
/// `GET /api/v1/key`. OpenRouter omits `X-RateLimit-*` headers from successful
/// inference responses, so the key endpoint is the only reliable quota probe;
/// `waitForQuota: false` keeps the probe responsive even while the send queue
/// is paused.
OpenRouterConnectionTester defaultOpenRouterConnectionTester({
  UnifiedLlmClient? client,
}) {
  final resolved = client ?? UnifiedLlmClient();
  return (String apiKey) async {
    try {
      final credit = await resolved.fetchCreditSnapshot(apiKey: apiKey);
      return OpenRouterConnectionResult(
        succeeded: true,
        summary: _creditSummary(credit),
        credit: credit,
      );
    } on UnifiedLlmException catch (error) {
      return OpenRouterConnectionResult(
        succeeded: false,
        error: redactSensitiveText(error.toString()),
        rateLimit: error.rateLimit,
      );
    } on Object catch (error) {
      return OpenRouterConnectionResult(
        succeeded: false,
        error: redactSensitiveText(error),
      );
    }
  };
}

String _creditSummary(LlmCreditSnapshot credit) {
  String dollars(double? value) {
    if (value == null) return '-';
    return value.toStringAsFixed(2);
  }

  if (credit.remaining != null) {
    return credit.limit != null
        ? '잔여 크레딧 \$${dollars(credit.remaining)} / \$${dollars(credit.limit)}'
        : '잔여 크레딧 \$${dollars(credit.remaining)}';
  }
  if (credit.usage != null && credit.usage! > 0) {
    return credit.isFreeTier == true
        ? '크레딧 사용량 \$${dollars(credit.usage)} · 무료 티어'
        : '크레딧 상한 미설정 · 누적 사용 \$${dollars(credit.usage)}';
  }
  if (credit.isFreeTier == true) {
    return '무료 티어 · 잔여 크레딧 없음';
  }
  return '연결 확인됨 · 크레딧 상한 미설정';
}
