import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;

/// Strategy hook so callers can inject a pass-through or capturing compressor
/// (used by tests) without touching the network path.
abstract interface class ImageCompressor {
  /// Returns bytes that are never larger than [originalBytes]. When nothing
  /// can be saved the exact original instance is returned unchanged.
  Future<Uint8List> compress(Uint8List originalBytes);
}

/// Downsizes to a maximum dimension (aspect ratio preserved) and re-encodes as
/// JPEG at quality 70 before the bytes are base64-encoded and uploaded, cutting
/// the transfer cost of vision requests that carry large photos.
final class ImageCompressorService implements ImageCompressor {
  const ImageCompressorService({
    this.maxDimension = 1024,
    this.quality = 70,
  });

  static const int defaultMaxDimension = 1024;
  static const int defaultQuality = 70;

  final int maxDimension;
  final int quality;

  @override
  Future<Uint8List> compress(Uint8List originalBytes) async {
    try {
      final decoded = img.decodeImage(originalBytes);
      if (decoded == null) return originalBytes;
      var image = decoded;
      if (image.width > maxDimension || image.height > maxDimension) {
        final scale = maxDimension / math.max(image.width, image.height);
        image = img.copyResize(
          image,
          width: (image.width * scale).round(),
          height: (image.height * scale).round(),
        );
      }
      final compressed = Uint8List.fromList(img.encodeJpg(image, quality: quality));
      if (compressed.length >= originalBytes.length) return originalBytes;
      return compressed;
    } catch (_) {
      return originalBytes;
    }
  }
}
