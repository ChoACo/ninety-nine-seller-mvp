import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ninety_nine_seller_mvp/config/smart_grouping_config.dart';
import 'package:ninety_nine_seller_mvp/models/photo_asset.dart';
import 'package:ninety_nine_seller_mvp/models/smart_grouping.dart';
import 'package:ninety_nine_seller_mvp/models/smart_grouping_settings.dart';
import 'package:ninety_nine_seller_mvp/services/grouping_cache_service.dart';
import 'package:ninety_nine_seller_mvp/services/grouping_image_preprocessor.dart';
import 'package:ninety_nine_seller_mvp/services/hybrid_photo_grouping_service.dart';
import 'package:ninety_nine_seller_mvp/services/local_boundary_service.dart';
import 'package:ninety_nine_seller_mvp/services/openai_credential_store.dart';
import 'package:ninety_nine_seller_mvp/services/smart_grouping_request_planner.dart';
import 'package:ninety_nine_seller_mvp/services/smart_photo_grouping_api.dart';

void main() {
  test('clear same-product local boundary never calls API', () async {
    final api = _FakeApi();
    final result = await _service(
      api: api,
      evaluator: const _FixedDecision(BoundaryDecision.same, 0.1),
    ).group(_photos(2), settings: const SmartGroupingSettings());

    expect(api.calls, 0);
    expect(result.groups, hasLength(1));
  });

  test('clear new-product local boundary never calls API', () async {
    final api = _FakeApi();
    final result = await _service(
      api: api,
      evaluator: const _FixedDecision(BoundaryDecision.newProduct, 0.9),
    ).group(_photos(2), settings: const SmartGroupingSettings());

    expect(api.calls, 0);
    expect(result.groups, hasLength(2));
  });

  test(
    'local-only mode makes no API request and keeps ambiguity for review',
    () async {
      final api = _FakeApi();
      final result = await _service(api: api).group(
        _photos(3),
        settings: const SmartGroupingSettings(localOnly: true),
      );

      expect(api.calls, 0);
      expect(result.groups, hasLength(1));
      expect(result.groups.single.confidence.name, 'reviewRequired');
      expect(result.usage.apiRequests, 0);
    },
  );

  test('max requests zero is equivalent to local-only', () async {
    final api = _FakeApi();
    final result = await _service(api: api).group(
      _photos(3),
      settings: const SmartGroupingSettings(maxApiRequests: 0),
    );

    expect(api.calls, 0);
    expect(result.usage.apiSelectedBoundaries, 0);
  });

  test('user-confirmed boundaries are never selected for API', () async {
    final api = _FakeApi();
    final result = await _service(api: api).group(
      _photos(3),
      settings: const SmartGroupingSettings(),
      userConfirmed: const {'boundary-0': BoundaryDecision.newProduct},
    );

    expect(api.requestedIds, isNot(contains('boundary-0')));
    expect(result.boundaries.first.source, BoundaryDecisionSource.user);
  });

  test('cache hit is reused without an API call', () async {
    final photos = _photos(2);
    final cache = _MemoryCache();
    const planner = SmartGroupingRequestPlanner(
      preprocessor: _FakePreprocessor(),
    );
    final planned = await planner.prepare(
      photos,
      (await const _AllAmbiguous().evaluate(photos)),
    );
    final key = await GroupingCacheService.createKey(
      imageHashes: planned.single.images.map((image) => image.hash).toList(),
      model: SmartGroupingConfig.defaultModel,
    );
    cache.values[key] = CachedBoundaryDecision(
      decision: BoundaryDecision.newProduct,
      confidence: 0.9,
      reason: 'cached new item',
      model: SmartGroupingConfig.defaultModel,
      promptVersion: SmartGroupingConfig.promptVersion,
      inputTokens: 3,
      outputTokens: 1,
      createdAt: DateTime.now(),
    );
    final api = _FakeApi();
    final result = await _service(
      api: api,
      cache: cache,
      planner: planner,
    ).group(photos, settings: const SmartGroupingSettings());

    expect(api.calls, 0);
    expect(result.groups, hasLength(2));
    expect(result.usage.cacheHits, 1);
  });

  test('API result resolves only ambiguous boundaries', () async {
    final api = _FakeApi(decision: BoundaryDecision.newProduct);
    final result = await _service(
      api: api,
    ).group(_photos(3), settings: const SmartGroupingSettings());

    expect(api.calls, 1);
    expect(
      result.boundaries.every(
        (item) => item.source == BoundaryDecisionSource.api,
      ),
      isTrue,
    );
    expect(result.groups, hasLength(3));
  });

  test('API confidence below 0.80 is not applied automatically', () async {
    final api = _FakeApi(
      decision: BoundaryDecision.newProduct,
      confidence: 0.79,
    );
    final result = await _service(
      api: api,
    ).group(_photos(3), settings: const SmartGroupingSettings());

    expect(result.groups, hasLength(1));
    expect(
      result.boundaries.every(
        (item) => item.decision == BoundaryDecision.uncertain,
      ),
      isTrue,
    );
  });

  test(
    'API failure has no retry and preserves local ambiguous result',
    () async {
      final api = _FakeApi(throwError: true);
      final result = await _service(
        api: api,
      ).group(_photos(3), settings: const SmartGroupingSettings());

      expect(api.calls, 1);
      expect(
        result.boundaries.every(
          (item) =>
              item.source == BoundaryDecisionSource.local &&
              item.decision == BoundaryDecision.uncertain,
        ),
        isTrue,
      );
    },
  );

  test(
    'session request cap and per-request boundary cap are enforced',
    () async {
      final api = _FakeApi();
      final result = await _service(api: api).group(
        _photos(12),
        settings: const SmartGroupingSettings(
          maxApiRequests: 2,
          maxBoundariesPerRequest: 3,
        ),
      );

      expect(api.calls, 2);
      expect(api.maxBoundariesSeen, lessThanOrEqualTo(3));
      expect(result.usage.apiSelectedBoundaries, lessThanOrEqualTo(6));
      expect(result.usage.apiLimitedBoundaries, greaterThan(0));
      expect(result.usage.inputTokens, 20);
      expect(result.usage.outputTokens, 4);
    },
  );

  test('missing credential keeps every decision local', () async {
    final api = _FakeApi();
    final service = _service(api: api, credential: const _Credential(null));
    final result = await service.group(
      _photos(3),
      settings: const SmartGroupingSettings(),
    );

    expect(api.calls, 0);
    expect(result.usage.apiRequests, 0);
  });
}

