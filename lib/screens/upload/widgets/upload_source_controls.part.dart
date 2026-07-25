part of '../../upload_page.dart';

class _UploadSourceControls extends StatelessWidget {
  const _UploadSourceControls({
    required this.busy,
    required this.selectedImages,
    required this.onPickFolder,
    required this.onPickFiles,
    required this.onClearAll,
  });

  final bool busy;
  final List<XFile> selectedImages;
  final VoidCallback onPickFolder;
  final VoidCallback onPickFiles;
  final VoidCallback onClearAll;

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        FilledButton.icon(
          onPressed: busy ? null : onPickFolder,
          icon: const Icon(Icons.folder_open),
          label: const Text('📂 폴더 선택'),
        ),
        FilledButton.tonalIcon(
          onPressed: busy ? null : onPickFiles,
          icon: const Icon(Icons.image_outlined),
          label: const Text('🖼️ 사진 파일 선택'),
        ),
        OutlinedButton.icon(
          onPressed: busy || selectedImages.isEmpty ? null : onClearAll,
          icon: const Icon(Icons.delete_sweep_outlined),
          label: const Text('전체 상품 초기화'),
        ),
      ],
    );
  }
}
