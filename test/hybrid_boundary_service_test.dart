import 'dart:typed_data';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:ninety_nine_seller_mvp/models/hybrid_boundary.dart';
import 'package:ninety_nine_seller_mvp/models/photo_asset.dart';
import 'package:ninety_nine_seller_mvp/services/boundary_ai_api.dart';
import 'package:ninety_nine_seller_mvp/services/fast_local_photo_grouping_service.dart';
import 'package:ninety_nine_seller_mvp/services/hybrid_boundary_service.dart';
import 'package:ninety_nine_seller_mvp/services/image_processing/image_worker_pool.dart';
import 'package:ninety_nine_seller_mvp/services/openrouter/openrouter_credential_store.dart';

void main() {
  test('boundary image provider prepares JPEG in the worker pool', () async {
    final directory = await Directory.systemTemp.createTemp('boundary-worker-');
    addTearDown(() => directory.delete(recursive: true));
    final file = File('${directory.path}${Platform.pathSeparator}source.png');
    await file.writeAsBytes(img.encodePng(img.Image(width: 1000, height: 500)));
    final pool = ImageWorkerPool(
      workerCount: 1,
      maximumConcurrentDecodes: 1,
      maximumQueuedTasks: 1,
    );
    addTearDown(pool.close);
    final provider = LocalBoundaryImageProvider(workerPool: pool);

    final bytes = await provider.compressedThumbnail(
      PhotoAsset(
        path: file.path,
        fileName: 'source.png',
        modifiedAt: await file.lastModified(),
      ),
    );

    final decoded = img.decodeJpg(bytes);
    expect(decoded, isNotNull);
    expect(decoded!.width, 512);
    expect(decoded.height, 256);
  });

  test('API failure preserves the complete local grouping', () async {
    final local = const FastLocalPhotoGroupingService().group(_photos(10));
    final result = await HybridBoundaryService(
      api: _FakeApi(throwError: true),
      credentialReader: const _KeyReader(),
      imageProvider: const _ImageProvider(),
    ).resolve(local);

    expect(result.groups, local.groups);
    expect(result.aiChanges, isEmpty);
    expect(result.usage.lastError, isNotNull);
  });

  test(
    'high-confidence AI change updates only its boundary and usage',
    () async {
      final local = const FastLocalPhotoGroupingService().group(_photos(10));
      final result = await HybridBoundaryService(
        api: _FakeApi(),
        credentialReader: const _KeyReader(),
        imageProvider: const _ImageProvider(),
        maximumConcurrentRequests: 1,
      ).resolve(local);

      expect(result.usage.apiRequests, greaterThan(0));
      expect(result.usage.inputTokens, greaterThan(0));
      expect(result.aiChanges, isNotEmpty);
      expect(
        result.aiChanges.every((change) => change.confidence >= 0.82),
        isTrue,
      );
    },
  );

  test('requests use two images by default and never exceed four', () async {
    final api = _FakeApi();
    final local = const FastLocalPhotoGroupingService().group(_photos(10));
    await HybridBoundaryService(
      api: api,
      credentialReader: const _KeyReader(),
      imageProvider: const _ImageProvider(),
      maximumConcurrentRequests: 1,
    ).resolve(local);

    expect(api.imageCounts, isNotEmpty);
    expect(api.imageCounts.every((count) => count >= 2 && count <= 4), isTrue);
  });
}

List<PhotoAsset> _photos(int count) => [
  for (var index = 0; index < count; index++)
    PhotoAsset(
      path: 'C:/photos/$index.jpg',
      fileName: '20260714_1610${(index * 2).toString().padLeft(2, '0')}.jpg',
      modifiedAt: null,
    ),
];

final class _KeyReader implements OpenRouterCredentialReader {
  const _KeyReader();

  @override
  Future<String?> read() async =>
      'sk-local-test-boundary-abcdefghijklmnopqrstuvwxyz123456';
}

final class _ImageProvider implements BoundaryImageProvider {
  const _ImageProvider();

  @override
  Future<Uint8List> compressedThumbnail(PhotoAsset photo) async =>
      Uint8List.fromList([1, 2, 3]);
}

final class _FakeApi implements BoundaryAiApi {
  _FakeApi({this.throwError = false});

  final bool throwError;
  final List<int> imageCounts = [];

  @override
  Future<BoundaryAiResponse> classify(
    BoundaryAiRequest request, {
    required String apiKey,
  }) async {
    imageCounts.add(request.images.length);
    if (throwError) throw const BoundaryAiException('offline');
    return BoundaryAiResponse(
      decision: BoundaryAiDecision(
        boundaryId: request.boundaryId,
        decision: request.localDecision == ProductBoundaryDecision.newProduct
            ? ProductBoundaryDecision.sameProduct
            : ProductBoundaryDecision.newProduct,
        confidence: 0.9,
        reasonCode: BoundaryReasonCode.newFrontView,
      ),
      inputTokens: 30,
      outputTokens: 8,
    );
  }
}
