import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:ninety_nine_seller_mvp/services/image_processing/image_processing_models.dart';
import 'package:ninety_nine_seller_mvp/services/image_processing/image_worker_pool.dart';
import 'package:ninety_nine_seller_mvp/services/image_processing/safe_crop_validator.dart';
import 'package:ninety_nine_seller_mvp/services/image_processing/subject_bounds_detector.dart';

void main() {
  test('detector finds a foreground garment on a flat edge background', () {
    final image = _garmentFixture();

    final detection = const SubjectBoundsDetector().detect(image);

    expect(detection, isNotNull);
    expect(detection!.foregroundFraction, closeTo(0.156, 0.025));
    expect(detection.touchesEdge, isFalse);
    expect(detection.left, greaterThan(170));
    expect(detection.right, lessThan(335));
    expect(detection.top, greaterThan(55));
    expect(detection.bottom, lessThan(280));
  });

  test('validator keeps ten percent context padding around the subject', () {
    final image = _garmentFixture();
    final detection = const SubjectBoundsDetector().detect(image);

    final crop = const SafeCropValidator().validate(image, detection);

    expect(crop, isNotNull);
    expect(crop!.left, inInclusiveRange(405, 440));
    expect(crop.top, inInclusiveRange(90, 125));
    expect(crop.width, inInclusiveRange(340, 390));
    expect(crop.height, inInclusiveRange(570, 630));
  });

  test('unsafe foreground fractions and edge labels cancel cropping', () {
    const detector = SubjectBoundsDetector();
    const validator = SafeCropValidator();

    final tiny = img.Image(width: 1000, height: 1000);
    img.fill(tiny, color: img.ColorRgb8(250, 250, 250));
    img.fillRect(
      tiny,
      x1: 425,
      y1: 425,
      x2: 574,
      y2: 574,
      color: img.ColorRgb8(20, 20, 20),
    );
    expect(validator.validate(tiny, detector.detect(tiny)), isNull);

    final huge = img.Image(width: 1000, height: 1000);
    img.fill(huge, color: img.ColorRgb8(250, 250, 250));
    img.fillRect(
      huge,
      x1: 5,
      y1: 5,
      x2: 994,
      y2: 994,
      color: img.ColorRgb8(20, 20, 20),
    );
    expect(validator.validate(huge, detector.detect(huge)), isNull);

    final labelAtEdge = _garmentFixture();
    img.fillRect(
      labelAtEdge,
      x1: 560,
      y1: 0,
      x2: 639,
      y2: 45,
      color: img.ColorRgb8(30, 30, 30),
    );
    expect(
      validator.validate(labelAtEdge, detector.detect(labelAtEdge)),
      isNull,
    );
  });

  test(
    'smart crop preserves foreground and reduces estimated 768 tiles',
    () async {
      final directory = await Directory.systemTemp.createTemp('smart-crop-');
      addTearDown(() => directory.delete(recursive: true));
      final file = File(
        '${directory.path}${Platform.pathSeparator}garment.png',
      );
      await file.writeAsBytes(img.encodePng(_garmentFixture()));
      final pool = ImageWorkerPool(
        workerCount: 1,
        maximumConcurrentDecodes: 1,
        maximumQueuedTasks: 1,
      );
      addTearDown(pool.close);

      final prepared = await pool.process(
        ImageProcessingTask(
          filePath: file.path,
          purpose: ImageProcessingPurpose.aiAnalysis,
        ),
      );
      final uncropped = await pool.process(
        ImageProcessingTask(
          filePath: file.path,
          purpose: ImageProcessingPurpose.aiAnalysis,
          policy: const ImageProcessingPolicy(
            maximumDimension: 1024,
            jpegQuality: 76,
            cropPolicy: ImageCropPolicy.none,
          ),
        ),
      );

      expect(prepared.crop.applied, isTrue);
      expect(prepared.crop.sourceEstimatedTileCount, 4);
      expect(prepared.crop.croppedEstimatedTileCount, 1);
      expect(prepared.crop.outputEstimatedTileCount, 1);
      expect(prepared.width, lessThanOrEqualTo(384));
      expect(prepared.height, lessThanOrEqualTo(384));
      expect(
        prepared.width * prepared.height,
        lessThan(uncropped.width * uncropped.height),
      );
      expect(prepared.jpegBytes.length, lessThan(uncropped.jpegBytes.length));
      final decoded = img.decodeJpg(prepared.jpegBytes)!;
      expect(_darkPixelCount(decoded), greaterThan(50000));
      expect(_darkEdgePixelCount(decoded), 0);
    },
  );
}

img.Image _garmentFixture() {
  final image = img.Image(width: 1200, height: 800);
  img.fill(image, color: img.ColorRgb8(248, 248, 248));
  img.fillRect(
    image,
    x1: 450,
    y1: 150,
    x2: 749,
    y2: 649,
    color: img.ColorRgb8(28, 34, 42),
  );
  return image;
}

int _darkPixelCount(img.Image image) => image
    .where((pixel) => pixel.r < 100 && pixel.g < 100 && pixel.b < 100)
    .length;

int _darkEdgePixelCount(img.Image image) {
  var count = 0;
  for (var x = 0; x < image.width; x++) {
    for (final y in <int>{0, image.height - 1}) {
      final pixel = image.getPixel(x, y);
      if (pixel.r < 100 && pixel.g < 100 && pixel.b < 100) count++;
    }
  }
  for (var y = 1; y < image.height - 1; y++) {
    for (final x in <int>{0, image.width - 1}) {
      final pixel = image.getPixel(x, y);
      if (pixel.r < 100 && pixel.g < 100 && pixel.b < 100) count++;
    }
  }
  return count;
}
