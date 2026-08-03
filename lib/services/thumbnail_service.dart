import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import '../models/photo_asset.dart';
import 'image_processing/image_processing_models.dart';
import 'image_processing/image_worker_pool.dart';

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

abstract interface class ThumbnailByteCache {
  Future<Uint8List?> read(String key);
  Future<void> write(String key, Uint8List bytes);
}

final class FileThumbnailByteCache implements ThumbnailByteCache {
  FileThumbnailByteCache({String? cacheDirectory})
    : cacheDirectory = cacheDirectory ?? defaultCacheDirectory();

  static const String policyVersion = 'ui-thumbnail-v2';
  final String cacheDirectory;
  int _sequence = 0;

  static String defaultCacheDirectory() {
    final local = Platform.environment['LOCALAPPDATA']?.trim();
    final root = local == null || local.isEmpty
        ? Directory.systemTemp.path
        : local;
    return p.join(root, 'NinetyNineSeller', 'data', 'thumbnail-cache-v2');
  }

  @override
  Future<Uint8List?> read(String key) async {
    try {
      final file = File(p.join(cacheDirectory, '$key.jpg'));
      if (!await file.exists()) return null;
      final bytes = await file.readAsBytes();
      if (!_isJpeg(bytes)) {
        await file.delete().catchError((_) => file);
        return null;
      }
      return bytes;
    } on Object {
      return null;
    }
  }

  @override
  Future<void> write(String key, Uint8List bytes) async {
    if (!_isJpeg(bytes)) return;
    try {
      final directory = Directory(cacheDirectory);
      await directory.create(recursive: true);
      final target = File(p.join(directory.path, '$key.jpg'));
      if (await target.exists()) return;
      final temporary = File(
        '${target.path}.$pid.${DateTime.now().microsecondsSinceEpoch}.${_sequence++}.tmp',
      );
      await temporary.writeAsBytes(bytes, flush: true);
      try {
        await temporary.rename(target.path);
      } on FileSystemException {
        if (await target.exists()) {
          await temporary.delete().catchError((_) => temporary);
        } else {
          rethrow;
        }
      }
    } on Object {
      // Thumbnail persistence is optional and never blocks photo display.
    }
  }

  static bool _isJpeg(List<int> bytes) =>
      bytes.length >= 4 &&
      bytes[0] == 0xff &&
      bytes[1] == 0xd8 &&
      bytes[bytes.length - 2] == 0xff &&
      bytes[bytes.length - 1] == 0xd9;
}

final class ThumbnailService implements PhotoThumbnailProvider {
  ThumbnailService({
    ImageWorkerPool? workerPool,
    ThumbnailByteCache? persistentCache,
    this.targetWidth = 180,
  }) : workerPool = workerPool ?? ImageWorkerPool(),
       persistentCache = persistentCache ?? FileThumbnailByteCache(),
       _ownsWorkerPool = workerPool == null;

  final ImageWorkerPool workerPool;
  final int targetWidth;
  final ThumbnailByteCache persistentCache;
  final bool _ownsWorkerPool;
  final Map<String, Future<Uint8List>> _memoryCache =
      <String, Future<Uint8List>>{};

  @override
  Future<Uint8List> loadThumbnail(PhotoAsset photo) {
    final key = _cacheKey(photo);
    return _memoryCache.putIfAbsent(key, () => _prepare(photo, key));
  }

  Future<Uint8List> _prepare(PhotoAsset photo, String key) async {
    try {
      final cached = await persistentCache.read(key);
      if (cached != null) return cached;
      final prepared = await workerPool.process(
        ImageProcessingTask(
          filePath: photo.path,
          purpose: ImageProcessingPurpose.uiThumbnail,
          policy: ImageProcessingPolicy(
            maximumDimension: targetWidth,
            jpegQuality: 75,
            allowUpscale: true,
          ),
        ),
      );
      unawaited(persistentCache.write(key, prepared.jpegBytes));
      return prepared.jpegBytes;
    } on Object {
      throw ThumbnailException('${photo.fileName} 썸네일을 만들지 못했습니다.');
    }
  }

  String _cacheKey(PhotoAsset photo) => sha256
      .convert(
        utf8.encode(
          '${FileThumbnailByteCache.policyVersion}|${photo.stableId}|$targetWidth',
        ),
      )
      .toString();

  @override
  void clear() => _memoryCache.clear();

  Future<void> close() async {
    clear();
    if (_ownsWorkerPool) await workerPool.close();
  }
}
