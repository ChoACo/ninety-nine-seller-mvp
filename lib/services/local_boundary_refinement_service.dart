import 'dart:io';
import 'dart:math' as math;

import '../models/local_photo_grouping.dart';
import '../models/photo_asset.dart';
import 'fast_local_photo_grouping_service.dart';
import 'image_processing/image_processing_models.dart';
import 'image_processing/image_worker_pool.dart';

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
  CachedTinyPhotoFeatureExtractor({
    ImageWorkerPool? workerPool,
    this.maximumSide = 64,
  }) : workerPool = workerPool ?? ImageWorkerPool();

  final ImageWorkerPool workerPool;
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
    final prepared = await workerPool.process(
      ImageProcessingTask(
        filePath: photo.path,
        purpose: ImageProcessingPurpose.localFeature,
        policy: ImageProcessingPolicy(
          maximumDimension: maximumSide,
          jpegQuality: 70,
        ),
      ),
    );
    final features = prepared.features;
    if (features == null) {
      throw const FormatException('분석용 이미지 특징을 만들지 못했습니다.');
    }
    return TinyPhotoFeature(
      histogram: features.histogram,
      averageRed: features.averageRed,
      averageGreen: features.averageGreen,
      averageBlue: features.averageBlue,
      brightness: features.brightness,
      hash: features.averageHash,
      subjectArea: features.subjectArea,
      edgeDensity: features.edgeDensity,
    );
  }
}

abstract interface class LocalPhotoGroupingRefiner {
  Future<LocalGroupingRefinement> refine(FastLocalGroupingResult initial);
}

final class LocalBoundaryRefinementService
    implements LocalPhotoGroupingRefiner {
  LocalBoundaryRefinementService({
    TinyPhotoFeatureExtractor? featureExtractor,
    ImageWorkerPool? workerPool,
    this.maximumDecodedPhotos = 12,
    this.maximumConcurrentDecodes = 2,
  }) : featureExtractor =
           featureExtractor ??
           CachedTinyPhotoFeatureExtractor(workerPool: workerPool);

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