HybridPhotoGroupingService _service({
  required _FakeApi api,
  GroupingCache? cache,
  SmartGroupingRequestPlanner? planner,
  OpenAiCredentialReader credential = const _Credential(
    'sk-local-test-secret-abcdefghijklmnopqrstuvwxyz',
  ),
  BoundaryEvaluator evaluator = const _AllAmbiguous(),
}) {
  return HybridPhotoGroupingService(
    localBoundaryService: evaluator,
    requestPlanner:
        planner ??
        const SmartGroupingRequestPlanner(preprocessor: _FakePreprocessor()),
    api: api,
    cache: cache ?? _MemoryCache(),
    credentialReader: credential,
  );
}

final class _FixedDecision implements BoundaryEvaluator {
  const _FixedDecision(this.decision, this.probability);

  final BoundaryDecision decision;
  final double probability;

  @override
  Future<List<PhotoBoundary>> evaluate(
    Iterable<PhotoAsset> photos, {
    Duration separationThreshold = const Duration(seconds: 90),
  }) async {
    final values = photos.toList();
    return [
      PhotoBoundary(
        index: 0,
        previous: values[0],
        current: values[1],
        newProductProbability: probability,
        decision: decision,
        source: BoundaryDecisionSource.local,
        reason: 'local decisive',
      ),
    ];
  }
}

List<PhotoAsset> _photos(int count) => List.generate(
  count,
  (index) => PhotoAsset(
    path: 'C:/photos/$index.jpg',
    fileName: '$index.jpg',
    modifiedAt: DateTime(2026, 1, 1, 12, 0, index),
  ),
);

final class _AllAmbiguous implements BoundaryEvaluator {
  const _AllAmbiguous();

  @override
  Future<List<PhotoBoundary>> evaluate(
    Iterable<PhotoAsset> photos, {
    Duration separationThreshold = const Duration(seconds: 90),
  }) async {
    final values = photos.toList();
    return [
      for (var index = 0; index < values.length - 1; index++)
        PhotoBoundary(
          index: index,
          previous: values[index],
          current: values[index + 1],
          newProductProbability: 0.5,
          decision: BoundaryDecision.uncertain,
          source: BoundaryDecisionSource.local,
          reason: 'ambiguous',
        ),
    ];
  }
}

final class _FakePreprocessor implements SmartImagePreprocessor {
  const _FakePreprocessor();

  @override
  Future<PreparedSmartImage> prepare(
    PhotoAsset photo, {
    required String id,
  }) async {
    return PreparedSmartImage(
      id: id,
      hash: photo.fileName,
      jpegBytes: Uint8List.fromList([1, 2, 3]),
    );
  }
}

final class _Credential implements OpenAiCredentialReader {
  const _Credential(this.value);
  final String? value;

  @override
  Future<String?> read() async => value;
}

final class _MemoryCache implements GroupingCache {
  final Map<String, CachedBoundaryDecision> values = {};

  @override
  Future<void> clear() async => values.clear();

  @override
  Future<CachedBoundaryDecision?> read(String key) async => values[key];

  @override
  Future<void> write(String key, CachedBoundaryDecision value) async {
    values[key] = value;
  }
}

final class _FakeApi implements SmartPhotoGroupingApi {
  _FakeApi({
    this.decision = BoundaryDecision.same,
    this.throwError = false,
    this.confidence = 0.9,
  });

  final BoundaryDecision decision;
  final bool throwError;
  final double confidence;
  int calls = 0;
  int maxBoundariesSeen = 0;
  final List<String> requestedIds = [];

  @override
  Future<SmartApiResult> classify(
    SmartGroupingRequest request, {
    required String apiKey,
  }) async {
    calls++;
    maxBoundariesSeen = request.boundaries.length > maxBoundariesSeen
        ? request.boundaries.length
        : maxBoundariesSeen;
    requestedIds.addAll(request.boundaries.map((item) => item.boundaryId));
    if (throwError) throw const SmartGroupingApiException('failure');
    return SmartApiResult(
      decisions: [
        for (final boundary in request.boundaries)
          SmartBoundaryDecision(
            boundaryId: boundary.boundaryId,
            decision: decision,
            confidence: confidence,
            reason: 'VISUAL_FEATURE_CHANGE',
          ),
      ],
      inputTokens: 10,
      outputTokens: 2,
    );
  }
}
