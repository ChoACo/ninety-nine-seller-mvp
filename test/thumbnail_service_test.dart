import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:ninety_nine_seller_mvp/models/photo_asset.dart';
import 'package:ninety_nine_seller_mvp/services/thumbnail_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'creates an in-memory thumbnail without changing the source file',
    () async {
      final root = await Directory.systemTemp.createTemp(
        'ninety_nine_thumbnail_test_',
      );
      addTearDown(() async {
        if (await root.exists()) await root.delete(recursive: true);
      });
      final source = File('${root.path}${Platform.pathSeparator}source.png');
      final sourceBytes = base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk'
        '+A8AAQUBAScY42YAAAAASUVORK5CYII=',
      );
      await source.writeAsBytes(sourceBytes);
      final modifiedAt = DateTime(2026, 7, 14, 16);
      await source.setLastModified(modifiedAt);
      final service = ThumbnailService(targetWidth: 32);
      final photo = PhotoAsset(
        path: source.path,
        fileName: 'source.png',
        modifiedAt: modifiedAt,
      );

      final thumbnail = await service.loadThumbnail(photo);
      final codec = await ui.instantiateImageCodec(thumbnail);
      final frame = await codec.getNextFrame();
      try {
        expect(frame.image.width, 32);
        expect(await source.readAsBytes(), sourceBytes);
        expect((await source.stat()).modified, modifiedAt);
      } finally {
        frame.image.dispose();
        codec.dispose();
        service.clear();
      }
    },
  );
}
