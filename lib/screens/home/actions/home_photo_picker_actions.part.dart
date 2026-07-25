part of '../../home_screen.dart';

mixin _HomePhotoPickerActions on _HomeStateBase {
  Future<void> _pickFolder() async {
    if (!Platform.isWindows) {
      await _pickImagesForMobile();
      return;
    }
    String? path;
    try {
      path = await _folderSelector.invokeMethod<String>('selectDirectory');
    } on PlatformException catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('사진 폴더 선택 실패: ${error.message ?? error.code}'),
          ),
        );
      }
      return;
    }
    if (path == null) return;

    final directory = Directory(path);
    final images = <XFile>[];
    try {
      await for (final entity in directory.list(followLinks: false)) {
        if (entity is! File || !_isBunjangImage(entity.path)) continue;
        images.add(XFile(entity.path));
      }
    } on FileSystemException catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('사진 폴더를 읽을 수 없습니다: ${error.path ?? path}')),
        );
      }
      return;
    }
    if (images.isEmpty) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('선택한 폴더에 JPG, JPEG 또는 PNG 사진이 없습니다.')),
      );
      return;
    }

    final sorted = ImageChronology.sortXFiles(
      images.take(BatchPhotoGrouper.maxImages),
    );
    setState(() {
      _selectedImages = sorted;
      _imageGroups = BatchPhotoGrouper.infer(sorted);
      _workingDirectory = directory;
      _batchStatus = null;
    });
    if (images.length > BatchPhotoGrouper.maxImages && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('한 번에 최대 1,000장(상품 100개)까지만 선택됩니다.')),
      );
    }
  }

  Future<void> _pickImagesForMobile() async {
    try {
      final images = await _picker.pickMultiImage(requestFullMetadata: false);
      if (images.isEmpty) return;
      final sorted = ImageChronology.sortXFiles(
        images.take(BatchPhotoGrouper.maxImages),
      );
      final externalDirectory = Platform.isAndroid
          ? await getExternalStorageDirectory()
          : null;
      final baseDirectory =
          externalDirectory ?? await getApplicationDocumentsDirectory();
      final outputDirectory = Directory(
        p.join(baseDirectory.path, 'NinetyNineSeller'),
      );
      if (!await outputDirectory.exists()) {
        await outputDirectory.create(recursive: true);
      }
      if (!mounted) return;
      setState(() {
        _selectedImages = sorted;
        _imageGroups = BatchPhotoGrouper.infer(sorted);
        _workingDirectory = outputDirectory;
        _batchStatus = null;
      });
      if (images.length > BatchPhotoGrouper.maxImages && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('한 번에 최대 1,000장(상품 100개)까지만 선택됩니다.')),
        );
      }
    } catch (error, stackTrace) {
      debugPrint('모바일 사진 선택 실패: $error');
      debugPrintStack(stackTrace: stackTrace);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('사진을 선택하지 못했습니다. 사진 접근 권한을 확인해 주세요.')),
        );
      }
    }
  }

  Future<void> _pickImageFiles() async {
    if (!Platform.isWindows) {
      await _pickImagesForMobile();
      return;
    }
    try {
      final result = await FilePicker.platform.pickFiles(
        allowMultiple: true,
        type: FileType.custom,
        allowedExtensions: const ['jpg', 'jpeg', 'png'],
      );
      if (result == null) return;
      final images = result.paths
          .whereType<String>()
          .map(XFile.new)
          .take(BatchPhotoGrouper.maxImages)
          .toList();
      if (images.isEmpty) return;
      final sorted = ImageChronology.sortXFiles(images);
      final parentPaths = sorted
          .map((image) => p.normalize(File(image.path).parent.path))
          .toSet();
      if (!mounted) return;
      setState(() {
        _selectedImages = sorted;
        _imageGroups = BatchPhotoGrouper.infer(sorted);
        _workingDirectory = parentPaths.length == 1
            ? Directory(parentPaths.single)
            : null;
        _batchStatus = null;
      });
      if (result.files.length > BatchPhotoGrouper.maxImages && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('한 번에 최대 1,000장(상품 100개)까지만 선택됩니다.')),
        );
      }
    } catch (error, stackTrace) {
      debugPrint('사진 파일 선택 실패: $error');
      debugPrintStack(stackTrace: stackTrace);
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('사진 파일을 선택하지 못했습니다: $error')));
      }
    }
  }

  Future<void> _confirmClearUpload() async {
    if (_busy || _selectedImages.isEmpty) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('전체 상품 초기화'),
        content: const Text(
          '현재 불러온 사진과 분석 대기 목록을 모두 비울까요?\n저장된 상품은 삭제되지 않습니다.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('취소'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('초기화'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() {
      _selectedImages = [];
      _imageGroups = [];
      _workingDirectory = null;
      _batchStatus = null;
    });
  }

  bool _isBunjangImage(String path) {
    return const {
      '.jpg',
      '.jpeg',
      '.png',
    }.contains(p.extension(path).toLowerCase());
  }
}
