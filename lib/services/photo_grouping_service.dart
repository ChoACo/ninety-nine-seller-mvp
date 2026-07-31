import '../models/photo_asset.dart';
import '../models/product_photo_group.dart';
import 'photo_sort_service.dart';

class PhotoGroupingService {
  const PhotoGroupingService({this._sortService = const PhotoSortService()});

  final PhotoSortService _sortService;

  List<ProductPhotoGroup> group(
    Iterable<PhotoAsset> photos, {
    Duration separationThreshold = const Duration(seconds: 90),
  }) {
    if (separationThreshold.isNegative) {
      throw ArgumentError.value(
        separationThreshold,
        'separationThreshold',
        'must not be negative',
      );
    }
    final sorted = _sortService.sort(photos);
    if (sorted.isEmpty) return const <ProductPhotoGroup>[];

    final groups = <ProductPhotoGroup>[];
    var currentPhotos = <PhotoAsset>[sorted.first];
    var currentNeedsReview = false;
    var currentReason = '첫 번째 촬영 순서';

    for (var index = 1; index < sorted.length; index++) {
      final previous = sorted[index - 1];
      final current = sorted[index];
      final interval = _interval(previous, current);
      final shouldSplit =
          interval.duration != null && interval.duration! > separationThreshold;
      if (shouldSplit) {
        groups.add(
          _automaticGroup(
            order: groups.length + 1,
            photos: currentPhotos,
            needsReview: currentNeedsReview,
            reason: currentReason,
          ),
        );
        currentPhotos = <PhotoAsset>[current];
        currentNeedsReview = false;
        currentReason =
            '${interval.sourceLabel} 간격 '
            '${interval.duration!.inSeconds}초가 기준 '
            '${separationThreshold.inSeconds}초를 초과';
      } else {
        currentPhotos.add(current);
        if (interval.duration == null) currentNeedsReview = true;
      }
    }
    groups.add(
      _automaticGroup(
        order: groups.length + 1,
        photos: currentPhotos,
        needsReview: currentNeedsReview,
        reason: currentReason,
      ),
    );
    return List<ProductPhotoGroup>.unmodifiable(groups);
  }

  _PhotoInterval _interval(PhotoAsset previous, PhotoAsset current) {
    final previousCapture = _sortService.validCaptureTime(previous);
    final currentCapture = _sortService.validCaptureTime(current);
    if (previousCapture != null && currentCapture != null) {
      return _PhotoInterval(
        duration: _absoluteDifference(previousCapture, currentCapture),
        sourceLabel: '파일명 촬영 시각',
      );
    }
    if (previous.modifiedAt != null && current.modifiedAt != null) {
      return _PhotoInterval(
        duration: _absoluteDifference(
          previous.modifiedAt!,
          current.modifiedAt!,
        ),
        sourceLabel: '파일 수정 시각',
      );
    }
    return const _PhotoInterval(duration: null, sourceLabel: '계산할 수 없는 촬영');
  }

  static Duration _absoluteDifference(DateTime left, DateTime right) {
    final duration = right.difference(left);
    return duration.isNegative ? -duration : duration;
  }

  static ProductPhotoGroup _automaticGroup({
    required int order,
    required List<PhotoAsset> photos,
    required bool needsReview,
    required String reason,
  }) {
    final singlePhoto = photos.length == 1;
    return ProductPhotoGroup(
      groupId: 'group-$order',
      displayOrder: order,
      photos: List<PhotoAsset>.unmodifiable(photos),
      confidence: singlePhoto || needsReview
          ? PhotoGroupConfidence.reviewRequired
          : PhotoGroupConfidence.likely,
      separationReason: singlePhoto ? '$reason · 사진 1장으로 확인 필요' : reason,
      userModified: false,
    );
  }
}

class PhotoGroupEditor {
  const PhotoGroupEditor({this._sortService = const PhotoSortService()});

  final PhotoSortService _sortService;

