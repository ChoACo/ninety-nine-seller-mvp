import 'package:flutter/material.dart';

import '../models/photo_asset.dart';
import '../models/product_photo_group.dart';
import '../services/thumbnail_service.dart';
import 'photo_thumbnail_tile.dart';

final class PhotoDragData {
  const PhotoDragData({
    required this.groupIndex,
    required this.photoIndex,
    required this.photo,
  });

  final int groupIndex;
  final int photoIndex;
  final PhotoAsset photo;
}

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
    required this.onDeletePhoto,
    required this.onDropPhoto,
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
  final ValueChanged<int> onDeletePhoto;
  final void Function(
    int sourceGroupIndex,
    int sourcePhotoIndex,
    int targetGroupIndex,
    int targetPhotoIndex,
  )
  onDropPhoto;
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
                  _PhotoDropSlot(
                    targetGroupIndex: groupIndex,
                    targetPhotoIndex: 0,
                    onDropPhoto: onDropPhoto,
                  ),
                  for (
                    var photoIndex = 0;
                    photoIndex < group.photos.length;
                    photoIndex++
                  )
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Draggable<PhotoDragData>(
                          data: PhotoDragData(
                            groupIndex: groupIndex,
                            photoIndex: photoIndex,
                            photo: group.photos[photoIndex],
                          ),
                          feedback: Material(
                            elevation: 8,
                            borderRadius: BorderRadius.circular(12),
                            child: SizedBox(
                              width: 174,
                              child: _buildTile(photoIndex),
                            ),
                          ),
                          childWhenDragging: Opacity(
                            opacity: 0.28,
                            child: _buildTile(photoIndex),
                          ),
                          child: _buildTile(photoIndex),
                        ),
                        _PhotoDropSlot(
                          targetGroupIndex: groupIndex,
                          targetPhotoIndex: photoIndex + 1,
                          onDropPhoto: onDropPhoto,
                        ),
                      ],
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTile(int photoIndex) {
    return PhotoThumbnailTile(
      key: ValueKey(group.photos[photoIndex].stableId),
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
          case PhotoTileAction.removeFromList:
            onDeletePhoto(photoIndex);
        }
      },
      onThumbnailFailed: onThumbnailFailed,
    );
  }
}

class _PhotoDropSlot extends StatefulWidget {
  const _PhotoDropSlot({
    required this.targetGroupIndex,
    required this.targetPhotoIndex,
    required this.onDropPhoto,
  });

  final int targetGroupIndex;
  final int targetPhotoIndex;
  final void Function(int, int, int, int) onDropPhoto;

  @override
  State<_PhotoDropSlot> createState() => _PhotoDropSlotState();
}

class _PhotoDropSlotState extends State<_PhotoDropSlot> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    return DragTarget<PhotoDragData>(
      onWillAcceptWithDetails: (details) {
        setState(() => _hovered = true);
        return true;
      },
      onMove: (_) {
        Scrollable.ensureVisible(
          context,
          duration: const Duration(milliseconds: 80),
          alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
        );
      },
      onLeave: (_) => setState(() => _hovered = false),
      onAcceptWithDetails: (details) {
        setState(() => _hovered = false);
        widget.onDropPhoto(
          details.data.groupIndex,
          details.data.photoIndex,
          widget.targetGroupIndex,
          widget.targetPhotoIndex,
        );
      },
      builder: (context, candidates, rejected) => AnimatedContainer(
        duration: const Duration(milliseconds: 100),
        width: _hovered ? 18 : 10,
        height: 210,
        margin: const EdgeInsets.symmetric(horizontal: 2),
        decoration: BoxDecoration(
          color: _hovered
              ? Theme.of(context).colorScheme.primary
              : Colors.transparent,
          borderRadius: BorderRadius.circular(3),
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
