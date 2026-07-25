import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';

import '../models/recognition/photo_quality.dart';
import '../models/recognition/recognition_contracts.dart';

const gatewayMaximumImageBytes = 600 * 1024;
const gatewayMaximumPhotoCount = 8;

final class PreparedGatewayImage {
  const PreparedGatewayImage({
    required this.photoId,
    required this.sourcePath,
    required this.file,
    required this.width,
    required this.height,
    required this.contentSha256,
    required this.qualitySample,
  });

  final String photoId;
  final String sourcePath;
  final File file;
  final int width;
  final int height;
  final String contentSha256;
  final PhotoQualitySample qualitySample;
}

class GatewayImagePreparationException implements Exception {
  const GatewayImagePreparationException(this.message, {this.cause});

  final String message;
  final Object? cause;

  @override
  String toString() => message;
}

/// Creates privacy-safe image files for the direct OpenAI image-input path.
///
/// Every output is a newly encoded PNG, so EXIF, GPS and other source metadata
/// are not copied. The output is constrained to 600 KiB and the source file is
/// never modified.
class GatewayImagePreprocessor {
  GatewayImagePreprocessor({
    Future<Directory> Function()? temporaryDirectoryProvider,
    Uuid? uuid,
  }) : _temporaryDirectoryProvider =
           temporaryDirectoryProvider ?? getTemporaryDirectory,
       _uuid = uuid ?? const Uuid();

  final Future<Directory> Function() _temporaryDirectoryProvider;
  final Uuid _uuid;

  Future<List<PreparedGatewayImage>> prepare(
    List<File> sourceFiles, {
    List<PhotoRole>? knownRoles,
  }) async {
    if (sourceFiles.isEmpty || sourceFiles.length > gatewayMaximumPhotoCount) {
      throw ArgumentError.value(
        sourceFiles.length,
        'sourceFiles',
        'AI용 사진은 1~8장이어야 합니다.',
      );
    }
    if (knownRoles != null && knownRoles.length != sourceFiles.length) {
      throw ArgumentError('knownRoles 길이는 사진 수와 같아야 합니다.');
    }

    final prepared = <PreparedGatewayImage>[];
    try {
      for (var slot = 0; slot < sourceFiles.length; slot++) {
        prepared.add(
          await _prepareOne(
            sourceFiles[slot],
            slot: slot,
            role: knownRoles?[slot] ?? PhotoRole.unknown,
          ),
        );
      }
      return List<PreparedGatewayImage>.unmodifiable(prepared);
    } catch (_) {
      await deletePrepared(prepared);
      rethrow;
    }
  }

  Future<void> deletePrepared(Iterable<PreparedGatewayImage> images) async {
    for (final image in images) {
      try {
        if (await image.file.exists()) await image.file.delete();
      } on FileSystemException {
        // Best-effort cleanup. The app's normal temporary-file cleanup can
        // remove a locked file after a restart.
      }
    }
  }

  Future<PreparedGatewayImage> _prepareOne(
    File source, {
    required int slot,
    required PhotoRole role,
  }) async {
    if (!await source.exists()) {
      throw GatewayImagePreparationException(
        '사진 파일을 찾을 수 없습니다: ${p.basename(source.path)}',
      );
    }
    Uint8List bytes;
    try {
      bytes = await source.readAsBytes().timeout(const Duration(seconds: 30));
    } on Object catch (error) {
      throw GatewayImagePreparationException(
        '사진 파일을 읽지 못했습니다: ${p.basename(source.path)}',
        cause: error,
      );
    }
    if (bytes.isEmpty) {
      throw GatewayImagePreparationException(
        '내용이 없는 사진입니다: ${p.basename(source.path)}',
      );
    }

    ui.ImmutableBuffer? buffer;
    ui.ImageDescriptor? descriptor;
    try {
      buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
      descriptor = await ui.ImageDescriptor.encoded(buffer);
      final maximumDimension = _maximumDimensionForRole(role);
      final longestSide = max(descriptor.width, descriptor.height);
      final scale = min(1.0, maximumDimension / longestSide);
      var width = max(1, (descriptor.width * scale).round());
      var height = max(1, (descriptor.height * scale).round());

      while (true) {
        final encoded = await _encodePng(
          descriptor,
          width: width,
          height: height,
        );
        if (encoded.png.length <= gatewayMaximumImageBytes) {
          final directory = await _temporaryDirectoryProvider();
          await directory.create(recursive: true);
          final output = File(
            p.join(directory.path, 'nn-ai-${_uuid.v4()}-$slot.png'),
          );
          await output.writeAsBytes(encoded.png, flush: true);
          final digest = sha256.convert(encoded.png).toString();
          return PreparedGatewayImage(
            photoId: 'photo-$slot',
            sourcePath: source.path,
            file: output,
            width: width,
            height: height,
            contentSha256: digest,
            qualitySample: PhotoQualitySample.decoded(
              photoId: 'photo-$slot',
              role: role,
              contentFingerprint: digest,
              width: width,
              height: height,
              sharpness: encoded.sharpness,
              meanLuminance: encoded.meanLuminance,
              glareFraction: encoded.glareFraction,
            ),
          );
        }

        final reduction = min(
          0.88,
          sqrt(gatewayMaximumImageBytes / encoded.png.length) * 0.92,
        );
        final nextWidth = max(1, (width * reduction).floor());
        final nextHeight = max(1, (height * reduction).floor());
        if (nextWidth == width && nextHeight == height) {
          throw const GatewayImagePreparationException(
            'AI용 사진을 600KiB 이하로 준비하지 못했습니다.',
          );
        }
        width = nextWidth;
        height = nextHeight;
      }
    } on GatewayImagePreparationException {
      rethrow;
    } on Object catch (error) {
      throw GatewayImagePreparationException(
        '손상되었거나 지원하지 않는 사진입니다: ${p.basename(source.path)}',
        cause: error,
      );
    } finally {
      descriptor?.dispose();
      buffer?.dispose();
    }
  }
}