  List<ProductPhotoGroup> splitBefore(
    List<ProductPhotoGroup> groups, {
    required int groupIndex,
    required int photoIndex,
  }) {
    final source = groups[groupIndex];
    if (photoIndex <= 0 || photoIndex >= source.photos.length) return groups;
    final updated = List<ProductPhotoGroup>.of(groups)
      ..removeAt(groupIndex)
      ..insertAll(groupIndex, [
        _manualGroup(
          source,
          photos: source.photos.sublist(0, photoIndex),
          idSuffix: 'a',
          reason: '사용자가 사진 앞에서 그룹을 나눔',
        ),
        _manualGroup(
          source,
          photos: source.photos.sublist(photoIndex),
          idSuffix: 'b',
          reason: '사용자가 사진 앞에서 그룹을 나눔',
        ),
      ]);
    return _normalize(updated);
  }

  List<ProductPhotoGroup> mergeWithPrevious(
    List<ProductPhotoGroup> groups, {
    required int groupIndex,
  }) {
    if (groupIndex <= 0 || groupIndex >= groups.length) return groups;
    final previous = groups[groupIndex - 1];
    final current = groups[groupIndex];
    final merged = _manualGroup(
      previous,
      photos: _sortService.sort([...previous.photos, ...current.photos]),
      idSuffix: 'merged',
      reason: '사용자가 이전 그룹과 합침',
    );
    final updated = List<ProductPhotoGroup>.of(groups)
      ..removeRange(groupIndex - 1, groupIndex + 1)
      ..insert(groupIndex - 1, merged);
    return _normalize(updated);
  }

  List<ProductPhotoGroup> mergeWithNext(
    List<ProductPhotoGroup> groups, {
    required int groupIndex,
  }) {
    if (groupIndex < 0 || groupIndex >= groups.length - 1) return groups;
    return mergeWithPrevious(groups, groupIndex: groupIndex + 1);
  }

  List<ProductPhotoGroup> movePhotoToPrevious(
    List<ProductPhotoGroup> groups, {
    required int groupIndex,
    required int photoIndex,
  }) {
    if (groupIndex <= 0 || groupIndex >= groups.length) return groups;
    return _move(
      groups,
      sourceGroupIndex: groupIndex,
      destinationGroupIndex: groupIndex - 1,
      photoIndex: photoIndex,
      reason: '사용자가 사진을 이전 그룹으로 이동',
    );
  }

  List<ProductPhotoGroup> movePhotoToNext(
    List<ProductPhotoGroup> groups, {
    required int groupIndex,
    required int photoIndex,
  }) {
    if (groupIndex < 0 || groupIndex >= groups.length - 1) return groups;
    return _move(
      groups,
      sourceGroupIndex: groupIndex,
      destinationGroupIndex: groupIndex + 1,
      photoIndex: photoIndex,
      reason: '사용자가 사진을 다음 그룹으로 이동',
    );
  }

  List<ProductPhotoGroup> movePhoto({
    required List<ProductPhotoGroup> groups,
    required int sourceGroupIndex,
    required int sourcePhotoIndex,
    required int targetGroupIndex,
    required int targetPhotoIndex,
  }) {
    if (sourceGroupIndex < 0 ||
        sourceGroupIndex >= groups.length ||
        targetGroupIndex < 0 ||
        targetGroupIndex >= groups.length) {
      return groups;
    }
    final source = groups[sourceGroupIndex];
    if (sourcePhotoIndex < 0 || sourcePhotoIndex >= source.photos.length) {
      return groups;
    }
    final photo = source.photos[sourcePhotoIndex];
    final updated = [
      for (final group in groups)
        group.copyWith(photos: List<PhotoAsset>.of(group.photos)),
    ];
    final sourcePhotos = List<PhotoAsset>.of(updated[sourceGroupIndex].photos)
      ..removeAt(sourcePhotoIndex);
    var adjustedTargetGroup = targetGroupIndex;
    var adjustedTargetIndex = targetPhotoIndex;
    if (sourceGroupIndex == targetGroupIndex &&
        sourcePhotoIndex < targetPhotoIndex) {
      adjustedTargetIndex--;
    }
    if (sourcePhotos.isEmpty) {
      updated.removeAt(sourceGroupIndex);
      if (sourceGroupIndex < targetGroupIndex) adjustedTargetGroup--;
    } else {
      updated[sourceGroupIndex] = _manualGroup(
        source,
        photos: sourcePhotos,
        idSuffix: 'drag-source',
        reason: '사용자가 사진을 드래그하여 이동',
      );
    }
    if (adjustedTargetGroup < 0 || adjustedTargetGroup >= updated.length) {
      return groups;
    }
    final destination = updated[adjustedTargetGroup];
    final destinationPhotos = List<PhotoAsset>.of(destination.photos);
    adjustedTargetIndex = adjustedTargetIndex.clamp(
      0,
      destinationPhotos.length,
    );
    destinationPhotos.insert(adjustedTargetIndex, photo);
    updated[adjustedTargetGroup] = _manualGroup(
      destination,
      photos: destinationPhotos,
      idSuffix: 'drag-target',
      reason: sourceGroupIndex == targetGroupIndex
          ? '사용자가 같은 상품 안에서 사진 순서를 변경'
          : '사용자가 사진을 다른 상품으로 이동',
    );
    return _normalizeAndValidate(updated, groups);
  }

