abstract final class ReanalysisWorkflowPolicy {
  /// Crash-left pending rows are cancellable while idle. During a live run,
  /// only IDs still owned by that run may accept a stale UI cancel event.
  static bool canCancel({
    required bool pending,
    required bool workflowBusy,
    required bool active,
  }) {
    return pending && (!workflowBusy || active);
  }

  /// Cancelling the final active item must release a paused analyzer so its
  /// orchestration finally block can clear the mutex.
  static bool shouldStopAfterCancellation({
    required bool workflowBusy,
    required int remainingActiveCount,
  }) {
    return workflowBusy && remainingActiveCount == 0;
  }
}
