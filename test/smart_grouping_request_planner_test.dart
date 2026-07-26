import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ninety_nine_seller_mvp/config/smart_grouping_config.dart';
import 'package:ninety_nine_seller_mvp/models/photo_asset.dart';
import 'package:ninety_nine_seller_mvp/models/smart_grouping.dart';
import 'package:ninety_nine_seller_mvp/services/grouping_image_preprocessor.dart';
import 'package:ninety_nine_seller_mvp/services/smart_grouping_request_planner.dart';

void main() {
  test('each boundary uses at most four surrounding references', () async {
    final photos = List.generate(8, (index) => _photo(index));
    const planner = SmartGroupingRequestPlanner(
      preprocessor: _FakePreprocessor(),
    );
    final planned = await planner.prepare(photos, [_boundary(3, photos)]);

    expect(planned.single.images, hasLength(4));
    expect(planned.single.input.imageIds, hasLength(4));
  });

  test('overlapping boundaries reuse unique prepared images', () async {
    final photos = List.generate(6, (index) => _photo(index));
    final preprocessor = _CountingPreprocessor();
    final planner = SmartGroupingRequestPlanner(preprocessor: preprocessor);
    final planned = await planner.prepare(photos, [
      _boundary(1, photos),
      _boundary(2, photos),
    ]);
    final uniqueIds = planned
        .expand((item) => item.images)
        .map((image) => image.id)
        .toSet();

    expect(preprocessor.calls, uniqueIds.length);
    expect(preprocessor.calls, lessThan(8));
  });

  test('batching enforces request, boundary, and unique image caps', () async {
    final photos = List.generate(20, (index) => _photo(index));
    const planner = SmartGroupingRequestPlanner(
      preprocessor: _FakePreprocessor(),
    );
    final planned = await planner.prepare(
      photos,
      List.generate(12, (index) => _boundary(index, photos)),
    );
    final requests = planner.batch(
      boundaries: planned,
      maxBoundariesPerRequest: 5,
      maxRequests: 2,
      model: SmartGroupingConfig.defaultModel,
    );

    expect(requests, hasLength(2));
    expect(requests.every((request) => request.boundaries.length <= 5), isTrue);
    expect(
      requests.every(
        (request) =>
            request.images.length <=
            SmartGroupingConfig.maxUniqueImagesPerRequest,
      ),
      isTrue,
    );
  });
}

PhotoAsset _photo(int index) => PhotoAsset(
  path: 'C:/photos/$index.jpg',
  fileName: '$index.jpg',
  modifiedAt: DateTime(2026, 1, 1, 12, 0, index),
);

PhotoBoundary _boundary(int index, List<PhotoAsset> photos) => PhotoBoundary(
  index: index,
  previous: photos[index],
  current: photos[index + 1],
  newProductProbability: 0.5,
  decision: BoundaryDecision.uncertain,
  source: BoundaryDecisionSource.local,
  reason: 'ambiguous',
  beforeRole: LocalPhotoRole.careLabel,
  afterRole: LocalPhotoRole.frontOverview,
  previousOverview: index > 0 ? photos[index - 1] : null,
  nextOverview: index + 2 < photos.length ? photos[index + 2] : null,
);

class _FakePreprocessor implements SmartImagePreprocessor {
  const _FakePreprocessor();

  @override
  Future<PreparedSmartImage> prepare(
    PhotoAsset photo, {
    required String id,
  }) async {
    return PreparedSmartImage(
      id: id,
      hash: photo.fileName,
      jpegBytes: Uint8List.fromList([1]),
    );
  }
}

final class _CountingPreprocessor extends _FakePreprocessor {
  int calls = 0;

  @override
  Future<PreparedSmartImage> prepare(PhotoAsset photo, {required String id}) {
    calls++;
    return super.prepare(photo, id: id);
  }
}
