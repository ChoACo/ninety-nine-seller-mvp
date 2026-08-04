import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:ninety_nine_seller_mvp/catalog/bunjang_clothing_category.dart';
import 'package:ninety_nine_seller_mvp/models/product_auto_fill.dart';
import 'package:ninety_nine_seller_mvp/models/product_visual_facts.dart';
import 'package:ninety_nine_seller_mvp/services/ai_cache/ai_response_cache.dart';
import 'package:ninety_nine_seller_mvp/services/caching_product_auto_fill_api.dart';
import 'package:ninety_nine_seller_mvp/services/product_auto_fill_service.dart';
import 'package:ninety_nine_seller_mvp/utils/cancellation_token.dart';

void main() {
  test('same visual facts and mode reuse OpenRouter text result', () async {
    final delegate = _Api();
    final cache = _MemoryCache();
    final api = CachingProductAutoFillApi(delegate: delegate, cache: cache);

    final first = await api.classify(_request(), apiKey: _key);
    final second = await api.classify(_request(), apiKey: _key);

    expect(first.productNameDraft, '검정 반팔');
    expect(second.productNameDraft, '검정 반팔');
    expect(delegate.calls, 1);
    expect(cache.writes, 1);
  });

  test('concurrent misses perform one OpenRouter request', () async {
    final gate = Completer<void>();
    final delegate = _Api(gate: gate);
    final api = CachingProductAutoFillApi(
      delegate: delegate,
      cache: _MemoryCache(),
    );
    final futures = List.generate(
      20,
      (_) => api.classify(_request(), apiKey: _key),
    );
    await Future<void>.delayed(Duration.zero);
    expect(delegate.calls, 1);
    gate.complete();
    await Future.wait(futures);
    expect(delegate.calls, 1);
  });

  test('timeouts and invalid responses are never cached', () async {
    final delegate = _Api(failuresBeforeSuccess: 1);
    final cache = _MemoryCache();
    final api = CachingProductAutoFillApi(delegate: delegate, cache: cache);

    await expectLater(
      api.classify(_request(), apiKey: _key),
      throwsA(isA<TimeoutException>()),
    );
    expect(cache.writes, 0);
    await api.classify(_request(), apiKey: _key);
    expect(delegate.calls, 2);
    expect(cache.writes, 1);
  });

  test('image requests bypass the text-only cache', () async {
    final delegate = _Api();
    final cache = _MemoryCache();
    final api = CachingProductAutoFillApi(delegate: delegate, cache: cache);
    const request = ProductAutoFillRequest(
      productGroupId: 'group-1',
      model: 'gpt-5-mini',
      allowedCategories: [_category],
      images: [],
    );

    await api.classify(request, apiKey: _key);
    await api.classify(request, apiKey: _key);
    expect(delegate.calls, 2);
    expect(cache.writes, 0);
  });
}

const _key = 'sk-local-test-cache-abcdefghijklmnopqrstuvwxyz123456';
const _category = BunjangClothingCategory(
  gender: '남성의류',
  category: '상의',
  item: '반팔 티셔츠',
  categoryId: '320150100',
  displayPath: '남성의류 > 상의 > 반팔 티셔츠',
);

ProductAutoFillRequest _request() => const ProductAutoFillRequest(
  productGroupId: 'group-1',
  model: 'gpt-5-mini',
  allowedCategories: [_category],
  images: [],
  visualFacts: ProductVisualFacts(
    productGroupId: 'group-1',
    rawBrand: null,
    rawSize: '100',
    productType: '반팔',
    gender: 'male',
    genderEvidence: ['100'],
    femaleShapeSignals: [],
    primaryColor: '검정',
    pattern: '무지',
    material: '면',
    features: [],
    defects: [],
    photoRoles: ['overall'],
    confidences: {'size': 0.9},
  ),
  strictGender: 'male',
  strictGenderRule: 'male_absolute_size',
  strictGenderConfidence: 1,
);

final class _Api implements ProductAutoFillApi {
  _Api({this.gate, this.failuresBeforeSuccess = 0});
  final Completer<void>? gate;
  final int failuresBeforeSuccess;
  int calls = 0;

  @override
  Future<ProductAutoFillResult> classify(
    ProductAutoFillRequest request, {
    required String apiKey,
    CancellationToken? cancellationToken,
  }) async {
    calls++;
    await gate?.future;
    if (calls <= failuresBeforeSuccess) throw TimeoutException('timeout');
    return const ProductAutoFillResult(
      productGroupId: 'group-1',
      categoryId: '320150100',
      suggestedCategoryIds: ['320150100'],
      size: '100',
      brand: null,
      primaryColor: '검정',
      material: '면',
      recommendedSize: null,
      detectedCondition: ProductDetectedCondition.good,
      features: [],
      defects: [],
      confidence: 0.9,
      reviewReason: null,
      productType: '반팔',
      gender: ProductDetectedGender.male,
      rawSize: '100',
      fieldConfidences: {'category': 0.9},
      photoRoles: ['overall'],
      productNameDraft: '검정 반팔',
      descriptionDraft: '검정색 반팔입니다.',
      tagsDraft: '검정,반팔',
    );
  }
}

final class _MemoryCache implements AiResponseCache {
  final entries = <AiCacheKey, AiCachedResponse>{};
  int writes = 0;

  @override
  Future<AiCachedResponse?> read(AiCacheKey key) async => entries[key];

  @override
  Future<void> remove(AiCacheKey key) async => entries.remove(key);

  @override
  Future<void> write(AiCacheKey key, Map<String, Object?> payload) async {
    writes++;
    entries[key] = AiCachedResponse(
      payload: payload,
      createdAt: DateTime.utc(2026),
    );
  }
}
