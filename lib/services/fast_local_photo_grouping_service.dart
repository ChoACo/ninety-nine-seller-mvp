import 'dart:math' as math;

import '../models/local_photo_grouping.dart';
import '../models/photo_asset.dart';
import '../models/photo_grouping_correction.dart';
import '../models/product_photo_group.dart';
import 'photo_sort_service.dart';

final class FastLocalPhotoGroupingService {
  const FastLocalPhotoGroupingService({
    this.sortService = const PhotoSortService(),
    this.preferredGroupSize = 5,
    this.maximumGroupSize = 12,
  });

  final PhotoSortService sortService;
  final int preferredGroupSize;
  final int maximumGroupSize;

  FastLocalGroupingResult group(
    Iterable<PhotoAsset> photos, {
    GroupingLearningProfile learningProfile = builtInPhotoGroupingProfile,
  }) {
    final sorted = sortService.sort(photos);
    if (sorted.isEmpty) {
      return const FastLocalGroupingResult(
        sortedPhotos: <PhotoAsset>[],
        groups: <ProductPhotoGroup>[],
        boundaries: <LocalBoundaryCandidate>[],
      );
    }
    if (sorted.length == 1) {
      return FastLocalGroupingResult(
        sortedPhotos: sorted,
        groups: buildGroups(sorted, const <int>{}, const <int>{}),
        boundaries: const <LocalBoundaryCandidate>[],
      );
    }

    final gapValues = adjacentGapValuesForSorted(sorted);
    final finitePositive = gapValues
        .where((gap) => gap.isFinite && gap > 0)
        .toList(growable: false);
    final median = _median(finitePositive, fallback: 1);
    final deviations = <double>[
      for (final gap in finitePositive) (gap - median).abs(),
    ];
    final deviation = math
        .max(_median(deviations, fallback: 0), math.max(1, median * 0.2))
        .toDouble();
    final gapScores = <double>[
      for (final gap in gapValues)
        _learnedGapScore(
          gap,
          median: median,
          deviation: deviation,
          learningProfile: learningProfile,
        ),
    ];

    final splitBefore = _optimizeBoundaries(
      sorted.length,
      gapScores,
      learningProfile,
    );
    final candidates = <LocalBoundaryCandidate>[
      for (var index = 1; index < sorted.length; index++)
        _candidate(
          splitBeforeIndex: index,
          selected: splitBefore.contains(index),
          gapScore: gapScores[index - 1],
        ),
    ];
    final reviewBoundaries = <int>{
      for (final boundary in candidates)
        if (boundary.needsReview) boundary.splitBeforeIndex,
    };
    return FastLocalGroupingResult(
      sortedPhotos: sorted,
      groups: buildGroups(sorted, splitBefore, reviewBoundaries),
      boundaries: List<LocalBoundaryCandidate>.unmodifiable(candidates),
    );
  }

  List<double> adjacentGapValuesForSorted(List<PhotoAsset> sortedPhotos) {
    return List<double>.unmodifiable([
      for (var index = 1; index < sortedPhotos.length; index++)
        _gapValue(sortedPhotos[index - 1], sortedPhotos[index]),
    ]);
  }

  Set<int> _optimizeBoundaries(
    int count,
    List<double> gapScores,
    GroupingLearningProfile learningProfile,
  ) {
    final costs = List<double>.filled(count + 1, double.infinity);
    final previous = List<int>.filled(count + 1, -1);
    costs[0] = 0;
    for (var end = 1; end <= count; end++) {
      final maximumLength = math.min(maximumGroupSize, end);
      for (var length = 1; length <= maximumLength; length++) {
        final start = end - length;
        final openingCost = start == 0
            ? 0
            : learningProfile.hasTrainingData
            ? learningProfile.boundaryOpeningCost.clamp(0.2, 1.2).toDouble()
            : 0.6;
        final boundaryReward = start == 0 ? 0 : gapScores[start - 1];
        final candidate =
            costs[start] +
            _groupLengthCost(
              length,
              totalCount: count,
              learningProfile: learningProfile,
            ) +
            openingCost -
            boundaryReward;
        if (candidate < costs[end]) {
          costs[end] = candidate;
          previous[end] = start;
        }
      }
    }

    final boundaries = <int>{};
    var cursor = count;
    while (cursor > 0) {
      final start = previous[cursor];
      if (start < 0) break;
      if (start > 0) boundaries.add(start);
      cursor = start;
    }
    return boundaries;
  }

