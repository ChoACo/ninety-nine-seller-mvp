import 'photo_asset.dart';

enum PhotoGroupConfidence { likely, reviewRequired, userAdjusted }

class ProductPhotoGroup {
  const ProductPhotoGroup({
    required this.groupId,
    required this.displayOrder,
    required this.photos,
    required this.confidence,
    required this.separationReason,
    required this.userModified,
  });

  final String groupId;
  final int displayOrder;
  final List<PhotoAsset> photos;
  final PhotoGroupConfidence confidence;
  final String separationReason;
  final bool userModified;

  String get startFileName => photos.first.fileName;
  String get endFileName => photos.last.fileName;

  ProductPhotoGroup copyWith({
    String? groupId,
    int? displayOrder,
    List<PhotoAsset>? photos,
    PhotoGroupConfidence? confidence,
    String? separationReason,
    bool? userModified,
  }) {
    return ProductPhotoGroup(
      groupId: groupId ?? this.groupId,
      displayOrder: displayOrder ?? this.displayOrder,
      photos: List<PhotoAsset>.unmodifiable(photos ?? this.photos),
      confidence: confidence ?? this.confidence,
      separationReason: separationReason ?? this.separationReason,
      userModified: userModified ?? this.userModified,
    );
  }
}
