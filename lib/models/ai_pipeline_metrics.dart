enum AiPipelineStage { photoBoundary, visualFacts, productCopy }

final class AiPipelineMetricEvent {
  const AiPipelineMetricEvent({
    required this.provider,
    required this.model,
    required this.stage,
    this.apiRequests = 0,
    this.cacheHits = 0,
    this.cacheMisses = 0,
    this.singleFlightJoins = 0,
    this.inputImages = 0,
    this.inputTokens = 0,
    this.outputTokens = 0,
    this.retries = 0,
    this.http429 = 0,
    this.successes = 0,
    this.failures = 0,
    this.elapsed = Duration.zero,
  });

  final String provider;
  final String model;
  final AiPipelineStage stage;
  final int apiRequests;
  final int cacheHits;
  final int cacheMisses;
  final int singleFlightJoins;
  final int inputImages;
  final int inputTokens;
  final int outputTokens;
  final int retries;
  final int http429;
  final int successes;
  final int failures;
  final Duration elapsed;
}

final class AiPipelineMetricsSnapshot {
  const AiPipelineMetricsSnapshot(this.events);
  final List<AiPipelineMetricEvent> events;

  int get apiRequests => events.fold(0, (sum, item) => sum + item.apiRequests);
  int get cacheHits => events.fold(0, (sum, item) => sum + item.cacheHits);
  int get cacheMisses => events.fold(0, (sum, item) => sum + item.cacheMisses);
  int get singleFlightJoins =>
      events.fold(0, (sum, item) => sum + item.singleFlightJoins);
  int get failures => events.fold(0, (sum, item) => sum + item.failures);
  int get retries => events.fold(0, (sum, item) => sum + item.retries);
}

/// In-memory, privacy-safe counters. Events contain no prompt, API key, image,
/// Base64 data, user text, or file path and are cleared when the app exits.
final class AiPipelineMetricsCollector {
  final List<AiPipelineMetricEvent> _events = <AiPipelineMetricEvent>[];

  void record(AiPipelineMetricEvent event) => _events.add(event);

  AiPipelineMetricsSnapshot snapshot() =>
      AiPipelineMetricsSnapshot(List.unmodifiable(_events));

  void clear() => _events.clear();
}

abstract final class AiPipelineMetricsRegistry {
  static final AiPipelineMetricsCollector instance =
      AiPipelineMetricsCollector();
}
