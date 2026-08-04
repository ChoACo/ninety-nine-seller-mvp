import 'dart:async';

import 'package:flutter/material.dart';

import '../models/boundary_learning.dart';
import '../models/hybrid_boundary.dart';
import '../models/local_photo_grouping.dart';
import '../models/photo_asset.dart';
import '../models/photo_grouping_correction.dart';
import '../models/product_analysis_workspace.dart';
import '../models/product_photo_group.dart';
import '../services/fast_local_photo_grouping_service.dart';
import '../services/boundary_learning_service.dart';
import '../services/hybrid_boundary_service.dart';
import '../services/image_processing/image_worker_pool.dart';
import '../services/local_boundary_refinement_service.dart';
import '../services/openrouter/openrouter_credential_store.dart';
import '../services/photo_folder_service.dart';
import '../services/photo_grouping_correction_service.dart';
import '../services/photo_grouping_service.dart';
import '../services/photo_sort_service.dart';
import '../services/thumbnail_service.dart';
import '../widgets/api_status_widget.dart';
import '../widgets/product_photo_group_card.dart';

enum PhotoClassificationStatus {
  folderNotSelected,
  readingFolder,
  noSupportedPhotos,
  tooManyPhotos,
  grouping,
  complete,
  thumbnailWarnings,
  permissionDenied,
  folderMissing,
  error,
}

class MainScreen extends StatefulWidget {
  const MainScreen({
    super.key,
    this.folderService,
    this.thumbnailProvider,
    this.sortService = const PhotoSortService(),
    this.groupEditor = const PhotoGroupEditor(),
    this.fastGroupingService = const FastLocalPhotoGroupingService(),
    this.groupingRefiner,
    this.correctionRepository,
    this.boundaryResolver,
    this.learningRepository,
    this.productWorkspace,
    this.onOpenProductAnalysis,
    this.screenTitle = '사진 자동 분류',
    this.imageWorkerPool,
  });

  final PhotoFolderService? folderService;
  final PhotoThumbnailProvider? thumbnailProvider;
  final PhotoSortService sortService;
  final PhotoGroupEditor groupEditor;
  final FastLocalPhotoGroupingService fastGroupingService;
  final LocalPhotoGroupingRefiner? groupingRefiner;
  final PhotoGroupingCorrectionRepository? correctionRepository;
  final HybridBoundaryResolver? boundaryResolver;
  final BoundaryLearningRepository? learningRepository;
  final ProductAnalysisWorkspace? productWorkspace;
  final VoidCallback? onOpenProductAnalysis;
  final String screenTitle;
  final ImageWorkerPool? imageWorkerPool;

  @override
  State<MainScreen> createState() => _MainScreenState();
}

class _MainScreenState extends State<MainScreen> {
  late final PhotoFolderService _folderService;
  late final PhotoThumbnailProvider _thumbnailProvider;
  late final LocalPhotoGroupingRefiner _groupingRefiner;
  late final PhotoGroupingCorrectionRepository _correctionRepository;
  late final HybridBoundaryResolver _boundaryResolver;
  late final BoundaryLearningRepository _learningRepository;
  late final ImageWorkerPool _imageWorkerPool;
  late final bool _ownsImageWorkerPool;
  PhotoClassificationStatus _status =
      PhotoClassificationStatus.folderNotSelected;
  List<PhotoAsset> _sortedPhotos = const <PhotoAsset>[];
  List<ProductPhotoGroup> _groups = const <ProductPhotoGroup>[];
  List<ProductPhotoGroup> _automaticGroups = const <ProductPhotoGroup>[];
  List<ProductPhotoGroup> _localGroups = const <ProductPhotoGroup>[];
  List<AiBoundaryChange> _aiChanges = const <AiBoundaryChange>[];
  final List<ManualGroupingEdit> _manualEdits = <ManualGroupingEdit>[];
  final Set<String> _thumbnailFailures = <String>{};
  String? _selectedFolderPath;
  String? _statusDetails;
  String? _correctionSessionId;
  int _reviewBoundaryCount = 0;
  int _totalPhotoCount = 0;
  int _classificationRevision = 0;
  int _lastSavedEditCount = 0;
  bool _refinementRunning = false;
  bool _aiRunning = false;
  bool _savingCorrectionLog = false;
  GroupingLearningProfile _learningProfile = builtInPhotoGroupingProfile;
  HybridBoundaryUsage _hybridUsage = const HybridBoundaryUsage();
  List<PhotoAsset>? _countSortedPhotos;
  List<ProductPhotoGroup>? _countGroups;
  List<ProductPhotoGroup>? _countAutomaticGroups;
  int? _userModifiedBoundaryCountCache;

