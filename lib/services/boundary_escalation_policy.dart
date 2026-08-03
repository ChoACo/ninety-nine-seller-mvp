import '../config/hybrid_boundary_config.dart';

/// Explicit opt-in budget for a more expensive boundary retry. The production
/// default is disabled and has a zero budget.
final class BoundaryEscalationPolicy {
  BoundaryEscalationPolicy({
    this.enabled = HybridBoundaryConfig.escalationEnabled,
    this.maximumRetries = HybridBoundaryConfig.maximumEscalationsPerAnalysis,
    this.confidenceThreshold = HybridBoundaryConfig.aiApplyConfidence,
    String? model,
  }) : model = model ?? HybridBoundaryConfig.escalationModel;

  final bool enabled;
  final int maximumRetries;
  final double confidenceThreshold;
  final String? model;
  final Set<String> _attemptedKeys = <String>{};
  int _reserved = 0;

  int get reservedRetries => _reserved;

  void startAnalysis() {
    _attemptedKeys.clear();
    _reserved = 0;
  }

  bool tryReserve({
    required String cacheKey,
    required double confidence,
    required bool changesGrouping,
    required bool validJsonResponse,
  }) {
    if (!enabled ||
        maximumRetries <= 0 ||
        model == null ||
        !validJsonResponse ||
        !changesGrouping ||
        confidence >= confidenceThreshold ||
        _reserved >= maximumRetries ||
        !_attemptedKeys.add(cacheKey)) {
      return false;
    }
    _reserved++;
    return true;
  }
}
