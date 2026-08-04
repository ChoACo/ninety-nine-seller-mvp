import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:ninety_nine_seller_mvp/models/photo_asset.dart';
import 'package:ninety_nine_seller_mvp/models/product_listing.dart';
import 'package:ninety_nine_seller_mvp/models/product_visual_facts.dart';
import 'package:ninety_nine_seller_mvp/models/seller_work_mode.dart';
import 'package:ninety_nine_seller_mvp/services/ai_cache/ai_response_cache.dart';
import 'package:ninety_nine_seller_mvp/services/caching_product_visual_fact_extractor.dart';
import 'package:ninety_nine_seller_mvp/services/image_processing/image_worker_pool.dart';
import 'package:ninety_nine_seller_mvp/services/product_auto_fill_service.dart';
import 'package:ninety_nine_seller_mvp/services/product_visual_fact_service.dart';
import 'package:ninety_nine_seller_mvp/utils/cancellation_token.dart';

void main() {
  test(
    'default cache-key preprocessing runs through the image worker',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'visual-cache-worker-',
      );
      addTearDown(() => directory.delete(recursive: true));
      final file = File('${directory.path}${Platform.pathSeparator}source.png');
      await file.writeAsBytes(img.encodePng(img.Image(width: 120, height: 60)));
      final pool = ImageWorkerPool(
        workerCount: 1,
        maximumConcurrentDecodes: 1,
        maximumQueuedTasks: 1,
      );
      addTearDown(pool.close);
      final delegate = _CountingExtractor();
      final extractor = CachingProductVisualFactExtractor(
        delegate: delegate,
        cache: _MemoryCache(),
        workerPool: pool,
        model: 'gemini-test',
        promptOrPolicyVersion: 'worker-policy-v1',
      );
      final listing = _listing('worker-group').copyWith(
        photos: [
          PhotoAsset(
            path: file.path,
            fileName: 'source.png',
            modifiedAt: await file.lastModified(),
          ),
        ],
      );

      await extractor.extract(listing);
      await extractor.extract(listing);

      expect(delegate.calls, 1);
    },
  );

  test('hybrid analyzer injects the caching extractor by default', () {
    final analyzer = HybridProductAutoFillAnalyzer(
      contextProvider: () => const ProductAutoFillPipelineContext(
        workMode: SellerWorkMode.band,
        sellerNotice: '',
        pricingDescription: '',
      ),
    );

    expect(
      analyzer.visualFactExtractor,
      isA<CachingProductVisualFactExtractor>(),
    );
  });

  test(
    'sequential cache hit skips the delegate and rebinds product id',
    () async {
      final delegate = _CountingExtractor();
      final cache = _MemoryCache();
      final extractor = _extractor(delegate: delegate, cache: cache);

      final first = await extractor.extract(_listing('group-1'));
      final second = await extractor.extract(_listing('group-2'));

      expect(delegate.calls, 1);
      expect(cache.writes, 1);
      expect(first.productGroupId, 'group-1');
      expect(second.productGroupId, 'group-2');
      expect(second.rawBrand, '테스트 브랜드');
    },
  );

  test('concurrent cache misses share exactly one delegate request', () async {
    final gate = Completer<void>();
    final delegate = _CountingExtractor(gate: gate);
    final extractor = _extractor(delegate: delegate, cache: _MemoryCache());

    final requests = List<Future<ProductVisualFacts>>.generate(
      20,
      (index) => extractor.extract(_listing('group-$index')),
    );
    await Future<void>.delayed(Duration.zero);
    expect(delegate.calls, 1);

    gate.complete();
    final results = await Future.wait(requests);
    expect(delegate.calls, 1);
    expect(results.map((result) => result.productGroupId), [
      for (var i = 0; i < 20; i++) 'group-$i',
    ]);
  });

  test('timeout is not cached and a later request retries', () async {
    final delegate = _CountingExtractor(failuresBeforeSuccess: 1);
    final cache = _MemoryCache();
    final extractor = _extractor(delegate: delegate, cache: cache);

    await expectLater(
      extractor.extract(_listing('group-1')),
      throwsA(isA<TimeoutException>()),
    );
    expect(cache.writes, 0);

    final retry = await extractor.extract(_listing('group-1'));
    expect(retry.rawBrand, '테스트 브랜드');
    expect(delegate.calls, 2);
    expect(cache.writes, 1);
  });

  test(
    'model, policy version, image bytes, and user context vary the key',
    () async {
      final delegate = _CountingExtractor();
      final cache = _MemoryCache();

      await _extractor(delegate: delegate, cache: cache).extract(_listing('a'));
      await _extractor(
        delegate: delegate,
        cache: cache,
        model: 'other-model',
      ).extract(_listing('b'));
      await _extractor(
        delegate: delegate,
        cache: cache,
        policy: 'v-next',
      ).extract(_listing('c'));
      await _extractor(
        delegate: delegate,
        cache: cache,
        bytes: [9, 9, 9],
      ).extract(_listing('d'));
      await _extractor(
        delegate: delegate,
        cache: cache,
      ).extract(_listing('e', userContext: '추가 정보'));

      expect(delegate.calls, 5);
      expect(cache.entries.length, 5);
    },
  );

  test('malformed cached JSON is removed and recomputed', () async {
    final delegate = _CountingExtractor();
    final cache = _MemoryCache();
    final extractor = _extractor(delegate: delegate, cache: cache);
    await extractor.extract(_listing('first'));
    final key = cache.entries.keys.single;
    cache.entries[key] = AiCachedResponse(
      payload: const {
        'payloadVersion': 1,
        'facts': {'gender': 'unknown'},
      },
      createdAt: DateTime.utc(2026),
    );

    final result = await extractor.extract(_listing('second'));

    expect(result.productGroupId, 'second');
    expect(delegate.calls, 2);
    expect(cache.removes, 1);
    expect(cache.writes, 2);
  });
}

