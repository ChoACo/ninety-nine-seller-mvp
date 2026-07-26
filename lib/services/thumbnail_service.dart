import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import '../models/photo_asset.dart';

class ThumbnailException implements Exception {
  const ThumbnailException(this.message);

  final String message;

  @override
  String toString() => message;
}

abstract interface class PhotoThumbnailProvider {
  Future<Uint8List> loadThumbnail(PhotoAsset photo);

  void clear();
}

final class ThumbnailService implements PhotoThumbnailProvider {
  ThumbnailService({this.targetWidth = 180});

  final int targetWidth;
  final Map<String, Future<Uint8List>> _memoryCache =
      <String, Future<Uint8List>>{};

  @override
  Future<Uint8List> loadThumbnail(PhotoAsset photo) {
    return _memoryCache.putIfAbsent(photo.path, () => _decode(photo));
  }

  Future<Uint8List> _decode(PhotoAsset photo) async {
    ui.Codec? codec;
    ui.Image? image;
    try {
      final sourceBytes = await File(photo.path).readAsBytes();
      codec = await ui.instantiateImageCodec(
        sourceBytes,
        targetWidth: targetWidth,
      );
      final frame = await codec.getNextFrame();
      image = frame.image;
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      if (data == null) {
        throw const ThumbnailException('썸네일을 PNG로 변환하지 못했습니다.');
      }
      return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
    } on ThumbnailException {
      rethrow;
    } on Object {
      throw ThumbnailException('${photo.fileName} 썸네일을 만들지 못했습니다.');
    } finally {
      image?.dispose();
      codec?.dispose();
    }
  }

  @override
  void clear() => _memoryCache.clear();
}
