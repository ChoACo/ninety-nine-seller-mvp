import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;

final class SubjectBoundsDetection {
  const SubjectBoundsDetection({
    required this.analysisImage,
    required this.left,
    required this.top,
    required this.right,
    required this.bottom,
    required this.foregroundFraction,
    required this.touchesEdge,
    required this.backgroundRed,
    required this.backgroundGreen,
    required this.backgroundBlue,
  });

  final img.Image analysisImage;
  final int left;
  final int top;
  final int right;
  final int bottom;
  final double foregroundFraction;
  final bool touchesEdge;
  final int backgroundRed;
  final int backgroundGreen;
  final int backgroundBlue;

  int get width => right - left + 1;
  int get height => bottom - top + 1;
}

/// Estimates the dominant edge color, then flood-fills only background pixels
/// connected to the image border. Enclosed foreground colors are never removed.
final class SubjectBoundsDetector {
  const SubjectBoundsDetector({
    this.maximumAnalysisDimension = 512,
    this.backgroundDistance = 46,
    this.relaxedBackgroundDistance = 70,
    this.localContinuityDistance = 22,
  });

  final int maximumAnalysisDimension;
  final int backgroundDistance;
  final int relaxedBackgroundDistance;
  final int localContinuityDistance;

  SubjectBoundsDetection? detect(img.Image source) {
    if (source.width < 3 || source.height < 3) return null;
    final longest = math.max(source.width, source.height);
    final analysis = longest <= maximumAnalysisDimension
        ? source
        : img.copyResize(
            source,
            width: source.width >= source.height
                ? maximumAnalysisDimension
                : null,
            height: source.height > source.width
                ? maximumAnalysisDimension
                : null,
            interpolation: img.Interpolation.average,
          );
    final background = _estimateBackground(analysis);
    final width = analysis.width;
    final height = analysis.height;
    final total = width * height;
    final visited = Uint8List(total);
    final queue = Uint32List(total);
    var head = 0;
    var tail = 0;

    void seed(int x, int y) {
      final index = y * width + x;
      if (visited[index] != 0) return;
      final pixel = analysis.getPixel(x, y);
      if (_distance(pixel, background.$1, background.$2, background.$3) >
          backgroundDistance) {
        return;
      }
      visited[index] = 1;
      queue[tail++] = index;
    }

    for (var x = 0; x < width; x++) {
      seed(x, 0);
      seed(x, height - 1);
    }
    for (var y = 1; y < height - 1; y++) {
      seed(0, y);
      seed(width - 1, y);
    }

    void visitNeighbor(int fromIndex, int candidate) {
      if (visited[candidate] != 0) return;
      final x = candidate % width;
      final y = candidate ~/ width;
      final pixel = analysis.getPixel(x, y);
      final backgroundDelta = _distance(
        pixel,
        background.$1,
        background.$2,
        background.$3,
      );
      if (backgroundDelta > relaxedBackgroundDistance) return;
      final fromX = fromIndex % width;
      final fromY = fromIndex ~/ width;
      final previous = analysis.getPixel(fromX, fromY);
      if (backgroundDelta > backgroundDistance &&
          _pixelDistance(pixel, previous) > localContinuityDistance) {
        return;
      }
      visited[candidate] = 1;
      queue[tail++] = candidate;
    }

    while (head < tail) {
      final index = queue[head++];
      final x = index % width;
      final y = index ~/ width;
      if (x > 0) visitNeighbor(index, index - 1);
      if (x + 1 < width) visitNeighbor(index, index + 1);
      if (y > 0) visitNeighbor(index, index - width);
      if (y + 1 < height) visitNeighbor(index, index + width);
    }

    var left = width;
    var top = height;
    var right = -1;
    var bottom = -1;
    var foreground = 0;
    var touchesEdge = false;
    for (var index = 0; index < total; index++) {
      if (visited[index] != 0) continue;
      foreground++;
      final x = index % width;
      final y = index ~/ width;
      if (x < left) left = x;
      if (x > right) right = x;
      if (y < top) top = y;
      if (y > bottom) bottom = y;
      if (x <= 1 || y <= 1 || x >= width - 2 || y >= height - 2) {
        touchesEdge = true;
      }
    }
    if (foreground == 0 || right < left || bottom < top) return null;
    return SubjectBoundsDetection(
      analysisImage: analysis,
      left: left,
      top: top,
      right: right,
      bottom: bottom,
      foregroundFraction: foreground / total,
      touchesEdge: touchesEdge,
      backgroundRed: background.$1,
      backgroundGreen: background.$2,
      backgroundBlue: background.$3,
    );
  }

  static (int, int, int) _estimateBackground(img.Image image) {
    final samples = <(int, int, int)>[];
    final step = math.max(1, math.min(image.width, image.height) ~/ 96);
    for (var x = 0; x < image.width; x += step) {
      samples.add(_rgb(image.getPixel(x, 0)));
      samples.add(_rgb(image.getPixel(x, image.height - 1)));
    }
    for (var y = step; y < image.height - 1; y += step) {
      samples.add(_rgb(image.getPixel(0, y)));
      samples.add(_rgb(image.getPixel(image.width - 1, y)));
    }
    final counts = <int, int>{};
    for (final sample in samples) {
      final bucket =
          ((sample.$1 >> 4) << 8) | ((sample.$2 >> 4) << 4) | (sample.$3 >> 4);
      counts[bucket] = (counts[bucket] ?? 0) + 1;
    }
    final dominant = counts.entries
        .reduce((left, right) => left.value >= right.value ? left : right)
        .key;
    var red = 0;
    var green = 0;
    var blue = 0;
    var count = 0;
    for (final sample in samples) {
      final bucket =
          ((sample.$1 >> 4) << 8) | ((sample.$2 >> 4) << 4) | (sample.$3 >> 4);
      if (bucket != dominant) continue;
      red += sample.$1;
      green += sample.$2;
      blue += sample.$3;
      count++;
    }
    return (red ~/ count, green ~/ count, blue ~/ count);
  }

  static (int, int, int) _rgb(img.Pixel pixel) =>
      (pixel.r.toInt(), pixel.g.toInt(), pixel.b.toInt());

  static double _distance(img.Pixel pixel, int red, int green, int blue) {
    final redDelta = pixel.r.toDouble() - red;
    final greenDelta = pixel.g.toDouble() - green;
    final blueDelta = pixel.b.toDouble() - blue;
    return math.sqrt(
      redDelta * redDelta + greenDelta * greenDelta + blueDelta * blueDelta,
    );
  }

  static double _pixelDistance(img.Pixel left, img.Pixel right) =>
      _distance(left, right.r.toInt(), right.g.toInt(), right.b.toInt());
}
