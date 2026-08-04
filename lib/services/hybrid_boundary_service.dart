import 'dart:math' as math;
import 'dart:typed_data';

import '../config/hybrid_boundary_config.dart';
import '../models/hybrid_boundary.dart';
import '../models/local_photo_grouping.dart';
import '../models/photo_asset.dart';
import '../models/ai_pipeline_metrics.dart';
import 'boundary_ai_api.dart';
import 'boundary_escalation_policy.dart';
import 'fast_local_photo_grouping_service.dart';
import 'image_processing/image_processing_models.dart';
import 'image_processing/image_worker_pool.dart';
import 'openrouter/ensemble_boundary_api.dart';
import 'openrouter/openrouter_credential_store.dart';

abstract interface class BoundaryImageProvider {
  Future<Uint8List> compressedThumbnail(PhotoAsset photo);
}

final class LocalBoundaryImageProvider implements BoundaryImageProvider {
  LocalBoundaryImageProvider({ImageWorkerPool? workerPool})
    : workerPool = workerPool ?? ImageWorkerPool();

  final ImageWorkerPool workerPool;

  @override
  Future<Uint8List> compressedThumbnail(PhotoAsset photo) async {
    try {
      final prepared = await workerPool.process(
        ImageProcessingTask(
          filePath: photo.path,
          purpose: ImageProcessingPurpose.boundaryAnalysis,
        ),
      );
      return prepared.jpegBytes;
    } on Object {
      throw const FormatException('AI 경계용 썸네일을 만들지 못했습니다.');
    }
  }
}

abstract interface class HybridBoundaryResolver {
  Future<HybridBoundaryResult> resolve(FastLocalGroupingResult local);
}

final class HybridBoundaryService implements HybridBoundaryResolver {
  HybridBoundaryService({
    BoundaryAiApi? api,
    OpenRouterCredentialReader? credentialReader,
    BoundaryImageProvider? imageProvider,
    String? model,
    BoundaryEscalationPolicy? escalationPolicy,
    this.maximumConcurrentRequests =
        HybridBoundaryConfig.maximumConcurrentApiRequests,
  }) : api = api ?? OpenRouterBoundaryApi(),
       credentialReader =
           credentialReader ?? WindowsDpapiOpenRouterCredentialStore(),
       imageProvider = imageProvider ?? LocalBoundaryImageProvider(),
       model = model ?? HybridBoundaryConfig.model,
       escalationPolicy = escalationPolicy ?? BoundaryEscalationPolicy();

  final BoundaryAiApi api;
  final OpenRouterCredentialReader credentialReader;
  final BoundaryImageProvider imageProvider;
  final String model;
  final int maximumConcurrentRequests;
  final BoundaryEscalationPolicy escalationPolicy;

