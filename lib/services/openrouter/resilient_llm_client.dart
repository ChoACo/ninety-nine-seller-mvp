// ignore_for_file: curly_braces_in_flow_control_structures

import '../../config/openrouter_ai_config.dart';
import '../../models/ai_pipeline_metrics.dart';
import '../../utils/cancellation_token.dart';
import 'api_quota_monitor.dart';
import 'unified_llm_client.dart';

/// 429 resilience wrapper around [UnifiedLlmClient].
///
/// Instead of waiting out a rate limit, a request that is rejected with HTTP
/// 429 is immediately resent unchanged to the next candidate model. Text
/// requests relay through [OpenRouterAiConfig.fallbackModels]; image-carrying
/// requests relay through [OpenRouterAiConfig.visionFallbackModels] because the
/// text-only fallbacks cannot consume `image_url` parts.
///
/// Every candidate attempt skips the quota gate ([UnifiedLlmClient.complete]
/// with `waitForQuota: false`) so fallback retries never block on the pause
/// they themselves just triggered. The pause still applies to the image-worker
/// dispatch and any direct (non-resilient) callers, which is what throttles the
/// queue for the reset window.
final class ResilientLlmClient {
  ResilientLlmClient({
    UnifiedLlmClient? client,
    ApiQuotaMonitor? quotaMonitor,
    List<String>? fallbackModels,
    List<String>? visionFallbackModels,
  }) : client = client ?? UnifiedLlmClient(),
       quotaMonitor = quotaMonitor ?? ApiQuotaMonitor.instance,
       fallbackModels = fallbackModels ?? OpenRouterAiConfig.fallbackModels,
       visionFallbackModels =
           visionFallbackModels ?? OpenRouterAiConfig.visionFallbackModels;

  final UnifiedLlmClient client;
  final ApiQuotaMonitor quotaMonitor;
  final List<String> fallbackModels;
  final List<String> visionFallbackModels;

  /// Sends [request] on its primary model and retries it on each fallback model
  /// when the primary answers 429. Non-rate-limit failures propagate unchanged.
  Future<UnifiedLlmResponse> complete({
    required UnifiedLlmRequest request,
    required String apiKey,
    AiPipelineStage? stage,
    CancellationToken? cancellationToken,
  }) async {
    final candidates = _candidatesFor(request);
    var lastRateLimited = const UnifiedLlmException(
      'OpenRouter API 호출 한도가 초과되었습니다.',
      retryable: true,
    );
    var firstAttempt = true;
    for (final model in candidates) {
      cancellationToken?.throwIfCancelled();
      try {
        final response = await client.complete(
          apiKey: apiKey,
          request: _withModel(request, model),
          waitForQuota: false,
          cancellationToken: cancellationToken,
        );
        if (!firstAttempt) {
          quotaMonitor.recordFallbackUsed(model);
          _recordFallbackMetric(stage, model);
        }
        return response;
      } on UnifiedLlmException catch (error) {
        if (!error.isRateLimited) rethrow;
        lastRateLimited = error;
        firstAttempt = false;
      }
    }
    throw lastRateLimited;
  }

  List<String> _candidatesFor(UnifiedLlmRequest request) {
    final fallbacks = request.isVision ? visionFallbackModels : fallbackModels;
    final seen = <String>{};
    return <String>[
      for (final model in <String>[request.model, ...fallbacks])
        if (seen.add(model)) model,
    ];
  }

  static UnifiedLlmRequest _withModel(UnifiedLlmRequest request, String model) =>
      UnifiedLlmRequest(
        model: model,
        messages: request.messages,
        temperature: request.temperature,
        maxTokens: request.maxTokens,
      );

  void _recordFallbackMetric(AiPipelineStage? stage, String model) {
    if (stage == null) return;
    AiPipelineMetricsRegistry.instance.record(
      AiPipelineMetricEvent(
        provider: 'openrouter',
        model: model,
        stage: stage,
        apiRequests: 1,
        retries: 1,
      ),
    );
  }
}
