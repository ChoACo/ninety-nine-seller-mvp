part of '../../home_screen.dart';

mixin _HomeAnalysisActions on _HomeStateBase, _HomeErrorFormatting {
  void _toggleAnalysisPause() {
    if (!_mainAnalysisBusy || _analysisCancelled) return;
    setState(() {
      _analysisPaused = !_analysisPaused;
      if (_analysisPaused) {
        _analysisResume = Completer<void>();
        _batchStatus = '현재 상품 완료 후 분석을 일시정지합니다.';
      } else {
        _analysisResume?.complete();
        _analysisResume = null;
        _batchStatus = '분석을 재개합니다.';
      }
    });
  }

  void _cancelAnalysis() {
    if (!_mainAnalysisBusy || _analysisCancelled) return;
    setState(() {
      _analysisCancelled = true;
      _analysisPaused = false;
      _batchStatus = '분석 중단 요청됨 · 현재 상품을 안전하게 마무리하는 중';
    });
    _analysisResume?.complete();
    _analysisResume = null;
  }

  void _syncSelectedImages() {
    _selectedImages = _imageGroups.expand((group) => group).toList();
  }

  void _setProductCount(int productCount) {
    if (productCount < 1 || productCount > BatchPhotoGrouper.maxProducts) {
      return;
    }
    final baseSize = _selectedImages.length ~/ productCount;
    final extraPhotos = _selectedImages.length % productCount;
    if (baseSize < BatchPhotoGrouper.minPhotos ||
        baseSize + (extraPhotos > 0 ? 1 : 0) > BatchPhotoGrouper.maxPhotos) {
      return;
    }

    final groups = <List<XFile>>[];
    var offset = 0;
    for (var index = 0; index < productCount; index++) {
      final size = baseSize + (index < extraPhotos ? 1 : 0);
      groups.add(_selectedImages.sublist(offset, offset + size));
      offset += size;
    }
    setState(() => _imageGroups = groups);
  }

  void _moveFirstToPrevious(int index) {
    if (index <= 0 ||
        _imageGroups[index].length <= BatchPhotoGrouper.minPhotos ||
        _imageGroups[index - 1].length >= BatchPhotoGrouper.maxPhotos) {
      return;
    }
    setState(() {
      _imageGroups[index - 1].add(_imageGroups[index].removeAt(0));
      _syncSelectedImages();
    });
  }

  void _moveLastToNext(int index) {
    if (index >= _imageGroups.length - 1 ||
        _imageGroups[index].length <= BatchPhotoGrouper.minPhotos ||
        _imageGroups[index + 1].length >= BatchPhotoGrouper.maxPhotos) {
      return;
    }
    setState(() {
      _imageGroups[index + 1].insert(0, _imageGroups[index].removeLast());
      _syncSelectedImages();
    });
  }

  void _splitGroup(int index) {
    final group = _imageGroups[index];
    if (group.length < BatchPhotoGrouper.minPhotos * 2 ||
        _imageGroups.length >= BatchPhotoGrouper.maxProducts) {
      return;
    }
    final splitAt = group.length ~/ 2;
    setState(() {
      _imageGroups.replaceRange(index, index + 1, [
        group.sublist(0, splitAt),
        group.sublist(splitAt),
      ]);
      _syncSelectedImages();
    });
  }

  void _mergeWithNext(int index) {
    if (index >= _imageGroups.length - 1 ||
        _imageGroups[index].length + _imageGroups[index + 1].length >
            BatchPhotoGrouper.maxPhotos) {
      return;
    }
    setState(() {
      _imageGroups[index].addAll(_imageGroups[index + 1]);
      _imageGroups.removeAt(index + 1);
      _syncSelectedImages();
    });
  }

  void _removeGroup(int index) {
    setState(() {
      _imageGroups.removeAt(index);
      _syncSelectedImages();
    });
  }

  void _removeImageFromGroup(int groupIndex, int imageIndex) {
    if (_busy ||
        _reanalysisBusy ||
        groupIndex < 0 ||
        groupIndex >= _imageGroups.length ||
        imageIndex < 0 ||
        imageIndex >= _imageGroups[groupIndex].length) {
      return;
    }

    final group = _imageGroups[groupIndex];
    if (!BatchPhotoGrouper.canRemovePhoto(group.length)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            '상품 묶음에는 최소 ${BatchPhotoGrouper.minPhotos}장의 사진이 필요합니다.',
          ),
        ),
      );
      return;
    }

    setState(() {
      group.removeAt(imageIndex);
      _syncSelectedImages();
    });
  }

  void _moveImageToGroup(
    int sourceGroupIndex,
    int sourceImageIndex,
    int targetGroupIndex,
    XFile image,
  ) {
    if (_busy ||
        _reanalysisBusy ||
        sourceGroupIndex < 0 ||
        sourceGroupIndex >= _imageGroups.length ||
        sourceImageIndex < 0 ||
        sourceImageIndex >= _imageGroups[sourceGroupIndex].length ||
        targetGroupIndex < 0 ||
        targetGroupIndex >= _imageGroups.length) {
      return;
    }
    final currentImage = _imageGroups[sourceGroupIndex][sourceImageIndex];
    if (!identical(currentImage, image) || currentImage.path != image.path) {
      return;
    }

    final validation = BatchPhotoGrouper.validatePhotoMove(
      sourceGroupIndex: sourceGroupIndex,
      targetGroupIndex: targetGroupIndex,
      sourcePhotoCount: _imageGroups[sourceGroupIndex].length,
      targetPhotoCount: _imageGroups[targetGroupIndex].length,
    );
    switch (validation) {
      case PhotoGroupMoveValidation.sameGroup:
        return;
      case PhotoGroupMoveValidation.sourceWouldBeTooSmall:
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              '사진을 이동하면 출발 상품 묶음이 최소 ${BatchPhotoGrouper.minPhotos}장 미만이 됩니다.',
            ),
          ),
        );
        return;
      case PhotoGroupMoveValidation.targetWouldBeTooLarge:
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              '도착 상품 묶음에는 최대 ${BatchPhotoGrouper.maxPhotos}장까지만 넣을 수 있습니다.',
            ),
          ),
        );
        return;
      case PhotoGroupMoveValidation.allowed:
        break;
    }

    setState(() {
      final movedImage = _imageGroups[sourceGroupIndex].removeAt(
        sourceImageIndex,
      );
      _imageGroups[targetGroupIndex].add(movedImage);
      _syncSelectedImages();
    });
  }

  Future<void> _continueRecoveredWork() async {
    if (_workflowRecoveryBusy || _busy || _reanalysisBusy) return;
    final pending = List<WorkItem>.of(_recoverableItems);
    if (pending.isEmpty) return;
    setState(() {
      _workflowRecoveryBusy = true;
      _busy = true;
      _mainAnalysisBusy = true;
      _batchStatus = '중단된 작업을 확인하고 있습니다.';
    });
    var completed = 0;
    try {
      for (var index = 0; index < pending.length; index++) {
        final item = pending[index];
        final batch = await _repo.getWorkBatch(item.batchId);
        if (batch == null || batch.shopMode != _shopMode) continue;
        final photos = await _repo.listWorkItemPhotos(workItemId: item.id);
        if (photos.isEmpty ||
            photos.length > BatchPhotoGrouper.maxPhotos ||
            photos.any((photo) => !File(photo.path).existsSync())) {
          throw StateError('${item.id}: 보존된 사진을 확인할 수 없습니다.');
        }
        if (mounted) {
          setState(() {
            _batchStatus =
                '${index + 1}/${pending.length} 중단 작업 계속하기 · ${photos.length}장';
          });
        }
        final drafts = await _analysisCoordinator.analyze(
          photos.map((photo) => XFile(photo.path)).toList(growable: false),
          1,
          season: _seasonSnapshot,
          repository: _repo,
          saleProfile: batch.saleProfile,
        );
        if (drafts.isEmpty) throw StateError('${item.id}: 재개 결과가 없습니다.');
        completed++;
      }
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('$completed개 중단 작업을 이어서 처리했습니다.')),
        );
      }
    } catch (error, stackTrace) {
      debugPrint('중단 작업 재개 실패: $error');
      debugPrintStack(stackTrace: stackTrace);
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(_safeErrorText(error))));
      }
    } finally {
      await _loadSaved();
      if (mounted) {
        setState(() {
          _workflowRecoveryBusy = false;
          _busy = false;
          _mainAnalysisBusy = false;
          _batchStatus = null;
        });
      }
    }
  }

  Future<void> _moveRecoveredToReview() async {
    if (_workflowRecoveryBusy || _recoverableItems.isEmpty) return;
    setState(() => _workflowRecoveryBusy = true);
    try {
      await _repo.disposeRecoverableWorkItems(
        workItemIds: _recoverableItems.map((item) => item.id).toSet(),
        disposition: WorkItemStatus.needsReview,
      );
      await _loadSaved();
      if (mounted) {
        setState(() => _pageIndex = 1);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('중단 작업을 검수 필요 상태로 이동했습니다.')),
        );
      }
    } finally {
      if (mounted) setState(() => _workflowRecoveryBusy = false);
    }
  }

  Future<void> _cancelRecoveredWork() async {
    if (_workflowRecoveryBusy || _recoverableItems.isEmpty) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('중단 작업 취소'),
        content: const Text('작업 기록과 관리 사진은 보존하고, 자동 분석 재개만 취소합니다.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('돌아가기'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('작업 취소'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _workflowRecoveryBusy = true);
    try {
      await _repo.disposeRecoverableWorkItems(
        workItemIds: _recoverableItems.map((item) => item.id).toSet(),
        disposition: WorkItemStatus.cancelled,
      );
      await _loadSaved();
    } finally {
      if (mounted) setState(() => _workflowRecoveryBusy = false);
    }
  }

  void _toggleReanalysisPause() {
    if (!_reanalysisBusy || _reanalysisStopRequested) return;
    setState(() {
      _reanalysisPaused = !_reanalysisPaused;
      if (_reanalysisPaused) {
        _reanalysisResume = Completer<void>();
      } else {
        final resume = _reanalysisResume;
        if (resume != null && !resume.isCompleted) resume.complete();
        _reanalysisResume = null;
      }
    });
  }

  Future<void> _refreshReanalysisProducts() async {
    try {
      await _loadSaved();
    } catch (error, stackTrace) {
      debugPrint('재분석 상태 목록 새로고침 실패: $error');
      debugPrintStack(stackTrace: stackTrace);
    }
  }

  Future<void> _stopReanalysis() async {
    if (!_reanalysisBusy || _reanalysisStopRequested) return;
    final mode = _activeReanalysisMode;
    final ids = Set<String>.of(_activeReanalysisIds);
    setState(() {
      _reanalysisStopRequested = true;
      _reanalysisPaused = false;
      _cancelledReanalysisIds.addAll(ids);
    });
    final resume = _reanalysisResume;
    if (resume != null && !resume.isCompleted) resume.complete();
    _reanalysisResume = null;

    if (mode == null || ids.isEmpty) return;
    try {
      await _repo.returnReanalysisToReview(
        ids: ids,
        shopMode: mode,
        reason: '사용자 재분석 중단',
      );
      await _loadSaved();
    } catch (error, stackTrace) {
      debugPrint('재분석 중단 상태 저장 실패: $error');
      debugPrintStack(stackTrace: stackTrace);
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('재분석 중단 처리에 실패했습니다: $error')));
      }
    }
  }

  Future<void> _cancelReanalysisSelected(Set<String> productIds) async {
    final requestedIds = Set<String>.of(productIds);
    if (requestedIds.isEmpty) return;
    final mode = _shopMode;
    final ids = _savedProducts
        .where(
          (product) =>
              requestedIds.contains(product.id) &&
              product.shopMode == mode &&
              ReanalysisWorkflowPolicy.canCancel(
                pending: product.reanalysisPending,
                workflowBusy: _reanalysisBusy,
                active: _activeReanalysisIds.contains(product.id),
              ),
        )
        .map((product) => product.id)
        .toSet();
    if (ids.isEmpty) return;

    _cancelledReanalysisIds.addAll(ids);
    await _repo.returnReanalysisToReview(
      ids: ids,
      shopMode: mode,
      reason: '사용자 재분석 중단',
    );
    _activeReanalysisIds.removeAll(ids);
    if (ReanalysisWorkflowPolicy.shouldStopAfterCancellation(
      workflowBusy: _reanalysisBusy,
      remainingActiveCount: _activeReanalysisIds.length,
    )) {
      if (mounted) {
        setState(() {
          _reanalysisStopRequested = true;
          _reanalysisPaused = false;
        });
      } else {
        _reanalysisStopRequested = true;
        _reanalysisPaused = false;
      }
      final resume = _reanalysisResume;
      if (resume != null && !resume.isCompleted) resume.complete();
      _reanalysisResume = null;
    }
    await _loadSaved();
  }

  Future<void> _moveSelectedToReview(Set<String> productIds) async {
    final ids = Set<String>.of(productIds);
    if (ids.isEmpty) return;
    final affected = await _repo.moveProductsToReview(
      ids: ids,
      shopMode: _shopMode,
    );
    await _loadSaved();
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('$affected개 상품을 상품 분석 필요로 이동했습니다.')),
      );
    }
  }

  Future<void> _moveSelectedToReady(Set<String> productIds) async {
    final ids = Set<String>.of(productIds);
    if (ids.isEmpty) return;
    final affected = await _repo.moveProductsToReady(
      ids: ids,
      shopMode: _shopMode,
    );
    await _loadSaved();
    if (mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('$affected개 상품을 등록 가능으로 이동했습니다.')));
    }
  }

  Future<void> _reanalyzeSavedProducts(Set<String> productIds) async {
    if (_mainAnalysisBusy) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('메인 상품 분석이 진행 중입니다. 완료 후 시도해 주세요.')),
      );
      return;
    }
    if (_busy) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('다른 작업이 진행 중입니다. 완료 후 시도해 주세요.')),
      );
      return;
    }
    if (_reanalysisBusy) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('상품 재분석이 이미 진행 중입니다.')));
      return;
    }

    final requestedIds = Set<String>.of(productIds);
    if (requestedIds.isEmpty) return;
    final requestedMode = _shopMode;
    final selectedProducts = _savedProducts
        .where(
          (product) =>
              requestedIds.contains(product.id) &&
              product.shopMode == requestedMode &&
              product.reviewRequired &&
              !product.reanalysisPending,
        )
        .toList(growable: false);
    final excludedCount = requestedIds.length - selectedProducts.length;
    if (selectedProducts.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('상품 분석 필요 탭에서 재분석할 상품을 찾을 수 없습니다.')),
      );
      return;
    }

    final selectedIds = selectedProducts.map((product) => product.id).toSet();
    var updatedCount = 0;
    var readyCount = 0;
    var reviewResultCount = 0;
    final errors = <String>[];
    setState(() {
      _reanalysisBusy = true;
      _reanalysisPaused = false;
      _reanalysisStopRequested = false;
      _reanalysisResume = null;
      _activeReanalysisMode = requestedMode;
      _activeReanalysisIds
        ..clear()
        ..addAll(selectedIds);
      _cancelledReanalysisIds.clear();
    });

    try {
      final marked = await _repo.markReanalysisPending(
        ids: selectedIds,
        shopMode: requestedMode,
      );
      if (marked != selectedProducts.length) {
        throw StateError('선택한 상품 중 일부의 재분석 상태를 변경하지 못했습니다.');
      }
      await _loadSaved();

      for (var index = 0; index < selectedProducts.length; index++) {
        final existing = selectedProducts[index];
        if (_reanalysisStopRequested) break;
        if (_cancelledReanalysisIds.contains(existing.id)) continue;
        if (_reanalysisPaused) {
          await _reanalysisResume?.future;
        }
        if (_reanalysisStopRequested) break;
        if (_cancelledReanalysisIds.contains(existing.id)) continue;

        var stage = '원본 사진 확인';
        try {
          if (_shopMode != requestedMode ||
              _analysisCoordinator.currentMode != requestedMode) {
            throw StateError('재분석 중 판매처 모드가 변경되었습니다.');
          }
          if (existing.imagePaths.isEmpty) {
            throw const FormatException('재분석할 원본 사진이 없습니다.');
          }
          final images = await _prepareImages(
            existing.imagePaths.map(XFile.new).toList(growable: false),
          );

          stage = 'AI 재분석';
          final drafts = await _analysisCoordinator.analyze(
            images,
            1,
            season: _seasonSnapshot,
            repository: _repo,
            saleProfile: _saleProfile,
          );
          if (drafts.length != 1) {
            throw const FormatException('AI가 상품 하나의 재분석 결과를 반환하지 않았습니다.');
          }

          // A stop or per-item cancellation may arrive while the API request is
          // in flight. Re-check immediately before the only result write.
          if (_reanalysisStopRequested ||
              _cancelledReanalysisIds.contains(existing.id)) {
            await _repo.returnReanalysisToReview(
              ids: {existing.id},
              shopMode: requestedMode,
              reason: '사용자 재분석 중단',
            );
            _activeReanalysisIds.remove(existing.id);
            await _refreshReanalysisProducts();
            continue;
          }

          stage = '기존 상품 DB 갱신';
          final replacement = ProductReanalysisMerge.merge(
            existing: existing,
            analyzed: drafts.single,
          )..reanalysisPending = false;
          final completed = await _repo.completePendingReanalysis(replacement);
          final cancelledAfterWrite =
              _reanalysisStopRequested ||
              _cancelledReanalysisIds.contains(existing.id);
          if (cancelledAfterWrite) {
            await _repo.returnReanalysisToReview(
              ids: {existing.id},
              shopMode: requestedMode,
              reason: '사용자 재분석 중단',
            );
            _activeReanalysisIds.remove(existing.id);
            await _refreshReanalysisProducts();
            continue;
          }
          _activeReanalysisIds.remove(existing.id);
          if (completed) {
            updatedCount++;
            if (replacement.reviewRequired) {
              reviewResultCount++;
            } else {
              readyCount++;
            }
          }
          await _refreshReanalysisProducts();
        } catch (error, stackTrace) {
          final cancelled =
              _reanalysisStopRequested ||
              _cancelledReanalysisIds.contains(existing.id);
          final workflowError = error is AnalysisWorkflowException
              ? error
              : AnalysisWorkflowException(stage, error);
          if (!cancelled) {
            debugPrint('상품 ${existing.id} 재분석 실패: $workflowError');
            debugPrintStack(stackTrace: stackTrace);
            errors.add(
              '${index + 1}번(${existing.title}): ${_friendlyAiError(workflowError)}',
            );
          }
          await _repo.returnReanalysisToReview(
            ids: {existing.id},
            shopMode: requestedMode,
            reason: cancelled
                ? '사용자 재분석 중단'
                : 'AI 재분석 실패: ${_safeErrorText(error)}',
          );
          _activeReanalysisIds.remove(existing.id);
          await _refreshReanalysisProducts();
          if (!cancelled && _isFatalBatchError(workflowError)) break;
        }
      }
    } catch (error, stackTrace) {
      debugPrint('상품 재분석 시작 실패: $error');
      debugPrintStack(stackTrace: stackTrace);
      errors.add('재분석 시작: ${_safeErrorText(error)}');
    } finally {
      final remainingIds = Set<String>.of(_activeReanalysisIds);
      if (remainingIds.isNotEmpty) {
        try {
          await _repo.returnReanalysisToReview(
            ids: remainingIds,
            shopMode: requestedMode,
            reason: _reanalysisStopRequested ? '사용자 재분석 중단' : 'AI 재분석이 완료되지 않음',
          );
        } catch (error, stackTrace) {
          debugPrint('미완료 재분석 상태 복구 실패: $error');
          debugPrintStack(stackTrace: stackTrace);
          errors.add('미완료 상태 복구: ${_safeErrorText(error)}');
        }
      }
      try {
        await _loadSaved();
      } catch (error, stackTrace) {
        debugPrint('재분석 후 상품 목록 새로고침 실패: $error');
        debugPrintStack(stackTrace: stackTrace);
        errors.add('상품 목록 새로고침: ${_safeErrorText(error)}');
      }
      if (mounted) {
        setState(() {
          _reanalysisBusy = false;
          _reanalysisPaused = false;
          _reanalysisStopRequested = false;
          _reanalysisResume = null;
          _activeReanalysisMode = null;
          _activeReanalysisIds.clear();
          _cancelledReanalysisIds.clear();
        });
      }
    }

    if (!mounted) return;
    final failedCount = selectedProducts.length - updatedCount;
    final summary = errors.isEmpty && excludedCount == 0
        ? '$updatedCount개 재분석 완료 · 등록 가능 $readyCount개, 분석 필요 $reviewResultCount개'
        : '$updatedCount개 완료, ${failedCount + excludedCount}개 중단·실패 또는 제외'
              '${errors.isEmpty ? '' : '\n${errors.first}'}';
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(summary)));
  }

  Future<void> _analyze() async {
    if (_reanalysisBusy) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('상품 재분석이 진행 중입니다. 완료 후 시도해 주세요.')),
      );
      return;
    }
    if (_busy) return;
    if (!BatchPhotoGrouper.isValid(_imageGroups)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            '모든 상품 묶음을 ${BatchPhotoGrouper.minPhotos}~${BatchPhotoGrouper.maxPhotos}장으로 맞춰 주세요.',
          ),
        ),
      );
      return;
    }

    final groups = _imageGroups.map((group) => [...group]).toList();
    final remainingGroups = <List<XFile>>[];
    final errors = <String>[];
    var savedCount = 0;
    setState(() {
      _busy = true;
      _mainAnalysisBusy = true;
      _analysisPaused = false;
      _analysisCancelled = false;
      _analysisResume = null;
      _batchStatus = '총 ${groups.length}개 상품 분석을 시작합니다.';
    });

    for (var index = 0; index < groups.length; index++) {
      if (_analysisCancelled) {
        remainingGroups.addAll(groups.skip(index));
        break;
      }
      var stage = '사진 확인';
      try {
        if (mounted) {
          setState(() {
            _batchStatus =
                '${index + 1}/${groups.length} 상품 사진 확인 중 (${groups[index].length}장)';
          });
        }
        final images = await _prepareImages(groups[index]);
        stage = 'AI 사진 분석';
        if (mounted) {
          setState(() {
            _batchStatus = '${index + 1}/${groups.length} 상품 AI 분석 중';
          });
        }
        final drafts = await _analysisCoordinator.analyze(
          images,
          1,
          season: _seasonSnapshot,
          repository: _repo,
          saleProfile: _saleProfile,
        );
        if (drafts.isEmpty) {
          throw const FormatException('AI가 상품 정보를 반환하지 않았습니다.');
        }
        stage = '상품 DB 저장';
        await _repo.save(drafts.first);
        savedCount++;
      } catch (error, stackTrace) {
        final workflowError = error is AnalysisWorkflowException
            ? error
            : AnalysisWorkflowException(stage, error);
        debugPrint('상품 ${index + 1} AI 분석 실패: $workflowError');
        debugPrintStack(stackTrace: stackTrace);
        errors.add('${index + 1}번: ${_friendlyAiError(workflowError)}');
        remainingGroups.add(groups[index]);
        if (_isFatalBatchError(workflowError)) {
          remainingGroups.addAll(groups.skip(index + 1));
          break;
        }
      }
      if (_analysisCancelled) {
        remainingGroups.addAll(groups.skip(index + 1));
        break;
      }
      if (_analysisPaused && index + 1 < groups.length) {
        if (mounted) {
          setState(() => _batchStatus = '일시정지됨 · 재개를 누르면 다음 상품을 분석합니다.');
        }
        await _analysisResume?.future;
      }
    }

    try {
      await _loadSaved();
    } catch (error, stackTrace) {
      debugPrint('상품 목록 새로고침 실패: $error');
      debugPrintStack(stackTrace: stackTrace);
      errors.add('상품 목록 새로고침 실패: $error');
    }
    if (!mounted) return;
    final wasCancelled = _analysisCancelled;
    setState(() {
      _imageGroups = remainingGroups;
      _syncSelectedImages();
      _busy = false;
      _mainAnalysisBusy = false;
      _analysisPaused = false;
      _analysisCancelled = false;
      _analysisResume = null;
      _batchStatus = null;
      if (savedCount > 0) _pageIndex = 1;
    });

    final summary = wasCancelled
        ? '분석을 중단했습니다. $savedCount개 저장 완료, ${remainingGroups.length}개는 업로드 화면에 남겨 두었습니다.'
        : errors.isEmpty
        ? '$savedCount개 상품을 분석하고 저장했습니다.'
        : '$savedCount개 저장 완료, ${remainingGroups.length}개는 업로드 화면에 남겨 두었습니다.\n${errors.first}';
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(summary)));
  }

  Future<List<XFile>> _prepareImages(List<XFile> images) async {
    final prepared = <XFile>[];
    for (final image in ImageChronology.sortXFiles(images)) {
      final source = File(image.path);
      if (!await source.exists()) {
        throw FileSystemException('사진 파일을 찾을 수 없습니다.', image.path);
      }
      prepared.add(XFile(source.path));
    }
    return prepared;
  }
}
