enum AiProvider { google, openAi }

enum AiModelReleaseStatus { stable, preview }

final class AiModelDescriptor {
  const AiModelDescriptor({
    required this.id,
    required this.provider,
    required this.releaseStatus,
    required this.supportsRequiredApi,
  });

  final String id;
  final AiProvider provider;
  final AiModelReleaseStatus releaseStatus;
  final bool supportsRequiredApi;

  bool get isPreview => releaseStatus == AiModelReleaseStatus.preview;
}

/// Provider/model guardrails verified against the public provider catalog.
/// Account-specific access is deliberately checked from each provider's
/// `/models` response instead of being inferred from this local catalog.
abstract final class AiModelPolicy {
  static const Map<String, AiModelDescriptor> verifiedModels = {
    'gemini-2.5-flash-lite': AiModelDescriptor(
      id: 'gemini-2.5-flash-lite',
      provider: AiProvider.google,
      releaseStatus: AiModelReleaseStatus.stable,
      supportsRequiredApi: true,
    ),
    'gemini-3.1-flash-lite': AiModelDescriptor(
      id: 'gemini-3.1-flash-lite',
      provider: AiProvider.google,
      releaseStatus: AiModelReleaseStatus.stable,
      supportsRequiredApi: true,
    ),
    'gemini-3-flash-preview': AiModelDescriptor(
      id: 'gemini-3-flash-preview',
      provider: AiProvider.google,
      releaseStatus: AiModelReleaseStatus.preview,
      supportsRequiredApi: true,
    ),
    'gpt-5-mini': AiModelDescriptor(
      id: 'gpt-5-mini',
      provider: AiProvider.openAi,
      releaseStatus: AiModelReleaseStatus.stable,
      supportsRequiredApi: true,
    ),
    'gpt-5-nano': AiModelDescriptor(
      id: 'gpt-5-nano',
      provider: AiProvider.openAi,
      releaseStatus: AiModelReleaseStatus.stable,
      supportsRequiredApi: true,
    ),
    'gpt-5.6-luna': AiModelDescriptor(
      id: 'gpt-5.6-luna',
      provider: AiProvider.openAi,
      releaseStatus: AiModelReleaseStatus.stable,
      supportsRequiredApi: true,
    ),
  };

  static String validateProviderModel(String value, AiProvider provider) {
    final model = value.trim();
    if (model.isEmpty) {
      throw const FormatException('AI 모델명이 비어 있습니다.');
    }
    if (!RegExp(r'^[a-z0-9][a-z0-9._-]{2,127}$').hasMatch(model)) {
      throw const FormatException('AI 모델명에 허용되지 않은 문자가 포함되어 있습니다.');
    }
    final looksGoogle = model.startsWith('gemini-');
    final looksOpenAi = model.startsWith('gpt-') || model.startsWith('o');
    if (provider == AiProvider.google && looksOpenAi) {
      throw const FormatException('Google AI 단계에는 OpenAI 모델을 사용할 수 없습니다.');
    }
    if (provider == AiProvider.openAi && looksGoogle) {
      throw const FormatException('OpenAI 단계에는 Gemini 모델을 사용할 수 없습니다.');
    }
    if (provider == AiProvider.google && !looksGoogle) {
      throw const FormatException('Google AI 모델명은 gemini-로 시작해야 합니다.');
    }
    if (provider == AiProvider.openAi && !looksOpenAi) {
      throw const FormatException('OpenAI 모델명 형식을 확인해 주세요.');
    }
    return model;
  }

  static bool isPreview(String model) =>
      verifiedModels[model]?.isPreview ??
      model.toLowerCase().contains('preview');

  static String statusLabel(String model) =>
      isPreview(model) ? 'Preview' : 'Stable';
}
