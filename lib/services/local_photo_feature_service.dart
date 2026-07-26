import 'dart:io';
import 'dart:math' as math;

import 'package:image/image.dart' as img;

import '../models/photo_asset.dart';
import '../models/smart_grouping.dart';

abstract interface class PhotoFeatureExtractor {
  Future<LocalPhotoFeatures> extract(PhotoAsset photo, {required int index});
}

final class LocalPhotoFeatureService implements PhotoFeatureExtractor {
  const LocalPhotoFeatureService();

  @override
  Future<LocalPhotoFeatures> extract(
    PhotoAsset photo, {
    required int index,
  }) async {
    final decoded = img.decodeImage(await File(photo.path).readAsBytes());
    if (decoded == null) {
      throw const FormatException('지원되는 이미지로 해석할 수 없습니다.');
    }
    final analysis = img.copyResize(
      decoded,
      width: decoded.width >= decoded.height ? 96 : null,
      height: decoded.height > decoded.width ? 96 : null,
      interpolation: img.Interpolation.average,
    );
    final histogram = List<double>.filled(40, 0);
    final composition = List<double>.filled(9, 0);
    var brightnessTotal = 0.0;
    var saturationTotal = 0.0;
    var edgeTotal = 0.0;
    var pixels = 0;
    for (var y = 0; y < analysis.height; y++) {
      for (var x = 0; x < analysis.width; x++) {
        final pixel = analysis.getPixel(x, y);
        final r = pixel.r.toDouble() / 255;
        final g = pixel.g.toDouble() / 255;
        final b = pixel.b.toDouble() / 255;
        histogram[(r * 7).round().clamp(0, 7)]++;
        histogram[8 + (g * 7).round().clamp(0, 7)]++;
        histogram[16 + (b * 7).round().clamp(0, 7)]++;
        final maximum = math.max(r, math.max(g, b));
        final minimum = math.min(r, math.min(g, b));
        final brightness = (r + g + b) / 3;
        final saturation = maximum == 0 ? 0 : (maximum - minimum) / maximum;
        brightnessTotal += brightness;
        saturationTotal += saturation;
        histogram[24 + (brightness * 7).round().clamp(0, 7)]++;
        histogram[32 + (saturation * 7).round().clamp(0, 7)]++;
        final cellX = (x * 3 ~/ analysis.width).clamp(0, 2);
        final cellY = (y * 3 ~/ analysis.height).clamp(0, 2);
        composition[cellY * 3 + cellX] += brightness;
        if (x > 0) {
          final left = analysis.getPixel(x - 1, y);
          edgeTotal +=
              ((pixel.r - left.r).abs() +
                  (pixel.g - left.g).abs() +
                  (pixel.b - left.b).abs()) /
              (255 * 3);
        }
        pixels++;
      }
    }
    for (var i = 0; i < histogram.length; i++) {
      histogram[i] /= pixels;
    }
    final pixelsPerCell = math.max(1, pixels / 9);
    for (var i = 0; i < composition.length; i++) {
      composition[i] /= pixelsPerCell;
    }
    final brightness = brightnessTotal / pixels;
    final saturation = saturationTotal / pixels;
    final edgeDensity = edgeTotal / pixels;
    return LocalPhotoFeatures(
      histogram: List.unmodifiable(histogram),
      perceptualHash: _averageHash(analysis),
      brightness: brightness,
      saturation: saturation,
      composition: List.unmodifiable(composition),
      edgeDensity: edgeDensity,
      role: _classifyRole(
        brightness: brightness,
        saturation: saturation,
        edgeDensity: edgeDensity,
        composition: composition,
        index: index,
      ),
    );
  }

  static int _averageHash(img.Image source) {
    final tiny = img.copyResize(
      source,
      width: 8,
      height: 8,
      interpolation: img.Interpolation.average,
    );
    final values = <double>[];
    for (final pixel in tiny) {
      values.add((pixel.r + pixel.g + pixel.b) / 3);
    }
    final average = values.reduce((a, b) => a + b) / values.length;
    var hash = 0;
    for (var i = 0; i < values.length; i++) {
      if (values[i] >= average) hash |= 1 << i;
    }
    return hash;
  }

  static LocalPhotoRole _classifyRole({
    required double brightness,
    required double saturation,
    required double edgeDensity,
    required List<double> composition,
    required int index,
  }) {
    if (brightness > 0.68 && saturation < 0.18 && edgeDensity > 0.08) {
      return LocalPhotoRole.careLabel;
    }
    if (saturation < 0.22 && edgeDensity > 0.06) {
      return LocalPhotoRole.neckTag;
    }
    if (saturation > 0.65 && edgeDensity > 0.15) {
      return LocalPhotoRole.defect;
    }
    if (edgeDensity > 0.16) return LocalPhotoRole.detail;
    final center = composition[4];
    final border =
        (composition.reduce((a, b) => a + b) - center) /
        (composition.length - 1);
    if ((center - border).abs() > 0.04) {
      return index.isEven
          ? LocalPhotoRole.frontOverview
          : LocalPhotoRole.backOverview;
    }
    return LocalPhotoRole.unknown;
  }
}
