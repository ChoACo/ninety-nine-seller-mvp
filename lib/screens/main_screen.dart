import 'package:flutter/material.dart';

import '../models/photo_asset.dart';
import '../models/product_photo_group.dart';
import '../services/openai_credential_store.dart';
import '../services/photo_folder_service.dart';
import '../services/photo_grouping_service.dart';
import '../services/photo_sort_service.dart';
import '../services/thumbnail_service.dart';
import '../widgets/product_photo_group_card.dart';

enum PhotoClassificationStatus {
  folderNotSelected,
  readingFolder,
  noSupportedPhotos,
  grouping,
  complete,
  thumbnailWarnings,
  permissionDenied,
  folderMissing,
  rescanNeeded,
  error,
}

class MainScreen extends StatefulWidget {
  const MainScreen({
    super.key,
    this.folderService,
    this.thumbnailProvider,
    this.sortService = const PhotoSortService(),
    this.groupingService = const PhotoGroupingService(),
    this.groupEditor = const PhotoGroupEditor(),
  });

  final PhotoFolderService? folderService;
  final PhotoThumbnailProvider? thumbnailProvider;
  final PhotoSortService sortService;
  final PhotoGroupingService groupingService;
  final PhotoGroupEditor groupEditor;

  @override
  State<MainScreen> createState() => _MainScreenState();
}

class _MainScreenState extends State<MainScreen> {
  late final PhotoFolderService _folderService;
  late final PhotoThumbnailProvider _thumbnailProvider;
  PhotoClassificationStatus _status =
      PhotoClassificationStatus.folderNotSelected;
  List<PhotoAsset> _sortedPhotos = const <PhotoAsset>[];
  List<ProductPhotoGroup> _groups = const <ProductPhotoGroup>[];
  final Set<String> _thumbnailFailures = <String>{};
  String? _selectedFolderPath;
  String? _statusDetails;
  double _separationSeconds = 90;

  @override
  void initState() {
    super.initState();
    _folderService = widget.folderService ?? const WindowsPhotoFolderService();
    _thumbnailProvider = widget.thumbnailProvider ?? ThumbnailService();
  }

  @override
  void dispose() {
    _thumbnailProvider.clear();
    super.dispose();
  }

  Future<void> _selectFolder() async {
    try {
      final selected = await _folderService.selectFolder();
      if (selected == null || !mounted) return;
      setState(() => _selectedFolderPath = selected);
      await _scanSelectedFolder();
    } on PhotoFolderException catch (error) {
      _setFolderFailure(error);
    } catch (error) {
      _setUnknownFailure(error);
    }
  }

  Future<void> _scanSelectedFolder() async {
    final folderPath = _selectedFolderPath;
    if (folderPath == null) return;
    setState(() {
      _status = PhotoClassificationStatus.readingFolder;
      _statusDetails = null;
      _thumbnailFailures.clear();
    });
    _thumbnailProvider.clear();
    try {
      final photos = await _folderService.scanFolder(folderPath);
      if (!mounted) return;
      final sorted = widget.sortService.sort(photos);
      if (sorted.isEmpty) {
        setState(() {
          _sortedPhotos = const <PhotoAsset>[];
          _groups = const <ProductPhotoGroup>[];
          _status = PhotoClassificationStatus.noSupportedPhotos;
        });
        return;
      }
      setState(() {
        _status = PhotoClassificationStatus.grouping;
        _sortedPhotos = sorted;
      });
      _classifySortedPhotos();
    } on PhotoFolderException catch (error) {
      _setFolderFailure(error);
    } catch (error) {
      _setUnknownFailure(error);
    }
  }

  void _classifySortedPhotos() {
    final groups = widget.groupingService.group(
      _sortedPhotos,
      separationThreshold: Duration(seconds: _separationSeconds.round()),
    );
    setState(() {
      _groups = groups;
      _status = _thumbnailFailures.isEmpty
          ? PhotoClassificationStatus.complete
          : PhotoClassificationStatus.thumbnailWarnings;
      _statusDetails = null;
    });
  }

  void _setFolderFailure(PhotoFolderException error) {
    if (!mounted) return;
    setState(() {
      _groups = const <ProductPhotoGroup>[];
      _statusDetails = error.message;
      _status = switch (error.kind) {
        PhotoFolderFailureKind.permissionDenied =>
          PhotoClassificationStatus.permissionDenied,
        PhotoFolderFailureKind.folderMissing =>
          PhotoClassificationStatus.folderMissing,
        PhotoFolderFailureKind.unreadable => PhotoClassificationStatus.error,
      };
    });
  }

