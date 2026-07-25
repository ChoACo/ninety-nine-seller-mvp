import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

typedef ThumbnailCacheDirectoryProvider = Future<Directory> Function();

/// Creates and reuses lightweight image files intended only for UI previews.
///
/// The original file is never changed. A cache key includes the canonical
/// source path, its size and modification time, and the requested dimension,
/// so replacing an image at the same path automatically creates a fresh
/// thumbnail.
class ThumbnailService {
  ThumbnailService({
    ThumbnailCacheDirectoryProvider? cacheDirectoryProvider,
    this.defaultMaxDimension = 256,
  }) : _cacheDirectoryProvider =
           cacheDirectoryProvider ?? _defaultCacheDirectory;

  static final ThumbnailService instance = ThumbnailService();

  static const int minMaxDimension = 140;
  static const int maxMaxDimension = 320;
  static const int _cacheFormatVersion = 1;
  static const int _minimumValidCacheBytes = 8;

  // Static so separate widget/service instances also share active work.
  static final Map<String, Future<String>> _inFlight =
      <String, Future<String>>{};
  static int _temporaryFileSequence = 0;

  final ThumbnailCacheDirectoryProvider _cacheDirectoryProvider;
  final int defaultMaxDimension;

  /// Returns a cached PNG thumbnail path, creating it when necessary.
  ///
  /// [maxDimension] is clamped to 140-320 pixels. If the source is missing,
  /// unreadable, or unsupported, the original path is returned so preview UI
  /// can apply its normal error/fallback handling without crashing.
  Future<String> getThumbnailPath(
    String originalPath, {
    int? maxDimension,
  }) async {
    if (originalPath.trim().isEmpty) return originalPath;

    try {
      final source = File(originalPath);
      final stat = await source.stat();
      if (stat.type != FileSystemEntityType.file || stat.size <= 0) {
        return originalPath;
      }

      final targetDimension = _normalizeDimension(
        maxDimension ?? defaultMaxDimension,
      );
      final cacheDirectory = await _cacheDirectoryProvider();
      await cacheDirectory.create(recursive: true);

      final cacheKey = _cacheKey(
        source,
        stat,
        targetDimension: targetDimension,
      );
      final thumbnail = File(
        p.join(
          cacheDirectory.path,
          '${_safeFileStem(source.path)}_$cacheKey.png',
        ),
      );

      if (await _isUsableCacheFile(thumbnail)) return thumbnail.path;

      final requestKey = p.normalize(thumbnail.absolute.path);
      final activeRequest = _inFlight[requestKey];
      if (activeRequest != null) return activeRequest;

      final generation = _generateThumbnail(
        source: source,
        destination: thumbnail,
        maxDimension: targetDimension,
      );
      _inFlight[requestKey] = generation;
      try {
        return await generation;
      } finally {
        if (identical(_inFlight[requestKey], generation)) {
          _inFlight.remove(requestKey);
        }
      }
    } catch (error, stackTrace) {
      debugPrint('Thumbnail 생성 실패 ($originalPath): $error');
      debugPrintStack(stackTrace: stackTrace);
      return originalPath;
    }
  }

