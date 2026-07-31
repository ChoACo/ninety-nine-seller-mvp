import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:image/image.dart' as img;

import '../models/local_photo_grouping.dart';
import '../models/photo_asset.dart';
import 'fast_local_photo_grouping_service.dart';

final class TinyPhotoFeature {
  const TinyPhotoFeature({
    required this.histogram,
    required this.averageRed,
    required this.averageGreen,
    required this.averageBlue,
    required this.brightness,
    required this.hash,
    required this.subjectArea,
    required this.edgeDensity,
  });

  final List<double> histogram;
  final double averageRed;
  final double averageGreen;
  final double averageBlue;
  final double brightness;
  final int hash;
  final double subjectArea;
  final double edgeDensity;

  bool get looksLikeLabel =>
      brightness > 0.58 &&
      _saturation(averageRed, averageGreen, averageBlue) < 0.24 &&
      edgeDensity > 0.055 &&
      subjectArea < 0.72;

  bool get looksLikeOverview => subjectArea > 0.32 && !looksLikeLabel;

  static double _saturation(double red, double green, double blue) {
    final maximum = math.max(red, math.max(green, blue));
    final minimum = math.min(red, math.min(green, blue));
    return maximum == 0 ? 0 : (maximum - minimum) / maximum;
  }
}

abstract interface class TinyPhotoFeatureExtractor {
  Future<TinyPhotoFeature> extract(PhotoAsset photo);
}

final class CachedTinyPhotoFeatureExtractor
    implements TinyPhotoFeatureExtractor {
  CachedTinyPhotoFeatureExtractor({this.maximumSide = 64});

  final int maximumSide;
  final Map<String, Future<TinyPhotoFeature>> _cache =
      <String, Future<TinyPhotoFeature>>{};

  int get cachedFeatureCount => _cache.length;

  @override
  Future<TinyPhotoFeature> extract(PhotoAsset photo) async {
    final stat = await File(photo.path).stat();
    final key =
        '${photo.path}|${stat.size}|${stat.modified.millisecondsSinceEpoch}';
    return _cache.putIfAbsent(key, () => _extract(photo));
  }

  Future<TinyPhotoFeature> _extract(PhotoAsset photo) async {
    final bytes = await File(photo.path).readAsBytes();
    final thumbnail = await _decodeThumbnail(bytes);
    final analysis = img.decodePng(thumbnail);
    if (analysis == null) {
      throw const FormatException('분석용 썸네일을 해석하지 못했습니다.');
    }

    final histogram = List<double>.filled(12, 0);
    final luminance = <double>[];
    var redTotal = 0.0;
    var greenTotal = 0.0;
    var blueTotal = 0.0;
    var edgeTotal = 0.0;
    for (var y = 0; y < analysis.height; y++) {
      for (var x = 0; x < analysis.width; x++) {
        final pixel = analysis.getPixel(x, y);
        final red = pixel.r / 255;
        final green = pixel.g / 255;
        final blue = pixel.b / 255;
        redTotal += red;
        greenTotal += green;
        blueTotal += blue;
        histogram[(red * 3).round().clamp(0, 3)]++;
        histogram[4 + (green * 3).round().clamp(0, 3)]++;
        histogram[8 + (blue * 3).round().clamp(0, 3)]++;
        luminance.add((red + green + blue) / 3);
        if (x > 0) {
          final left = analysis.getPixel(x - 1, y);
          edgeTotal +=
              ((pixel.r - left.r).abs() +
                  (pixel.g - left.g).abs() +
                  (pixel.b - left.b).abs()) /
              (255 * 3);
        }
      }
    }
    final pixelCount = math.max(1, analysis.width * analysis.height);
    for (var index = 0; index < histogram.length; index++) {
      histogram[index] /= pixelCount;
    }
    final averageRed = redTotal / pixelCount;
    final averageGreen = greenTotal / pixelCount;
    final averageBlue = blueTotal / pixelCount;
    final brightness = (averageRed + averageGreen + averageBlue) / 3;
    final background = _borderBrightness(analysis);
    final subjectPixels = luminance
        .where((value) => (value - background).abs() > 0.11)
        .length;
    return TinyPhotoFeature(
      histogram: List<double>.unmodifiable(histogram),
      averageRed: averageRed,
      averageGreen: averageGreen,
      averageBlue: averageBlue,
      brightness: brightness,
      hash: _averageHash(analysis),
      subjectArea: subjectPixels / pixelCount,
      edgeDensity: edgeTotal / pixelCount,
    );
  }

  Future<Uint8List> _decodeThumbnail(Uint8List bytes) async {
    ui.Codec? codec;
    ui.Image? image;
    try {
      codec = await ui.instantiateImageCodec(
        bytes,
        targetWidth: maximumSide,
        targetHeight: maximumSide,
        allowUpscaling: false,
      );
      final frame = await codec.getNextFrame();
      image = frame.image;
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      if (data == null) {
        throw const FormatException('분석용 썸네일을 만들지 못했습니다.');
      }
      return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
    } finally {
      image?.dispose();
      codec?.dispose();
    }
  }

  static double _borderBrightness(img.Image image) {
    var total = 0.0;
    var count = 0;
    for (var x = 0; x < image.width; x++) {
      for (final y in <int>{0, image.height - 1}) {
        final pixel = image.getPixel(x, y);
        total += (pixel.r + pixel.g + pixel.b) / (255 * 3);
        count++;
      }
    }
    for (var y = 1; y < image.height - 1; y++) {
      for (final x in <int>{0, image.width - 1}) {
        final pixel = image.getPixel(x, y);
        total += (pixel.r + pixel.g + pixel.b) / (255 * 3);
        count++;
      }
    }
    return count == 0 ? 0 : total / count;
  }

  static int _averageHash(img.Image source) {
    final tiny = img.copyResize(
      source,
      width: 8,
      height: 8,
      interpolation: img.Interpolation.average,
    );
    final values = <double>[
      for (final pixel in tiny) (pixel.r + pixel.g + pixel.b) / 3,
    ];
    final average =
        values.reduce((left, right) => left + right) / values.length;
    var hash = 0;
    for (var index = 0; index < values.length; index++) {
      if (values[index] >= average) hash |= 1 << index;
    }
    return hash;
  }
}

