/// Single-master-key OpenRouter routing policy for the multi-agent ensemble.
///
/// Every AI stage resolves to one of these model ids and shares the same
/// OpenRouter key through [UnifiedLlmClient]. All models chosen here must
/// support `response_format = json_object`.
///
/// Model IDs without the `:free` suffix because OpenRouter deprecated the
/// free-tier naming convention in mid-2026. Use the standard paid IDs
/// instead; the actual cost is still negligible for our request sizes.
final class OpenRouterAiConfig {
  const OpenRouterAiConfig._();

  static const String baseUrl = 'https://openrouter.ai/api/v1';
  static const String chatCompletionsPath = '/chat/completions';

  /// Current key + credit probe. Returns the per-key credit cap and remaining
  /// credits, which OpenRouter does not expose through `X-RateLimit-*` headers
  /// on successful inference responses.
  static const String keyPath = '/key';
  static const String promptVersion = 'openrouter-ensemble-v2';

  /// Phase 1 - fast boundary routing (2-4 ambiguous photos).
  static const String boundaryModel = 'google/gemini-2.5-flash';

  /// Phase 2 - parallel visual fact cross-check. Both members receive the same
  /// image bytes at the same time ([EnsembleVisualFactExtractor] merges them).
  static const List<String> visualFactModels = <String>[
    'qwen/qwen3-vl-8b-instruct',
    'google/gemini-2.5-flash',
  ];

  /// Phase 3 - reasoning/copywriting. Text-only stage; the model never sees
  /// image bytes, only the validated visual facts JSON.
  static const String copywritingModel = 'deepseek/deepseek-chat';

  /// Phase 3 fallback used when a request still carries raw images (no visual
  /// facts yet) because the default copywriting model is text-only.
  static const String visionCopywritingModel = 'google/gemini-2.5-flash';

  /// Emergency relay candidates used by the resilience layer when the primary
  /// model is rate limited. Wired in together with the quota monitor.
  static const List<String> fallbackModels = <String>[
    'deepseek/deepseek-chat',
    'meta-llama/llama-3.3-70b-instruct',
    'google/gemini-2.5-flash',
  ];

  /// Vision-capable relay models for image-carrying requests. Text-only
  /// fallbacks cannot consume `image_url` parts, so [EnsembleVisualFactExtractor]
  /// and boundary requests route here instead of [fallbackModels].
  static const List<String> visionFallbackModels = <String>[
    'google/gemini-2.5-flash',
    'qwen/qwen3-vl-8b-instruct',
  ];

  /// Upper bound for an automatic quota pause. OpenRouter may report long reset
  /// windows; the API send queue never sleeps longer than this.
  static const Duration maximumQuotaPause = Duration(seconds: 120);

  /// Pause used when a 429 arrives without a usable reset window.
  static const Duration defaultQuotaPause = Duration(seconds: 10);

  static const Duration connectTimeout = Duration(seconds: 15);
  static const Duration responseTimeout = Duration(seconds: 45);
  static const Duration readTimeout = Duration(seconds: 10);
  static const int maximumOutputTokens = 1600;
  static const double defaultTemperature = 0;
}