  @override
  void initState() {
    super.initState();
    _folderService = widget.folderService ?? const WindowsPhotoFolderService();
    _ownsImageWorkerPool = widget.imageWorkerPool == null;
    _imageWorkerPool = widget.imageWorkerPool ?? ImageWorkerPool();
    _thumbnailProvider =
        widget.thumbnailProvider ??
        ThumbnailService(workerPool: _imageWorkerPool);
    _groupingRefiner =
        widget.groupingRefiner ??
        LocalBoundaryRefinementService(workerPool: _imageWorkerPool);
    _correctionRepository =
        widget.correctionRepository ?? LocalPhotoGroupingCorrectionService();
    _boundaryResolver =
        widget.boundaryResolver ??
        HybridBoundaryService(
          imageProvider: LocalBoundaryImageProvider(
            workerPool: _imageWorkerPool,
          ),
        );
    _learningRepository =
        widget.learningRepository ?? LocalBoundaryLearningService();
    unawaited(_loadLearningProfile());
  }

  @override
  void dispose() {
    _thumbnailProvider.clear();
    if (_ownsImageWorkerPool) {
      unawaited(_imageWorkerPool.close().catchError((_) {}));
    }
    super.dispose();
  }

  Future<void> _loadLearningProfile() async {
    GroupingLearningProfile profile;
    try {
      final legacy = await _correctionRepository.loadProfile();
      final current = await _learningRepository.loadProfile();
      profile =
          current.schemaVersion >= 2 ||
              current.sampleBoundaryCount > legacy.sampleBoundaryCount
          ? current
          : legacy;
    } on Object {
      profile = builtInPhotoGroupingProfile;
    }
    if (!profile.hasTrainingData) profile = builtInPhotoGroupingProfile;
    if (!mounted) return;
    setState(() => _learningProfile = profile);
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
    _classificationRevision++;
    setState(() {
      _status = PhotoClassificationStatus.readingFolder;
      _statusDetails = null;
      _sortedPhotos = const <PhotoAsset>[];
      _groups = const <ProductPhotoGroup>[];
      _refinementRunning = false;
      _aiRunning = false;
      _automaticGroups = const <ProductPhotoGroup>[];
      _localGroups = const <ProductPhotoGroup>[];
      _aiChanges = const <AiBoundaryChange>[];
      _hybridUsage = const HybridBoundaryUsage();
      _manualEdits.clear();
      _lastSavedEditCount = 0;
      _correctionSessionId = null;
      _thumbnailFailures.clear();
    });
    widget.productWorkspace?.syncGroups(
      const <ProductPhotoGroup>[],
      sourceFolderPath: folderPath,
    );
    _thumbnailProvider.clear();
    try {
      final photos = await _folderService.scanFolder(folderPath);
      if (!mounted) return;
      _totalPhotoCount = photos.length;
      if (photos.length > 500) {
        setState(() {
          _sortedPhotos = const <PhotoAsset>[];
          _groups = const <ProductPhotoGroup>[];
          _status = PhotoClassificationStatus.tooManyPhotos;
          _statusDetails = '사진 ${photos.length}장이 선택되었습니다. 최대 500장까지 지원합니다.';
        });
        _publishAnalysisGroups();
        return;
      }
      final sorted = widget.sortService.sort(photos);
      if (sorted.isEmpty) {
        setState(() {
          _sortedPhotos = const <PhotoAsset>[];
          _groups = const <ProductPhotoGroup>[];
          _totalPhotoCount = 0;
          _status = PhotoClassificationStatus.noSupportedPhotos;
        });
        _publishAnalysisGroups();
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
    if (_sortedPhotos.isEmpty) return;
    final revision = ++_classificationRevision;
    final initial = widget.fastGroupingService.group(
      _sortedPhotos,
      learningProfile: _learningProfile,
    );
    setState(() {
      _groups = initial.groups;
      _automaticGroups = initial.groups;
      _localGroups = initial.groups;
      _aiChanges = const <AiBoundaryChange>[];
      _hybridUsage = HybridBoundaryUsage(
        localConfirmedBoundaries:
            initial.boundaries.length - initial.reviewBoundaryCount,
      );
      _manualEdits.clear();
      _lastSavedEditCount = 0;
      _correctionSessionId =
          '${DateTime.now().toUtc().microsecondsSinceEpoch}-'
          '${_sortedPhotos.length}';
      _reviewBoundaryCount = initial.reviewBoundaryCount;
      _refinementRunning = initial.reviewBoundaryCount > 0;
      _aiRunning = false;
      _status = _thumbnailFailures.isEmpty
          ? PhotoClassificationStatus.complete
          : PhotoClassificationStatus.thumbnailWarnings;
      _statusDetails = null;
    });
    _publishAnalysisGroups();
    if (_refinementRunning) {
      // Let the first visible group enqueue its UI thumbnails before local
      // feature extraction starts using the shared worker pool.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || revision != _classificationRevision) return;
        unawaited(_refineBoundaries(initial, revision));
      });
    }
  }

