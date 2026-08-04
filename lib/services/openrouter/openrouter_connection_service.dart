// ignore_for_file: curly_braces_in_flow_control_structures

import '../../config/openrouter_ai_config.dart';
import 'openrouter_credential_store.dart';
import 'unified_llm_client.dart';

/// Outcome of a lightweight OpenRouter connection + quota probe. The quota
/// snapshot is fed back into [ApiQuotaMonitor] so the HP bar updates instantly.
final class OpenRouterConnectionResult {
  const OpenRouterConnectionResult({
    required this.succeeded,
    this.summary,
    this.rateLimit = LlmRateLimitSnapshot.empty,
    this.error,
  });

  final bool succeeded;
  final String? summary;
  final LlmRateLimitSnapshot rateLimit;
  final String? error;
}

/// Runs the probe for one master key and normalizes success/failure into an
/// [OpenRouterConnectionResult] without leaking the raw key.
typedef OpenRouterConnectionTester =
    Future<OpenRouterConnectionResult> Function(String apiKey);

/// Default [OpenRouterConnectionTester] backed by [UnifiedLlmClient].
///
/// Sends a tiny chat completion on the cheapest free model. [UnifiedLlmClient]
/// already pushes every response (and 429) into [ApiQuotaMonitor], so a
/// successful probe refreshes the HP bar immediately. `waitForQuota: false`
/// keeps the probe responsive even while the send queue is paused.
OpenRouterConnectionTester defaultOpenRouterConnectionTester({
  UnifiedLlmClient? client,
}) {
  final resolved = client ?? UnifiedLlmClient();
  return (String apiKey) async {
    try {
      final response = await resolved.complete(
        apiKey: apiKey,
        request: const UnifiedLlmRequest(
          model: OpenRouterAiConfig.boundaryModel,
          maxTokens: 16,
          messages: [
            UnifiedLlmMessage(role: UnifiedLlmRole.user, text: 'ping'),
          ],
        ),
        waitForQuota: false,
      );
      final limit = response.rateLimit.limitRequests;
      final remaining = response.rateLimit.remainingRequests;
      final summary = remaining == null
          ? '잔여 한도 확인 불가'
          : limit == null
              ? '잔여 한도 $remaining'
              : '잔여 한도 $remaining / $limit';
      return OpenRouterConnectionResult(
        succeeded: true,
        summary: summary,
        rateLimit: response.rateLimit,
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
