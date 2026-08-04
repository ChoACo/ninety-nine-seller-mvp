/// Single-master-key OpenRouter routing policy for the multi-agent ensemble.
///
/// Every AI stage resolves to one of these free-tier model ids and shares the
/// same OpenRouter key through [UnifiedLlmClient], so credentials stay limited
/// to exactly one key on disk.
final class OpenRouterAiConfig {
  const OpenRouterAiConfig._();

  static const String baseUrl = 'https://openrouter.ai/api/v1';
  static const String chatCompletionsPath = '/chat/completions';
  static const String promptVersion = 'openrouter-ensemble-v1';

  /// Phase 1 - fast boundary routing (2-4 ambiguous photos).
  static const String boundaryModel = 'google/gemini-2.5-flash:free';

  /// Phase 2 - parallel visual fact cross-check. Both members receive the same
  /// image bytes at the same time ([EnsembleVisualFactExtractor] merges them).
  static const List<String> visualFactModels = <String>[
    'qwen/qwen-2-vl-7b-instruct:free',
    'google/gemini-2.5-flash:free',
  ];

  /// Phase 3 - reasoning/copywriting. Text-only stage; the model never sees
  /// image bytes, only the validated visual facts JSON.
  static const String copywritingModel = 'deepseek/deepseek-r1:free';

  /// Phase 3 fallback used when a request still carries raw images (no visual
  /// facts yet) because the default copywriting model is text-only.
  static const String visionCopywritingModel = 'google/gemini-2.5-flash:free';

  /// Emergency relay candidates used by the resilience layer when the primary
  /// model is rate limited. Wired in together with the quota monitor.
  static const List<String> fallbackModels = <String>[
    'deepseek/deepseek-r1:free',
    'meta-llama/llama-3.3-70b-instruct:free',
    'google/gemini-2.5-flash:free',
  ];

  /// Vision-capable relay models for image-carrying requests. Text-only
  /// fallbacks cannot consume `image_url` parts, so [EnsembleVisualFactExtractor]
  /// and boundary requests route here instead of [fallbackModels].
  static const List<String> visionFallbackModels = <String>[
    'google/gemini-2.5-flash:free',
    'qwen/qwen-2-vl-7b-instruct:free',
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
