import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:image/image.dart' as img;

import 'image_processing_models.dart';
import 'safe_crop_validator.dart';
import 'subject_bounds_detector.dart';

/// Persistent worker entrypoint. It intentionally uses no `dart:ui` APIs so it
/// remains safe in a background isolate and in Windows AOT builds.
@pragma('vm:entry-point')
void imageWorkerMain(SendPort bootstrapPort) {
  final inbox = ReceivePort();
  bootstrapPort.send(inbox.sendPort);
  inbox.listen((message) async {
    if (message is! List || message.length != 2 || message[1] is! SendPort) {
      return;
    }
    final replyPort = message[1] as SendPort;
    try {
      final taskMessage = message[0];
      if (taskMessage is! Map) {
        throw const FormatException('invalid worker request');
      }
      final task = ImageProcessingTask.fromMessage(taskMessage);
      final result = await _prepare(task);
      replyPort.send(<String, Object?>{'ok': true, ...result});
    } on Object catch (error) {
      replyPort.send(<String, Object?>{
        'ok': false,
        'error': _safeErrorMessage(error),
      });
    }
  });
}

Future<Map<String, Object?>> _prepare(ImageProcessingTask task) async {
  if (task.purpose == ImageProcessingPurpose.contactSheet) {
    return _prepareContactSheet(task);
  }
  final sourceBytes = await File(task.filePath).readAsBytes();
  final decoded = img.decodeImage(sourceBytes);
  if (decoded == null) {
    throw const ImageProcessingException('지원하지 않거나 손상된 이미지입니다.');
  }

  // decodeImage exposes the EXIF orientation metadata. Bake it into the pixels
  // before measuring or resizing so all downstream dimensions are canonical.
  final oriented = img.bakeOrientation(decoded);
  final sourceWidth = oriented.width;
  final sourceHeight = oriented.height;
  final crop = _applyCropPolicy(oriented, task.policy.cropPolicy);
  final resized = _resize(crop.image, task.policy);
  final features = task.purpose == ImageProcessingPurpose.localFeature
      ? _extractFeatures(resized)
      : null;
  final encoded = Uint8List.fromList(
    img.encodeJpg(resized, quality: task.policy.jpegQuality),
  );
  final hash = sha256.convert(encoded).toString();

  return <String, Object?>{
    'jpegBytes': TransferableTypedData.fromList(<TypedData>[encoded]),
    'sourceWidth': sourceWidth,
    'sourceHeight': sourceHeight,
    'width': resized.width,
    'height': resized.height,
    'sha256Hash': hash,
    'crop': crop.toMessage(
      outputWidth: resized.width,
      outputHeight: resized.height,
    ),
    if (features != null) 'features': features,
  };
}

Future<Map<String, Object?>> _prepareContactSheet(
  ImageProcessingTask task,
) async {
  final paths = <String>[task.filePath, ...task.additionalFilePaths];
  final sources = <img.Image>[];
  for (final path in paths) {
    final decoded = img.decodeImage(await File(path).readAsBytes());
    if (decoded == null) {
      throw const ImageProcessingException('연락판 이미지를 해석하지 못했습니다.');
    }
    sources.add(img.bakeOrientation(decoded));
  }
  const tileWidth = 300;
  const tileHeight = 250;
  const labelHeight = 34;
  final columns = math.min(3, sources.length);
  final rows = (sources.length / columns).ceil();
  final sheet = img.Image(
    width: columns * tileWidth,
    height: rows * tileHeight,
    numChannels: 3,
  );
  img.fill(sheet, color: img.ColorRgb8(245, 245, 245));
  for (var index = 0; index < sources.length; index++) {
    final source = sources[index];
    final column = index % columns;
    final row = index ~/ columns;
    final originX = column * tileWidth;
    final originY = row * tileHeight;
    img.fillRect(
      sheet,
      x1: originX,
      y1: originY,
      x2: originX + tileWidth - 1,
      y2: originY + labelHeight - 1,
      color: img.ColorRgb8(30, 30, 30),
    );
    img.drawString(
      sheet,
      'photo-${index + 1}',
      font: img.arial24,
      x: originX + 8,
      y: originY + 5,
      color: img.ColorRgb8(255, 255, 255),
    );
    const maximumWidth = tileWidth - 12;
    const maximumHeight = tileHeight - labelHeight - 12;
    final scale = math.min(
      maximumWidth / source.width,
      maximumHeight / source.height,
    );
    final resized = img.copyResize(
      source,
      width: math.max(1, (source.width * scale).round()),
      height: math.max(1, (source.height * scale).round()),
      interpolation: img.Interpolation.average,
    );
    img.compositeImage(
      sheet,
      resized,
      dstX: originX + (tileWidth - resized.width) ~/ 2,
      dstY: originY + labelHeight + (maximumHeight - resized.height) ~/ 2 + 6,
    );
  }
  final encoded = Uint8List.fromList(
    img.encodeJpg(sheet, quality: task.policy.jpegQuality),
  );
  return <String, Object?>{
    'jpegBytes': TransferableTypedData.fromList(<TypedData>[encoded]),
    'sourceWidth': sheet.width,
    'sourceHeight': sheet.height,
    'width': sheet.width,
    'height': sheet.height,
    'sha256Hash': sha256.convert(encoded).toString(),
    'crop': _CropApplication.full(
      sheet,
    ).toMessage(outputWidth: sheet.width, outputHeight: sheet.height),
  };
}

