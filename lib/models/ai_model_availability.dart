import '../config/ai_model_policy.dart';

final class AiModelAvailability {
  const AiModelAvailability({
    required this.provider,
    required this.model,
    required this.available,
    required this.requiredApi,
  });

  final AiProvider provider;
  final String model;
  final bool available;
  final String requiredApi;

  String get displayStatus => available ? '사용 가능' : '사용 불가';
}

final class AiModelAvailabilityReport {
  const AiModelAvailabilityReport(this.models);

  final List<AiModelAvailability> models;

  bool get allAvailable =>
      models.isNotEmpty && models.every((item) => item.available);

  String summary() =>
      models.map((item) => '${item.model}: ${item.displayStatus}').join(' · ');
}