CachingProductVisualFactExtractor _extractor({
  required ProductVisualFactExtractor delegate,
  required AiResponseCache cache,
  String model = 'gemini-test',
  String policy = 'policy-v1',
  List<int> bytes = const [1, 2, 3],
}) => CachingProductVisualFactExtractor(
  delegate: delegate,
  cache: cache,
  model: model,
  promptOrPolicyVersion: policy,
  imageBytesReader: (_) async => Uint8List.fromList(bytes),
);

ProductListing _listing(String id, {String userContext = ''}) => ProductListing(
  id: id,
  sourceSignature: 'signature-$id',
  displayOrder: 1,
  photos: [
    PhotoAsset(
      path: r'C:\photos\same.jpg',
      fileName: 'same.jpg',
      modifiedAt: DateTime.utc(2026),
    ),
  ],
  productName: '상품',
  categoryId: null,
  gender: null,
  category: null,
  item: null,
  categoryDisplayPath: null,
  size: '',
  condition: 3,
  description: '',
  priceKrw: 3000,
  tags: '',
  userContext: userContext,
);

final class _CountingExtractor implements ProductVisualFactExtractor {
  _CountingExtractor({this.gate, this.failuresBeforeSuccess = 0});

  final Completer<void>? gate;
  final int failuresBeforeSuccess;
  int calls = 0;

  @override
  Future<ProductVisualFacts> extract(
    ProductListing product, {
    CancellationToken? cancellationToken,
  }) async {
    calls++;
    await gate?.future;
    if (calls <= failuresBeforeSuccess) {
      throw TimeoutException('Gemini timeout');
    }
    return ProductVisualFacts(
      productGroupId: product.id,
      rawBrand: '테스트 브랜드',
      rawSize: '100',
      productType: '반팔',
      gender: 'male',
      genderEvidence: const ['100'],
      femaleShapeSignals: const [],
      primaryColor: '검정',
      pattern: '무지',
      material: '면',
      features: const [],
      defects: const [],
      photoRoles: const ['overall'],
      confidences: const {
        'brand': 0.9,
        'size': 0.9,
        'productType': 0.9,
        'gender': 0.9,
        'color': 0.9,
        'material': 0.9,
        'defects': 0.9,
      },
    );
  }
}

final class _MemoryCache implements AiResponseCache {
  final Map<AiCacheKey, AiCachedResponse> entries = {};
  int writes = 0;
  int removes = 0;

  @override
  Future<AiCachedResponse?> read(AiCacheKey key) async => entries[key];

  @override
  Future<void> write(AiCacheKey key, Map<String, Object?> payload) async {
    writes++;
    entries.putIfAbsent(
      key,
      () => AiCachedResponse(payload: payload, createdAt: DateTime.utc(2026)),
    );
  }

  @override
  Future<void> remove(AiCacheKey key) async {
    removes++;
    entries.remove(key);
  }
}
