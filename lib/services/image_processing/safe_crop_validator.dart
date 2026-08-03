import 'dart:math' as math;

import 'package:image/image.dart' as img;

import 'subject_bounds_detector.dart';

final class ValidatedCropBounds {
  const ValidatedCropBounds({
    required this.left,
    required this.top,
    required this.width,
    required this.height,
    required this.foregroundFraction,
  });

  final int left;
  final int top;
  final int width;
  final int height;
  final double foregroundFraction;
}

final class SafeCropValidator {
  const SafeCropValidator({
    this.minimumForegroundFraction = 0.10,
    this.maximumForegroundFraction = 0.95,
    this.paddingFraction = 0.10,
  }) : assert(paddingFraction >= 0.08 && paddingFraction <= 0.12);

  final double minimumForegroundFraction;
  final double maximumForegroundFraction;
  final double paddingFraction;

  ValidatedCropBounds? validate(
    img.Image source,
    SubjectBoundsDetection? detection,
  ) {
    if (detection == null ||
        detection.foregroundFraction < minimumForegroundFraction ||
        detection.foregroundFraction > maximumForegroundFraction ||
        detection.touchesEdge) {
      return null;
    }
    final scaleX = source.width / detection.analysisImage.width;
    final scaleY = source.height / detection.analysisImage.height;
    final subjectLeft = (detection.left * scaleX).floor();
    final subjectTop = (detection.top * scaleY).floor();
    final subjectRight = math.min(
      source.width,
      ((detection.right + 1) * scaleX).ceil(),
    );
    final subjectBottom = math.min(
      source.height,
      ((detection.bottom + 1) * scaleY).ceil(),
    );
    final subjectWidth = subjectRight - subjectLeft;
    final subjectHeight = subjectBottom - subjectTop;
    if (subjectWidth <= 0 || subjectHeight <= 0) return null;
    final paddingX = math.max(2, (subjectWidth * paddingFraction).round());
    final paddingY = math.max(2, (subjectHeight * paddingFraction).round());
    final left = math.max(0, subjectLeft - paddingX);
    final top = math.max(0, subjectTop - paddingY);
    final right = math.min(source.width, subjectRight + paddingX);
    final bottom = math.min(source.height, subjectBottom + paddingY);
    final width = right - left;
    final height = bottom - top;
    if (width <= 0 ||
        height <= 0 ||
        (width >= source.width && height >= source.height)) {
      return null;
    }
    if (_hasCutEdgeRisk(source, left, top, right, bottom)) return null;
    return ValidatedCropBounds(
      left: left,
      top: top,
      width: width,
      height: height,
      foregroundFraction: detection.foregroundFraction,
    );
  }

  static bool _hasCutEdgeRisk(
    img.Image image,
    int left,
    int top,
    int right,
    int bottom,
  ) {
    var strongEdges = 0;
    var samples = 0;
    void compare(int x1, int y1, int x2, int y2) {
      if (x1 < 0 ||
          y1 < 0 ||
          x2 < 0 ||
          y2 < 0 ||
          x1 >= image.width ||
          x2 >= image.width ||
          y1 >= image.height ||
          y2 >= image.height) {
        return;
      }
      samples++;
      final first = image.getPixel(x1, y1);
      final second = image.getPixel(x2, y2);
      final delta =
          (first.r - second.r).abs() +
          (first.g - second.g).abs() +
          (first.b - second.b).abs();
      if (delta > 150) strongEdges++;
    }

    final step = math.max(1, math.min(right - left, bottom - top) ~/ 160);
    for (var x = left; x < right; x += step) {
      if (top > 0) compare(x, top, x, top - 1);
      if (bottom < image.height) compare(x, bottom - 1, x, bottom);
    }
    for (var y = top; y < bottom; y += step) {
      if (left > 0) compare(left, y, left - 1, y);
      if (right < image.width) compare(right - 1, y, right, y);
    }
    return samples > 0 && strongEdges > math.max(3, (samples * 0.03).ceil());
  }
}
