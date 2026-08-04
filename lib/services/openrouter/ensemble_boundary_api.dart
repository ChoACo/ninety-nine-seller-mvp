// ignore_for_file: curly_braces_in_flow_control_structures

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../../config/hybrid_boundary_config.dart';
import '../../config/openrouter_ai_config.dart';
import '../../models/ai_pipeline_metrics.dart';
import '../../models/hybrid_boundary.dart';
import '../boundary_ai_api.dart';
import 'resilient_llm_client.dart';
import 'unified_llm_client.dart';

/// Phase 1 - fast boundary routing through the OpenRouter master key.
///
/// The same JSON contract as [GeminiBoundaryApi] is used, but every request
/// goes through [UnifiedLlmClient] with the fast `:free` model, so the pool
/// keeps a single credential and a single HTTP path.
final class OpenRouterBoundaryApi implements BoundaryAiApi {
  OpenRouterBoundaryApi({
    ResilientLlmClient? client,
    String? model,
  }) : client = client ?? ResilientLlmClient(),
       model = model ?? OpenRouterAiConfig.boundaryModel;

  final ResilientLlmClient client;
  final String model;

  @override
  Future<BoundaryAiResponse> classify(
    BoundaryAiRequest request, {
    required String apiKey,
  }) async {
    if (request.images.length < 2 ||
        request.images.length > HybridBoundaryConfig.maximumImagesPerBoundary) {
      throw const BoundaryAiException('AI 경계 판정 사진 수가 올바르지 않습니다.');
    }
    final stopwatch = Stopwatch()..start();
    var inputTokens = 0;
    var outputTokens = 0;
    try {
      final response = await client.complete(
        apiKey: apiKey,
        request: UnifiedLlmRequest(
          model: model,
          maxTokens: HybridBoundaryConfig.maximumOutputTokens,
          messages: [
            UnifiedLlmMessage(
              role: UnifiedLlmRole.system,
              text: _systemPrompt(),
            ),
            UnifiedLlmMessage(
              role: UnifiedLlmRole.user,
              text: _userPrompt(request),
              images: [
                for (final image in request.images)
                  UnifiedLlmImagePart(
                    id: image.id,
                    jpegBytes: Uint8List.fromList(image.jpegBytes),
                  ),
              ],
            ),
          ],
        ),
        stage: AiPipelineStage.photoBoundary,
      );
      inputTokens = response.inputTokens;
      outputTokens = response.outputTokens;
      return BoundaryAiResponse(
        decision: _parse(response.text, request),
        inputTokens: inputTokens,
        outputTokens: outputTokens,
      );
    } on UnifiedLlmException catch (error) {
      _recordMetric(
        request,
        stopwatch,
        failure: true,
        http429: error.isRateLimited,
      );
      throw BoundaryAiException(_boundaryErrorMessage(error));
    } on BoundaryAiException {
      rethrow;
    } on FormatException {
      _recordMetric(request, stopwatch, failure: true);
      throw const BoundaryAiException('Gemini 경계 판정 응답을 검증하지 못했습니다.');
    } finally {
      _recordMetric(
        request,
        stopwatch,
        success: inputTokens > 0,
        inputTokens: inputTokens,
        outputTokens: outputTokens,
      );
    }
  }

  static String _systemPrompt() =>
      '사진 순서와 로컬 학습 결과를 근거로 경계 전후가 같은 상품인지 판정한다. '
      '학습 기록·로컬 판단을 무시하지 말고, 불확실하면 confidence를 낮춘다. '
      'Return JSON only. Schema: '
      '{"is_same_product": boolean, "confidence": number 0..1, '
      '"boundary_index": integer, "reason": string}.';

  static String _userPrompt(BoundaryAiRequest request) =>
      'boundary_index=${request.boundaryIndex}; '
      'local=${request.localDecision.storageName}. '
      '사진 ID는 before-*/after-*로 앞뒤 순서를 나타낸다.';

  static BoundaryAiDecision _parse(String text, BoundaryAiRequest request) {
    final value = jsonDecode(_extractJsonObject(text));
    if (value is! Map ||
        value['is_same_product'] is! bool ||
        value['confidence'] is! num ||
        value['boundary_index'] is! num ||
        value['boundary_index']!.toInt() != request.boundaryIndex) {
      throw const FormatException('invalid schema');
    }
    final confidence = (value['confidence'] as num).toDouble();
    if (!confidence.isFinite || confidence < 0 || confidence > 1) {
      throw const FormatException('invalid confidence');
    }
    final reason = value['reason']?.toString().toLowerCase() ?? '';
    return BoundaryAiDecision(
      boundaryId: request.boundaryId,
      decision: value['is_same_product']! as bool
          ? ProductBoundaryDecision.sameProduct
          : ProductBoundaryDecision.newProduct,
      confidence: confidence,
      reasonCode: reason.contains('label')
          ? BoundaryReasonCode.labelToFront
          : reason.contains('front') || reason.contains('new')
          ? BoundaryReasonCode.newFrontView
          : reason.contains('uncertain') || reason.contains('insufficient')
          ? BoundaryReasonCode.insufficientEvidence
          : BoundaryReasonCode.visualSimilarity,
    );
  }

  static String _extractJsonObject(String value) {
    final normalized = value
        .trim()
        .replaceFirst(RegExp(r'^```(?:json)?\s*', caseSensitive: false), '')
        .replaceFirst(RegExp(r'\s*```$'), '')
        .trim();
    final start = normalized.indexOf('{');
    final end = normalized.lastIndexOf('}');
    if (start < 0 || end < start) throw const FormatException('json missing');
    return normalized.substring(start, end + 1);
  }

  void _recordMetric(
    BoundaryAiRequest request,
    Stopwatch stopwatch, {
    bool success = false,
    bool failure = false,
    bool http429 = false,
    int inputTokens = 0,
    int outputTokens = 0,
  }) {
    stopwatch.stop();
    AiPipelineMetricsRegistry.instance.record(
      AiPipelineMetricEvent(
        provider: 'openrouter',
        model: model,
        stage: AiPipelineStage.photoBoundary,
        apiRequests: 1,
        inputImages: request.images.length,
        inputTokens: inputTokens,
        outputTokens: outputTokens,
        http429: http429 ? 1 : 0,
        successes: success ? 1 : 0,
        failures: failure ? 1 : 0,
        elapsed: stopwatch.elapsed,
      ),
    );
  }

  static String _boundaryErrorMessage(UnifiedLlmException error) =>
      error.statusCode == HttpStatus.tooManyRequests
          ? 'AI 경계 판정 한도가 초과되었습니다. 잠시 후 다시 시도해 주세요.'
          : error.toString();
}
