library home_screen;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:file_picker/file_picker.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';

import '../config/shop_mode.dart';
import '../config/sale_profile_storage.dart';
import '../catalog/bunjang_category_catalog.dart';
import '../models/bunjang_clothing_size_rules.dart';
import '../models/photo_workflow_rules.dart';
import '../models/product_draft.dart';
import '../models/product_reanalysis_merge.dart';
import '../models/reanalysis_workflow_policy.dart';
import '../models/product_repository.dart';
import '../models/season_snapshot.dart';
import '../models/workflow_models.dart';
import '../services/app_update_service.dart';
import '../services/analysis_errors.dart';
import '../services/bunjang_export_package_service.dart';
import '../services/listing_text_service.dart';
import '../services/openai_credential_store.dart';
import '../services/seller_analysis_workflow_service.dart';
import '../services/seller_ai_gateway.dart';
import '../services/season_service.dart';
import '../services/shop_analysis_coordinator.dart';
import 'admin_screen.dart';
import 'export_page.dart';
import 'product_editor.dart';
import 'review_workspace_page.dart';
import 'saved_page.dart';
import 'upload_page.dart';
import 'workflow_queue_page.dart';

part 'home/dialogs/bunjang_registration_dialog.part.dart';
part 'home/home_state_base.part.dart';
part 'home/actions/home_analysis_actions.part.dart';
part 'home/actions/home_error_formatting.part.dart';
part 'home/actions/home_export_actions.part.dart';
part 'home/actions/home_photo_picker_actions.part.dart';
part 'home/actions/home_product_actions.part.dart';
part 'home/actions/home_season_actions.part.dart';
part 'home/actions/home_shop_mode_actions.part.dart';
part 'home/actions/home_system_actions.part.dart';
part 'home/widgets/admin_shortcut_scope.part.dart';
part 'home/widgets/shop_mode_selector.part.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends _HomeStateBase
    with
        _HomeShopModeActions,
        _HomeSeasonActions,
        _HomePhotoPickerActions,
        _HomeErrorFormatting,
        _HomeProductActions,
        _HomeAnalysisActions,
        _HomeExportActions,
        _HomeSystemActions {
  @override
  Widget build(BuildContext context) {
    final modeProducts = _savedProducts
        .where((product) => product.shopMode == _shopMode)
        .toList(growable: false);
    final reviewProducts = modeProducts
        .where(
          (product) => product.reviewRequired && !product.reanalysisPending,
        )
        .toList(growable: false);
    final modeExportRuns = _exportRuns
        .where((run) => run.batchId?.startsWith('${_shopMode.name}-') ?? false)
        .toList(growable: false);
    Widget buildSavedPage(SavedPageScope scope, String key) => SavedPage(
      key: ValueKey('saved-${_shopMode.name}-$key'),
      initialScope: scope,
      products: modeProducts,
      onEdit: _editProduct,
      onDelete: _deleteProduct,
      onToggleReviewRequired: _toggleProductReviewRequired,
      selectedReviewProductId: _selectedReviewProductId,
      onReviewProductSelected: (product) =>
          setState(() => _selectedReviewProductId = product?.id),
      onRegisterReviewProduct: _registerReviewProduct,
      onReanalyzeSelected: _reanalyzeSavedProducts,
      onMoveSelectedToReview: _moveSelectedToReview,
      onMoveSelectedToReady: _moveSelectedToReady,
      onCancelReanalysisSelected: _cancelReanalysisSelected,
      reanalysisBusy: _reanalysisBusy,
      reanalysisPaused: _reanalysisPaused,
      onToggleReanalysisPause: _toggleReanalysisPause,
      onStopReanalysis: () => unawaited(_stopReanalysis()),
    );

    final uploadPage = UploadPage(
      key: ValueKey('upload-$_pageIndex'),
      selectedImages: _selectedImages,
      imageGroups: _imageGroups,
      busy: _busy || _reanalysisBusy,
      analysisBusy: _mainAnalysisBusy,
      workingDirectory: _workingDirectory,
      seasonSnapshot: _seasonSnapshot,
      seasonBusy: _seasonBusy,
      seasonResetTaps: _seasonResetTaps,
      batchStatus: _batchStatus,
      onPickFolder: _pickFolder,
      onPickFiles: _pickImageFiles,
      onAnalyze: _analyze,
      saleProfile: _saleProfile,
      onSaleProfileChanged: _busy || _reanalysisBusy
          ? null
          : _changeSaleProfile,
      recoverableItemCount: _recoverableItems.length,
      creditRecoveryRequired: _recoverableItems.any(
        (item) => item.status == WorkItemStatus.pausedCreditRequired,
      ),
      recoveryBusy: _workflowRecoveryBusy,
      onContinueRecovered: _recoverableItems.isEmpty
          ? null
          : _continueRecoveredWork,
      onMoveRecoveredToReview: _recoverableItems.isEmpty
          ? null
          : _moveRecoveredToReview,
      onCancelRecovered: _recoverableItems.isEmpty
          ? null
          : _cancelRecoveredWork,
      onClearAll: _confirmClearUpload,
      analysisPaused: _analysisPaused,
      analysisCancelled: _analysisCancelled,
      onTogglePause: _toggleAnalysisPause,
      onCancelAnalysis: _cancelAnalysis,
      onRefreshSeason:
          _busy ||
              _reanalysisBusy ||
              _seasonBusy ||
              _seasonSnapshot?.isCurrentDay == true
          ? null
          : _refreshSeason,
      onResetSeason: _busy || _reanalysisBusy || _seasonBusy
          ? null
          : _tapSeasonCacheControl,
      onProductCountChanged: _setProductCount,
      onMoveFirstToPrevious: _moveFirstToPrevious,
      onMoveLastToNext: _moveLastToNext,
      onSplit: _splitGroup,
      onMergeWithNext: _mergeWithNext,
      onRemove: _removeGroup,
      onRemoveImage: _removeImageFromGroup,
      onMoveImageToGroup: _moveImageToGroup,
    );
    final page = switch (_pageIndex) {
      0 || 1 => uploadPage,
      2 => WorkflowQueuePage(
        items: _recoverableItems,
        busy: _workflowRecoveryBusy,
        onContinue: _continueRecoveredWork,
        onMoveToReview: _moveRecoveredToReview,
        onCancel: _cancelRecoveredWork,
      ),
      3 => ReviewWorkspacePage(
        products: reviewProducts,
        repository: _repo,
        selectedProductId: _selectedReviewProductId,
        onSelected: (product) =>
            setState(() => _selectedReviewProductId = product?.id),
        onSave: (original, updated, reason) => _saveDraft(
          updated,
          previous: original.copy(),
          manualReason: reason,
        ),
        onRegister: _registerReviewProduct,
        onDelete: _deleteProduct,
      ),
      4 => buildSavedPage(SavedPageScope.ready, 'ready'),
      5 => ExportPage(
        products: modeProducts,
        runs: modeExportRuns,
        busy: _busy || _reanalysisBusy,
        lastPath: _lastExcelPath,
        onExport: _exportExcel,
        onOpen: _openExportFolder,
        onRecreate: _recreateExport,
        onClear: _clearProducts,
      ),
      6 => buildSavedPage(SavedPageScope.review, 'problems'),
      _ => AdminScreen(repository: _repo),
    };

    return AdminShortcutScope(
      onOpenAdmin: () => unawaited(_openAdmin()),
      child: Scaffold(
        body: Column(
          children: [
            Material(
              color: Theme.of(context).colorScheme.surfaceContainer,
              child: SafeArea(
                bottom: false,
                minimum: const EdgeInsets.all(8),
                child: Wrap(
                  spacing: 12,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    const _BrandBanner(),
                    SizedBox(
                      width: 440,
                      child: _ShopModeSelector(
                        selectedMode: _shopMode,
                        onSelectionChanged:
                            _busy || _reanalysisBusy || _shopModeLoading
                            ? null
                            : (selection) => _changeShopMode(selection.first),
                      ),
                    ),
                    if (Platform.isWindows)
                      SizedBox(
                        height: 44,
                        child: FilledButton.tonalIcon(
                          onPressed: _updateLaunching || _updateChecking
                              ? null
                              : _confirmAndStartUpdate,
                          icon: _updateLaunching || _updateChecking
                              ? const SizedBox(
                                  width: 18,
                                  height: 18,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : const Icon(Icons.system_update_alt),
                          label: Text(
                            _availableUpdate == null
                                ? '업데이트 확인'
                                : 'v${_availableUpdate!.version.versionName} 업데이트',
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            Expanded(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final extended = constraints.maxWidth >= 1100;
                  return Row(
                    children: [
                      NavigationRail(
                        extended: extended,
                        minExtendedWidth: 220,
                        selectedIndex: _pageIndex,
                        onDestinationSelected: (index) =>
                            setState(() => _pageIndex = index),
                        labelType: extended
                            ? NavigationRailLabelType.none
                            : NavigationRailLabelType.selected,
                        destinations: [
                          for (var index = 0; index < _pages.length; index++)
                            NavigationRailDestination(
                              icon: Tooltip(
                                message: _pages[index],
                                child: Icon(_workspaceIcons[index]),
                              ),
                              selectedIcon: Icon(
                                _workspaceSelectedIcons[index],
                              ),
                              label: Text(_pages[index]),
                            ),
                        ],
                      ),
                      const VerticalDivider(width: 1),
                      Expanded(child: page),
                    ],
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _BrandBanner extends StatelessWidget {
  const _BrandBanner();

  @override
  Widget build(BuildContext context) {
    return Semantics(
      image: true,
      label: '나인티 나인 빈티지',
      child: ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: ColoredBox(
          color: Colors.black,
          child: SizedBox(
            width: 210,
            height: 56,
            child: Image.asset(
              'assets/branding/brand-banner.png',
              fit: BoxFit.cover,
              filterQuality: FilterQuality.high,
              errorBuilder: (context, error, stackTrace) => const Center(
                child: Text(
                  'NINETY',
                  style: TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 2,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

const _workspaceIcons = <IconData>[
  Icons.inbox_outlined,
  Icons.photo_library_outlined,
  Icons.pending_actions_outlined,
  Icons.fact_check_outlined,
  Icons.inventory_2_outlined,
  Icons.history_outlined,
  Icons.rule_folder_outlined,
  Icons.settings_outlined,
];

const _workspaceSelectedIcons = <IconData>[
  Icons.inbox,
  Icons.photo_library,
  Icons.pending_actions,
  Icons.fact_check,
  Icons.inventory_2,
  Icons.history,
  Icons.rule_folder,
  Icons.settings,
];
