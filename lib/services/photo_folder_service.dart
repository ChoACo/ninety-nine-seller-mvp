import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import '../models/photo_asset.dart';
import 'photo_sort_service.dart';

enum PhotoFolderFailureKind { permissionDenied, folderMissing, unreadable }

class PhotoFolderException implements Exception {
  const PhotoFolderException(this.kind, this.message);

  final PhotoFolderFailureKind kind;
  final String message;

  @override
  String toString() => message;
}

abstract interface class PhotoFolderService {
  Future<String?> selectFolder();

  Future<List<PhotoAsset>> scanFolder(String folderPath);
}

final class WindowsPhotoFolderService implements PhotoFolderService {
  const WindowsPhotoFolderService({
    this._channel = const MethodChannel('ninety_nine/folder_selector'),
    this._sortService = const PhotoSortService(),
  });

  static const Set<String> supportedExtensions = <String>{
    '.jpg',
    '.jpeg',
    '.png',
    '.webp',
  };

  final MethodChannel _channel;
  final PhotoSortService _sortService;

  @override
  Future<String?> selectFolder() async {
    if (!Platform.isWindows) {
      throw const PhotoFolderException(
        PhotoFolderFailureKind.unreadable,
        '사진 폴더 선택은 Windows에서 지원합니다.',
      );
    }
    try {
      final selected = await _channel.invokeMethod<String>('selectDirectory');
      final normalized = selected?.trim();
      return normalized == null || normalized.isEmpty ? null : normalized;
    } on PlatformException {
      throw const PhotoFolderException(
        PhotoFolderFailureKind.unreadable,
        'Windows 사진 폴더 선택기를 열지 못했습니다.',
      );
    }
  }

  @override
  Future<List<PhotoAsset>> scanFolder(String folderPath) async {
    final directory = Directory(folderPath);
    if (!await directory.exists()) {
      throw const PhotoFolderException(
        PhotoFolderFailureKind.folderMissing,
        '선택한 사진 폴더를 찾을 수 없습니다.',
      );
    }
    try {
      final photos = <PhotoAsset>[];
      await for (final entity in directory.list(followLinks: false)) {
        if (entity is! File) continue;
        final extension = p.extension(entity.path).toLowerCase();
        if (!supportedExtensions.contains(extension)) continue;
        final fileName = p.basename(entity.path);
        final modifiedAt = _sortService.hasNumericSequenceName(fileName)
            ? null
            : (await entity.stat()).modified;
        photos.add(
          PhotoAsset(
            path: entity.path,
            fileName: fileName,
            modifiedAt: modifiedAt,
          ),
        );
      }
      return List<PhotoAsset>.unmodifiable(photos);
    } on FileSystemException catch (error) {
      final permissionDenied =
          error.osError?.errorCode == 5 ||
          error.message.toLowerCase().contains('permission');
      throw PhotoFolderException(
        permissionDenied
            ? PhotoFolderFailureKind.permissionDenied
            : PhotoFolderFailureKind.unreadable,
        permissionDenied ? '사진 폴더에 접근할 권한이 없습니다.' : '사진 폴더를 읽지 못했습니다.',
      );
    }
  }
}