abstract interface class LocalPhotoGroupingRefiner {
  Future<LocalGroupingRefinement> refine(FastLocalGroupingResult initial);
}

final class LocalBoundaryRefinementService
    implements LocalPhotoGroupingRefiner {
  LocalBoundaryRefinementService({
    TinyPhotoFeatureExtractor? featureExtractor,
    this.maximumDecodedPhotos = 12,
    this.maximumConcurrentDecodes = 2,
  }) : featureExtractor = featureExtractor ?? CachedTinyPhotoFeatureExtractor();

  final TinyPhotoFeatureExtractor featureExtractor;
  final int maximumDecodedPhotos;
  final int maximumConcurrentDecodes;

  @override
  Future<LocalGroupingRefinement> refine(
    FastLocalGroupingResult initial,
  ) async {
    final photos = initial.sortedPhotos;
    final budget = math.min(
      maximumDecodedPhotos,
      (photos.length * 0.30).floor(),
    );
    final candidates =
        initial.boundaries.where((candidate) => candidate.needsReview).toList()
          ..sort(
            (left, right) =>
                right.verificationPriority.compareTo(left.verificationPriority),
          );
    if (budget < 2 || candidates.isEmpty) {
      return LocalGroupingRefinement(
        groups: initial.groups,
        boundaries: initial.boundaries,
        decodedPhotoCount: 0,
        changed: false,
      );
    }

    final selectedCandidates = <LocalBoundaryCandidate>[];
    final selectedIndices = <int>{};
    for (final candidate in candidates) {
      final nearest = <int>[
        candidate.splitBeforeIndex - 1,
        candidate.splitBeforeIndex,
      ].where((index) => index >= 0 && index < photos.length);
      final context = <int>[
        candidate.splitBeforeIndex - 2,
        candidate.splitBeforeIndex + 1,
      ].where((index) => index >= 0 && index < photos.length);
      final required = nearest.where(
        (index) => !selectedIndices.contains(index),
      );
      if (selectedIndices.length + required.length > budget) continue;
      selectedCandidates.add(candidate);
      selectedIndices.addAll(nearest);
      for (final index in context) {
        if (selectedIndices.length >= budget) break;
        selectedIndices.add(index);
      }
    }
    if (selectedCandidates.isEmpty) {
      return LocalGroupingRefinement(
        groups: initial.groups,
        boundaries: initial.boundaries,
        decodedPhotoCount: 0,
        changed: false,
      );
    }

    final extracted = <int, TinyPhotoFeature>{};
    var nextIndex = 0;
    final work = selectedIndices.toList()..sort();
    Future<void> worker() async {
      while (nextIndex < work.length) {
        final workIndex = nextIndex++;
        final photoIndex = work[workIndex];
        try {
          extracted[photoIndex] = await featureExtractor.extract(
            photos[photoIndex],
          );
        } on Object {
          // A failed thumbnail leaves only this boundary marked for review.
        }
      }
    }

    await Future.wait([
      for (
        var index = 0;
        index < math.min(maximumConcurrentDecodes, work.length);
        index++
      )
        worker(),
    ]);

    final selectedSplits = <int>{
      for (final boundary in initial.boundaries)
        if (boundary.selected) boundary.splitBeforeIndex,
    };
    final updated = <LocalBoundaryCandidate>[];
    var changed = false;
    for (final boundary in initial.boundaries) {
      if (!selectedCandidates.contains(boundary)) {
        updated.add(boundary);
        continue;
      }
      final left = extracted[boundary.splitBeforeIndex - 1];
      final right = extracted[boundary.splitBeforeIndex];
      if (left == null || right == null) {
        updated.add(boundary.copyWith(needsReview: true));
        continue;
      }
      final directSimilarity = _similarity(left, right);
      final outerLeft = extracted[boundary.splitBeforeIndex - 2];
      final outerRight = extracted[boundary.splitBeforeIndex + 1];
      final bridgeSimilarity = outerLeft == null || outerRight == null
          ? 0.0
          : _similarity(outerLeft, outerRight);
      final labelToOverview =
          (left.looksLikeLabel || outerLeft?.looksLikeLabel == true) &&
          (right.looksLikeOverview || outerRight?.looksLikeOverview == true);

      var selected = boundary.selected;
      var needsReview = true;
      if (math.max(directSimilarity, bridgeSimilarity) >= 0.84) {
        selected = false;
        needsReview = false;
      } else if (labelToOverview && directSimilarity < 0.58) {
        selected = true;
        needsReview = false;
      } else if (directSimilarity < 0.30 && boundary.gapScore > 0.7) {
        selected = true;
        needsReview = false;
      } else if (directSimilarity < 0.46 && boundary.selected) {
        needsReview = false;
      }
      if (selected != boundary.selected) changed = true;
      if (selected) {
        selectedSplits.add(boundary.splitBeforeIndex);
      } else {
        selectedSplits.remove(boundary.splitBeforeIndex);
      }
      updated.add(
        boundary.copyWith(selected: selected, needsReview: needsReview),
      );
    }

    final reviewBoundaries = <int>{
      for (final boundary in updated)
        if (boundary.needsReview) boundary.splitBeforeIndex,
    };
    return LocalGroupingRefinement(
      groups: changed
          ? FastLocalPhotoGroupingService.buildGroups(
              photos,
              selectedSplits,
              reviewBoundaries,
            )
          : initial.groups,
      boundaries: List<LocalBoundaryCandidate>.unmodifiable(updated),
      decodedPhotoCount: extracted.length,
      changed: changed,
    );
  }

  static double _similarity(TinyPhotoFeature left, TinyPhotoFeature right) {
    var histogramDistance = 0.0;
    for (var index = 0; index < left.histogram.length; index++) {
      histogramDistance += (left.histogram[index] - right.histogram[index])
          .abs();
    }
    histogramDistance /= left.histogram.length;
    final colorDistance =
        ((left.averageRed - right.averageRed).abs() +
            (left.averageGreen - right.averageGreen).abs() +
            (left.averageBlue - right.averageBlue).abs()) /
        3;
    final brightnessDistance = (left.brightness - right.brightness).abs();
    final subjectDistance = (left.subjectArea - right.subjectArea).abs();
    final hashDistance = _bitCount(left.hash ^ right.hash) / 64;
    final distance =
        histogramDistance * 1.7 +
        colorDistance * 0.9 +
        brightnessDistance * 0.5 +
        subjectDistance * 0.35 +
        hashDistance * 0.55;
    return (1 - distance).clamp(0, 1);
  }

  static int _bitCount(int value) {
    var count = 0;
    var remaining = value;
    for (var index = 0; index < 64; index++) {
      count += remaining & 1;
      remaining >>= 1;
    }
    return count;
  }
}
