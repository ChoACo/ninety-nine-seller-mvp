library upload_page;

import 'dart:io';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path/path.dart' as p;

import '../models/photo_workflow_rules.dart';
import '../models/workflow_models.dart';
import '../config/sale_profile_storage.dart';
import '../models/season_snapshot.dart';
import '../widgets/cached_thumbnail_image.dart';

part 'upload/widgets/upload_source_controls.part.dart';
part 'upload/widgets/upload_analysis_controls.part.dart';
part 'upload/widgets/season_controls.part.dart';
part 'upload/widgets/upload_batch_summary.part.dart';
part 'upload/widgets/photo_group_list.part.dart';
part 'upload/widgets/photo_group_card.part.dart';

class UploadPage extends StatelessWidget {
  const UploadPage({
    super.key,
    required this.selectedImages,
    required this.imageGroups,
    required this.busy,
    this.analysisBusy,
    required this.workingDirectory,
    required this.seasonSnapshot,
    required this.seasonBusy,
    required this.seasonResetTaps,
    required this.batchStatus,
    required this.onPickFolder,
    required this.onPickFiles,
    required this.onAnalyze,
    this.saleProfile = SaleProfile.general,
    this.onSaleProfileChanged,
    this.recoverableItemCount = 0,
    this.creditRecoveryRequired = false,
    this.recoveryBusy = false,
    this.onContinueRecovered,
    this.onMoveRecoveredToReview,
    this.onCancelRecovered,
    required this.onClearAll,
    required this.analysisPaused,
    required this.analysisCancelled,
    required this.onTogglePause,
    required this.onCancelAnalysis,
    required this.onRefreshSeason,
    required this.onResetSeason,
    required this.onProductCountChanged,
    required this.onMoveFirstToPrevious,
    required this.onMoveLastToNext,
    required this.onSplit,
    required this.onMergeWithNext,
    required this.onRemove,
    required this.onRemoveImage,
    this.onMoveImageToGroup,
  });

  final List<XFile> selectedImages;
  final List<List<XFile>> imageGroups;
  final bool busy;
  final bool? analysisBusy;
  final Directory? workingDirectory;
  final SeasonSnapshot? seasonSnapshot;
  final bool seasonBusy;
  final int seasonResetTaps;
  final String? batchStatus;
  final VoidCallback onPickFolder;
  final VoidCallback onPickFiles;
  final VoidCallback onAnalyze;
  final SaleProfile saleProfile;
  final ValueChanged<SaleProfile>? onSaleProfileChanged;
  final int recoverableItemCount;
  final bool creditRecoveryRequired;
  final bool recoveryBusy;
  final VoidCallback? onContinueRecovered;
  final VoidCallback? onMoveRecoveredToReview;
  final VoidCallback? onCancelRecovered;
  final VoidCallback onClearAll;
  final bool analysisPaused;
  final bool analysisCancelled;
  final VoidCallback onTogglePause;
  final VoidCallback onCancelAnalysis;
  final VoidCallback? onRefreshSeason;
  final VoidCallback? onResetSeason;
  final ValueChanged<int> onProductCountChanged;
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
    final valid = BatchPhotoGrouper.isValid(imageGroups);
    final minCount = (selectedImages.length / BatchPhotoGrouper.maxPhotos)
        .ceil();
    final maxCount = min(
      BatchPhotoGrouper.maxProducts,
      selectedImages.length ~/ BatchPhotoGrouper.minPhotos,
    );
    final possibleCounts = minCount <= maxCount
        ? [for (var count = max(1, minCount); count <= maxCount; count++) count]
        : <int>[];

