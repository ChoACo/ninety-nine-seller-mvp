import 'dart:io';
import 'dart:math';

import 'package:image_picker/image_picker.dart';
import 'package:path/path.dart' as p;

class AppOutputDirectory {
  static const environmentOverride = 'NINETY_NINE_OUTPUT_DIR';

  static Future<Directory> get({Directory? selectedDirectory}) async {
    late final Directory directory;
    final override = Platform.environment[environmentOverride];
    if (selectedDirectory != null) {
      directory = selectedDirectory;
    } else if (override != null && override.isNotEmpty) {
      directory = Directory(override);
    } else {
      throw StateError('사진 작업 폴더를 먼저 선택해 주세요.');
    }
    if (!await directory.exists()) {
      throw FileSystemException('선택한 사진 폴더를 찾을 수 없습니다.', directory.path);
    }
    return directory;
  }
}

class ImageChronology {
  static final _timestampPattern = RegExp(r'(\d{8})[_-](\d{6})');

  static List<XFile> sortXFiles(Iterable<XFile> images) {
    final sorted = images.toList();
    sorted.sort((a, b) => comparePaths(a.path, b.path));
    return sorted;
  }

  static List<String> sortPaths(Iterable<String> paths) {
    final sorted = paths.toList();
    sorted.sort(comparePaths);
    return sorted;
  }

  static int comparePaths(String a, String b) {
    final timeCompare = captureTime(a).compareTo(captureTime(b));
    if (timeCompare != 0) return timeCompare;
    return p.basename(a).compareTo(p.basename(b));
  }

  static DateTime captureTime(String path) {
    final matches = _timestampPattern.allMatches(
      p.basenameWithoutExtension(path),
    );
    for (final match in matches.toList().reversed) {
      final date = match.group(1)!;
      final time = match.group(2)!;
      try {
        return DateTime(
          int.parse(date.substring(0, 4)),
          int.parse(date.substring(4, 6)),
          int.parse(date.substring(6, 8)),
          int.parse(time.substring(0, 2)),
          int.parse(time.substring(2, 4)),
          int.parse(time.substring(4, 6)),
        );
      } on FormatException {
        continue;
      }
    }
    try {
      return File(path).lastModifiedSync();
    } on FileSystemException {
      return DateTime.fromMillisecondsSinceEpoch(0);
    }
  }
}

class BatchPhotoGrouper {
  static const minPhotos = 3;

  /// The AI recognition contract accepts at most eight source photos.
  /// Keeping grouping and transport limits identical prevents a valid-looking
  /// batch from failing only after the user starts analysis.
  static const maxPhotos = 8;
  static const maxProducts = 100;
  static const maxImages = maxPhotos * maxProducts;

  static bool canRemovePhoto(int photoCount) => photoCount > minPhotos;

  static PhotoGroupMoveValidation validatePhotoMove({
    required int sourceGroupIndex,
    required int targetGroupIndex,
    required int sourcePhotoCount,
    required int targetPhotoCount,
  }) {
    if (sourceGroupIndex == targetGroupIndex) {
      return PhotoGroupMoveValidation.sameGroup;
    }
    if (sourcePhotoCount <= minPhotos) {
      return PhotoGroupMoveValidation.sourceWouldBeTooSmall;
    }
    if (targetPhotoCount >= maxPhotos) {
      return PhotoGroupMoveValidation.targetWouldBeTooLarge;
    }
    return PhotoGroupMoveValidation.allowed;
  }

  static List<List<XFile>> infer(List<XFile> sortedImages) {
    if (sortedImages.isEmpty) return [];
    final images = sortedImages.take(maxImages).toList();
    final sizes = inferGroupSizes(
      images.map((image) => ImageChronology.captureTime(image.path)).toList(),
    );
    final groups = <List<XFile>>[];
    var offset = 0;
    for (final size in sizes) {
      groups.add(images.sublist(offset, offset + size));
      offset += size;
    }
    return groups;
  }

  static List<int> inferGroupSizes(List<DateTime> times) {
    final imageCount = times.length;
    if (imageCount < minPhotos) return [imageCount];
    final minGroups = (imageCount / maxPhotos).ceil();
    final maxGroups = min(maxProducts, imageCount ~/ minPhotos);
    if (minGroups > maxGroups) return [imageCount];

    final gaps = <double>[];
    for (var i = 0; i < imageCount - 1; i++) {
      gaps.add(
        max(
          0.001,
          times[i + 1].difference(times[i]).inMilliseconds.abs() / 1000,
        ),
      );
    }
    final sortedGaps = [...gaps]..sort();
    final medianGap = sortedGaps.isEmpty
        ? 1.0
        : max(0.001, sortedGaps[sortedGaps.length ~/ 2]);
    final boundaryRewards = gaps
        .map((gap) => max(0.0, log(max(1.0, gap / medianGap))).toDouble() * 3.0)
        .toList();

    var bestCost = double.infinity;
    var bestSizes = <int>[];
    for (var groupCount = minGroups; groupCount <= maxGroups; groupCount++) {
      final dp = List.generate(
        groupCount + 1,
        (_) => List<double>.filled(imageCount + 1, double.infinity),
      );
      final previous = List.generate(
        groupCount + 1,
        (_) => List<int>.filled(imageCount + 1, -1),
      );
      dp[0][0] = 0;

      for (var group = 1; group <= groupCount; group++) {
        for (
          var end = group * minPhotos;
          end <= min(imageCount, group * maxPhotos);
          end++
        ) {
          for (var length = minPhotos; length <= maxPhotos; length++) {
            final start = end - length;
            if (start < 0 || dp[group - 1][start].isInfinite) continue;
            final lengthCost = pow(length - 6.5, 2).toDouble() * 0.5;
            final boundaryReward = group == 1
                ? 0.0
                : boundaryRewards[start - 1];
            final cost = dp[group - 1][start] + lengthCost - boundaryReward;
            if (cost < dp[group][end]) {
              dp[group][end] = cost;
              previous[group][end] = start;
            }
          }
        }
      }

      final countPrior = pow(groupCount - imageCount / 6.5, 2) * 0.8;
      final totalCost = dp[groupCount][imageCount] + countPrior;
      if (!totalCost.isFinite || totalCost >= bestCost) continue;
      final sizes = <int>[];
      var end = imageCount;
      for (var group = groupCount; group >= 1; group--) {
        final start = previous[group][end];
        if (start < 0) {
          sizes.clear();
          break;
        }
        sizes.add(end - start);
        end = start;
      }
      if (sizes.isEmpty) continue;
      bestCost = totalCost;
      bestSizes = sizes.reversed.toList();
    }
    return bestSizes.isEmpty ? [imageCount] : bestSizes;
  }

  static bool isValid(List<List<XFile>> groups) {
    return groups.isNotEmpty &&
        groups.length <= maxProducts &&
        groups.every(
          (group) => group.length >= minPhotos && group.length <= maxPhotos,
        );
  }
}

enum PhotoGroupMoveValidation {
  allowed,
  sameGroup,
  sourceWouldBeTooSmall,
  targetWouldBeTooLarge,
}
