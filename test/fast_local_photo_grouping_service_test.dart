import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ninety_nine_seller_mvp/models/photo_asset.dart';
import 'package:ninety_nine_seller_mvp/models/photo_grouping_correction.dart';
import 'package:ninety_nine_seller_mvp/services/fast_local_photo_grouping_service.dart';

void main() {
  const service = FastLocalPhotoGroupingService();

  test('42 continuous photos never collapse into one or two products', () {
    final result = service.group(_continuousPhotos(42));
    final sizes = result.groups.map((group) => group.photos.length).toList();

    expect(result.groups.length, greaterThan(2));
    expect(sizes.every((size) => size >= 3 && size <= 12), isTrue);
    expect(sizes.reduce((left, right) => left + right), 42);
  });

  test(
    'five core photos plus variable defect photos stay with each product',
    () {
      final photos = _productSequence(
        const [5, 7, 6, 5],
        internalGapSeconds: 2,
        productGapSeconds: 35,
      );
      final result = service.group(photos);

      expect(result.groups.map((group) => group.photos.length), [5, 7, 6, 5]);
    },
  );

  test('one long pause inside a product does not force a bad short group', () {
    final seconds = <int>[0, 2, 100, 102, 104, 106, 108, 110, 112, 114];
    final result = service.group(_photosAtSeconds(seconds));

    expect(result.groups.map((group) => group.photos.length), [5, 5]);
  });

  test(
    'a rapidly started next product is still found by the global optimum',
    () {
      final result = service.group(_continuousPhotos(10));

      expect(result.groups.map((group) => group.photos.length), [5, 5]);
    },
  );

  test('invalid seconds remain numeric shooting sequence values', () {
    final result = service.group([
      _photo('20260714_161072.jpg'),
      _photo('20260714_161059.jpg'),
      _photo('20260714_161071.jpg'),
      _photo('20260714_161100.jpg'),
    ]);

    expect(result.sortedPhotos.map((photo) => photo.fileName), [
      '20260714_161059.jpg',
      '20260714_161071.jpg',
      '20260714_161072.jpg',
      '20260714_161100.jpg',
    ]);
  });

  test('duplicate and non-timestamp names are preserved without loss', () {
    final input = <PhotoAsset>[
      _photo('alpha.jpg', pathSuffix: 'a', modifiedSecond: 3),
      _photo('20260714_161040_copy.jpg', pathSuffix: 'b'),
      _photo('20260714_161040.jpg', pathSuffix: 'c'),
      _photo('beta.jpg', pathSuffix: 'd', modifiedSecond: 4),
    ];
    final result = service.group(input);
    final output = result.groups.expand((group) => group.photos).toList();

    expect(output, hasLength(input.length));
    expect(output.map((photo) => photo.path).toSet(), {
      for (final photo in input) photo.path,
    });
  });

  test('each input occurs exactly once and global order is preserved', () {
    final input = _productSequence(
      const [5, 6, 4, 7, 5, 5, 5, 5],
      internalGapSeconds: 2,
      productGapSeconds: 28,
    ).reversed;
    final result = service.group(input);
    final flattened = result.groups.expand((group) => group.photos).toList();

    expect(flattened, result.sortedPhotos);
    expect(flattened.map((photo) => photo.path).toSet(), hasLength(42));
  });

  test('42-photo first pass benchmark is reported but not a failure gate', () {
    final photos = _continuousPhotos(42);
    final stopwatch = Stopwatch()..start();
    final result = service.group(photos);
    stopwatch.stop();

    debugPrint(
      'FAST_LOCAL_GROUPING_42=${stopwatch.elapsedMicroseconds}us '
      'groups=${result.groups.map((group) => group.photos.length).toList()}',
    );
    expect(result.groups.length, greaterThan(2));
  });

  test(
    '500-photo first pass is accepted and benchmarked without a hard gate',
    () {
      final photos = _continuousPhotos(500);
      final stopwatch = Stopwatch()..start();
      final result = service.group(photos);
      stopwatch.stop();
      final flattened = result.groups.expand((group) => group.photos).toList();

      debugPrint(
        'FAST_LOCAL_GROUPING_500=${stopwatch.elapsedMicroseconds}us '
        'groups=${result.groups.length}',
      );
      expect(flattened, hasLength(500));
      expect(flattened.map((photo) => photo.path).toSet(), hasLength(500));
      expect(flattened, result.sortedPhotos);
    },
  );

  test('a learned correction profile changes the global group-size prior', () {
    const learned = GroupingLearningProfile(
      sampleSessionCount: 1,
      samplePhotoCount: 194,
      sampleBoundaryCount: 193,
      preferredGroupSize: 4,
      groupSizeCounts: <int, int>{4: 48, 2: 1},
      learningWeight: 0.75,
      boundaryOpeningCost: 0.45,
    );

    final defaultResult = service.group(_continuousPhotos(12));
    final learnedResult = service.group(
      _continuousPhotos(12),
      learningProfile: learned,
    );

    expect(defaultResult.groups.map((group) => group.photos.length), [6, 6]);
    expect(learnedResult.groups.map((group) => group.photos.length), [4, 4, 4]);
  });

  test('the default algorithm contains only aggregate data from two logs', () {
    final productCount = builtInPhotoGroupingProfile.groupSizeCounts.values
        .fold<int>(0, (sum, count) => sum + count);
    final photoCount = builtInPhotoGroupingProfile.groupSizeCounts.entries
        .fold<int>(0, (sum, entry) => sum + entry.key * entry.value);

    expect(builtInPhotoGroupingProfile.sampleSessionCount, 2);
    expect(builtInPhotoGroupingProfile.samplePhotoCount, 494);
    expect(productCount, 77);
    expect(photoCount, 494);
    expect(builtInPhotoGroupingProfile.preferredGroupSize, 6);
    expect(builtInPhotoGroupingProfile.learningWeight, 0.35);
    expect(
      builtInPhotoGroupingProfile.newProductGapMedianRatio,
      greaterThan(builtInPhotoGroupingProfile.sameProductGapMedianRatio * 4),
    );
    expect(
      service
          .group(_continuousPhotos(42))
          .groups
          .map((group) => group.photos.length),
      List<int>.filled(7, 6),
    );
  });
}