  Future<void> _refineBoundaries(
    FastLocalGroupingResult initial,
    int revision,
  ) async {
    try {
      final refined = await _groupingRefiner.refine(initial);
      if (!mounted || revision != _classificationRevision) return;
      setState(() {
        if (refined.changed) {
          _groups = refined.groups;
          _automaticGroups = refined.groups;
          _localGroups = refined.groups;
        }
        _reviewBoundaryCount = refined.reviewBoundaryCount;
        _refinementRunning = false;
        _aiRunning = refined.reviewBoundaryCount > 0;
      });
      _publishAnalysisGroups();
      if (revision == _classificationRevision) {
        final local = FastLocalGroupingResult(
          sortedPhotos: initial.sortedPhotos,
          groups: refined.groups,
          boundaries: refined.boundaries,
        );
        if (refined.reviewBoundaryCount > 0) {
          await _resolveAiBoundaries(local, revision);
        } else if (mounted && revision == _classificationRevision) {
          setState(() {
            _hybridUsage = HybridBoundaryUsage(
              localConfirmedBoundaries: refined.boundaries.length,
            );
          });
        }
      }
    } on Object {
      if (!mounted || revision != _classificationRevision) return;
      setState(() {
        _refinementRunning = false;
        _aiRunning = false;
        _statusDetails = '일부 경계 썸네일을 읽지 못해 1차 전역 분류를 유지했습니다.';
      });
    }
  }

  Future<void> _resolveAiBoundaries(
    FastLocalGroupingResult local,
    int revision,
  ) async {
    try {
      final result = await _boundaryResolver.resolve(local);
      if (!mounted || revision != _classificationRevision) return;
      setState(() {
        _localGroups = local.groups;
        _automaticGroups = result.groups;
        _groups = result.groups;
        _aiChanges = result.aiChanges;
        _hybridUsage = result.usage;
        _reviewBoundaryCount = result.reviewBoundaryCount;
        _aiRunning = false;
        if (result.usage.lastError != null) {
          _statusDetails = result.usage.lastError;
        }
      });
      _publishAnalysisGroups();
      if (result.aiChanges.isNotEmpty) {
        unawaited(commitPendingBoundaryLearning(silent: true));
      }
    } on Object catch (error) {
      if (!mounted || revision != _classificationRevision) return;
      setState(() {
        _aiRunning = false;
        _statusDetails =
            'AI 판정 실패로 로컬 결과를 유지했습니다: ${redactSensitiveText(error)}';
      });
    }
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
    _publishAnalysisGroups();
  }

  void _setUnknownFailure(Object error) {
    if (!mounted) return;
    setState(() {
      _groups = const <ProductPhotoGroup>[];
      _status = PhotoClassificationStatus.error;
      _statusDetails = redactSensitiveText(error);
    });
    _publishAnalysisGroups();
  }

  void _reportThumbnailFailure(PhotoAsset photo) {
    if (_thumbnailFailures.add(photo.path) && mounted) {
      setState(() => _status = PhotoClassificationStatus.thumbnailWarnings);
    }
  }