  @override
  Future<HybridBoundaryResult> resolve(FastLocalGroupingResult local) async {
    final stopwatch = Stopwatch()..start();
    escalationPolicy.startAnalysis();
    final ambiguous = local.boundaries
        .where((boundary) => boundary.needsReview)
        .toList(growable: false);
    final localConfirmed = local.boundaries.length - ambiguous.length;
    if (ambiguous.isEmpty) {
      return HybridBoundaryResult(
        groups: local.groups,
        boundaries: local.boundaries,
        aiChanges: const <AiBoundaryChange>[],
        usage: HybridBoundaryUsage(
          localConfirmedBoundaries: localConfirmed,
          model: model,
        ),
      );
    }

    String? key;
    try {
      key = await credentialReader.read();
    } on Object {
      key = null;
    }
    if (key == null) {
      return HybridBoundaryResult(
        groups: local.groups,
        boundaries: local.boundaries,
        aiChanges: const <AiBoundaryChange>[],
        usage: HybridBoundaryUsage(
          localConfirmedBoundaries: localConfirmed,
          model: model,
          lastError: 'API 키가 없어 로컬 결과를 유지했습니다.',
        ),
      );
    }

    final changes = <int, AiBoundaryChange>{};
    final resolved = <int, LocalBoundaryCandidate>{};
    var requests = 0;
    var inputTokens = 0;
    var outputTokens = 0;
    var inputImages = 0;
    var retries = 0;
    var failures = 0;
    var http429 = 0;
    String? lastError;
    var cursor = 0;

    Future<void> worker() async {
      while (cursor < ambiguous.length) {
        final candidate = ambiguous[cursor++];
        try {
          final request = await _requestFor(local, candidate);
          requests++;
          inputImages += request.images.length;
          var response = await api.classify(request, apiKey: key!);
          inputTokens += response.inputTokens;
          outputTokens += response.outputTokens;
          var decision = response.decision;
          final localDecision = candidate.selected
              ? ProductBoundaryDecision.newProduct
              : ProductBoundaryDecision.sameProduct;
          final escalationKey =
              '${request.boundaryId}|${request.model}|'
              '${escalationPolicy.model}|${HybridBoundaryConfig.promptVersion}';
          if (escalationPolicy.tryReserve(
            cacheKey: escalationKey,
            confidence: decision.confidence,
            changesGrouping: decision.decision != localDecision,
            validJsonResponse: true,
          )) {
            retries++;
            requests++;
            inputImages += request.images.length;
            response = await api.classify(
              request.copyWith(model: escalationPolicy.model),
              apiKey: key,
            );
            inputTokens += response.inputTokens;
            outputTokens += response.outputTokens;
            decision = response.decision;
          }
          final canApply =
              decision.decision != ProductBoundaryDecision.uncertain &&
              decision.confidence >= HybridBoundaryConfig.aiApplyConfidence;
          if (!canApply) continue;
          final selected =
              decision.decision == ProductBoundaryDecision.newProduct;
          resolved[candidate.splitBeforeIndex] = candidate.copyWith(
            selected: selected,
            needsReview: false,
          );
          if (selected != candidate.selected) {
            changes[candidate.splitBeforeIndex] = AiBoundaryChange(
              boundaryId: _boundaryId(local, candidate.splitBeforeIndex),
              splitBeforeIndex: candidate.splitBeforeIndex,
              localDecision: localDecision,
              aiDecision: decision.decision,
              confidence: decision.confidence,
              reasonCode: decision.reasonCode,
              model: model,
              promptVersion: HybridBoundaryConfig.promptVersion,
              inputTokens: response.inputTokens,
              outputTokens: response.outputTokens,
            );
          }
        } on Object catch (error) {
          failures++;
          if (error.toString().contains('HTTP 429')) http429++;
          lastError = redactSensitiveText(error);
        }
      }
    }

    await Future.wait([
      for (
        var index = 0;
        index < math.min(maximumConcurrentRequests, ambiguous.length);
        index++
      )
        worker(),
    ]);

    final boundaries = <LocalBoundaryCandidate>[
      for (final boundary in local.boundaries)
        resolved[boundary.splitBeforeIndex] ?? boundary,
    ];
    final splits = <int>{
      for (final boundary in boundaries)
        if (boundary.selected) boundary.splitBeforeIndex,
    };
    final reviews = <int>{
      for (final boundary in boundaries)
        if (boundary.needsReview) boundary.splitBeforeIndex,
    };
    final result = HybridBoundaryResult(
      groups: changes.isEmpty
          ? local.groups
          : FastLocalPhotoGroupingService.buildGroups(
              local.sortedPhotos,
              splits,
              reviews,
            ),
      boundaries: List<LocalBoundaryCandidate>.unmodifiable(boundaries),
      aiChanges: List<AiBoundaryChange>.unmodifiable(
        changes.values.toList()..sort(
          (left, right) =>
              left.splitBeforeIndex.compareTo(right.splitBeforeIndex),
        ),
      ),
      usage: HybridBoundaryUsage(
        localConfirmedBoundaries: localConfirmed,
        aiModifiedBoundaries: changes.length,
        apiRequests: requests,
        inputTokens: inputTokens,
        outputTokens: outputTokens,
        retries: retries,
        failures: failures,
        http429: http429,
        model: model,
        lastError: lastError,
      ),
    );
    stopwatch.stop();
    AiPipelineMetricsRegistry.instance.record(
      AiPipelineMetricEvent(
        provider: 'openrouter',
        model: model,
        stage: AiPipelineStage.photoBoundary,
        apiRequests: requests,
        inputImages: inputImages,
        inputTokens: inputTokens,
        outputTokens: outputTokens,
        retries: retries,
        http429: http429,
        successes: requests - failures,
        failures: failures,
        elapsed: stopwatch.elapsed,
      ),
    );
    return result;
  }

  Future<BoundaryAiRequest> _requestFor(
    FastLocalGroupingResult local,
    LocalBoundaryCandidate boundary,
  ) async {
    final split = boundary.splitBeforeIndex;
    final indices = <int>[split - 1, split];
    final needsOuterContext =
        boundary.gapScore >= 0.4 && boundary.gapScore <= 1.4;
    if (needsOuterContext) {
      if (split - 2 >= 0) indices.insert(0, split - 2);
      if (split + 1 < local.sortedPhotos.length) indices.add(split + 1);
    }
    final limited = indices
        .take(HybridBoundaryConfig.maximumImagesPerBoundary)
        .toList(growable: false);
    final images = <BoundaryAiImage>[];
    for (final index in limited) {
      images.add(
        BoundaryAiImage(
          id: index < split
              ? 'before-${split - index}'
              : 'after-${index - split + 1}',
          jpegBytes: await imageProvider.compressedThumbnail(
            local.sortedPhotos[index],
          ),
        ),
      );
    }
    return BoundaryAiRequest(
      boundaryId: _boundaryId(local, split),
      boundaryIndex: split,
      localDecision: boundary.selected
          ? ProductBoundaryDecision.newProduct
          : ProductBoundaryDecision.sameProduct,
      model: model,
      images: List<BoundaryAiImage>.unmodifiable(images),
    );
  }

  static String _boundaryId(FastLocalGroupingResult local, int split) {
    return LocalBoundaryCandidate.stableId(
      local.sortedPhotos[split - 1],
      local.sortedPhotos[split],
    );
  }
}
