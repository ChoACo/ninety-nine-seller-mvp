part of '../../upload_page.dart';

class _PhotoGroupList extends StatelessWidget {
  const _PhotoGroupList({
    required this.imageGroups,
    required this.busy,
    required this.onMoveFirstToPrevious,
    required this.onMoveLastToNext,
    required this.onSplit,
    required this.onMergeWithNext,
    required this.onRemove,
    required this.onRemoveImage,
    this.onMoveImageToGroup,
  });

  final List<List<XFile>> imageGroups;
  final bool busy;
  final ValueChanged<int> onMoveFirstToPrevious;
  final ValueChanged<int> onMoveLastToNext;
  final ValueChanged<int> onSplit;
  final ValueChanged<int> onMergeWithNext;
  final ValueChanged<int> onRemove;
  final void Function(int groupIndex, int imageIndex) onRemoveImage;
  final void Function(
    int sourceGroupIndex,
    int sourceImageIndex,
    int targetGroupIndex,
    XFile image,
  )?
  onMoveImageToGroup;

  @override
  Widget build(BuildContext context) {
    if (imageGroups.isEmpty) {
      return const SliverFillRemaining(
        hasScrollBody: false,
        child: Center(child: Text('사진 폴더 또는 사진 파일을 선택해 주세요.')),
      );
    }

    return SliverPadding(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      sliver: SliverList(
        delegate: SliverChildBuilderDelegate((context, index) {
          final group = imageGroups[index];
          final previous = index > 0 ? imageGroups[index - 1] : null;
          final next = index + 1 < imageGroups.length
              ? imageGroups[index + 1]
              : null;
          return Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: _PhotoGroupCard(
              index: index,
              images: group,
              onMoveFirstToPrevious:
                  !busy &&
                      previous != null &&
                      group.length > BatchPhotoGrouper.minPhotos &&
                      previous.length < BatchPhotoGrouper.maxPhotos
                  ? () => onMoveFirstToPrevious(index)
                  : null,
              onMoveLastToNext:
                  !busy &&
                      next != null &&
                      group.length > BatchPhotoGrouper.minPhotos &&
                      next.length < BatchPhotoGrouper.maxPhotos
                  ? () => onMoveLastToNext(index)
                  : null,
              onSplit:
                  !busy &&
                      group.length >= BatchPhotoGrouper.minPhotos * 2 &&
                      imageGroups.length < BatchPhotoGrouper.maxProducts
                  ? () => onSplit(index)
                  : null,
              onMergeWithNext:
                  !busy &&
                      next != null &&
                      group.length + next.length <= BatchPhotoGrouper.maxPhotos
                  ? () => onMergeWithNext(index)
                  : null,
              onRemove: busy ? null : () => onRemove(index),
              onRemoveImage: busy
                  ? null
                  : (imageIndex) => onRemoveImage(index, imageIndex),
              onAcceptImage: busy || onMoveImageToGroup == null
                  ? null
                  : (data) => onMoveImageToGroup!(
                      data.sourceGroupIndex,
                      data.sourceImageIndex,
                      index,
                      data.image,
                    ),
            ),
          );
        }, childCount: imageGroups.length),
      ),
    );
  }
}
