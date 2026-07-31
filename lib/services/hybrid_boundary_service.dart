import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;

import '../config/hybrid_boundary_config.dart';
import '../models/hybrid_boundary.dart';
import '../models/local_photo_grouping.dart';
import '../models/photo_asset.dart';
import 'boundary_ai_api.dart';
import 'fast_local_photo_grouping_service.dart';
import 'openai_credential_store.dart';
import 'thumbnail_service.dart';

abstract interface class BoundaryImageProvider {
  Future<Uint8List> compressedThumbnail(PhotoAsset photo);
}

final class LocalBoundaryImageProvider implements BoundaryImageProvider {
  LocalBoundaryImageProvider({PhotoThumbnailProvider? thumbnailProvider})
    : thumbnailProvider =
          thumbnailProvider ?? ThumbnailService(targetWidth: 512);

  final PhotoThumbnailProvider thumbnailProvider;

  @override
  Future<Uint8List> compressedThumbnail(PhotoAsset photo) async {
    final png = await thumbnailProvider.loadThumbnail(photo);
    final decoded = img.decodePng(png);
    if (decoded == null) {
      throw const FormatException('AI 경계용 썸네일을 만들지 못했습니다.');
    }
    final longest = math.max(decoded.width, decoded.height);
    final analysis = longest <= 512
        ? decoded
        : img.copyResize(
            decoded,
            width: decoded.width >= decoded.height ? 512 : null,
            height: decoded.height > decoded.width ? 512 : null,
            interpolation: img.Interpolation.average,
          );
    return Uint8List.fromList(img.encodeJpg(analysis, quality: 70));
  }
}

abstract interface class HybridBoundaryResolver {
  Future<HybridBoundaryResult> resolve(FastLocalGroupingResult local);
}

final class HybridBoundaryService implements HybridBoundaryResolver {
  HybridBoundaryService({
    BoundaryAiApi? api,
    OpenAiCredentialReader? credentialReader,
    BoundaryImageProvider? imageProvider,
    String? model,
    this.maximumConcurrentRequests =
        HybridBoundaryConfig.maximumConcurrentApiRequests,
  }) : api = api ?? OpenAiBoundaryApi(),
       credentialReader =
           credentialReader ?? WindowsDpapiOpenAiCredentialStore(),
       imageProvider = imageProvider ?? LocalBoundaryImageProvider(),
       model = model ?? HybridBoundaryConfig.model;

  final BoundaryAiApi api;
  final OpenAiCredentialReader credentialReader;
  final BoundaryImageProvider imageProvider;
  final String model;
  final int maximumConcurrentRequests;

  @override
  Future<HybridBoundaryResult> resolve(FastLocalGroupingResult local) async {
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
    String? lastError;
    var cursor = 0;

    Future<void> worker() async {
      while (cursor < ambiguous.length) {
        final candidate = ambiguous[cursor++];
        try {
          final request = await _requestFor(local, candidate);
          requests++;
          final response = await api.classify(request, apiKey: key!);
          inputTokens += response.inputTokens;
          outputTokens += response.outputTokens;
          final decision = response.decision;
          final localDecision = candidate.selected
              ? ProductBoundaryDecision.newProduct
              : ProductBoundaryDecision.sameProduct;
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
    return HybridBoundaryResult(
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
        model: model,
        lastError: lastError,
      ),
    );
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