  List<ProductPhotoGroup> removePhotoFromList(
    List<ProductPhotoGroup> groups, {
    required int groupIndex,
    required int photoIndex,
  }) {
    if (groupIndex < 0 || groupIndex >= groups.length) return groups;
    final source = groups[groupIndex];
    if (photoIndex < 0 || photoIndex >= source.photos.length) return groups;
    final remaining = List<PhotoAsset>.of(source.photos)..removeAt(photoIndex);
    final updated = List<ProductPhotoGroup>.of(groups);
    if (remaining.isEmpty) {
      updated.removeAt(groupIndex);
    } else {
      updated[groupIndex] = _manualGroup(
        source,
        photos: remaining,
        idSuffix: 'list-delete',
        reason: '사용자가 현재 분류 목록에서 사진을 제외',
      );
    }
    return _normalize(updated);
  }

  List<ProductPhotoGroup> _move(
    List<ProductPhotoGroup> groups, {
    required int sourceGroupIndex,
    required int destinationGroupIndex,
    required int photoIndex,
    required String reason,
  }) {
    final source = groups[sourceGroupIndex];
    if (photoIndex < 0 || photoIndex >= source.photos.length) return groups;
    final photo = source.photos[photoIndex];
    final remaining = List<PhotoAsset>.of(source.photos)..removeAt(photoIndex);
    final destination = groups[destinationGroupIndex];
    final updatedDestination = _manualGroup(
      destination,
      photos: _sortService.sort([...destination.photos, photo]),
      idSuffix: 'moved',
      reason: reason,
    );
    final updated = List<ProductPhotoGroup>.of(groups);
    updated[destinationGroupIndex] = updatedDestination;
    if (remaining.isEmpty) {
      updated.removeAt(sourceGroupIndex);
    } else {
      updated[sourceGroupIndex] = _manualGroup(
        source,
        photos: remaining,
        idSuffix: 'remaining',
        reason: reason,
      );
    }
    return _normalize(updated);
  }

  ProductPhotoGroup _manualGroup(
    ProductPhotoGroup source, {
    required List<PhotoAsset> photos,
    required String idSuffix,
    required String reason,
  }) {
    return source.copyWith(
      groupId: '${source.groupId}-$idSuffix',
      photos: photos,
      confidence: photos.length == 1
          ? PhotoGroupConfidence.reviewRequired
          : PhotoGroupConfidence.userAdjusted,
      separationReason: reason,
      userModified: true,
    );
  }

  List<ProductPhotoGroup> _normalize(List<ProductPhotoGroup> groups) {
    return List<ProductPhotoGroup>.unmodifiable([
      for (var index = 0; index < groups.length; index++)
        groups[index].copyWith(displayOrder: index + 1),
    ]);
  }

  List<ProductPhotoGroup> _normalizeAndValidate(
    List<ProductPhotoGroup> updated,
    List<ProductPhotoGroup> original,
  ) {
    final expected = <String>{
      for (final group in original)
        for (final photo in group.photos) photo.path,
    };
    final actual = <String>[
      for (final group in updated)
        for (final photo in group.photos) photo.path,
    ];
    if (actual.length != expected.length ||
        actual.toSet().length != actual.length ||
        !expected.containsAll(actual)) {
      return original;
    }
    return _normalize(updated);
  }
}

class _PhotoInterval {
  const _PhotoInterval({required this.duration, required this.sourceLabel});

  final Duration? duration;
  final String sourceLabel;
}
