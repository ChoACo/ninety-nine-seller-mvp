import '../config/smart_grouping_config.dart';
import '../models/photo_asset.dart';
import '../models/product_photo_group.dart';
import '../models/smart_grouping.dart';
import '../models/smart_grouping_settings.dart';
import 'grouping_cache_service.dart';
import 'local_boundary_service.dart';
import 'openai_credential_store.dart';
import 'photo_sort_service.dart';
import 'smart_grouping_request_planner.dart';
import 'smart_photo_grouping_api.dart';

final class HybridPhotoGroupingService {
  HybridPhotoGroupingService({
    BoundaryEvaluator? localBoundaryService,
    SmartGroupingRequestPlanner? requestPlanner,
    SmartPhotoGroupingApi? api,
    GroupingCache? cache,
    OpenAiCredentialReader? credentialReader,
    this.sortService = const PhotoSortService(),
    String? model,
  }) : localBoundaryService =
           localBoundaryService ?? const LocalBoundaryService(),
       requestPlanner = requestPlanner ?? const SmartGroupingRequestPlanner(),
       api = api ?? OpenAiSmartPhotoGroupingApi(),
       cache = cache ?? GroupingCacheService(),
       credentialReader =
           credentialReader ?? WindowsDpapiOpenAiCredentialStore(),
       model = model ?? SmartGroupingConfig.model;

  final BoundaryEvaluator localBoundaryService;
  final SmartGroupingRequestPlanner requestPlanner;
  final SmartPhotoGroupingApi api;
  final GroupingCache cache;
  final OpenAiCredentialReader credentialReader;
  final PhotoSortService sortService;
  final String model;

