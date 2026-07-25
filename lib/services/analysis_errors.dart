class AnalysisWorkflowException implements Exception {
  const AnalysisWorkflowException(this.stage, this.cause);

  final String stage;
  final Object cause;

  @override
  String toString() => '$stage: $cause';
}
