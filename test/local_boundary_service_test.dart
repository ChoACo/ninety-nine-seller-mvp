import 'package:flutter_test/flutter_test.dart';
import 'package:ninety_nine_seller_mvp/models/photo_asset.dart';
import 'package:ninety_nine_seller_mvp/models/smart_grouping.dart';
import 'package:ninety_nine_seller_mvp/services/local_boundary_service.dart';
import 'package:ninety_nine_seller_mvp/services/local_photo_feature_service.dart';

void main() {
  test(
    'clear visual continuity is decided locally as the same product',
    () async {
      const service = LocalBoundaryService(
        featureExtractor: _Features({'1.jpg': _same, '2.jpg': _same}),
      );
      final boundaries = await service.evaluate([
        _photo('1.jpg', DateTime(2026, 1, 1, 12)),
        _photo('2.jpg', DateTime(2026, 1, 1, 12, 0, 5)),
      ]);

      expect(boundaries.single.decision, BoundaryDecision.same);
      expect(boundaries.single.newProductProbability, lessThanOrEqualTo(0.20));
      expect(boundaries.single.source, BoundaryDecisionSource.local);
    },
  );

  test(
    'large time and visual changes are decided locally as new product',
    () async {
      const service = LocalBoundaryService(
        featureExtractor: _Features({'1.jpg': _same, '9.jpg': _different}),
      );
      final boundaries = await service.evaluate([
        _photo('1.jpg', DateTime(2026, 1, 1, 12)),
        _photo('9.jpg', DateTime(2026, 1, 1, 12, 10)),
      ]);

      expect(boundaries.single.decision, BoundaryDecision.newProduct);
      expect(
        boundaries.single.newProductProbability,
        greaterThanOrEqualTo(0.80),
      );
    },
  );

  test('middle probability is retained as ambiguous', () async {
    const service = LocalBoundaryService(
      featureExtractor: _Features({'alpha.jpg': _same, 'beta.jpg': _same}),
    );
    final boundaries = await service.evaluate([
      _photo('alpha.jpg', DateTime(2026, 1, 1, 12)),
      _photo('beta.jpg', DateTime(2026, 1, 1, 12, 3)),
    ]);

    expect(boundaries.single.decision, BoundaryDecision.uncertain);
    expect(
      boundaries.single.newProductProbability,
      inInclusiveRange(0.20, 0.80),
    );
  });

  test('a detail role after an overview reduces split probability', () async {
    final overview = _sameWithRole(LocalPhotoRole.frontOverview);
    final detail = _differentWithRole(LocalPhotoRole.detail);
    final unknown = _differentWithRole(LocalPhotoRole.unknown);
    final detailService = LocalBoundaryService(
      featureExtractor: _Features({'1.jpg': overview, '2.jpg': detail}),
    );
    final unknownService = LocalBoundaryService(
      featureExtractor: _Features({'1.jpg': overview, '2.jpg': unknown}),
    );
    final photos = [
      _photo('1.jpg', DateTime(2026, 1, 1, 12)),
      _photo('2.jpg', DateTime(2026, 1, 1, 12, 1)),
    ];

    final detailBoundary = (await detailService.evaluate(photos)).single;
    final unknownBoundary = (await unknownService.evaluate(photos)).single;
    expect(
      detailBoundary.newProductProbability,
      lessThan(unknownBoundary.newProductProbability),
    );
  });

  test(
    'same background alone does not override garment visual changes',
    () async {
      const service = LocalBoundaryService(
        featureExtractor: _Features({'1.jpg': _same, '8.jpg': _different}),
      );
      final boundary = (await service.evaluate([
        _photo('1.jpg', DateTime(2026, 1, 1, 12)),
        _photo('8.jpg', DateTime(2026, 1, 1, 12, 10)),
      ])).single;

      expect(boundary.decision, BoundaryDecision.newProduct);
    },
  );
}

PhotoAsset _photo(String name, DateTime modifiedAt) => PhotoAsset(
  path: 'C:/private/source/$name',
  fileName: name,
  modifiedAt: modifiedAt,
);

const _same = LocalPhotoFeatures(
  histogram: [0, 0, 0, 0],
  perceptualHash: 0,
  brightness: 0,
  saturation: 0,
  composition: [0, 0, 0],
  edgeDensity: 0,
  role: LocalPhotoRole.unknown,
);

const _different = LocalPhotoFeatures(
  histogram: [1, 1, 1, 1],
  perceptualHash: 0xFFFFFFFFFFFFFFFF,
  brightness: 1,
  saturation: 1,
  composition: [1, 1, 1],
  edgeDensity: 1,
  role: LocalPhotoRole.unknown,
);

LocalPhotoFeatures _sameWithRole(LocalPhotoRole role) => LocalPhotoFeatures(
  histogram: _same.histogram,
  perceptualHash: _same.perceptualHash,
  brightness: _same.brightness,
  saturation: _same.saturation,
  composition: _same.composition,
  edgeDensity: _same.edgeDensity,
  role: role,
);

LocalPhotoFeatures _differentWithRole(LocalPhotoRole role) =>
    LocalPhotoFeatures(
      histogram: _different.histogram,
      perceptualHash: _different.perceptualHash,
      brightness: _different.brightness,
      saturation: _different.saturation,
      composition: _different.composition,
      edgeDensity: _different.edgeDensity,
      role: role,
    );

final class _Features implements PhotoFeatureExtractor {
  const _Features(this.values);
  final Map<String, LocalPhotoFeatures> values;

  @override
  Future<LocalPhotoFeatures> extract(
    PhotoAsset photo, {
    required int index,
  }) async {
    return values[photo.fileName]!;
  }
}