  void _applyManualEdit({
    required ManualGroupingAction action,
    required int groupIndex,
    int? photoIndex,
    required List<ProductPhotoGroup> groups,
  }) {
    if (_sameGrouping(_groups, groups)) return;
    String? photoFileName;
    if (photoIndex != null &&
        groupIndex >= 0 &&
        groupIndex < _groups.length &&
        photoIndex >= 0 &&
        photoIndex < _groups[groupIndex].photos.length) {
      photoFileName = _groups[groupIndex].photos[photoIndex].fileName;
    }
    final edit = ManualGroupingEdit(
      occurredAt: DateTime.now(),
      action: action,
      groupIndex: groupIndex + 1,
      photoIndex: photoIndex == null ? null : photoIndex + 1,
      photoFileName: photoFileName,
      beforeGroupSizes: [for (final group in _groups) group.photos.length],
      afterGroupSizes: [for (final group in groups) group.photos.length],
    );
    _classificationRevision++;
    setState(() {
      _groups = groups;
      _manualEdits.add(edit);
      _reviewBoundaryCount = groups
          .where(
            (group) => group.confidence == PhotoGroupConfidence.reviewRequired,
          )
          .length;
      _refinementRunning = false;
      _aiRunning = false;
      _statusDetails = null;
      _status = _thumbnailFailures.isEmpty
          ? PhotoClassificationStatus.complete
          : PhotoClassificationStatus.thumbnailWarnings;
    });
    _publishAnalysisGroups();
  }

  void _publishAnalysisGroups() {
    widget.productWorkspace?.syncGroups(
      _groups,
      sourceFolderPath: _selectedFolderPath,
    );
  }