  Future<String> _generateThumbnail({
    required File source,
    required File destination,
    required int maxDimension,
  }) async {
    File? temporaryFile;
    ui.ImmutableBuffer? buffer;
    ui.ImageDescriptor? descriptor;

    try {
      // Another process may have filled the cache between the initial check
      // and this request acquiring its in-process generation slot.
      if (await _isUsableCacheFile(destination)) return destination.path;

      final sourceBytes = await source.readAsBytes();
      if (sourceBytes.isEmpty) return source.path;

      buffer = await ui.ImmutableBuffer.fromUint8List(sourceBytes);
      descriptor = await ui.ImageDescriptor.encoded(buffer);

      final longestSide = max(descriptor.width, descriptor.height);
      if (longestSide <= 0) return source.path;

      final scale = min(1.0, maxDimension / longestSide);
      final targetWidth = max(1, (descriptor.width * scale).round());
      final targetHeight = max(1, (descriptor.height * scale).round());
      final thumbnailBytes = await _encodePng(
        descriptor,
        targetWidth: targetWidth,
        targetHeight: targetHeight,
      );

      temporaryFile = File(
        '${destination.path}.$pid.${_temporaryFileSequence++}.tmp',
      );
      await temporaryFile.writeAsBytes(thumbnailBytes, flush: true);

      if (await _isUsableCacheFile(destination)) {
        await temporaryFile.delete();
        return destination.path;
      }

      if (await destination.exists()) await destination.delete();
      try {
        await temporaryFile.rename(destination.path);
      } on FileSystemException {
        // A second process can win the final rename. Its complete cache file is
        // equally valid; otherwise the original error should be surfaced to the
        // outer failure-safe handler.
        if (!await _isUsableCacheFile(destination)) rethrow;
        if (await temporaryFile.exists()) await temporaryFile.delete();
      }
      return destination.path;
    } catch (error, stackTrace) {
      debugPrint('Thumbnail 변환 실패 (${source.path}): $error');
      debugPrintStack(stackTrace: stackTrace);
      return source.path;
    } finally {
      descriptor?.dispose();
      buffer?.dispose();
      if (temporaryFile != null) {
        try {
          if (await temporaryFile.exists()) await temporaryFile.delete();
        } catch (_) {
          // A stale temporary file is harmless and can be reclaimed with the
          // operating system's temporary directory.
        }
      }
    }
  }

  Future<List<int>> _encodePng(
    ui.ImageDescriptor descriptor, {
    required int targetWidth,
    required int targetHeight,
  }) async {
    final codec = await descriptor.instantiateCodec(
      targetWidth: targetWidth,
      targetHeight: targetHeight,
    );
    try {
      final frame = await codec.getNextFrame();
      try {
        final data = await frame.image.toByteData(
          format: ui.ImageByteFormat.png,
        );
        if (data == null) throw StateError('Thumbnail PNG 인코딩에 실패했습니다.');
        return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
      } finally {
        frame.image.dispose();
      }
    } finally {
      codec.dispose();
    }
  }

  int _normalizeDimension(int value) {
    return value.clamp(minMaxDimension, maxMaxDimension);
  }

  String _cacheKey(File source, FileStat stat, {required int targetDimension}) {
    var canonicalPath = p.normalize(source.absolute.path);
    if (Platform.isWindows) canonicalPath = canonicalPath.toLowerCase();
    final signature = <Object>[
      _cacheFormatVersion,
      canonicalPath,
      stat.size,
      stat.modified.microsecondsSinceEpoch,
      targetDimension,
    ].join('|');
    return _fnv1a64(signature);
  }

  String _safeFileStem(String sourcePath) {
    final raw = p.basenameWithoutExtension(sourcePath);
    final sanitized = raw.replaceAll(RegExp(r'[^A-Za-z0-9._-]+'), '_');
    final nonEmpty = sanitized.isEmpty ? 'image' : sanitized;
    return nonEmpty.length <= 48 ? nonEmpty : nonEmpty.substring(0, 48);
  }

  String _fnv1a64(String value) {
    const offsetBasis = 0xcbf29ce484222325;
    const prime = 0x100000001b3;
    const mask = 0xffffffffffffffff;
    var hash = offsetBasis;
    for (final byte in utf8.encode(value)) {
      hash ^= byte;
      hash = (hash * prime) & mask;
    }
    return hash.toRadixString(16).padLeft(16, '0');
  }

  Future<bool> _isUsableCacheFile(File file) async {
    try {
      return await file.exists() &&
          await file.length() >= _minimumValidCacheBytes;
    } catch (_) {
      return false;
    }
  }

  static Future<Directory> _defaultCacheDirectory() async {
    final temporaryDirectory = await getTemporaryDirectory();
    return Directory(
      p.join(temporaryDirectory.path, 'ninety_nine_seller_mvp', 'thumbnails'),
    );
  }
}
