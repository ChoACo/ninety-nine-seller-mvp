import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ninety_nine_seller_mvp/models/photo_asset.dart';
import 'package:ninety_nine_seller_mvp/screens/main_screen.dart';
import 'package:ninety_nine_seller_mvp/services/photo_folder_service.dart';
import 'package:ninety_nine_seller_mvp/services/thumbnail_service.dart';

void main() {
  testWidgets('shows the folder-not-selected photo classification state', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: MainScreen(
          folderService: _FakePhotoFolderService(const <PhotoAsset>[]),
          thumbnailProvider: _FakeThumbnailProvider(),
        ),
      ),
    );

    expect(find.text('사진 폴더를 선택해 주세요'), findsOneWidget);
    expect(find.text('사진 폴더 선택'), findsOneWidget);
    expect(find.text('사진 0장'), findsOneWidget);
    expect(find.text('상품 그룹 0개'), findsOneWidget);
  });

  testWidgets('selecting a folder displays deterministically grouped cards', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1400, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final photos = <PhotoAsset>[
      _photo('20260714_161300.jpg'),
      _photo('20260714_161010.jpg'),
      _photo('20260714_161000.jpg'),
    ];
    await tester.pumpWidget(
      MaterialApp(
        home: MainScreen(
          folderService: _FakePhotoFolderService(photos),
          thumbnailProvider: _FakeThumbnailProvider(),
        ),
      ),
    );

    await tester.tap(find.byKey(const Key('select-photo-folder-button')));
    await tester.pumpAndSettle();

    expect(find.text('C:\\test-photos'), findsOneWidget);
    expect(find.text('사진 3장'), findsOneWidget);
    expect(find.text('상품 그룹 2개'), findsOneWidget);
    expect(find.byKey(const Key('photo-group-1')), findsOneWidget);
    expect(find.byKey(const Key('photo-group-2')), findsOneWidget);
    expect(find.text('20260714_161300.jpg'), findsOneWidget);
  });
}

PhotoAsset _photo(String name) {
  return PhotoAsset(
    path: 'C:/test-photos/$name',
    fileName: name,
    modifiedAt: DateTime(2026, 7, 14, 16),
  );
}

final class _FakePhotoFolderService implements PhotoFolderService {
  _FakePhotoFolderService(this.photos);

  final List<PhotoAsset> photos;

  @override
  Future<List<PhotoAsset>> scanFolder(String folderPath) async => photos;

  @override
  Future<String?> selectFolder() async => r'C:\test-photos';
}

final class _FakeThumbnailProvider implements PhotoThumbnailProvider {
  static final Uint8List _pixel = base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk'
    '+A8AAQUBAScY42YAAAAASUVORK5CYII=',
  );

  @override
  void clear() {}

  @override
  Future<Uint8List> loadThumbnail(PhotoAsset photo) async => _pixel;
}
