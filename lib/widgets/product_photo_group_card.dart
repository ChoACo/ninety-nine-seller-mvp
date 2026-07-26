import 'package:flutter/material.dart';

import '../models/photo_asset.dart';
import '../models/product_photo_group.dart';
import '../services/thumbnail_service.dart';
import 'photo_thumbnail_tile.dart';

class ProductPhotoGroupCard extends StatelessWidget {
  const ProductPhotoGroupCard({
    super.key,
    required this.group,
    required this.groupIndex,
    required this.groupCount,
    required this.thumbnailProvider,
    required this.onMergeWithPrevious,
    required this.onMergeWithNext,
    required this.onSplitBefore,
    required this.onMoveToPrevious,
    required this.onMoveToNext,
    required this.onThumbnailFailed,
  });

  final ProductPhotoGroup group;
  final int groupIndex;
  final int groupCount;
  final PhotoThumbnailProvider thumbnailProvider;
  final VoidCallback onMergeWithPrevious;
  final VoidCallback onMergeWithNext;
  final ValueChanged<int> onSplitBefore;
  final ValueChanged<int> onMoveToPrevious;
  final ValueChanged<int> onMoveToNext;
  final ValueChanged<PhotoAsset> onThumbnailFailed;

  @override
  Widget build(BuildContext context) {
    return Card(
      key: Key('photo-group-${group.displayOrder}'),
      margin: const EdgeInsets.only(bottom: 16),
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: 10,
              runSpacing: 10,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  '상품 그룹 ${group.displayOrder}',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                _ConfidenceChip(confidence: group.confidence),
                Text('${group.photos.length}장'),
                if (groupIndex > 0)
                  OutlinedButton.icon(
                    onPressed: onMergeWithPrevious,
                    icon: const Icon(Icons.call_merge, size: 18),
                    label: const Text('이전 그룹과 합치기'),
                  ),
                if (groupIndex < groupCount - 1)
                  OutlinedButton.icon(
                    onPressed: onMergeWithNext,
                    icon: const Icon(Icons.call_merge, size: 18),
                    label: const Text('다음 그룹과 합치기'),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              '${group.startFileName} → ${group.endFileName}',
              style: Theme.of(context).textTheme.bodyMedium,
            ),
            const SizedBox(height: 4),
            Text(
              group.separationReason,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: Theme.of(context).colorScheme.secondary,
              ),
            ),
            const SizedBox(height: 14),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (
                    var photoIndex = 0;
                    photoIndex < group.photos.length;
                    photoIndex++
                  )
                    Padding(
                      padding: EdgeInsets.only(
                        right: photoIndex == group.photos.length - 1 ? 0 : 10,
                      ),
                      child: PhotoThumbnailTile(
                        key: Key('photo-${group.displayOrder}-$photoIndex'),
                        photo: group.photos[photoIndex],
                        thumbnailProvider: thumbnailProvider,
                        canSplitBefore: photoIndex > 0,
                        canMoveToPrevious: groupIndex > 0,
                        canMoveToNext: groupIndex < groupCount - 1,
                        onAction: (action) {
                          switch (action) {
                            case PhotoTileAction.splitBefore:
                              onSplitBefore(photoIndex);
                            case PhotoTileAction.moveToPrevious:
                              onMoveToPrevious(photoIndex);
                            case PhotoTileAction.moveToNext:
                              onMoveToNext(photoIndex);
                          }
                        },
                        onThumbnailFailed: onThumbnailFailed,
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ConfidenceChip extends StatelessWidget {
  const _ConfidenceChip({required this.confidence});

  final PhotoGroupConfidence confidence;

  @override
  Widget build(BuildContext context) {
    final (label, icon) = switch (confidence) {
      PhotoGroupConfidence.likely => ('자동 분류 후보', Icons.auto_awesome),
      PhotoGroupConfidence.reviewRequired => ('확인 필요', Icons.help_outline),
      PhotoGroupConfidence.userAdjusted => ('사용자 수정', Icons.edit_outlined),
    };
    return Chip(
      avatar: Icon(icon, size: 17),
      label: Text(label),
      visualDensity: VisualDensity.compact,
    );
  }
}
