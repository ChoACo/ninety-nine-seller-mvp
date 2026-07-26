import 'dart:io';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:image/image.dart' as img;

import '../config/smart_grouping_config.dart';
import '../models/photo_asset.dart';
import '../models/smart_grouping.dart';

abstract interface class SmartImagePreprocessor {
  Future<PreparedSmartImage> prepare(PhotoAsset photo, {required String id});
}

final class GroupingImagePreprocessor implements SmartImagePreprocessor {
  const GroupingImagePreprocessor();

  @override
  Future<PreparedSmartImage> prepare(
    PhotoAsset photo, {
    required String id,
  }) async {
    final sourceBytes = await File(photo.path).readAsBytes();
    final decoded = img.decodeImage(sourceBytes);
    if (decoded == null) {
      throw const FormatException('API 검토용 이미지를 준비할 수 없습니다.');
    }
    final resized = img.copyResize(
      decoded,
      width: decoded.width >= decoded.height
          ? SmartGroupingConfig.imageLongestSide
          : null,
      height: decoded.height > decoded.width
          ? SmartGroupingConfig.imageLongestSide
          : null,
      interpolation: img.Interpolation.average,
    );
    // Copy pixels into a new image so EXIF, GPS, filename, and other metadata
    // from the source cannot be serialized into the request.
    final sanitized = img.Image(
      width: resized.width,
      height: resized.height,
      numChannels: 3,
    );
    img.compositeImage(sanitized, resized);
    final bytes = Uint8List.fromList(
      img.encodeJpg(sanitized, quality: SmartGroupingConfig.jpegQuality),
    );
    final digest = await Sha256().hash(sourceBytes);
    return PreparedSmartImage(
      id: id,
      hash: digest.bytes
          .map((value) => value.toRadixString(16).padLeft(2, '0'))
          .join(),
      jpegBytes: bytes,
    );
  }
}