  double _groupLengthCost(
    int length, {
    required int totalCount,
    required GroupingLearningProfile learningProfile,
  }) {
    if (totalCount <= 2 && length == totalCount) return 0;
    final distance = (length - preferredGroupSize).abs();
    final baseCost = switch (length) {
      1 => 8,
      2 => 5,
      3 => 2.5,
      4 => 0.5,
      5 => 0,
      6 => 0.4,
      7 => 1,
      8 => 1.8,
      9 => 3,
      10 => 4.5,
      11 => 6.5,
      12 => 9,
      _ => distance * distance * 0.5,
    };
    if (!learningProfile.hasTrainingData) return baseCost.toDouble();

    final maximumFrequency = learningProfile.groupSizeCounts.values.fold<int>(
      0,
      math.max,
    );
    final frequency = learningProfile.frequencyForGroupSize(length);
    final histogramCost = math.log((maximumFrequency + 1) / (frequency + 1));
    final learnedDistance = (length - learningProfile.preferredGroupSize).abs();
    final learnedCost = histogramCost + learnedDistance * learnedDistance * 0.1;
    final weight = learningProfile.learningWeight.clamp(0.0, 0.75).toDouble();
    return baseCost.toDouble() * (1 - weight * 0.65) + learnedCost * weight;
  }

  LocalBoundaryCandidate _candidate({
    required int splitBeforeIndex,
    required bool selected,
    required double gapScore,
  }) {
    final conflictsWithGap = selected ? gapScore < 1.15 : gapScore > 1.45;
    final weakSelected = selected && gapScore < 0.45;
    final needsReview = conflictsWithGap || weakSelected;
    final priority = selected
        ? 1.8 - math.min(gapScore, 1.8)
        : math.min(gapScore / 2.5, 1.8);
    return LocalBoundaryCandidate(
      splitBeforeIndex: splitBeforeIndex,
      selected: selected,
      gapScore: gapScore,
      verificationPriority: needsReview ? priority : 0,
      needsReview: needsReview,
    );
  }

  double _gapValue(PhotoAsset previous, PhotoAsset current) {
    final previousTime = sortService.validCaptureTime(previous);
    final currentTime = sortService.validCaptureTime(current);
    if (previousTime != null && currentTime != null) {
      return currentTime.difference(previousTime).inMilliseconds.abs() / 1000;
    }
    final previousSequence = sortService.numericSequence(previous);
    final currentSequence = sortService.numericSequence(current);
    if (previousSequence != null && currentSequence != null) {
      return _digitDistance(previousSequence, currentSequence);
    }
    if (previous.modifiedAt != null && current.modifiedAt != null) {
      return current.modifiedAt!
              .difference(previous.modifiedAt!)
              .inMilliseconds
              .abs() /
          1000;
    }
    return double.nan;
  }

  static double _digitDistance(String left, String right) {
    if (left.length < 16 && right.length < 16) {
      final leftValue = int.tryParse(left);
      final rightValue = int.tryParse(right);
      if (leftValue != null && rightValue != null) {
        return math.max(0.001, (rightValue - leftValue).abs().toDouble());
      }
    }
    final width = math.max(left.length, right.length);
    final paddedLeft = left.padLeft(width, '0');
    final paddedRight = right.padLeft(width, '0');
    var firstDifference = 0;
    while (firstDifference < width &&
        paddedLeft.codeUnitAt(firstDifference) ==
            paddedRight.codeUnitAt(firstDifference)) {
      firstDifference++;
    }
    if (firstDifference == width) return 0.001;
    final suffixWidth = math.min(9, width - firstDifference);
    final leftSuffix = int.parse(paddedLeft.substring(width - suffixWidth));
    final rightSuffix = int.parse(paddedRight.substring(width - suffixWidth));
    return math.max(0.001, (rightSuffix - leftSuffix).abs().toDouble());
  }

