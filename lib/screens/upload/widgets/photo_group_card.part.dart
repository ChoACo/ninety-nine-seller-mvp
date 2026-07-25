part of '../../upload_page.dart';

class _PhotoDragData {
  const _PhotoDragData({
    required this.sourceGroupIndex,
    required this.sourceImageIndex,
    required this.image,
  });

  final int sourceGroupIndex;
  final int sourceImageIndex;
  final XFile image;
}

class _PhotoGroupCard extends StatelessWidget {
  const _PhotoGroupCard({
    required this.index,
    required this.images,
    required this.onMoveFirstToPrevious,
    required this.onMoveLastToNext,
    required this.onSplit,
    required this.onMergeWithNext,
    required this.onRemove,
    required this.onRemoveImage,
    required this.onAcceptImage,
  });

  final int index;
  final List<XFile> images;
  final VoidCallback? onMoveFirstToPrevious;
  final VoidCallback? onMoveLastToNext;
  final VoidCallback? onSplit;
  final VoidCallback? onMergeWithNext;
  final VoidCallback? onRemove;
  final ValueChanged<int>? onRemoveImage;
  final ValueChanged<_PhotoDragData>? onAcceptImage;

  @override
  Widget build(BuildContext context) {
    return DragTarget<_PhotoDragData>(
      key: Key('photo-group-drop-target-$index'),
      onWillAcceptWithDetails: (_) => onAcceptImage != null,
      onAcceptWithDetails: (details) => onAcceptImage?.call(details.data),
      builder: (context, candidateData, rejectedData) => Card(
        color: candidateData.isEmpty
            ? null
            : Theme.of(context).colorScheme.primaryContainer,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      '상품 ${index + 1} · ${images.length}장',
                      style: Theme.of(context).textTheme.titleSmall,
                    ),
                  ),
                  IconButton(
                    tooltip: '이 상품 묶음 삭제',
                    onPressed: onRemove,
                    icon: const Icon(Icons.delete_outline),
                  ),
                ],
              ),
              SizedBox(
                height: 128,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: images.length,
                  separatorBuilder: (_, __) => const SizedBox(width: 8),
                  itemBuilder: (context, imageIndex) {
                    final image = images[imageIndex];
                    final fileName = p.basename(image.path);
                    return SizedBox(
                      width: 96,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Draggable<_PhotoDragData>(
                            key: Key('draggable-photo-$index-$imageIndex'),
                            data: _PhotoDragData(
                              sourceGroupIndex: index,
                              sourceImageIndex: imageIndex,
                              image: image,
                            ),
                            maxSimultaneousDrags: onAcceptImage == null ? 0 : 1,
                            dragAnchorStrategy: pointerDragAnchorStrategy,
                            rootOverlay: true,
                            feedback: Material(
                              elevation: 6,
                              borderRadius: BorderRadius.circular(6),
                              clipBehavior: Clip.antiAlias,
                              child: CachedThumbnailImage(
                                imagePath: image.path,
                                width: 88,
                                height: 88,
                                fit: BoxFit.cover,
                                maxDimension: 192,
                              ),
                            ),
                            childWhenDragging: Opacity(
                              opacity: 0.35,
                              child: ClipRRect(
                                borderRadius: BorderRadius.circular(6),
                                child: CachedThumbnailImage(
                                  imagePath: image.path,
                                  width: 96,
                                  height: 96,
                                  fit: BoxFit.cover,
                                  maxDimension: 192,
                                ),
                              ),
                            ),
                            child: Stack(
                              children: [
                                ClipRRect(
                                  borderRadius: BorderRadius.circular(6),
                                  child: CachedThumbnailImage(
                                    imagePath: image.path,
                                    width: 96,
                                    height: 96,
                                    fit: BoxFit.cover,
                                    maxDimension: 192,
                                  ),
                                ),
                                if (imageIndex == 0)
                                  Positioned(
                                    left: 4,
                                    top: 4,
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 5,
                                        vertical: 2,
                                      ),
                                      decoration: BoxDecoration(
                                        color: Colors.black87,
                                        borderRadius: BorderRadius.circular(4),
                                      ),
                                      child: const Text(
                                        '정면 시작',
                                        style: TextStyle(
                                          color: Colors.white,
                                          fontSize: 10,
                                        ),
                                      ),
                                    ),
                                  ),
                                Positioned(
                                  right: 4,
                                  top: 4,
                                  child: Tooltip(
                                    message: '이 사진 삭제',
                                    child: SizedBox(
                                      key: Key(
                                        'remove-photo-$index-$imageIndex',
                                      ),
                                      width: 22,
                                      height: 22,
                                      child: Material(
                                        color: Colors.black.withValues(
                                          alpha: 0.6,
                                        ),
                                        shape: const CircleBorder(),
                                        clipBehavior: Clip.antiAlias,
                                        child: InkWell(
                                          onTap: onRemoveImage == null
                                              ? null
                                              : () =>
                                                    onRemoveImage!(imageIndex),
                                          child: const Icon(
                                            Icons.close,
                                            color: Colors.white,
                                            size: 15,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 4),
                          Tooltip(
                            message: fileName,
                            child: Text(
                              fileName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.labelSmall,
                            ),
                          ),
                        ],
                      ),
                    );
                  },
                ),
              ),
              const SizedBox(height: 8),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  IconButton(
                    tooltip: '첫 사진을 이전 상품으로 이동',
                    onPressed: onMoveFirstToPrevious,
                    icon: const Icon(Icons.arrow_back),
                  ),
                  IconButton(
                    tooltip: '마지막 사진을 다음 상품으로 이동',
                    onPressed: onMoveLastToNext,
                    icon: const Icon(Icons.arrow_forward),
                  ),
                  IconButton(
                    tooltip: '상품 묶음 분할',
                    onPressed: onSplit,
                    icon: const Icon(Icons.call_split),
                  ),
                  IconButton(
                    tooltip: '다음 상품과 합치기',
                    onPressed: onMergeWithNext,
                    icon: const Icon(Icons.merge),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
