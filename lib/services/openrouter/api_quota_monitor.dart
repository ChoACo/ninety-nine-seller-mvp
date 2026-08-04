// ignore_for_file: curly_braces_in_flow_control_structures

import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../config/openrouter_ai_config.dart';
import 'unified_llm_client.dart';

/// How much master-key "HP" remains. Maps onto the traffic-light thresholds of
/// [ApiStatusWidget]: healthy >= 50%, warning >= 20%, critical below 20%.
enum ApiQuotaLevel { healthy, warning, critical, unknown }

/// Process-wide quota state extracted from `x-ratelimit-*` response headers.
///
/// [UnifiedLlmClient] pushes every response snapshot into [update] and every
/// HTTP 429 into [reportRateLimited]. The widget and the pause gate read the
/// same object, so the HP bar and the API send queue always agree.
///
/// When the quota is exhausted (429 or `remaining <= 0`) the monitor pauses the
/// shared API gate for the reset window reported by OpenRouter. Waiters (new
/// API sends and image-pool dispatches) block in [waitWhilePaused] and are
/// released automatically when the reset timer fires.
final class ApiQuotaMonitor extends ChangeNotifier {
  ApiQuotaMonitor({Duration? maximumPause})
    : maximumPause = maximumPause ?? OpenRouterAiConfig.maximumQuotaPause;

  /// Global instance shared by [UnifiedLlmClient], the ensemble phases and the
  /// quota widget. Swap it in tests through [resetForTesting].
  static ApiQuotaMonitor instance = ApiQuotaMonitor();

  /// Replaces the global instance and cancels any pending pause timer. Safe to
  /// call between tests because waiters on the previous gate are released.
  @visibleForTesting
  static void resetForTesting() {
    instance.dispose();
    instance = ApiQuotaMonitor();
  }

  final Duration maximumPause;

  LlmRateLimitSnapshot _latest = LlmRateLimitSnapshot.empty;
  LlmCreditSnapshot _credit = LlmCreditSnapshot.empty;
  DateTime? _resumeAt;
  Timer? _pauseTimer;
  Completer<void>? _pauseGate;
  bool _isPaused = false;
  int _rateLimitHitCount = 0;
  int _fallbackUsedCount = 0;
  String? _lastFallbackModel;

  LlmRateLimitSnapshot get latest => _latest;
  LlmCreditSnapshot get credit => _credit;

  int? get limit => _latest.limitRequests;
  int? get remaining => _latest.remainingRequests;
  int? get limitTokens => _latest.limitTokens;
  int? get remainingTokens => _latest.remainingTokens;

  double? get creditRemaining => _credit.remaining;
  double? get creditLimit => _credit.limit;
  double? get creditUsage => _credit.usage;
  bool? get creditIsFreeTier => _credit.isFreeTier;

  bool get isPaused => _isPaused;
  DateTime? get resumeAt => _resumeAt;
  int get rateLimitHitCount => _rateLimitHitCount;
  int get fallbackUsedCount => _fallbackUsedCount;
  String? get lastFallbackModel => _lastFallbackModel;

  /// Fraction of the limit that is still available, clamped to `0..1`, or null
  /// until a usable quota value arrives. This is the HP gauge value.
  ///
  /// The credit balance from `GET /api/v1/key` takes precedence when present;
  /// otherwise the `x-ratelimit-*` request snapshot (only sent by OpenRouter on
  /// 429 responses) is used as a fallback.
  double? get healthRatio {
    final creditLimitValue = creditLimit;
    final creditRemainingValue = creditRemaining;
    if (creditLimitValue != null &&
        creditLimitValue > 0 &&
        creditRemainingValue != null) {
      return (creditRemainingValue / creditLimitValue).clamp(0.0, 1.0);
    }
    if (creditRemainingValue != null) {
      return creditRemainingValue > 0 ? 1.0 : 0.0;
    }
    final limitValue = limit;
    final remainingValue = remaining;
    if (limitValue == null || limitValue <= 0 || remainingValue == null) {
      return null;
    }
    return (remainingValue / limitValue).clamp(0.0, 1.0);
  }

  ApiQuotaLevel get level {
    final ratio = healthRatio;
    if (ratio == null) return ApiQuotaLevel.unknown;
    if (ratio >= 0.5) return ApiQuotaLevel.healthy;
    if (ratio >= 0.2) return ApiQuotaLevel.warning;
    return ApiQuotaLevel.critical;
  }

  Duration get pausedRemaining {
    if (!_isPaused || _resumeAt == null) return Duration.zero;
    final delta = _resumeAt!.difference(DateTime.now());
    return delta.isNegative ? Duration.zero : delta;
  }

  /// Records the latest response headers. A successful response that reports
  /// `remaining <= 0` counts as exhaustion and pauses the gate too.
  void update(LlmRateLimitSnapshot snapshot) {
    _latest = snapshot;
    if (snapshot.limited) {
      _pauseFor(_resetDurationFor(snapshot));
    }
    notifyListeners();
  }

  /// Records the credit balance reported by `GET /api/v1/key`. Drives the HP
  /// bar; does not affect the 429 pause gate.
  void updateCredit(LlmCreditSnapshot snapshot) {
    _credit = snapshot;
    notifyListeners();
  }

  /// Records an HTTP 429 and pauses the shared gate for the reset window.
  void reportRateLimited(LlmRateLimitSnapshot snapshot) {
    _latest = snapshot;
    _rateLimitHitCount++;
    _pauseFor(_resetDurationFor(snapshot));
    notifyListeners();
  }

  /// Called by [ResilientLlmClient] when a retry lands on a fallback model.
  void recordFallbackUsed(String model) {
    _fallbackUsedCount++;
    _lastFallbackModel = model;
    notifyListeners();
  }

  /// Completes immediately when the queue is not paused; otherwise completes
  /// when the reset timer fires and [resume] releases the gate.
  Future<void> waitWhilePaused() {
    final gate = _pauseGate;
    if (!_isPaused || gate == null) return Future<void>.value();
    return gate.future;
  }

  /// Cancels the pause early and releases every waiter.
  void resume() {
    if (!_isPaused) return;
    _pauseTimer?.cancel();
    _pauseTimer = null;
    _isPaused = false;
    _resumeAt = null;
    final gate = _pauseGate;
    _pauseGate = null;
    gate?.complete();
    notifyListeners();
  }

  void _pauseFor(Duration duration) {
    if (duration <= Duration.zero) return;
    final clamped = duration > maximumPause ? maximumPause : duration;
    _isPaused = true;
    _resumeAt = DateTime.now().add(clamped);
    _pauseTimer?.cancel();
    _pauseGate ??= Completer<void>();
    _pauseTimer = Timer(clamped, resume);
  }

  Duration _resetDurationFor(LlmRateLimitSnapshot snapshot) {
    final resetAt = snapshot.resetAt;
    if (resetAt != null) {
      final delta = resetAt.difference(DateTime.now());
      if (delta > Duration.zero) return delta;
    }
    final seconds = snapshot.remainingSeconds;
    if (seconds != null && seconds > 0) {
      return Duration(seconds: seconds);
    }
    return OpenRouterAiConfig.defaultQuotaPause;
  }

  @override
  void dispose() {
    _pauseTimer?.cancel();
    _pauseTimer = null;
    final gate = _pauseGate;
    _pauseGate = null;
    gate?.complete();
    super.dispose();
  }
}