    return CustomScrollView(
      slivers: [
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(20, 20, 20, 12),
          sliver: SliverToBoxAdapter(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (recoverableItemCount > 0) ...[
                  Card(
                    color: Theme.of(context).colorScheme.tertiaryContainer,
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Icon(
                            creditRecoveryRequired
                                ? Icons.account_balance_wallet_outlined
                                : Icons.restore,
                          ),
                          SizedBox(
                            width: 320,
                            child: Text(
                              creditRecoveryRequired
                                  ? 'OpenAI 크레딧 충전 후 계속할 작업이 $recoverableItemCount개 있습니다.'
                                  : '재부팅 또는 연결 중단 후 계속할 작업이 $recoverableItemCount개 있습니다.',
                            ),
                          ),
                          FilledButton.icon(
                            onPressed: recoveryBusy
                                ? null
                                : onContinueRecovered,
                            icon: recoveryBusy
                                ? const SizedBox(
                                    width: 18,
                                    height: 18,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                    ),
                                  )
                                : const Icon(Icons.play_arrow),
                            label: const Text('작업 계속하기'),
                          ),
                          OutlinedButton(
                            onPressed: recoveryBusy
                                ? null
                                : onMoveRecoveredToReview,
                            child: const Text('검수로 이동'),
                          ),
                          TextButton(
                            onPressed: recoveryBusy ? null : onCancelRecovered,
                            child: const Text('작업 취소'),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                ],
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Wrap(
                      spacing: 12,
                      runSpacing: 8,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        const Text('가격 모드'),
                        SegmentedButton<SaleProfile>(
                          segments: SaleProfile.values
                              .map(
                                (profile) => ButtonSegment<SaleProfile>(
                                  value: profile,
                                  label: Text(profile.label),
                                ),
                              )
                              .toList(growable: false),
                          selected: {saleProfile},
                          showSelectedIcon: false,
                          onSelectionChanged: onSaleProfileChanged == null
                              ? null
                              : (selection) =>
                                    onSaleProfileChanged!(selection.single),
                        ),
                        Text(
                          '분석과 시세 계산 전에 선택하며 마지막 값을 기억합니다.',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                _UploadAnalysisControls(
                  imageGroups: imageGroups,
                  valid: valid,
                  busy: busy,
                  analysisBusy: analysisBusy ?? busy,
                  analysisPaused: analysisPaused,
                  analysisCancelled: analysisCancelled,
                  onAnalyze: onAnalyze,
                  onTogglePause: onTogglePause,
                  onCancelAnalysis: onCancelAnalysis,
                ),
                const SizedBox(height: 16),
                Row(
                  key: const Key('upload-controls-row'),
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      flex: 3,
                      child: _UploadSourceControls(
                        busy: busy,
                        selectedImages: selectedImages,
                        onPickFolder: onPickFolder,
                        onPickFiles: onPickFiles,
                        onClearAll: onClearAll,
                      ),
                    ),
                    const Spacer(),
                    Flexible(
                      flex: 2,
                      child: _SeasonControls(
                        seasonBusy: seasonBusy,
                        seasonResetTaps: seasonResetTaps,
                        onRefreshSeason: onRefreshSeason,
                        onResetSeason: onResetSeason,
                      ),
                    ),
                  ],
                ),
                if (seasonSnapshot != null) ...[
                  const SizedBox(height: 8),
                  Text(
                    '${seasonSnapshot!.summary} · 오늘 자정까지 적용',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
                _UploadBatchSummary(
                  selectedImages: selectedImages,
                  imageGroups: imageGroups,
                  workingDirectory: workingDirectory,
                  possibleCounts: possibleCounts,
                  busy: busy,
                  valid: valid,
                  batchStatus: batchStatus,
                  onProductCountChanged: onProductCountChanged,
                ),
              ],
            ),
          ),
        ),
        _PhotoGroupList(
          imageGroups: imageGroups,
          busy: busy,
          onMoveFirstToPrevious: onMoveFirstToPrevious,
          onMoveLastToNext: onMoveLastToNext,
          onSplit: onSplit,
          onMergeWithNext: onMergeWithNext,
          onRemove: onRemove,
          onRemoveImage: onRemoveImage,
          onMoveImageToGroup: onMoveImageToGroup,
        ),
      ],
    );
  }
}