  void _setUnknownFailure(Object error) {
    if (!mounted) return;
    setState(() {
      _groups = const <ProductPhotoGroup>[];
      _status = PhotoClassificationStatus.error;
      _statusDetails = redactSensitiveText(error);
    });
  }

  void _reportThumbnailFailure(PhotoAsset photo) {
    if (_thumbnailFailures.add(photo.path) && mounted) {
      setState(() => _status = PhotoClassificationStatus.thumbnailWarnings);
    }
  }

  void _replaceGroups(List<ProductPhotoGroup> groups) {
    setState(() {
      _groups = groups;
      _status = _thumbnailFailures.isEmpty
          ? PhotoClassificationStatus.complete
          : PhotoClassificationStatus.thumbnailWarnings;
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('사진 자동 분류'),
        actions: [
          if (_sortedPhotos.isNotEmpty)
            TextButton.icon(
              key: const Key('restore-auto-groups-button'),
              onPressed: _classifySortedPhotos,
              icon: const Icon(Icons.restore),
              label: const Text('시간순 원래 분류로 되돌리기'),
            ),
          const SizedBox(width: 12),
        ],
      ),
      body: Column(
        children: [
          _buildControlPanel(context),
          const Divider(height: 1),
          Expanded(child: _buildBody(context)),
        ],
      ),
    );
  }

