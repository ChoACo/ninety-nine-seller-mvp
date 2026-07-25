import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ninety_nine_seller_mvp/services/managed_media_service.dart';

void main() {
  group('ManagedMediaService', () {
    late Directory sandbox;
    late Directory sourceDirectory;
    late Directory managedDirectory;
    late ManagedMediaService service;

    setUp(() async {
      sandbox = await Directory.systemTemp.createTemp('managed_media_test_');
      sourceDirectory = Directory(
        '${sandbox.path}${Platform.pathSeparator}source',
      );
      managedDirectory = Directory(
        '${sandbox.path}${Platform.pathSeparator}managed',
      );
      await sourceDirectory.create(recursive: true);
      service = ManagedMediaService(rootDirectoryOverride: managedDirectory);
    });

    tearDown(() async {
      if (await sandbox.exists()) await sandbox.delete(recursive: true);
    });

    test('copies, hashes and reuses an identical original', () async {
      final source = File(
        '${sourceDirectory.path}${Platform.pathSeparator}앞면.JPG',
      );
      await source.writeAsBytes(<int>[1, 2, 3, 4, 5], flush: true);

      final first = await service.importOriginal(
        source: source,
        batchId: 'batch-1',
        workItemId: 'item-1',
        photoId: 'photo-1',
      );
      final second = await service.importOriginal(
        source: source,
        batchId: 'batch-1',
        workItemId: 'item-1',
        photoId: 'photo-1',
      );

      expect(first.path, second.path);
      expect(first.reusedExistingFile, isFalse);
      expect(second.reusedExistingFile, isTrue);
      expect(first.fileSize, 5);
      expect(first.sha256Hex, hasLength(64));
      expect(await File(first.path).readAsBytes(), <int>[1, 2, 3, 4, 5]);
      expect(first.originalPath, source.absolute.path);
    });

    test(
      'different content never overwrites an earlier managed photo',
      () async {
        final source = File(
          '${sourceDirectory.path}${Platform.pathSeparator}front.jpg',
        );
        await source.writeAsBytes(<int>[1, 1, 1], flush: true);
        final first = await service.importOriginal(
          source: source,
          batchId: 'batch-1',
          workItemId: 'item-1',
          photoId: 'photo-1',
        );
        await source.writeAsBytes(<int>[2, 2, 2], flush: true);

        final second = await service.importOriginal(
          source: source,
          batchId: 'batch-1',
          workItemId: 'item-1',
          photoId: 'photo-1',
        );

        expect(second.path, isNot(first.path));
        expect(await File(first.path).readAsBytes(), <int>[1, 1, 1]);
        expect(await File(second.path).readAsBytes(), <int>[2, 2, 2]);
      },
    );

    test('rejects empty files and unsafe path identifiers', () async {
      final source = File(
        '${sourceDirectory.path}${Platform.pathSeparator}empty.jpg',
      );
      await source.create();

      expect(
        () => service.importOriginal(
          source: source,
          batchId: 'batch-1',
          workItemId: 'item-1',
          photoId: 'photo-1',
        ),
        throwsA(isA<ManagedMediaException>()),
      );
      expect(
        () => service.importOriginal(
          source: source,
          batchId: '..',
          workItemId: 'item-1',
          photoId: 'photo-1',
        ),
        throwsArgumentError,
      );
    });
  });

  test('managed media fingerprint is deterministic and order-sensitive', () {
    final first = managedMediaFingerprint(<String>['aa', 'BB']);
    final same = managedMediaFingerprint(<String>['AA', 'bb']);
    final reversed = managedMediaFingerprint(<String>['bb', 'aa']);

    expect(first, same);
    expect(first, isNot(reversed));
  });
}