int _maximumDimensionForRole(PhotoRole role) {
  return const <PhotoRole>{
        PhotoRole.brandLabel,
        PhotoRole.careLabel,
        PhotoRole.sizeLabel,
        PhotoRole.modelNumber,
        PhotoRole.defect,
      }.contains(role)
      ? 1600
      : 1280;
}

final class _EncodedPng {
  const _EncodedPng({
    required this.png,
    required this.sharpness,
    required this.meanLuminance,
    required this.glareFraction,
  });

  final Uint8List png;
  final double sharpness;
  final double meanLuminance;
  final double glareFraction;
}

Future<_EncodedPng> _encodePng(
  ui.ImageDescriptor descriptor, {
  required int width,
  required int height,
}) async {
  final codec = await descriptor.instantiateCodec(
    targetWidth: width,
    targetHeight: height,
  );
  try {
    final frame = await codec.getNextFrame();
    try {
      final pngData = await frame.image.toByteData(
        format: ui.ImageByteFormat.png,
      );
      final rgbaData = await frame.image.toByteData(
        format: ui.ImageByteFormat.rawRgba,
      );
      if (pngData == null || rgbaData == null) {
        throw const GatewayImagePreparationException('사진 인코딩에 실패했습니다.');
      }
      final metrics = _measurePixels(
        rgbaData.buffer.asUint8List(
          rgbaData.offsetInBytes,
          rgbaData.lengthInBytes,
        ),
        width: width,
        height: height,
      );
      return _EncodedPng(
        png: pngData.buffer.asUint8List(
          pngData.offsetInBytes,
          pngData.lengthInBytes,
        ),
        sharpness: metrics.$1,
        meanLuminance: metrics.$2,
        glareFraction: metrics.$3,
      );
    } finally {
      frame.image.dispose();
    }
  } finally {
    codec.dispose();
  }
}

(double, double, double) _measurePixels(
  Uint8List rgba, {
  required int width,
  required int height,
}) {
  final pixelCount = width * height;
  final stride = max(1, sqrt(pixelCount / 20000).floor());
  var luminanceTotal = 0.0;
  var glareCount = 0;
  var sharpnessTotal = 0.0;
  var sharpnessPairs = 0;
  var sampled = 0;

  double luminanceAt(int x, int y) {
    final offset = (y * width + x) * 4;
    return (0.2126 * rgba[offset] +
            0.7152 * rgba[offset + 1] +
            0.0722 * rgba[offset + 2]) /
        255;
  }

  for (var y = 0; y < height; y += stride) {
    for (var x = 0; x < width; x += stride) {
      final luminance = luminanceAt(x, y);
      luminanceTotal += luminance;
      if (luminance >= 0.98) glareCount++;
      sampled++;
      if (x + stride < width) {
        sharpnessTotal += (luminance - luminanceAt(x + stride, y)).abs();
        sharpnessPairs++;
      }
      if (y + stride < height) {
        sharpnessTotal += (luminance - luminanceAt(x, y + stride)).abs();
        sharpnessPairs++;
      }
    }
  }

  final mean = sampled == 0 ? 0.0 : luminanceTotal / sampled;
  final glare = sampled == 0 ? 0.0 : glareCount / sampled;
  final edgeContrast = sharpnessPairs == 0
      ? 0.0
      : sharpnessTotal / sharpnessPairs;
  return ((edgeContrast * 4).clamp(0.0, 1.0), mean, glare);
}
