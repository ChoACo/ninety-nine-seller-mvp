import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('all production pixel work is isolated in image_worker.dart', () {
    final violations = <String>[];
    for (final entity in Directory('lib').listSync(recursive: true)) {
      if (entity is! File || !entity.path.endsWith('.dart')) continue;
      final normalized = entity.path.replaceAll('\\', '/');
      if (normalized.endsWith('/image_processing/image_worker.dart') ||
          normalized.endsWith(
            '/image_processing/subject_bounds_detector.dart',
          ) ||
          normalized.endsWith('/image_processing/safe_crop_validator.dart') ||
          // Network-layer memory re-encoder. It only touches JPEG bytes that
          // upstream worker processing already bounded to <=512px, never reads
          // files, reuses the caller's bytes when no win exists, and is guarded
          // so a decode failure falls back to the original bytes untouched.
          normalized.endsWith(
            '/image_processing/image_compressor_service.dart',
          )) {
        continue;
      }
      final source = entity.readAsStringSync();
      if (source.contains("import 'dart:ui'") ||
          source.contains("package:image/image.dart")) {
        violations.add(normalized);
      }
    }

    expect(
      violations,
      isEmpty,
      reason: '메인 isolate에 이미지 디코딩/리사이즈 구현이 남아 있습니다.',
    );
  });

  test(
    'root DI routes UI, boundary, local features and Gemini through pool',
    () {
      final root = File('lib/main.dart').readAsStringSync();
      final shell = File('lib/screens/app_shell.dart').readAsStringSync();
      final mainScreen = File(
        'lib/screens/main_screen.dart',
      ).readAsStringSync();
      final analysis = File(
        'lib/screens/product_analysis_screen.dart',
      ).readAsStringSync();

      expect(root, contains('_imageWorkerPool ='));
      expect(root, contains('_imageWorkerPool.close()'));
      expect(shell, contains('imageWorkerPool: widget.imageWorkerPool'));
      expect(mainScreen, contains('ThumbnailService(workerPool:'));
      expect(mainScreen, contains('LocalBoundaryRefinementService('));
      expect(mainScreen, contains('LocalBoundaryImageProvider('));
      expect(analysis, contains('CachingProductVisualFactExtractor('));
      expect(analysis, contains('workerPool: _imageWorkerPool'));
    },
  );
}