  Future<void> _saveCorrectionLog() async {
    if (_savingCorrectionLog ||
        (_manualEdits.length <= _lastSavedEditCount && _aiChanges.isEmpty) ||
        _correctionSessionId == null ||
        _selectedFolderPath == null) {
      return;
    }
    final confirmed =
        await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('수정 로그 저장 및 학습'),
            content: Text(
              '현재 ${_sortedPhotos.length}장의 사진이 ${_groups.length}개 상품으로 '
              '올바르게 수정되었는지 확인해 주세요.\n\n'
              '수정 이력과 최종 그룹을 로컬에 저장하고 다음 자동 분류에 반영합니다.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(context).pop(false),
                child: const Text('취소'),
              ),
              FilledButton(
                key: const Key('confirm-save-correction-log-button'),
                onPressed: () => Navigator.of(context).pop(true),
                child: const Text('저장 및 학습'),
              ),
            ],
          ),
        ) ??
        false;
    if (!confirmed || !mounted) return;

    await commitPendingBoundaryLearning();
  }

  Future<BoundaryLearningCommitResult?> commitPendingBoundaryLearning({
    bool silent = false,
  }) async {
    if (_savingCorrectionLog ||
        _correctionSessionId == null ||
        _selectedFolderPath == null) {
      return null;
    }
    final savedEditCount = _manualEdits.length;
    setState(() => _savingCorrectionLog = true);
    try {
      final result = await _learningRepository.commitPendingBoundaryLearning(
        PendingBoundaryLearning(
          sessionId: _correctionSessionId!,
          sortedPhotos: List<PhotoAsset>.of(_sortedPhotos),
          localGroups: List<ProductPhotoGroup>.of(_localGroups),
          aiGroups: List<ProductPhotoGroup>.of(_automaticGroups),
          currentGroups: List<ProductPhotoGroup>.of(_groups),
          aiChanges: List<AiBoundaryChange>.of(_aiChanges),
        ),
      );
      if (!mounted) return null;
      setState(() {
        _learningProfile = result.profile;
        _lastSavedEditCount = savedEditCount;
        if (result.saved) {
          _statusDetails = '변경된 경계 ${result.recordCount}개를 저장하고 학습했습니다.';
        }
      });
      if (!silent) {
        _showMessage(
          result.saved
              ? '경계 수정 로그 저장 완료 · 다음 자동 분류부터 반영됩니다.'
              : '실제 변경된 상품 경계가 없어 학습 로그를 만들지 않았습니다.',
        );
      }
      return result;
    } on Object catch (error) {
      if (!mounted) return null;
      if (!silent) {
        _showMessage('수정 로그 저장 실패: ${redactSensitiveText(error)}');
      }
      return null;
    } finally {
      if (mounted) setState(() => _savingCorrectionLog = false);
    }
  }

  void _showMessage(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  static bool _sameGrouping(
    List<ProductPhotoGroup> left,
    List<ProductPhotoGroup> right,
  ) {
    if (left.length != right.length) return false;
    for (var groupIndex = 0; groupIndex < left.length; groupIndex++) {
      final leftPhotos = left[groupIndex].photos;
      final rightPhotos = right[groupIndex].photos;
      if (leftPhotos.length != rightPhotos.length) return false;
      for (var photoIndex = 0; photoIndex < leftPhotos.length; photoIndex++) {
        if (leftPhotos[photoIndex].path != rightPhotos[photoIndex].path) {
          return false;
        }
      }
    }
    return true;
  }

  int get _userModifiedBoundaryCount {
    if (!identical(_countSortedPhotos, _sortedPhotos) ||
        !identical(_countGroups, _groups) ||
        !identical(_countAutomaticGroups, _automaticGroups)) {
      final automatic = _boundaryAnswers(_automaticGroups);
      final current = _boundaryAnswers(_groups);
      var count = 0;
      for (final entry in automatic.entries) {
        final answer = current[entry.key];
        if (answer != null && answer != entry.value) count++;
      }
      _countSortedPhotos = _sortedPhotos;
      _countGroups = _groups;
      _countAutomaticGroups = _automaticGroups;
      _userModifiedBoundaryCountCache = count;
    }
    return _userModifiedBoundaryCountCache ?? 0;
  }

  Map<String, bool> _boundaryAnswers(List<ProductPhotoGroup> groups) {
    final membership = <String, int>{
      for (var groupIndex = 0; groupIndex < groups.length; groupIndex++)
        for (final photo in groups[groupIndex].photos) photo.path: groupIndex,
    };
    return <String, bool>{
      for (var index = 1; index < _sortedPhotos.length; index++)
        if (membership.containsKey(_sortedPhotos[index - 1].path) &&
            membership.containsKey(_sortedPhotos[index].path))
          LocalBoundaryCandidate.stableId(
            _sortedPhotos[index - 1],
            _sortedPhotos[index],
          ): membership[_sortedPhotos[index - 1].path] !=
              membership[_sortedPhotos[index].path],
    };
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.screenTitle),
        actions: [
          if (_sortedPhotos.isNotEmpty)
            TextButton.icon(
              key: const Key('restore-auto-groups-button'),
              onPressed: _classifySortedPhotos,
              icon: const Icon(Icons.restore),
              label: const Text('자동 분류로 되돌리기'),
            ),
          const SizedBox(width: 12),
        ],
      ),
      body: Column(
        children: [
          _buildControlPanel(context),
          const Divider(height: 1),
          Expanded(child: _buildBody(context)),
          const Divider(height: 1),
          const ApiStatusWidget(),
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
              OutlinedButton.icon(
                key: const Key('save-correction-log-button'),
                onPressed:
                    !_savingCorrectionLog &&
                        !_refinementRunning &&
                        (_manualEdits.length > _lastSavedEditCount ||
                            _aiChanges.isNotEmpty)
                    ? _saveCorrectionLog
                    : null,
                icon: _savingCorrectionLog
                    ? const SizedBox.square(
                        dimension: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.save_outlined),
                label: Text(
                  _savingCorrectionLog
                      ? '저장 중'
                      : '${_sortedPhotos.length}장 수정 로그 저장·학습',
                ),
              ),
              if (widget.onOpenProductAnalysis != null)
                FilledButton.tonalIcon(
                  key: const Key('open-product-analysis-button'),
                  onPressed: _groups.isEmpty
                      ? null
                      : widget.onOpenProductAnalysis,
                  icon: const Icon(Icons.fact_check_outlined),
                  label: const Text('번장 상품 분석'),
                ),
              _SummaryChip(
                icon: Icons.photo_library_outlined,
                label: '사진 $_totalPhotoCount장',
              ),
              _SummaryChip(
                icon: Icons.inventory_2_outlined,
                label: '상품 그룹 ${_groups.length}개',
              ),
              if (_sortedPhotos.length > 1)
                _SummaryChip(
                  icon: Icons.memory_outlined,
                  label: '로컬 확정 경계 ${_hybridUsage.localConfirmedBoundaries}개',
                ),
              if (_sortedPhotos.length > 1)
                _SummaryChip(
                  icon: Icons.auto_awesome_outlined,
                  label: _aiRunning
                      ? 'AI 판정 중'
                      : 'AI 수정 경계 ${_hybridUsage.aiModifiedBoundaries}개',
                ),
              if (_sortedPhotos.length > 1)
                _SummaryChip(
                  icon: Icons.edit_note_outlined,
                  label: '사용자 수정 경계 $_userModifiedBoundaryCount개',
                ),
              if (_sortedPhotos.length > 1)
                _SummaryChip(
                  icon: Icons.rule_outlined,
                  label: '확인 필요 경계 $_reviewBoundaryCount개',
                ),
              if (_sortedPhotos.length > 1)
                _SummaryChip(
                  icon: Icons.data_usage_outlined,
                  label:
                      'API ${_hybridUsage.apiRequests}회 · 토큰 '
                      '${_hybridUsage.inputTokens}/${_hybridUsage.outputTokens}',
                ),
              if (_sortedPhotos.isNotEmpty &&
                  _learningProfile.samplePhotoCount > 0)
                _SummaryChip(
                  icon: Icons.school_outlined,
                  label: '학습 데이터 ${_learningProfile.samplePhotoCount}장',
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
          Text(
            '로컬 분류를 즉시 표시하고, 남은 경계만 작은 썸네일과 저비용 AI로 판정합니다. '
            'AI가 불확실하면 사용자 확인 대상으로 유지합니다.'
            '${_statusDetails == null ? '' : ' $_statusDetails'}',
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
      case PhotoClassificationStatus.tooManyPhotos:
        return _EmptyState(
          icon: Icons.photo_library_outlined,
          title: '사진 수 제한을 초과했습니다',
          message: _statusDetails ?? '한 폴더에서 최대 500장까지 지원합니다.',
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
              onMergeWithPrevious: () => _applyManualEdit(
                action: ManualGroupingAction.mergeWithPrevious,
                groupIndex: groupIndex,
                groups: widget.groupEditor.mergeWithPrevious(
                  _groups,
                  groupIndex: groupIndex,
                ),
              ),
              onMergeWithNext: () => _applyManualEdit(
                action: ManualGroupingAction.mergeWithNext,
                groupIndex: groupIndex,
                groups: widget.groupEditor.mergeWithNext(
                  _groups,
                  groupIndex: groupIndex,
                ),
              ),
              onSplitBefore: (photoIndex) => _applyManualEdit(
                action: ManualGroupingAction.splitBefore,
                groupIndex: groupIndex,
                photoIndex: photoIndex,
                groups: widget.groupEditor.splitBefore(
                  _groups,
                  groupIndex: groupIndex,
                  photoIndex: photoIndex,
                ),
              ),
              onMoveToPrevious: (photoIndex) => _applyManualEdit(
                action: ManualGroupingAction.moveToPrevious,
                groupIndex: groupIndex,
                photoIndex: photoIndex,
                groups: widget.groupEditor.movePhotoToPrevious(
                  _groups,
                  groupIndex: groupIndex,
                  photoIndex: photoIndex,
                ),
              ),
              onMoveToNext: (photoIndex) => _applyManualEdit(
                action: ManualGroupingAction.moveToNext,
                groupIndex: groupIndex,
                photoIndex: photoIndex,
                groups: widget.groupEditor.movePhotoToNext(
                  _groups,
                  groupIndex: groupIndex,
                  photoIndex: photoIndex,
                ),
              ),
              onDeletePhoto: (photoIndex) => _applyManualEdit(
                action: ManualGroupingAction.removeFromList,
                groupIndex: groupIndex,
                photoIndex: photoIndex,
                groups: widget.groupEditor.removePhotoFromList(
                  _groups,
                  groupIndex: groupIndex,
                  photoIndex: photoIndex,
                ),
              ),
              onDropPhoto:
                  (
                    sourceGroupIndex,
                    sourcePhotoIndex,
                    targetGroupIndex,
                    targetPhotoIndex,
                  ) {
                    _applyManualEdit(
                      action: sourceGroupIndex == targetGroupIndex
                          ? ManualGroupingAction.reorderWithinGroup
                          : ManualGroupingAction.moveByDrag,
                      groupIndex: sourceGroupIndex,
                      photoIndex: sourcePhotoIndex,
                      groups: widget.groupEditor.movePhoto(
                        groups: _groups,
                        sourceGroupIndex: sourceGroupIndex,
                        sourcePhotoIndex: sourcePhotoIndex,
                        targetGroupIndex: targetGroupIndex,
                        targetPhotoIndex: targetPhotoIndex,
                      ),
                    );
                  },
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
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(32),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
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
    PhotoClassificationStatus.tooManyPhotos => '최대 500장 초과',
    PhotoClassificationStatus.grouping => '자동 분류 중',
    PhotoClassificationStatus.complete => '분류 완료',
    PhotoClassificationStatus.thumbnailWarnings => '일부 썸네일 실패',
    PhotoClassificationStatus.permissionDenied => '폴더 접근 권한 오류',
    PhotoClassificationStatus.folderMissing => '선택한 폴더가 사라짐',
    PhotoClassificationStatus.error => '폴더 읽기 오류',
  };
}