Map<String, Object?> _extractFeatures(img.Image analysis) {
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
  return <String, Object?>{
    'histogram': histogram,
    'averageRed': averageRed,
    'averageGreen': averageGreen,
    'averageBlue': averageBlue,
    'brightness': brightness,
    'averageHash': _averageHash(analysis),
    'subjectArea': subjectPixels / pixelCount,
    'edgeDensity': edgeTotal / pixelCount,
  };
}

double _borderBrightness(img.Image image) {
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

int _averageHash(img.Image source) {
  final tiny = img.copyResize(
    source,
    width: 8,
    height: 8,
    interpolation: img.Interpolation.average,
  );
  final values = <double>[
    for (final pixel in tiny) (pixel.r + pixel.g + pixel.b) / 3,
  ];
  final average = values.reduce((left, right) => left + right) / values.length;
  var hash = 0;
  for (var index = 0; index < values.length; index++) {
    if (values[index] >= average) hash |= 1 << index;
  }
  return hash;
}

_CropApplication _applyCropPolicy(img.Image source, ImageCropPolicy policy) {
  if (policy == ImageCropPolicy.none) return _CropApplication.full(source);
  const detector = SubjectBoundsDetector();
  const validator = SafeCropValidator();
  final detection = detector.detect(source);
  final bounds = validator.validate(source, detection);
  if (bounds == null) {
    return _CropApplication.full(
      source,
      foregroundFraction: detection?.foregroundFraction,
    );
  }
  final cropped = img.copyCrop(
    source,
    x: bounds.left,
    y: bounds.top,
    width: bounds.width,
    height: bounds.height,
  );
  return _CropApplication(
    image: cropped,
    sourceWidth: source.width,
    sourceHeight: source.height,
    left: bounds.left,
    top: bounds.top,
    width: bounds.width,
    height: bounds.height,
    applied: true,
    foregroundFraction: bounds.foregroundFraction,
  );
}

img.Image _resize(img.Image source, ImageProcessingPolicy policy) {
  final longest = math.max(source.width, source.height);
  if (!policy.allowUpscale && longest <= policy.maximumDimension) return source;
  if (longest == policy.maximumDimension) return source;
  return img.copyResize(
    source,
    width: source.width >= source.height ? policy.maximumDimension : null,
    height: source.height > source.width ? policy.maximumDimension : null,
    interpolation: img.Interpolation.average,
  );
}

String _safeErrorMessage(Object error) => switch (error) {
  FileSystemException _ => '이미지 파일을 읽지 못했습니다.',
  ImageProcessingException value => value.message,
  FormatException _ => '이미지 처리 요청 형식이 올바르지 않습니다.',
  _ => '이미지를 처리하지 못했습니다.',
};

final class _CropApplication {
  const _CropApplication({
    required this.image,
    required this.sourceWidth,
    required this.sourceHeight,
    required this.left,
    required this.top,
    required this.width,
    required this.height,
    required this.applied,
    required this.foregroundFraction,
  });

  factory _CropApplication.full(
    img.Image source, {
    double? foregroundFraction,
  }) => _CropApplication(
    image: source,
    sourceWidth: source.width,
    sourceHeight: source.height,
    left: 0,
    top: 0,
    width: source.width,
    height: source.height,
    applied: false,
    foregroundFraction: foregroundFraction,
  );

  final img.Image image;
  final int sourceWidth;
  final int sourceHeight;
  final int left;
  final int top;
  final int width;
  final int height;
  final bool applied;
  final double? foregroundFraction;

  Map<String, Object?> toMessage({
    required int outputWidth,
    required int outputHeight,
  }) => <String, Object?>{
    'applied': applied,
    'left': left,
    'top': top,
    'width': width,
    'height': height,
    'foregroundFraction': foregroundFraction,
    'sourceEstimatedTileCount': _estimatedTileCount(sourceWidth, sourceHeight),
    'croppedEstimatedTileCount': _estimatedTileCount(width, height),
    'outputEstimatedTileCount': _estimatedTileCount(outputWidth, outputHeight),
  };

  static int _estimatedTileCount(int width, int height) =>
      (width / 768).ceil() * (height / 768).ceil();
}
