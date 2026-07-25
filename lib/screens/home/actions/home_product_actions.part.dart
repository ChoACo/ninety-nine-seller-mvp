part of '../../home_screen.dart';

mixin _HomeProductActions on _HomeStateBase {
  @override
  Future<void> _loadSaved() async {
    final results = await Future.wait<Object>([
      _repo.all(),
      _repo.listRecoverableWorkItems(shopMode: _shopMode),
      _repo.listExportRuns(),
    ]);
    final products = results[0] as List<ProductDraft>;
    final recoverableItems = results[1] as List<WorkItem>;
    final exportRuns = results[2] as List<ExportRun>;
    if (!mounted) return;
    setState(() {
      _savedProducts = products;
      _recoverableItems = recoverableItems;
      _exportRuns = exportRuns;
      if (!products.any((product) => product.id == _selectedReviewProductId)) {
        _selectedReviewProductId = null;
      }
    });
  }

  Future<void> _saveDraft(
    ProductDraft product, {
    ProductDraft? previous,
    String? manualReason,
  }) async {
    product.recommendedSize = product.shopMode == ShopMode.bunjang
        ? product.recommendedSize.trim()
        : BunjangClothingSizeRules.normalize(
            categorySmall: product.categorySmall,
            recommended: product.recommendedSize,
            label: product.labelSize,
            target: product.target,
            allowManualOther: true,
          );
    product.title = ListingTextService.title(
      size: product.recommendedSize,
      brand: product.brand,
      itemName: product.itemName,
      color: product.color,
    );
    final editedDescription = product.description.trim();
    product.description = switch (product.shopMode) {
      ShopMode.myShop =>
        editedDescription.contains('#Ninety_nine')
            ? editedDescription
            : '#Ninety_nine\n$editedDescription',
      ShopMode.damiShop =>
        editedDescription.contains('#다미네_옷가게')
            ? editedDescription
            : editedDescription.contains('#Ninety_nine')
            ? editedDescription.replaceFirst('#Ninety_nine', '#다미네_옷가게')
            : '#다미네_옷가게\n$editedDescription',
      ShopMode.bunjang => _analysisCoordinator.buildBunjangBodyText(
        name: product.title,
        size: _bunjangDisplaySize(product),
        color: product.color,
        price: product.price,
        caution:
            product.reviewRequired && product.reviewReason.trim().isNotEmpty
            ? product.reviewReason.trim()
            : '빈티지 제품 특성상 미세한 사용감이나 오염이 있을 수 있습니다.',
      ),
    };
    product.tags = product.tags
        .map((tag) => tag.replaceAll('#', '').trim())
        .where((tag) => tag.isNotEmpty)
        .take(5)
        .toList();
    if (product.tags.isEmpty) {
      product.tags = ListingTextService.tags(
        brand: product.brand,
        itemName: product.itemName,
        size: product.recommendedSize,
      );
    }
    if (previous == null) {
      await _repo.save(product);
    } else {
      final reason = manualReason?.trim() ?? '';
      if (reason.isEmpty) {
        throw ArgumentError('수동 수정 사유가 필요합니다.');
      }
      final workItem = await _repo.getWorkItemByProductId(product.id);
      if (workItem == null) {
        throw StateError('수동 수정 기록을 연결할 작업 항목이 없습니다: ${product.id}');
      }
      final before = _manualAuditValues(previous);
      final after = _manualAuditValues(product);
      final changedFields = before.keys
          .where((field) => before[field] != after[field])
          .toList(growable: false);
      final createdAt = DateTime.now().toUtc();
      final overrides = <ManualOverrideRecord>[
        for (var index = 0; index < changedFields.length; index++)
          ManualOverrideRecord(
            id: 'manual_${const Uuid().v4()}',
            workItemId: workItem.id,
            fieldName: changedFields[index],
            previousValueJson: jsonEncode(before[changedFields[index]]),
            newValueJson: jsonEncode(after[changedFields[index]]),
            reason: reason,
            createdAt: createdAt,
          ),
      ];
      CategoryDecisionRecord? categoryDecision;
      if (product.shopMode == ShopMode.bunjang &&
          previous.categorySmall.trim() != product.categorySmall.trim()) {
        final catalog = await const BunjangCategoryCatalogLoader()
            .loadVersionedCatalogFromAsset();
        final recognitionRecords = await _repo.listRecognitionResults(
          workItemId: workItem.id,
        );
        if (recognitionRecords.isNotEmpty) {
          final resolution = catalog.resolve(product.categorySmall);
          final selected = resolution.selected;
          categoryDecision = CategoryDecisionRecord(
            id: 'category_manual_${const Uuid().v4()}',
            workItemId: workItem.id,
            recognitionResultId: recognitionRecords.last.id,
            catalogVersion: catalog.catalogVersion,
            query: product.categorySmall.trim(),
            categoryId: selected?.categoryId,
            status: selected == null ? 'manualInvalid' : 'manualVerified',
            confidence: selected == null ? 0 : 1,
            runnerUpConfidence: 0,
            candidatesJson: jsonEncode(
              resolution.candidates
                  .map((candidate) => candidate.categoryId)
                  .toList(growable: false),
            ),
            reason: reason,
            decidedBy: 'user',
            createdAt: createdAt,
          );
        }
      }
      await _repo.saveWithManualOverrides(product, overrides);
      if (categoryDecision != null) {
        await _repo.saveCategoryDecision(categoryDecision);
      }
    }
    await _loadSaved();
  }

  String _bunjangDisplaySize(ProductDraft product) {
    final size = product.recommendedSize.trim();
    if (size.isEmpty) return '확인 필요';
    if (size != 'Free') return size;
    return switch (product.target) {
      '여성' => 'Free (여성 55~66 추천)',
      '남성' => 'Free (남성 95~105 추천)',
      '아동' => 'Free (아동용 표기없음, 실측 확인)',
      _ => 'Free (남녀공용 95~100 추천)',
    };
  }

  Future<void> _deleteProduct(ProductDraft product) async {
    await _repo.delete(product.id);
    await _loadSaved();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        duration: const Duration(seconds: 6),
        content: Text(
          '${product.title.trim().isEmpty ? product.itemName : product.title} 상품을 휴지통으로 이동했습니다.',
        ),
        action: SnackBarAction(
          label: '실행 취소',
          onPressed: () => unawaited(_restoreDeletedProduct(product.id)),
        ),
      ),
    );
  }

  Future<void> _restoreDeletedProduct(String productId) async {
    try {
      await _repo.restoreFromTrash(productId);
      await _loadSaved();
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('휴지통에서 상품을 복원했습니다.')));
    } on Object catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('상품 복원에 실패했습니다: $error')));
    }
  }

  Future<void> _toggleProductReviewRequired(ProductDraft product) async {
    final previousReviewRequired = product.reviewRequired;
    final previousReviewReason = product.reviewReason;
    final previousManualApproved = product.manualApproved;

    if (previousReviewRequired) {
      product
        ..reviewRequired = false
        ..reviewReason = ''
        ..manualApproved = true;
    } else {
      product
        ..reviewRequired = true
        ..reviewReason = '사용자 수동 보류';
    }

    try {
      await _repo.updateReviewStatus(
        id: product.id,
        reviewRequired: product.reviewRequired,
        reviewReason: product.reviewReason,
        manualApproved: product.manualApproved,
      );
    } catch (_) {
      product
        ..reviewRequired = previousReviewRequired
        ..reviewReason = previousReviewReason
        ..manualApproved = previousManualApproved;
      rethrow;
    }

    if (previousReviewRequired && _selectedReviewProductId == product.id) {
      _selectedReviewProductId = null;
    }
    await _loadSaved();
  }

  Future<void> _registerReviewProduct(ProductDraft product) async {
    if (product.shopMode != ShopMode.bunjang) return;
    if (product.imagePaths.isEmpty) {
      await showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('필수 데이터 확인'),
          content: const Text('등록할 사진이 없습니다. 사진을 다시 분석해 주세요.'),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('확인'),
            ),
          ],
        ),
      );
      return;
    }

    final values = await showDialog<_BunjangRegistrationValues>(
      context: context,
      barrierDismissible: false,
      builder: (context) => _BunjangRegistrationDialog(product: product),
    );
    if (values == null || !mounted) return;

    final previous = product.copy();

    product
      ..brand = values.brand
      ..itemName = values.itemName
      ..categoryLarge = values.category
      ..categorySmall = values.category
      ..target = values.target
      ..color = values.color
      ..recommendedSize = values.size
      ..price = values.price
      ..reviewRequired = false
      ..reviewReason = ''
      ..pricingSource = PricingSource.manual
      ..manualApproved = true
      ..marketEvidence = '번장 v3 수동 승인';
    if (product.labelSize.trim().isEmpty) {
      product.labelSize = values.size;
    }

    await _saveDraft(
      product,
      previous: previous,
      manualReason: '번개장터 등록 전 카테고리·가격 수동 승인',
    );
    if (!mounted) return;
    setState(() => _selectedReviewProductId = null);
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(const SnackBar(content: Text('등록 대기 상태로 변경했습니다.')));
  }

  Future<void> _editProduct(ProductDraft product) async {
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => Dialog(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 720, maxHeight: 760),
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(12),
            child: ProductEditor(
              product: product.copy(),
              onSave: (updated, reason) async {
                await _saveDraft(
                  updated,
                  previous: product.copy(),
                  manualReason: reason,
                );
                if (dialogContext.mounted) {
                  Navigator.of(dialogContext).pop();
                }
              },
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _clearProducts() async {
    final currentModeProductIds = _savedProducts
        .where((product) => product.shopMode == _shopMode)
        .map((product) => product.id)
        .toList(growable: false);
    if (currentModeProductIds.isEmpty) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('현재 상품을 휴지통으로 이동'),
        content: Text(
          '${currentModeProductIds.length}개 상품을 휴지통으로 이동합니다. '
          '내보내기 기록과 생성된 파일은 삭제되지 않습니다.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('취소'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('휴지통으로 이동'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    await _repo.deleteMany(currentModeProductIds);
    await _loadSaved();
    if (!mounted) return;
    setState(() {
      _imageGroups = [];
      _selectedImages = [];
      _batchStatus = null;
    });
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        duration: const Duration(seconds: 8),
        content: Text('${currentModeProductIds.length}개 상품을 휴지통으로 이동했습니다.'),
        action: SnackBarAction(
          label: '실행 취소',
          onPressed: () =>
              unawaited(_restoreDeletedProducts(currentModeProductIds)),
        ),
      ),
    );
  }

  Future<void> _restoreDeletedProducts(List<String> productIds) async {
    for (final productId in productIds) {
      await _repo.restoreFromTrash(productId);
    }
    await _loadSaved();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('${productIds.length}개 상품을 복원했습니다.')),
    );
  }
}

Map<String, Object?> _manualAuditValues(ProductDraft product) =>
    <String, Object?>{
      'brand': product.brand,
      'item_name': product.itemName,
      'category_large': product.categoryLarge,
      'category_small': product.categorySmall,
      'target': product.target,
      'color': product.color,
      'label_size': product.labelSize,
      'recommended_size': product.recommendedSize,
      'material': product.material,
      'condition_score': product.conditionScore,
      'defects': product.defects,
      'price': product.price,
      'title': product.title,
      'description': product.description,
      'tags': product.tags.join(','),
      'review_required': product.reviewRequired,
      'review_reason': product.reviewReason,
      'pricing_source': product.pricingSource.name,
      'manual_approved': product.manualApproved,
    };