  Future<HybridGroupingResult> group(
    Iterable<PhotoAsset> photos, {
    required SmartGroupingSettings settings,
    Map<String, BoundaryDecision> userConfirmed = const {},
    Duration separationThreshold = const Duration(seconds: 90),
  }) async {
    final sorted = sortService.sort(photos);
    if (sorted.isEmpty) {
      return const HybridGroupingResult(
        groups: [],
        boundaries: [],
        usage: SmartGroupingUsage(),
      );
    }
    var boundaries = await localBoundaryService.evaluate(
      sorted,
      separationThreshold: separationThreshold,
    );
    boundaries = [
      for (final boundary in boundaries)
        if (userConfirmed.containsKey(boundary.id))
          boundary.copyWith(
            decision: userConfirmed[boundary.id],
            source: BoundaryDecisionSource.user,
            reason: '사용자 확인',
            confidence: 1,
            userConfirmed: true,
          )
        else
          boundary,
    ];
    final ambiguous =
        boundaries
            .where(
              (boundary) =>
                  boundary.decision == BoundaryDecision.uncertain &&
                  !boundary.userConfirmed,
            )
            .toList()
          ..sort(
            (left, right) => (left.newProductProbability - 0.5).abs().compareTo(
              (right.newProductProbability - 0.5).abs(),
            ),
          );
    final planned = await requestPlanner.prepare(sorted, ambiguous);
    var cacheHits = 0;
    final uncached = <PlannedBoundary>[];
    final updates = <String, PhotoBoundary>{};
    final cacheKeys = <String, String>{};
    for (final candidate in planned) {
      final key = await GroupingCacheService.createKey(
        imageHashes: candidate.images.map((image) => image.hash).toList(),
        model: model,
      );
      cacheKeys[candidate.boundary.id] = key;
      final cached = await cache.read(key);
      if (cached == null ||
          cached.model != model ||
          cached.promptVersion != SmartGroupingConfig.promptVersion) {
        uncached.add(candidate);
        continue;
      }
      cacheHits++;
      final effectiveDecision =
          cached.confidence >= 0.80 &&
              cached.decision != BoundaryDecision.uncertain
          ? cached.decision
          : BoundaryDecision.uncertain;
      updates[candidate.boundary.id] = candidate.boundary.copyWith(
        decision: effectiveDecision,
        source: BoundaryDecisionSource.cache,
        reason: cached.reason,
        confidence: cached.confidence,
      );
    }

    var requests = 0;
    final sentImageHashes = <String>{};
    var selectedBoundaries = 0;
    var inputTokens = 0;
    var outputTokens = 0;
    String? apiKey;
    if (settings.canUseApi && uncached.isNotEmpty) {
      try {
        apiKey = await credentialReader.read();
      } on Object {
        apiKey = null;
      }
    }
    if (apiKey != null) {
      final batches = requestPlanner.batch(
        boundaries: uncached,
        maxBoundariesPerRequest: settings.maxBoundariesPerRequest,
        maxRequests: settings.maxApiRequests,
        model: model,
      );
      for (final request in batches) {
        requests++;
        selectedBoundaries += request.boundaries.length;
        sentImageHashes.addAll(request.images.map((image) => image.hash));
        try {
          final result = await api.classify(request, apiKey: apiKey);
          inputTokens += result.inputTokens;
          outputTokens += result.outputTokens;
          for (final decision in result.decisions) {
            final candidate = uncached.firstWhere(
              (item) => item.boundary.id == decision.boundaryId,
            );
            final updated = candidate.boundary.copyWith(
              decision:
                  decision.confidence >= 0.80 &&
                      decision.decision != BoundaryDecision.uncertain
                  ? decision.decision
                  : BoundaryDecision.uncertain,
              source: BoundaryDecisionSource.api,
              reason: decision.reason,
              confidence: decision.confidence,
            );
            updates[decision.boundaryId] = updated;
            final key = cacheKeys[decision.boundaryId];
            if (key != null) {
              await cache.write(
                key,
                CachedBoundaryDecision(
                  decision: decision.decision,
                  confidence: decision.confidence,
                  reason: decision.reason,
                  model: model,
                  promptVersion: SmartGroupingConfig.promptVersion,
                  inputTokens: result.inputTokens,
                  outputTokens: result.outputTokens,
                  createdAt: DateTime.now(),
                ),
              );
            }
          }
        } on Object {
          // Deliberately no retry. Ambiguous local decisions remain unchanged.
        }
      }
    }
    final resolved = [
      for (final boundary in boundaries) updates[boundary.id] ?? boundary,
    ];
    final localCount = resolved
        .where(
          (boundary) =>
              boundary.source == BoundaryDecisionSource.local &&
              boundary.decision != BoundaryDecision.uncertain,
        )
        .length;
    return HybridGroupingResult(
      groups: _reconcile(sorted, resolved),
      boundaries: List.unmodifiable(resolved),
      usage: SmartGroupingUsage(
        localBoundaries: localCount,
        ambiguousBoundaries: ambiguous.length,
        apiSelectedBoundaries: selectedBoundaries,
        apiRequests: requests,
        apiImages: sentImageHashes.length,
        cacheHits: cacheHits,
        cacheSavedRequests: cacheHits == 0
            ? 0
            : (cacheHits + settings.maxBoundariesPerRequest - 1) ~/
                  settings.maxBoundariesPerRequest,
        inputTokens: inputTokens,
        outputTokens: outputTokens,
        apiLimitedBoundaries:
            (ambiguous.length - cacheHits - selectedBoundaries).clamp(
              0,
              ambiguous.length,
            ),
      ),
    );
  }

  static List<ProductPhotoGroup> _reconcile(
    List<PhotoAsset> photos,
    List<PhotoBoundary> boundaries,
  ) {
    final groups = <ProductPhotoGroup>[];
    var current = <PhotoAsset>[photos.first];
    var reviewRequired = false;
    var reason = '첫 번째 촬영 순서';
    for (var index = 0; index < boundaries.length; index++) {
      final boundary = boundaries[index];
      if (boundary.decision == BoundaryDecision.newProduct) {
        groups.add(_group(groups.length + 1, current, reviewRequired, reason));
        current = <PhotoAsset>[photos[index + 1]];
        reviewRequired = false;
        reason = boundary.reason;
      } else {
        current.add(photos[index + 1]);
        if (boundary.decision == BoundaryDecision.uncertain) {
          reviewRequired = true;
        }
      }
    }
    groups.add(_group(groups.length + 1, current, reviewRequired, reason));
    return List.unmodifiable(groups);
  }

  static ProductPhotoGroup _group(
    int order,
    List<PhotoAsset> photos,
    bool reviewRequired,
    String reason,
  ) {
    final review = reviewRequired || photos.length == 1;
    return ProductPhotoGroup(
      groupId: 'hybrid-group-$order',
      displayOrder: order,
      photos: List.unmodifiable(photos),
      confidence: review
          ? PhotoGroupConfidence.reviewRequired
          : PhotoGroupConfidence.likely,
      separationReason: review ? '$reason · 경계 확인 필요' : reason,
      userModified: false,
    );
  }
}
