import 'dart:typed_data';

import '../config/product_visual_fact_config.dart';
import '../models/photo_asset.dart';
import '../models/product_listing.dart';
import '../models/product_visual_facts.dart';
import '../models/ai_pipeline_metrics.dart';
import '../utils/cancellation_token.dart';
import 'ai_cache/ai_cache_key_builder.dart';
import 'ai_cache/ai_response_cache.dart';
import 'ai_cache/file_ai_response_cache.dart';
import 'ai_cache/single_flight_request_registry.dart';
import 'image_processing/image_processing_models.dart';
import 'image_processing/image_worker_pool.dart';
import 'openrouter/ensemble_visual_fact_extractor.dart';
import 'product_auto_fill_service.dart';
import 'product_visual_fact_service.dart';

typedef ProductVisualFactImageBytesReader =
    Future<Uint8List> Function(PhotoAsset photo);

/// Adds persistent, content-addressed caching without changing the OpenRouter
/// ensemble extractor's API or error behavior.
final class CachingProductVisualFactExtractor
    implements ProductVisualFactExtractor {
  factory CachingProductVisualFactExtractor({
    ProductVisualFactExtractor? delegate,
    AiResponseCache? cache,
    SingleFlightRequestRegistry? singleFlightRegistry,
    ProductVisualFactImageBytesReader? imageBytesReader,
    ImageWorkerPool? workerPool,
    String? model,
    String promptOrPolicyVersion =
        ProductVisualFactConfig.promptOrPolicyVersion,
  }) {
    final resolvedModel = model ?? ProductVisualFactConfig.model;
    final resolvedPool = workerPool ?? ImageWorkerPool();
    final workerImageProvider = delegate == null
        ? WorkerPoolProductVisualFactImageProvider(resolvedPool)
        : null;
    return CachingProductVisualFactExtractor._(
      delegate:
          delegate ??
          EnsembleVisualFactExtractor(
            imageProvider: workerImageProvider,
          ),
      cache: cache ?? FileAiResponseCache(),
      singleFlightRegistry:
          singleFlightRegistry ?? SingleFlightRequestRegistry(),
      imageBytesReader:
          imageBytesReader ??
          (workerImageProvider == null
              ? (photo) async => (await resolvedPool.process(
                  ImageProcessingTask(
                    filePath: photo.path,
                    purpose: ImageProcessingPurpose.aiAnalysis,
                  ),
                )).jpegBytes
              : (photo) async =>
                    (await workerImageProvider.prepare(photo)).jpegBytes),
      temporaryCache: workerImageProvider,
      model: resolvedModel,
      promptOrPolicyVersion: promptOrPolicyVersion,
    );
  }

  const CachingProductVisualFactExtractor._({
    required this.delegate,
    required this.cache,
    required this.singleFlightRegistry,
    required this.imageBytesReader,
    required this.temporaryCache,
    required this.model,
    required this.promptOrPolicyVersion,
  });

  static const String _namespace = 'product-visual-facts';
  static const int _payloadVersion = 1;

  final ProductVisualFactExtractor delegate;
  final AiResponseCache cache;
  final SingleFlightRequestRegistry singleFlightRegistry;
  final ProductVisualFactImageBytesReader imageBytesReader;
  final ProductAutoFillTemporaryCache? temporaryCache;
  final String model;
  final String promptOrPolicyVersion;

  @override
  Future<ProductVisualFacts> extract(
    ProductListing product, {
    CancellationToken? cancellationToken,
  }) async {
    try {
      return await _extract(product, cancellationToken: cancellationToken);
    } finally {
      temporaryCache?.clearTemporaryCache();
    }
  }

  Future<ProductVisualFacts> _extract(
    ProductListing product, {
    CancellationToken? cancellationToken,
  }) async {
    final selected = ProductVisualFactImageSelector.select(product);
    if (selected.isEmpty) {
      return delegate.extract(product, cancellationToken: cancellationToken);
    }

    final List<Uint8List> bytes;
    try {
      bytes = await Future.wait([
        for (final entry in selected) imageBytesReader(entry.$2),
      ]);
    } on Object {
      // Caching is an optimization. If local key material cannot be read, the
      // original extractor remains the source of truth and its error wins.
      return delegate.extract(product, cancellationToken: cancellationToken);
    }

    final key = AiCacheKeyBuilder.build(
      namespace: _namespace,
      model: model,
      promptOrPolicyVersion: promptOrPolicyVersion,
      imageBytes: bytes,
      varyBy: <String, String>{
        'userContext': product.userContext.trim(),
        'preprocessingPolicy':
            ProductVisualFactConfig.preprocessingPolicyVersion,
      },
    );
    final immediate = await _read(key, product.id);
    if (immediate != null) {
      _metric(cacheHits: 1, success: true);
      return immediate;
    }
    _metric(cacheMisses: 1);

    // Note: a joiner's cancellation token is intentionally not wired into
    // this shared flight below - only the caller that actually started the
    // request (and owns `cancellationToken` at that call site) can abort the
    // underlying HTTP call, so a joiner cancelling its own wait never aborts
    // work another still-active caller depends on.
    final shared = await singleFlightRegistry.run(key, () async {
      // Another process or an earlier waiter may have populated the file after
      // the first read but before this request won the in-process flight.
      final secondRead = await _read(key, product.id);
      if (secondRead != null) return secondRead;

      final result = await delegate.extract(
        product,
        cancellationToken: cancellationToken,
      );
      await _write(key, result);
      return result;
    }, onJoin: () => _metric(singleFlightJoins: 1));
    return ProductVisualFacts.fromJson(
      shared.toJson(),
      productGroupId: product.id,
    );
  }

  void _metric({
    int cacheHits = 0,
    int cacheMisses = 0,
    int singleFlightJoins = 0,
    bool success = false,
  }) {
    AiPipelineMetricsRegistry.instance.record(
      AiPipelineMetricEvent(
        provider: 'openrouter',
        model: model,
        stage: AiPipelineStage.visualFacts,
        cacheHits: cacheHits,
        cacheMisses: cacheMisses,
        singleFlightJoins: singleFlightJoins,
        successes: success ? 1 : 0,
      ),
    );
  }

  Future<ProductVisualFacts?> _read(AiCacheKey key, String productId) async {
    try {
      final hit = await cache.read(key);
      if (hit == null) return null;
      final payloadVersion = hit.payload['payloadVersion'];
      final facts = hit.payload['facts'];
      if (payloadVersion != _payloadVersion || facts is! Map) {
        throw const FormatException('invalid visual fact cache payload');
      }
      return ProductVisualFacts.fromJson(
        Map<String, Object?>.from(facts),
        productGroupId: productId,
      );
    } on Object {
      await _removeQuietly(key);
      return null;
    }
  }

  Future<void> _write(AiCacheKey key, ProductVisualFacts result) async {
    try {
      await cache.write(key, <String, Object?>{
        'payloadVersion': _payloadVersion,
        'facts': result.toJson(),
      });
    } on Object {
      // A cache storage failure must never turn a successful API response into
      // a failed product analysis.
    }
  }

  Future<void> _removeQuietly(AiCacheKey key) async {
    try {
      await cache.remove(key);
    } on Object {
      // A malformed/unreadable entry is treated as a miss even if cleanup
      // cannot be completed immediately.
    }
  }
}