  static double _gapScore(
    double gap, {
    required double median,
    required double deviation,
  }) {
    if (!gap.isFinite || gap <= median) return 0;
    final robustDistance = (gap - median) / deviation;
    final ratio = gap / math.max(1, median);
    final relative = math.log(ratio) / math.ln2;
    return math.min(4.5, math.max(robustDistance * 0.55, relative * 0.9));
  }

  static double _learnedGapScore(
    double gap, {
    required double median,
    required double deviation,
    required GroupingLearningProfile learningProfile,
  }) {
    final base = _gapScore(gap, median: median, deviation: deviation);
    if (!learningProfile.hasGapTraining || !gap.isFinite || gap <= 0) {
      return base;
    }
    final ratio = gap / math.max(0.001, median);
    final separationWidth = math.max(
      0.5,
      (learningProfile.newProductGapMedianRatio -
              learningProfile.sameProductGapMedianRatio)
          .abs(),
    );
    final signedDistance =
        (ratio - learningProfile.learnedGapThresholdRatio) / separationWidth;
    final adjustment =
        signedDistance.clamp(-1.25, 1.25).toDouble() *
        learningProfile.learningWeight.clamp(0.0, 0.75).toDouble() *
        learningProfile.gapSeparation.clamp(0.0, 1.0).toDouble() *
        1.4;
    return (base + adjustment).clamp(0.0, 4.5).toDouble();
  }

  static double _median(List<double> values, {required double fallback}) {
    if (values.isEmpty) return fallback;
    final sorted = List<double>.of(values)..sort();
    final middle = sorted.length ~/ 2;
    if (sorted.length.isOdd) return sorted[middle];
    return (sorted[middle - 1] + sorted[middle]) / 2;
  }

  static List<ProductPhotoGroup> buildGroups(
    List<PhotoAsset> sortedPhotos,
    Set<int> splitBefore,
    Set<int> reviewBoundaries,
  ) {
    if (sortedPhotos.isEmpty) return const <ProductPhotoGroup>[];
    final ranges = <({int start, int end})>[];
    var start = 0;
    for (var index = 1; index < sortedPhotos.length; index++) {
      if (!splitBefore.contains(index)) continue;
      ranges.add((start: start, end: index));
      start = index;
    }
    ranges.add((start: start, end: sortedPhotos.length));

    return List<ProductPhotoGroup>.unmodifiable([
      for (var index = 0; index < ranges.length; index++)
        ProductPhotoGroup(
          groupId: 'local-group-${index + 1}',
          displayOrder: index + 1,
          photos: List<PhotoAsset>.unmodifiable(
            sortedPhotos.sublist(ranges[index].start, ranges[index].end),
          ),
          confidence:
              ranges[index].end - ranges[index].start == 1 ||
                  reviewBoundaries.contains(ranges[index].start) ||
                  reviewBoundaries.contains(ranges[index].end)
              ? PhotoGroupConfidence.reviewRequired
              : PhotoGroupConfidence.likely,
          separationReason: index == 0
              ? '파일명 촬영 순서와 전체 간격 패턴으로 시작'
              : reviewBoundaries.contains(ranges[index].start)
              ? '파일명·촬영 간격·상품당 사진 수를 종합했으며 경계 확인 필요'
              : '파일명·촬영 간격·상품당 사진 수를 종합한 로컬 경계',
          userModified: false,
        ),
    ]);
  }
}
