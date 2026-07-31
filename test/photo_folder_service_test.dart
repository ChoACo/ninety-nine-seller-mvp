import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ninety_nine_seller_mvp/services/fast_local_photo_grouping_service.dart';
import 'package:ninety_nine_seller_mvp/services/photo_folder_service.dart';
import 'package:ninety_nine_seller_mvp/services/photo_sort_service.dart';

void main() {
  test('supports the four requested extensions case-insensitively', () {
    expect(WindowsPhotoFolderService.supportedExtensions, {
      '.jpg',
      '.jpeg',
      '.png',
      '.webp',
    });
  });

  test(
    'scans supported direct children without changing original files',
    () async {
      final root = await Directory.systemTemp.createTemp(
        'ninety_nine_photo_scan_test_',
      );
      addTearDown(() async {
        if (await root.exists()) await root.delete(recursive: true);
      });
      final nested = Directory('${root.path}${Platform.pathSeparator}nested');
      await nested.create();
      final first = File(
        '${root.path}${Platform.pathSeparator}20260714_161040.JPG',
      );
      final second = File(
        '${root.path}${Platform.pathSeparator}20260714_161071.webp',
      );
      final ignored = File('${root.path}${Platform.pathSeparator}notes.txt');
      final nestedPhoto = File(
        '${nested.path}${Platform.pathSeparator}20260714_161080.png',
      );
      await first.writeAsBytes(<int>[1, 2, 3, 4]);
      await second.writeAsBytes(<int>[5, 6, 7, 8]);
      await ignored.writeAsString('ignore');
      await nestedPhoto.writeAsBytes(<int>[9, 10]);
      final firstModified = DateTime(2026, 7, 14, 16, 10);
      final secondModified = DateTime(2026, 7, 14, 16, 10, 10);
      await first.setLastModified(firstModified);
      await second.setLastModified(secondModified);
      final beforeFirstBytes = await first.readAsBytes();
      final beforeSecondBytes = await second.readAsBytes();

      const folderService = WindowsPhotoFolderService();
      final scanned = await folderService.scanFolder(root.path);
      final sorted = const PhotoSortService().sort(scanned);
      const FastLocalPhotoGroupingService().group(sorted);

      expect(scanned, hasLength(2));
      expect(
        scanned.map((photo) => photo.fileName),
        contains(first.uri.pathSegments.last),
      );
      expect(
        scanned.map((photo) => photo.fileName),
        contains(second.uri.pathSegments.last),
      );
      expect(
        scanned.map((photo) => photo.fileName),
        isNot(contains(nestedPhoto.uri.pathSegments.last)),
      );
      expect(await first.readAsBytes(), beforeFirstBytes);
      expect(await second.readAsBytes(), beforeSecondBytes);
      expect((await first.stat()).modified, firstModified);
      expect((await second.stat()).modified, secondModified);
      expect(await first.exists(), isTrue);
      expect(await second.exists(), isTrue);
    },
  );

  test('reports a selected folder that no longer exists', () async {
    const service = WindowsPhotoFolderService();

    expect(
      service.scanFolder(
        '${Directory.systemTemp.path}${Platform.pathSeparator}'
        'ninety_nine_missing_photo_folder',
      ),
      throwsA(
        isA<PhotoFolderException>().having(
          (error) => error.kind,
          'kind',
          PhotoFolderFailureKind.folderMissing,
        ),
      ),
    );
  });
}
