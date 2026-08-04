// ignore_for_file: curly_braces_in_flow_control_structures

import 'dart:typed_data';

import '../config/product_visual_fact_config.dart';
import '../models/photo_asset.dart';
import '../models/product_listing.dart';
import '../models/product_visual_facts.dart';
import '../utils/cancellation_token.dart';
import 'image_processing/image_processing_models.dart';
import 'image_processing/image_worker_pool.dart';
import 'product_auto_fill_service.dart';

abstract interface class ProductVisualFactExtractor {
  Future<ProductVisualFacts> extract(
    ProductListing product, {
    CancellationToken? cancellationToken,
  });
}

abstract final class ProductVisualFactImageSelector {
  static List<(int, PhotoAsset)> select(ProductListing product) {
    final photos = product.photos;
    if (photos.length <= ProductVisualFactConfig.maximumImages) {
      return [for (var i = 0; i < photos.length; i++) (i, photos[i])];
    }
    final indices = <int>{0, photos.length - 1};
    return [for (final i in indices) (i, photos[i])];
  }
}

final class WorkerPoolProductVisualFactImageProvider
    implements ProductAutoFillImageProvider, ProductAutoFillTemporaryCache {
  WorkerPoolProductVisualFactImageProvider(this.workerPool);

  final ImageWorkerPool workerPool;
  final Map<String, Future<PreparedImage>> _prepared =
      <String, Future<PreparedImage>>{};

  Future<PreparedImage> prepare(PhotoAsset photo) => _prepared.putIfAbsent(
    photo.stableId,
    () => workerPool.process(
      ImageProcessingTask(
        filePath: photo.path,
        purpose: ImageProcessingPurpose.aiAnalysis,
      ),
    ),
  );

  @override
  Future<Uint8List> compressedImage(PhotoAsset photo) async =>
      (await prepare(photo)).jpegBytes;

  @override
  void clearTemporaryCache() => _prepared.clear();
}