List<PhotoAsset> _continuousPhotos(int count) {
  return _photosAtSeconds([
    for (var index = 0; index < count; index++) index * 2,
  ]);
}

List<PhotoAsset> _productSequence(
  List<int> groupSizes, {
  required int internalGapSeconds,
  required int productGapSeconds,
}) {
  final seconds = <int>[];
  var cursor = 0;
  for (var groupIndex = 0; groupIndex < groupSizes.length; groupIndex++) {
    for (var index = 0; index < groupSizes[groupIndex]; index++) {
      seconds.add(cursor);
      cursor += internalGapSeconds;
    }
    if (groupIndex < groupSizes.length - 1) cursor += productGapSeconds;
  }
  return _photosAtSeconds(seconds);
}

List<PhotoAsset> _photosAtSeconds(List<int> seconds) {
  final start = DateTime(2026, 7, 14, 16);
  return [
    for (var index = 0; index < seconds.length; index++)
      _photo(
        _captureName(start.add(Duration(seconds: seconds[index]))),
        pathSuffix: '$index',
      ),
  ];
}

String _captureName(DateTime value) {
  String two(int number) => number.toString().padLeft(2, '0');
  return '${value.year}${two(value.month)}${two(value.day)}_'
      '${two(value.hour)}${two(value.minute)}${two(value.second)}.jpg';
}

PhotoAsset _photo(String name, {String pathSuffix = '', int? modifiedSecond}) {
  return PhotoAsset(
    path: 'C:/photos/$pathSuffix$name',
    fileName: name,
    modifiedAt: modifiedSecond == null
        ? null
        : DateTime(2026, 7, 14, 16, 0, modifiedSecond),
  );
}