  Widget _buildControlPanel(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 12, 24, 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 10,
            runSpacing: 10,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              FilledButton.icon(
                key: const Key('select-photo-folder-button'),
                onPressed: _status == PhotoClassificationStatus.readingFolder
                    ? null
                    : _selectFolder,
                icon: const Icon(Icons.folder_open),
                label: const Text('사진 폴더 선택'),
              ),
              OutlinedButton.icon(
                key: const Key('rescan-photo-folder-button'),
                onPressed:
                    _selectedFolderPath == null ||
                        _status == PhotoClassificationStatus.readingFolder
                    ? null
                    : _scanSelectedFolder,
                icon: const Icon(Icons.refresh),
                label: const Text('다시 스캔'),
              ),
              _SummaryChip(
                icon: Icons.photo_library_outlined,
                label: '사진 ${_sortedPhotos.length}장',
              ),
              _SummaryChip(
                icon: Icons.inventory_2_outlined,
                label: '상품 그룹 ${_groups.length}개',
              ),
              _StatusChip(status: _status),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              const Icon(Icons.folder_outlined, size: 18),
              const SizedBox(width: 8),
              Expanded(
                child: SelectableText(
                  _selectedFolderPath ?? '선택한 폴더 없음',
                  key: const Key('selected-photo-folder-path'),
                  maxLines: 2,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              const SizedBox(width: 170, child: Text('상품 간 분리 간격')),
              Expanded(
                child: Slider(
                  key: const Key('separation-threshold-slider'),
                  value: _separationSeconds,
                  min: 30,
                  max: 300,
                  divisions: 18,
                  label: '${_separationSeconds.round()}초',
                  onChanged: (value) {
                    setState(() {
                      _separationSeconds = value;
                      if (_sortedPhotos.isNotEmpty) {
                        _status = PhotoClassificationStatus.rescanNeeded;
                      }
                    });
                  },
                  onChangeEnd: (_) {
                    if (_sortedPhotos.isNotEmpty) _classifySortedPhotos();
                  },
                ),
              ),
              SizedBox(
                width: 70,
                child: Text(
                  '${_separationSeconds.round()}초',
                  textAlign: TextAlign.end,
                ),
              ),
            ],
          ),
          Text(
            '인접 사진의 파일명 촬영 시각 차이가 기준을 넘으면 새 그룹을 시작합니다. '
            '유효하지 않은 파일명 시각은 수정 시각을 사용합니다.',
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
              color: Theme.of(context).colorScheme.secondary,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildBody(BuildContext context) {
    switch (_status) {
      case PhotoClassificationStatus.folderNotSelected:
        return const _EmptyState(
          icon: Icons.add_photo_alternate_outlined,
          title: '사진 폴더를 선택해 주세요',
          message: '선택한 폴더 바로 아래의 JPG, JPEG, PNG, WEBP 사진만 읽습니다.',
        );
      case PhotoClassificationStatus.readingFolder:
        return const _LoadingState(message: '사진 폴더를 읽고 있습니다…');
      case PhotoClassificationStatus.grouping:
        return const _LoadingState(message: '촬영 순서와 시간 간격으로 분류하고 있습니다…');
      case PhotoClassificationStatus.noSupportedPhotos:
        return const _EmptyState(
          icon: Icons.photo_size_select_actual_outlined,
          title: '지원하는 사진이 없습니다',
          message: 'JPG, JPEG, PNG, WEBP 파일이 폴더 바로 아래에 있는지 확인해 주세요.',
        );
      case PhotoClassificationStatus.permissionDenied:
      case PhotoClassificationStatus.folderMissing:
      case PhotoClassificationStatus.error:
        return _EmptyState(
          icon: Icons.error_outline,
          title: _statusLabel(_status),
          message: _statusDetails ?? '사진 폴더를 확인한 뒤 다시 시도해 주세요.',
        );
      case PhotoClassificationStatus.complete:
      case PhotoClassificationStatus.thumbnailWarnings:
      case PhotoClassificationStatus.rescanNeeded:
        return ListView.builder(
          key: const Key('photo-group-list'),
          padding: const EdgeInsets.all(24),
          itemCount: _groups.length,
          itemBuilder: (context, groupIndex) {
            final group = _groups[groupIndex];
            return ProductPhotoGroupCard(
              group: group,
              groupIndex: groupIndex,
              groupCount: _groups.length,
              thumbnailProvider: _thumbnailProvider,
              onMergeWithPrevious: () => _replaceGroups(
                widget.groupEditor.mergeWithPrevious(
                  _groups,
                  groupIndex: groupIndex,
                ),
              ),
              onMergeWithNext: () => _replaceGroups(
                widget.groupEditor.mergeWithNext(
                  _groups,
                  groupIndex: groupIndex,
                ),
              ),
              onSplitBefore: (photoIndex) => _replaceGroups(
                widget.groupEditor.splitBefore(
                  _groups,
                  groupIndex: groupIndex,
                  photoIndex: photoIndex,
                ),
              ),
              onMoveToPrevious: (photoIndex) => _replaceGroups(
                widget.groupEditor.movePhotoToPrevious(
                  _groups,
                  groupIndex: groupIndex,
                  photoIndex: photoIndex,
                ),
              ),
              onMoveToNext: (photoIndex) => _replaceGroups(
                widget.groupEditor.movePhotoToNext(
                  _groups,
                  groupIndex: groupIndex,
                  photoIndex: photoIndex,
                ),
              ),
              onThumbnailFailed: _reportThumbnailFailure,
            );
          },
        );
    }
  }
}

class _SummaryChip extends StatelessWidget {
  const _SummaryChip({required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Chip(
      avatar: Icon(icon, size: 17),
      label: Text(label),
      visualDensity: VisualDensity.compact,
    );
  }
}

class _StatusChip extends StatelessWidget {
  const _StatusChip({required this.status});

  final PhotoClassificationStatus status;

  @override
  Widget build(BuildContext context) {
    return Chip(
      avatar: Icon(
        status == PhotoClassificationStatus.complete
            ? Icons.check_circle_outline
            : Icons.info_outline,
        size: 17,
      ),
      label: Text(_statusLabel(status)),
      visualDensity: VisualDensity.compact,
    );
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState({
    required this.icon,
    required this.title,
    required this.message,
  });

  final IconData icon;
  final String title;
  final String message;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560),
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 64),
              const SizedBox(height: 16),
              Text(title, style: Theme.of(context).textTheme.headlineSmall),
              const SizedBox(height: 8),
              Text(message, textAlign: TextAlign.center),
            ],
          ),
        ),
      ),
    );
  }
}

class _LoadingState extends StatelessWidget {
  const _LoadingState({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const CircularProgressIndicator(),
          const SizedBox(height: 16),
          Text(message),
        ],
      ),
    );
  }
}

String _statusLabel(PhotoClassificationStatus status) {
  return switch (status) {
    PhotoClassificationStatus.folderNotSelected => '폴더 미선택',
    PhotoClassificationStatus.readingFolder => '폴더 읽는 중',
    PhotoClassificationStatus.noSupportedPhotos => '지원 사진 없음',
    PhotoClassificationStatus.grouping => '자동 분류 중',
    PhotoClassificationStatus.complete => '분류 완료',
    PhotoClassificationStatus.thumbnailWarnings => '일부 썸네일 실패',
    PhotoClassificationStatus.permissionDenied => '폴더 접근 권한 오류',
    PhotoClassificationStatus.folderMissing => '선택한 폴더가 사라짐',
    PhotoClassificationStatus.rescanNeeded => '다시 분류 필요',
    PhotoClassificationStatus.error => '폴더 읽기 오류',
  };
}
