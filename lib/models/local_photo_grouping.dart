import 'photo_asset.dart';
import 'product_photo_group.dart';

final class LocalBoundaryCandidate {
  const LocalBoundaryCandidate({
    required this.splitBeforeIndex,
    required this.selected,
    required this.gapScore,
    required this.verificationPriority,
    required this.needsReview,
  });

  final int splitBeforeIndex;
  final bool selected;
  final double gapScore;
  final double verificationPriority;
  final bool needsReview;

  static String stableId(PhotoAsset left, PhotoAsset right) =>
      'boundary-${left.stableId}-${right.stableId}';

  LocalBoundaryCandidate copyWith({bool? selected, bool? needsReview}) {
    return LocalBoundaryCandidate(
      splitBeforeIndex: splitBeforeIndex,
      selected: selected ?? this.selected,
      gapScore: gapScore,
      verificationPriority: verificationPriority,
      needsReview: needsReview ?? this.needsReview,
    );
  }
}

final class FastLocalGroupingResult {
  const FastLocalGroupingResult({
    required this.sortedPhotos,
    required this.groups,
    required this.boundaries,
  });

  final List<PhotoAsset> sortedPhotos;
  final List<ProductPhotoGroup> groups;
  final List<LocalBoundaryCandidate> boundaries;

  int get reviewBoundaryCount =>
      boundaries.where((boundary) => boundary.needsReview).length;
}

final class LocalGroupingRefinement {
  const LocalGroupingRefinement({
    required this.groups,
    required this.boundaries,
    required this.decodedPhotoCount,
    required this.changed,
  });

  final List<ProductPhotoGroup> groups;
  final List<LocalBoundaryCandidate> boundaries;
  final int decodedPhotoCount;
  final bool changed;

  int get reviewBoundaryCount =>
      boundaries.where((boundary) => boundary.needsReview).length;
}
