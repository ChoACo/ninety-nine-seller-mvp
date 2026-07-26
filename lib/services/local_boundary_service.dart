import 'dart:math' as math;

import 'package:path/path.dart' as p;

import '../config/smart_grouping_config.dart';
import '../models/photo_asset.dart';
import '../models/smart_grouping.dart';
import 'local_photo_feature_service.dart';
import 'photo_sort_service.dart';

abstract interface class BoundaryEvaluator {
  Future<List<PhotoBoundary>> evaluate(
    Iterable<PhotoAsset> photos, {
    Duration separationThreshold = const Duration(seconds: 90),
  });
}

final class LocalBoundaryService implements BoundaryEvaluator {
  const LocalBoundaryService({
    this.featureExtractor = const LocalPhotoFeatureService(),
    this.sortService = const PhotoSortService(),
  });

  final PhotoFeatureExtractor featureExtractor;
  final PhotoSortService sortService;

  @override
  Future<List<PhotoBoundary>> evaluate(
    Iterable<PhotoAsset> photos, {
    Duration separationThreshold = const Duration(seconds: 90),
  }) async {
    final sorted = sortService.sort(photos);
    if (sorted.length < 2) return const [];
    final features = <LocalPhotoFeatures>[
      for (var index = 0; index < sorted.length; index++)
        await featureExtractor.extract(sorted[index], index: index),
    ];
    final result = <PhotoBoundary>[];
    var currentGroupSize = 1;
    for (var index = 1; index < sorted.length; index++) {
      final previous = sorted[index - 1];
      final current = sorted[index];
      final left = features[index - 1];
      final right = features[index];
      final probability = _probability(
        previous,
        current,
        left,
        right,
        currentGroupSize: currentGroupSize,
        separationThreshold: separationThreshold,
      );
      final decision = probability <= SmartGroupingConfig.sameProductThreshold
          ? BoundaryDecision.same
          : probability >= SmartGroupingConfig.newProductThreshold
          ? BoundaryDecision.newProduct
          : BoundaryDecision.uncertain;
      result.add(
        PhotoBoundary(
          index: index - 1,
          previous: previous,
          current: current,
          newProductProbability: probability,
          decision: decision,
          source: BoundaryDecisionSource.local,
          reason: '로컬 특징 경계 확률 ${(probability * 100).round()}%',
          secondsGap: _secondsGap(previous, current),
          beforeRole: left.role,
          afterRole: right.role,
          previousOverview: _nearestPreviousOverview(
            sorted,
            features,
            index - 1,
          ),
          nextOverview: _nearestNextOverview(sorted, features, index + 1),
        ),
      );
      currentGroupSize = decision == BoundaryDecision.newProduct
          ? 1
          : currentGroupSize + 1;
    }
    return List.unmodifiable(result);
  }

  double _probability(
    PhotoAsset previous,
    PhotoAsset current,
    LocalPhotoFeatures left,
    LocalPhotoFeatures right, {
    required int currentGroupSize,
    required Duration separationThreshold,
  }) {
    final time = _timeDistance(
      previous,
      current,
      separationThreshold: separationThreshold,
    );
    final histogram = _histogramDistance(left.histogram, right.histogram);
    final perceptual = _hamming(left.perceptualHash, right.perceptualHash) / 64;
    final tone =
        ((left.brightness - right.brightness).abs() +
            (left.saturation - right.saturation).abs()) /
        2;
    final composition = _listDistance(left.composition, right.composition);
    final fileContinuity = _filenameDiscontinuity(previous, current);
    var probability =
        time * 0.25 +
        histogram * 0.28 +
        perceptual * 0.22 +
        tone * 0.10 +
        composition * 0.10 +
        fileContinuity * 0.05;
    if (_isSupportingRole(right.role)) probability *= 0.55;
    if (_isSupportingRole(left.role) && _isOverview(right.role)) {
      probability += 0.22;
    }
    if (_isOverview(left.role) && _isOverview(right.role)) {
      probability *= 0.75;
    }
    if (currentGroupSize > 12) {
      probability += math.min(0.04, (currentGroupSize - 12) * 0.005);
    }
    return probability.clamp(0.0, 1.0);
  }

