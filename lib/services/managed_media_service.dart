import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

class ManagedMediaException implements Exception {
  const ManagedMediaException(this.message, [this.cause]);

  final String message;
  final Object? cause;

  @override
  String toString() => message;
}

class ManagedMediaCopy {
  const ManagedMediaCopy({
    required this.path,
    required this.originalPath,
    required this.sha256Hex,
    required this.fileSize,
    required this.reusedExistingFile,
  });

  final String path;
  final String originalPath;
  final String sha256Hex;
  final int fileSize;
  final bool reusedExistingFile;
}

/// Copies original photos into the application-owned media directory.
///
/// The destination is written through a temporary file and verified before it
/// is atomically renamed. The source is never modified or deleted.
class ManagedMediaService {
  const ManagedMediaService({this.rootDirectoryOverride});

  final Directory? rootDirectoryOverride;

  Future<Directory> mediaRoot() async {
    final override = rootDirectoryOverride;
    if (override != null) return override;

    if (Platform.isWindows) {
      final localAppData = Platform.environment['LOCALAPPDATA']?.trim();
      if (localAppData != null && localAppData.isNotEmpty) {
        return Directory(
          p.join(localAppData, 'NinetyNineSeller', 'data', 'media'),
        );
      }
    }
    final applicationSupport = await getApplicationSupportDirectory();
    return Directory(
      p.join(applicationSupport.path, 'NinetyNineSeller', 'data', 'media'),
    );
  }

  Future<ManagedMediaCopy> importOriginal({
    required File source,
    required String batchId,
    required String workItemId,
    required String photoId,
  }) async {
    final safeBatchId = _safeId(batchId, 'batchId');
    final safeWorkItemId = _safeId(workItemId, 'workItemId');
    final safePhotoId = _safeId(photoId, 'photoId');

    try {
      if (!await source.exists()) {
        throw ManagedMediaException('원본 사진을 찾을 수 없습니다: ${source.path}');
      }
      final fileSize = await source.length();
      if (fileSize <= 0) {
        throw ManagedMediaException('원본 사진 파일이 비어 있습니다: ${source.path}');
      }
      final sourceHash = await _fileSha256(source);
      final root = await mediaRoot();
      final directory = Directory(
        p.join(root.path, safeBatchId, safeWorkItemId),
      );
      await directory.create(recursive: true);

      final extension = _safeExtension(source.path);
      var destination = File(
        p.join(
          directory.path,
          '${safePhotoId}_${sourceHash.substring(0, 8)}$extension',
        ),
      );
      if (await destination.exists()) {
        final existingHash = await _fileSha256(destination);
        if (existingHash == sourceHash &&
            await destination.length() == fileSize) {
          return ManagedMediaCopy(
            path: destination.path,
            originalPath: source.absolute.path,
            sha256Hex: sourceHash,
            fileSize: fileSize,
            reusedExistingFile: true,
          );
        }
        destination = File(
          p.join(directory.path, '${safePhotoId}_$sourceHash$extension'),
        );
      }

      final temporary = File(
        '${destination.path}.$pid.${DateTime.now().microsecondsSinceEpoch}.partial',
      );
      try {
        await source.openRead().pipe(temporary.openWrite());
        final copiedSize = await temporary.length();
        final copiedHash = await _fileSha256(temporary);
        if (copiedSize != fileSize || copiedHash != sourceHash) {
          throw const ManagedMediaException('관리 폴더로 복사한 사진의 무결성 검증에 실패했습니다.');
        }

        if (await destination.exists()) {
          final existingHash = await _fileSha256(destination);
          if (existingHash != sourceHash ||
              await destination.length() != fileSize) {
            throw const ManagedMediaException('같은 이름의 관리 사진이 있지만 내용이 다릅니다.');
          }
          await temporary.delete();
        } else {
          await temporary.rename(destination.path);
        }
      } finally {
        if (await temporary.exists()) {
          await temporary.delete();
        }
      }

      return ManagedMediaCopy(
        path: destination.path,
        originalPath: source.absolute.path,
        sha256Hex: sourceHash,
        fileSize: fileSize,
        reusedExistingFile: false,
      );
    } on ManagedMediaException {
      rethrow;
    } on FileSystemException catch (error) {
      throw ManagedMediaException('사진을 앱 관리 폴더에 보관하지 못했습니다.', error);
    }
  }

  static Future<String> _fileSha256(File file) async {
    final digest = await sha256.bind(file.openRead()).first;
    return digest.toString().toUpperCase();
  }

  static String _safeId(String value, String name) {
    final normalized = value.trim();
    if (!RegExp(r'^[A-Za-z0-9_-]{1,128}$').hasMatch(normalized)) {
      throw ArgumentError.value(value, name, '영문, 숫자, 밑줄, 하이픈만 사용할 수 있습니다.');
    }
    return normalized;
  }

  static String _safeExtension(String path) {
    final extension = p.extension(path).toLowerCase();
    if (RegExp(r'^\.[a-z0-9]{1,8}$').hasMatch(extension)) return extension;
    return '.bin';
  }
}

String managedMediaFingerprint(Iterable<String> hashes) {
  final normalized = hashes.map((value) => value.trim().toUpperCase()).toList();
  return sha256
      .convert(utf8.encode(normalized.join('\n')))
      .toString()
      .toUpperCase();
}
