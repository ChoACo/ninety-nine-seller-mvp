import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ninety_nine_seller_mvp/models/photo_asset.dart';
import 'package:ninety_nine_seller_mvp/models/product_photo_group.dart';
import 'package:ninety_nine_seller_mvp/services/photo_grouping_service.dart';

void main() {
  const grouping = PhotoGroupingService();
  const editor = PhotoGroupEditor();

  test(
    'splits product candidates when the adjacent gap exceeds 90 seconds',
    () {
      final groups = grouping.group([
        _photo('20260714_161000.jpg'),
        _photo('20260714_161020.jpg'),
        _photo('20260714_161300.jpg'),
        _photo('20260714_161320.jpg'),
      ]);

      expect(groups, hasLength(2));
      expect(groups[0].photos, hasLength(2));
      expect(groups[1].photos, hasLength(2));
      expect(groups[1].separationReason, contains('160초'));
    },
  );

  test('keeps closely captured defect photos in the same group', () {
    final groups = grouping.group([
      _photo('20260714_161000.jpg'),
      _photo('20260714_161010.jpg'),
      _photo('20260714_161020_defect.jpg'),
      _photo('20260714_161040.jpg'),
    ]);

    expect(groups, hasLength(1));
    expect(groups.single.photos, hasLength(4));
  });

  test('retains a single-photo group as review required', () {
    final groups = grouping.group([_photo('20260714_161000.jpg')]);

    expect(groups, hasLength(1));
    expect(groups.single.confidence, PhotoGroupConfidence.reviewRequired);
    expect(groups.single.separationReason, contains('사진 1장'));
  });

  test('falls back to modification gaps for invalid capture seconds', () {
    final groups = grouping.group([
      _photo('20260714_161071.jpg', modifiedAt: DateTime(2026, 7, 14, 16)),
      _photo('20260714_161072.jpg', modifiedAt: DateTime(2026, 7, 14, 16, 2)),
    ]);

    expect(groups, hasLength(2));
    expect(groups.last.separationReason, contains('파일 수정 시각'));
  });

  test('keeps unknown intervals in order and marks the group for review', () {
    final groups = grouping.group([
      const PhotoAsset(
        path: 'C:/photos/alpha.jpg',
        fileName: 'alpha.jpg',
        modifiedAt: null,
      ),
      const PhotoAsset(
        path: 'C:/photos/beta.jpg',
        fileName: 'beta.jpg',
        modifiedAt: null,
      ),
    ]);

    expect(groups, hasLength(1));
    expect(groups.single.confidence, PhotoGroupConfidence.reviewRequired);
    expect(groups.single.photos.map((photo) => photo.fileName), [
      'alpha.jpg',
      'beta.jpg',
    ]);
  });

  test('splits a group before the selected photo', () {
    final original = grouping.group([
      _photo('20260714_161000.jpg'),
      _photo('20260714_161010.jpg'),
      _photo('20260714_161020.jpg'),
    ]);

    final result = editor.splitBefore(original, groupIndex: 0, photoIndex: 1);

    expect(result, hasLength(2));
    expect(result[0].photos, hasLength(1));
    expect(result[1].photos, hasLength(2));
    expect(result[0].confidence, PhotoGroupConfidence.reviewRequired);
    expect(result.every((group) => group.userModified), isTrue);
  });

  test('merges with previous and next groups', () {
    final original = grouping.group([
      _photo('20260714_161000.jpg'),
      _photo('20260714_161200.jpg'),
      _photo('20260714_161400.jpg'),
    ]);

    final previousMerged = editor.mergeWithPrevious(original, groupIndex: 1);
    expect(previousMerged, hasLength(2));
    expect(previousMerged.first.photos, hasLength(2));

    final nextMerged = editor.mergeWithNext(original, groupIndex: 1);
    expect(nextMerged, hasLength(2));
    expect(nextMerged.last.photos, hasLength(2));
  });

  test('moves photos to adjacent groups without losing time order', () {
    final original = grouping.group([
      _photo('20260714_161000.jpg'),
      _photo('20260714_161010.jpg'),
      _photo('20260714_161200.jpg'),
      _photo('20260714_161210.jpg'),
    ]);

    final movedPrevious = editor.movePhotoToPrevious(
      original,
      groupIndex: 1,
      photoIndex: 0,
    );
    expect(movedPrevious[0].photos, hasLength(3));
    expect(movedPrevious[1].photos, hasLength(1));

    final movedNext = editor.movePhotoToNext(
      original,
      groupIndex: 0,
      photoIndex: 1,
    );
    expect(movedNext[0].photos, hasLength(1));
    expect(movedNext[1].photos, hasLength(3));
    expect(movedNext[1].photos.map((photo) => photo.fileName), [
      '20260714_161010.jpg',
      '20260714_161200.jpg',
      '20260714_161210.jpg',
    ]);
  });

  test('drag-style moves preserve every photo exactly once', () {
    final original = grouping.group([
      _photo('20260714_161000.jpg'),
      _photo('20260714_161010.jpg'),
      _photo('20260714_161200.jpg'),
      _photo('20260714_161210.jpg'),
    ]);

    final reordered = editor.movePhoto(
      groups: original,
      sourceGroupIndex: 0,
      sourcePhotoIndex: 0,
      targetGroupIndex: 0,
      targetPhotoIndex: 2,
    );
    expect(reordered.first.photos.map((photo) => photo.fileName), [
      '20260714_161010.jpg',
      '20260714_161000.jpg',
    ]);

    final moved = editor.movePhoto(
      groups: reordered,
      sourceGroupIndex: 0,
      sourcePhotoIndex: 1,
      targetGroupIndex: 1,
      targetPhotoIndex: 1,
    );
    final flattened = moved.expand((group) => group.photos).toList();
    expect(flattened, hasLength(4));
    expect(flattened.map((photo) => photo.path).toSet(), hasLength(4));
    expect(moved[1].photos.map((photo) => photo.fileName), [
      '20260714_161200.jpg',
      '20260714_161000.jpg',
      '20260714_161210.jpg',
    ]);
  });

  test('list-only delete never removes the original file', () async {
    final directory = await Directory.systemTemp.createTemp(
      'ninety-nine-list-delete-',
    );
    addTearDown(() => directory.delete(recursive: true));
    final file = File('${directory.path}${Platform.pathSeparator}photo.jpg');
    await file.writeAsBytes(<int>[1, 2, 3, 4]);
    final photo = PhotoAsset(
      path: file.path,
      fileName: 'photo.jpg',
      modifiedAt: DateTime(2026, 7, 14, 16),
    );
    final original = grouping.group([photo]);

    final result = editor.removePhotoFromList(
      original,
      groupIndex: 0,
      photoIndex: 0,
    );

    expect(result, isEmpty);
    expect(await file.exists(), isTrue);
    expect(await file.readAsBytes(), <int>[1, 2, 3, 4]);
  });
}

PhotoAsset _photo(String name, {DateTime? modifiedAt}) {
  return PhotoAsset(
    path: 'C:/photos/$name',
    fileName: name,
    modifiedAt: modifiedAt ?? DateTime(2026, 7, 14, 16),
  );
}
