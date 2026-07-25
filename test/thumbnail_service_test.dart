import 'dart:io';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:ninety_nine_seller_mvp/services/thumbnail_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory sandbox;
  late Directory cacheDirectory;
  late ThumbnailService service;

  setUp(() async {
    sandbox = await Directory.systemTemp.createTemp('thumbnail_service_test_');
    cacheDirectory = Directory(p.join(sandbox.path, 'cache'));
    service = ThumbnailService(
      cacheDirectoryProvider: () async => cacheDirectory,
    );
  });

  tearDown(() async {
    if (await sandbox.exists()) await sandbox.delete(recursive: true);
  });

  test('creates a 256px-long-side cache file and reuses it', () async {
    final source = await _writePng(
      File(p.join(sandbox.path, 'large.png')),
      width: 640,
      height: 320,
      color: Colors.deepPurple,
    );

    final firstPath = await service.getThumbnailPath(source.path);
    final firstFile = File(firstPath);
    final firstModified = (await firstFile.stat()).modified;
    final dimensions = await _readDimensions(firstFile);

    expect(firstPath, isNot(source.path));
    expect(await firstFile.exists(), isTrue);
    expect(max(dimensions.$1, dimensions.$2), 256);
    expect(dimensions, (256, 128));

    final secondPath = await service.getThumbnailPath(source.path);
    expect(secondPath, firstPath);
    expect((await File(secondPath).stat()).modified, firstModified);
    expect(await _cachePngs(cacheDirectory), hasLength(1));
  });

  test('clamps requested dimensions to the preview-safe range', () async {
    final source = await _writePng(
      File(p.join(sandbox.path, 'range.png')),
      width: 640,
      height: 320,
      color: Colors.teal,
    );

    final smallPath = await service.getThumbnailPath(
      source.path,
      maxDimension: 20,
    );
    final largePath = await service.getThumbnailPath(
      source.path,
      maxDimension: 1000,
    );

    expect(await _readDimensions(File(smallPath)), (140, 70));
    expect(await _readDimensions(File(largePath)), (320, 160));
    expect(smallPath, isNot(largePath));
  });

  test(
    'deduplicates concurrent requests for the same source revision',
    () async {
      final source = await _writePng(
        File(p.join(sandbox.path, 'concurrent.png')),
        width: 800,
        height: 600,
        color: Colors.orange,
      );

      final paths = await Future.wait(
        List<Future<String>>.generate(
          20,
          (_) => service.getThumbnailPath(source.path),
        ),
      );

      expect(paths.toSet(), hasLength(1));
      expect(await _cachePngs(cacheDirectory), hasLength(1));
      expect(
        cacheDirectory.listSync().whereType<File>().where(
          (file) => file.path.endsWith('.tmp'),
        ),
        isEmpty,
      );
    },
  );

  test('same file name in different folders cannot collide', () async {
    final firstDirectory = await Directory(
      p.join(sandbox.path, 'one'),
    ).create();
    final secondDirectory = await Directory(
      p.join(sandbox.path, 'two'),
    ).create();
    final first = await _writePng(
      File(p.join(firstDirectory.path, 'photo.png')),
      width: 400,
      height: 200,
      color: Colors.red,
    );
    final second = await _writePng(
      File(p.join(secondDirectory.path, 'photo.png')),
      width: 400,
      height: 200,
      color: Colors.red,
    );

    final firstPath = await service.getThumbnailPath(first.path);
    final secondPath = await service.getThumbnailPath(second.path);

    expect(firstPath, isNot(secondPath));
    expect(await _cachePngs(cacheDirectory), hasLength(2));
  });

  test('source replacement invalidates the old cache key', () async {
    final source = File(p.join(sandbox.path, 'replace.png'));
    await _writePng(source, width: 500, height: 250, color: Colors.blue);
    final firstPath = await service.getThumbnailPath(source.path);

    await _writePng(source, width: 500, height: 300, color: Colors.green);
    final secondPath = await service.getThumbnailPath(source.path);

    expect(secondPath, isNot(firstPath));
    expect(await File(secondPath).exists(), isTrue);
  });

  test(
    'missing or corrupt input safely falls back to the original path',
    () async {
      final missingPath = p.join(sandbox.path, 'missing.jpg');
      expect(await service.getThumbnailPath(missingPath), missingPath);

      final corrupt = File(p.join(sandbox.path, 'corrupt.jpg'));
      await corrupt.writeAsString('not an image');
      expect(await service.getThumbnailPath(corrupt.path), corrupt.path);
      expect(await _cachePngs(cacheDirectory), isEmpty);
    },
  );
}

Future<File> _writePng(
  File file, {
  required int width,
  required int height,
  required Color color,
}) async {
  await file.parent.create(recursive: true);
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  canvas.drawRect(
    Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
    Paint()..color = color,
  );
  final picture = recorder.endRecording();
  final image = await picture.toImage(width, height);
  picture.dispose();
  try {
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    if (data == null) throw StateError('테스트 PNG 생성 실패');
    await file.writeAsBytes(
      data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
      flush: true,
    );
    return file;
  } finally {
    image.dispose();
  }
}

Future<(int, int)> _readDimensions(File file) async {
  final buffer = await ui.ImmutableBuffer.fromUint8List(
    await file.readAsBytes(),
  );
  try {
    final descriptor = await ui.ImageDescriptor.encoded(buffer);
    try {
      return (descriptor.width, descriptor.height);
    } finally {
      descriptor.dispose();
    }
  } finally {
    buffer.dispose();
  }
}

Future<List<File>> _cachePngs(Directory directory) async {
  if (!await directory.exists()) return const <File>[];
  return directory
      .listSync()
      .whereType<File>()
      .where((file) => file.path.endsWith('.png'))
      .toList();
}