  double _timeDistance(
    PhotoAsset left,
    PhotoAsset right, {
    required Duration separationThreshold,
  }) {
    final scaleSeconds = math.max(
      60.0,
      separationThreshold.inMilliseconds / 1000 * 2.5,
    );
    final distances = <double>[];
    final leftCapture = sortService.validCaptureTime(left);
    final rightCapture = sortService.validCaptureTime(right);
    if (leftCapture != null && rightCapture != null) {
      distances.add(
        (rightCapture.difference(leftCapture).abs().inSeconds / scaleSeconds)
            .clamp(0.0, 1.0),
      );
    }
    if (left.modifiedAt != null && right.modifiedAt != null) {
      distances.add(
        (right.modifiedAt!.difference(left.modifiedAt!).abs().inSeconds /
                scaleSeconds)
            .clamp(0.0, 1.0),
      );
    }
    return distances.isEmpty
        ? 0.5
        : distances.reduce((left, right) => left + right) / distances.length;
  }

  int? _secondsGap(PhotoAsset left, PhotoAsset right) {
    final leftTime = sortService.validCaptureTime(left) ?? left.modifiedAt;
    final rightTime = sortService.validCaptureTime(right) ?? right.modifiedAt;
    return leftTime == null || rightTime == null
        ? null
        : rightTime.difference(leftTime).abs().inSeconds;
  }

  static PhotoAsset? _nearestPreviousOverview(
    List<PhotoAsset> photos,
    List<LocalPhotoFeatures> features,
    int start,
  ) {
    for (var index = start; index >= 0; index--) {
      if (_isOverview(features[index].role)) return photos[index];
    }
    return null;
  }

  static PhotoAsset? _nearestNextOverview(
    List<PhotoAsset> photos,
    List<LocalPhotoFeatures> features,
    int start,
  ) {
    for (var index = start; index < photos.length; index++) {
      if (_isOverview(features[index].role)) return photos[index];
    }
    return null;
  }

  static double _filenameDiscontinuity(PhotoAsset left, PhotoAsset right) {
    final leftStem = p.basenameWithoutExtension(left.fileName);
    final rightStem = p.basenameWithoutExtension(right.fileName);
    final leftMatch = RegExp(r'(\d+)$').firstMatch(leftStem);
    final rightMatch = RegExp(r'(\d+)$').firstMatch(rightStem);
    if (leftMatch == null || rightMatch == null) return 0.5;
    final leftValue = int.tryParse(leftMatch.group(1)!);
    final rightValue = int.tryParse(rightMatch.group(1)!);
    if (leftValue == null || rightValue == null) return 0.5;
    return (rightValue - leftValue).abs() <= 1 ? 0 : 1;
  }

  static double _listDistance(List<double> left, List<double> right) {
    final length = math.min(left.length, right.length);
    if (length == 0) return 1;
    var total = 0.0;
    for (var index = 0; index < length; index++) {
      total += (left[index] - right[index]).abs();
    }
    return (total / length).clamp(0.0, 1.0);
  }

  static double _histogramDistance(List<double> left, List<double> right) {
    final length = math.min(left.length, right.length);
    if (length == 0) return 1;
    var total = 0.0;
    for (var index = 0; index < length; index++) {
      total += (left[index] - right[index]).abs();
    }
    final distributionCount = math.max(1, length ~/ 8);
    return (total / (distributionCount * 2)).clamp(0.0, 1.0);
  }

  static int _hamming(int left, int right) {
    var value = left ^ right;
    var count = 0;
    while (value != 0) {
      value &= value - 1;
      count++;
    }
    return count;
  }

  static bool _isOverview(LocalPhotoRole role) =>
      role == LocalPhotoRole.frontOverview ||
      role == LocalPhotoRole.backOverview;

  static bool _isSupportingRole(LocalPhotoRole role) =>
      role == LocalPhotoRole.detail ||
      role == LocalPhotoRole.neckTag ||
      role == LocalPhotoRole.careLabel ||
      role == LocalPhotoRole.defect;
}
