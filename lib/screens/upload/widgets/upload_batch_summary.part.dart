part of '../../upload_page.dart';

class _UploadBatchSummary extends StatelessWidget {
  const _UploadBatchSummary({
    required this.selectedImages,
    required this.imageGroups,
    required this.workingDirectory,
    required this.possibleCounts,
    required this.busy,
    required this.valid,
    required this.batchStatus,
    required this.onProductCountChanged,
  });

  final List<XFile> selectedImages;
  final List<List<XFile>> imageGroups;
  final Directory? workingDirectory;
  final List<int> possibleCounts;
  final bool busy;
  final bool valid;
  final String? batchStatus;
  final ValueChanged<int> onProductCountChanged;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 16),
        Wrap(
          spacing: 16,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              '사진 ${selectedImages.length}장 · 상품 ${imageGroups.length}개',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            if (workingDirectory != null)
              Tooltip(
                message: workingDirectory!.path,
                child: Text(
                  '작업 폴더: ${p.basename(workingDirectory!.path)}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            if (possibleCounts.isNotEmpty)
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text('상품 수  '),
                  DropdownButton<int>(
                    value: possibleCounts.contains(imageGroups.length)
                        ? imageGroups.length
                        : null,
                    onChanged: busy
                        ? null
                        : (value) {
                            if (value != null) {
                              onProductCountChanged(value);
                            }
                          },
                    items: possibleCounts
                        .map(
                          (count) => DropdownMenuItem<int>(
                            value: count,
                            child: Text('$count개'),
                          ),
                        )
                        .toList(),
                  ),
                ],
              ),
          ],
        ),
        if (batchStatus != null) ...[
          const SizedBox(height: 12),
          const LinearProgressIndicator(),
          const SizedBox(height: 8),
          Text(batchStatus!),
        ],
        if (selectedImages.isNotEmpty && !valid) ...[
          const SizedBox(height: 8),
          Text(
            '각 상품의 사진 수를 ${BatchPhotoGrouper.minPhotos}~${BatchPhotoGrouper.maxPhotos}장으로 맞춰 주세요.',
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        ],
      ],
    );
  }
}
