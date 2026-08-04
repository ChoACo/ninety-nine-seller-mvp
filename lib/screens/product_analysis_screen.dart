import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../catalog/bunjang_clothing_category.dart';
import '../models/product_auto_fill.dart';
import '../models/product_analysis_workspace.dart';
import '../models/product_listing.dart';
import '../models/product_recognition_learning.dart';
import '../services/openrouter/openrouter_credential_store.dart';
import '../services/caching_product_visual_fact_extractor.dart';
import '../services/caching_product_auto_fill_api.dart';
import '../services/image_processing/image_worker_pool.dart';
import '../services/product_auto_fill_service.dart';
import '../services/product_description_composer.dart';
import '../services/product_recognition_learning_service.dart';
import '../services/product_tag_generator.dart';
import '../utils/cancellation_token.dart';
import '../widgets/api_status_widget.dart';

class ProductAnalysisScreen extends StatefulWidget {
  const ProductAnalysisScreen({
    super.key,
    required this.workspace,
    required this.onOpenExport,
    this.categoryRepository = const AssetBunjangCategoryRepository(),
    this.autoFillAnalyzer,
    this.learningRepository,
    this.screenTitle = '상품 분석',
    this.exportActionLabel = '엑셀 내보내기',
    this.imageWorkerPool,
  });

  final ProductAnalysisWorkspace workspace;
  final VoidCallback onOpenExport;
  final BunjangCategoryRepository categoryRepository;
  final ProductAutoFillAnalyzer? autoFillAnalyzer;
  final ProductRecognitionLearningRepository? learningRepository;
  final String screenTitle;
  final String exportActionLabel;
  final ImageWorkerPool? imageWorkerPool;

  @override
  State<ProductAnalysisScreen> createState() => _ProductAnalysisScreenState();
}

class _ProductAnalysisScreenState extends State<ProductAnalysisScreen> {
  late final Future<List<BunjangClothingCategory>> _categories;
  late final ProductAutoFillAnalyzer _autoFillAnalyzer;
  late final ProductRecognitionLearningRepository _learningRepository;
  late final ImageWorkerPool _imageWorkerPool;
  late final bool _ownsImageWorkerPool;
  bool _batchAutoFillRunning = false;
  bool _learningReviewRunning = false;
  // Tracks every in-flight auto-fill's cancellation token so leaving this
  // screen can abort the real background AI/HTTP work, not just stop
  // waiting on it.
  final Set<CancellationToken> _activeAutoFillCancellations =
      <CancellationToken>{};

  @override
  void initState() {
    super.initState();
    _categories = widget.categoryRepository.load();
    unawaited(
      _categories.catchError((Object _) => const <BunjangClothingCategory>[]),
    );
    _ownsImageWorkerPool = widget.imageWorkerPool == null;
    _imageWorkerPool = widget.imageWorkerPool ?? ImageWorkerPool();
    _autoFillAnalyzer =
        widget.autoFillAnalyzer ??
        HybridProductAutoFillAnalyzer(
          visualFactExtractor: CachingProductVisualFactExtractor(
            workerPool: _imageWorkerPool,
          ),
          textApi: CachingProductAutoFillApi(),
          contextProvider: () => ProductAutoFillPipelineContext(
            workMode: widget.workspace.workMode,
            sellerNotice: widget.workspace.sellerNotice,
            pricingDescription: widget.workspace.pricingDescription,
          ),
        );
    _learningRepository =
        widget.learningRepository ??
        const NoOpProductRecognitionLearningRepository();
  }

  @override
  void dispose() {
    // Leaving this screen must not leave AI analyses or HTTP requests
    // running unattended in the background: cancel every outstanding
    // auto-fill so its underlying network call aborts immediately.
    for (final token in _activeAutoFillCancellations) {
      token.cancel();
    }
    _activeAutoFillCancellations.clear();
    if (_ownsImageWorkerPool) unawaited(_imageWorkerPool.close());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.screenTitle),
        actions: [
          TextButton.icon(
            key: const Key('open-excel-export-button'),
            onPressed: widget.onOpenExport,
            icon: const Icon(Icons.table_view_outlined),
            label: Text(widget.exportActionLabel),
          ),
          const SizedBox(width: 12),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: FutureBuilder<List<BunjangClothingCategory>>(
              future: _categories,
              builder: (context, snapshot) {
                if (snapshot.hasError) {
                  return _AnalysisEmptyState(
                    icon: Icons.error_outline,
                    title: '카테고리 정보를 읽지 못했습니다',
                    message: '${snapshot.error}',
                  );
                }
                if (!snapshot.hasData) {
                  return const _AnalysisEmptyState(
                    icon: Icons.hourglass_empty,
                    title: '카테고리 정보를 준비하고 있습니다',
                    message: '잠시만 기다려 주세요.',
                  );
                }
                return AnimatedBuilder(
                  animation: widget.workspace,
                  builder: (context, _) {
                    final items = widget.workspace.items;
                    if (items.isEmpty) {
                      return const _AnalysisEmptyState(
                        icon: Icons.inventory_2_outlined,
                        title: '확인할 상품이 없습니다',
                        message: '메인 화면에서 사진 폴더를 선택하고 자동 분류를 완료해 주세요.',
                      );
                    }
                    return Column(
                      children: [
                        _buildSummary(context, items, snapshot.data!),
                        const Divider(height: 1),
                        Expanded(
                          child: ListView.builder(
                            key: const Key('product-analysis-list'),
                            padding: const EdgeInsets.all(24),
                            itemCount: items.length,
                            itemBuilder: (context, index) {
                              final item = items[index];
                              return _ProductAnalysisCard(
                                item: item,
                                onEdit: () => _editItem(item, snapshot.data!),
                                onAutoFill: () =>
                                    _autoFillOne(item, snapshot.data!),
                                onDelete: () => _deleteItem(item),
                              );
                            },
                          ),
                        ),
                      ],
                    );
                  },
                );
              },
            ),
          ),
          const ApiStatusWidget(),
        ],
      ),
    );
  }

  Widget _buildSummary(
    BuildContext context,
    List<ProductListing> items,
    List<BunjangClothingCategory> categories,
  ) {
    final totalPrice = items.fold<int>(
      0,
      (total, item) => total + item.priceKrw,
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 14, 24, 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              Chip(
                avatar: const Icon(Icons.inventory_2_outlined, size: 18),
                label: Text('상품 ${items.length}개'),
              ),
              Chip(
                avatar: const Icon(Icons.check_circle_outline, size: 18),
                label: Text('내보내기 가능 ${widget.workspace.exportReadyCount}개'),
              ),
              Chip(
                avatar: const Icon(Icons.payments_outlined, size: 18),
                label: Text('${_formatPrice(totalPrice)}원 합계'),
              ),
              Chip(
                avatar: const Icon(Icons.auto_awesome_outlined, size: 18),
                label: Text(
                  '자동 입력 ${widget.workspace.autoFillAppliedCount}개 · '
                  '확인 필요 ${widget.workspace.autoFillReviewCount}개',
                ),
              ),
              FilledButton.tonalIcon(
                key: const Key('auto-fill-all-products-button'),
                onPressed:
                    _batchAutoFillRunning ||
                        items.any(
                          (item) =>
                              item.autoFillStatus ==
                              ProductAutoFillStatus.running,
                        )
                    ? null
                    : () => _autoFillAll(items, categories),
                icon: _batchAutoFillRunning
                    ? const SizedBox.square(
                        dimension: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.auto_awesome),
                label: Text(
                  _batchAutoFillRunning ? '전체 자동 입력 중' : '전체 상품 자동 입력',
                ),
              ),
              OutlinedButton.icon(
                key: const Key('edit-seller-notice-button'),
                onPressed: _editSellerNotice,
                icon: const Icon(Icons.campaign_outlined),
                label: Text(
                  widget.workspace.sellerNotice.isEmpty
                      ? '공통 판매 안내 입력'
                      : '공통 판매 안내 수정',
                ),
              ),
              OutlinedButton.icon(
                key: const Key('review-product-learning-button'),
                onPressed: _learningReviewRunning
                    ? null
                    : () => _reviewLocalLearning(categories),
                icon: _learningReviewRunning
                    ? const SizedBox.square(
                        dimension: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.model_training_outlined),
                label: Text(_learningReviewRunning ? '학습 로그 점검 중' : '로컬 학습 점검'),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            '${widget.workspace.pricingDescription} 자동 입력은 카테고리·사이즈·태그·'
            '상품 설명만 작성하며 가격 검색은 하지 않습니다. 공통 안내 변경은 '
            '다음 자동 입력부터 반영됩니다.',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
      ),
    );
  }

  Future<void> _editItem(
    ProductListing item,
    List<BunjangClothingCategory> categories,
  ) async {
    final updated = await showDialog<ProductListing>(
      context: context,
      builder: (dialogContext) => EditItemDialog(
        item: item,
        categories: categories,
        workspace: widget.workspace,
      ),
    );

    if (updated != null) {
      widget.workspace.updateItem(updated);
      unawaited(_recordDirectCorrection(item, updated));
    }
  }

  Future<void> _editSellerNotice() async {
    var notice = widget.workspace.sellerNotice;
    final value = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('공통 판매 안내'),
        content: SizedBox(
          width: 620,
          child: TextFormField(
            key: const Key('seller-notice-field'),
            initialValue: notice,
            onChanged: (value) => notice = value,
            minLines: 4,
            maxLines: 8,
            maxLength: 1000,
            decoration: const InputDecoration(
              border: OutlineInputBorder(),
              hintText: '상품 설명 NOTICE 마지막에 추가할 공통 안내를 입력하세요.',
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('취소'),
          ),
          FilledButton(
            key: const Key('save-seller-notice-button'),
            onPressed: () => Navigator.of(dialogContext).pop(notice.trim()),
            child: const Text('저장'),
          ),
        ],
      ),
    );
    if (value != null) widget.workspace.setSellerNotice(value);
  }

  Future<String?> _autoFillOne(
    ProductListing item,
    List<BunjangClothingCategory> categories, {
    bool showResult = true,
  }) async {
    final current = widget.workspace.items.cast<ProductListing?>().firstWhere(
      (candidate) => candidate?.id == item.id,
      orElse: () => null,
    );
    if (current == null ||
        current.autoFillStatus == ProductAutoFillStatus.running) {
      return null;
    }
    widget.workspace.markAutoFillRunning(current.id);
    final cancellationToken = CancellationToken();
    _activeAutoFillCancellations.add(cancellationToken);
    try {
      final result = await _autoFillAnalyzer
          .analyze(
            current,
            categories,
            cancellationToken: cancellationToken,
          )
          .timeout(
            const Duration(seconds: 90),
            onTimeout: () {
              // Give up waiting AND stop the background work: cancelling
              // here forces the underlying HTTP client(s) to abort instead
              // of continuing to run after this Future has already timed
              // out for the caller.
              cancellationToken.cancel();
              throw const ProductAutoFillException(
                '자동 입력 분석 시간이 초과되었습니다. 다시 시도해 주세요.',
              );
            },
          );
      if (result.productGroupId != current.id) {
        throw const ProductAutoFillException('상품 그룹 응답이 일치하지 않습니다.');
      }
      widget.workspace.applyAutoFill(current.id, result, categories);
      unawaited(_recordRecognition(current, result, categories));
      if (showResult && mounted) {
        final updated = widget.workspace.items
            .cast<ProductListing?>()
            .firstWhere(
              (candidate) => candidate?.id == current.id,
              orElse: () => null,
            );
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(updated?.autoFillMessage ?? '자동 입력을 완료했습니다.')),
        );
      }
      return null;
    } on Object catch (error) {
      final message = redactSensitiveText(error);
      widget.workspace.markAutoFillFailed(current.id, message);
      if (showResult && mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(message)));
      }
      return message;
    } finally {
      _activeAutoFillCancellations.remove(cancellationToken);
    }
  }

  Future<void> _recordRecognition(
    ProductListing product,
    ProductAutoFillResult result,
    List<BunjangClothingCategory> categories,
  ) async {
    try {
      await _learningRepository.recordRecognition(product, result, categories);
    } on Object {
      // Optional local learning must never block or fail automatic input.
    }
  }

  Future<void> _recordDirectCorrection(
    ProductListing before,
    ProductListing after,
  ) async {
    try {
      await _learningRepository.recordDirectCorrection(before, after);
    } on Object {
      // Optional local learning must never block an explicit product edit.
    }
  }

  Future<void> _reviewLocalLearning(
    List<BunjangClothingCategory> categories,
  ) async {
    if (_learningReviewRunning) return;
    setState(() => _learningReviewRunning = true);
    try {
      final analysis = await _learningRepository.analyze(categories);
      if (!mounted) return;
      setState(() => _learningReviewRunning = false);
      final summary = analysis.analysisSummary;
      final autoApply = analysis.learningCandidates
          .where(
            (candidate) =>
                candidate.decision == ProductLearningDecision.autoApply,
          )
          .length;
      final review = analysis.learningCandidates
          .where(
            (candidate) =>
                candidate.decision == ProductLearningDecision.manualReview,
          )
          .length;
      await showDialog<void>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('로컬 학습 점검 결과'),
          content: SizedBox(
            width: 620,
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    '인식 로그 ${summary['recognitionLogCount'] ?? 0}건 · '
                    '직접 교정 로그 ${summary['userCorrectionLogCount'] ?? 0}건 · '
                    '상품 ${summary['distinctProductGroupCount'] ?? 0}개',
                  ),
                  const SizedBox(height: 8),
                  Text('자동 적용 가능 후보 $autoApply개 · 사용자 검토 후보 $review개'),
                  const SizedBox(height: 8),
                  Text(
                    analysis.proposedProfileVersion == null
                        ? '근거가 충분한 프로필 변경은 없습니다.'
                        : '변경 후보는 기존 프로필을 덮어쓰지 않고 별도 제안으로 저장했습니다.',
                  ),
                  if (analysis.learningCandidates.isNotEmpty) ...[
                    const SizedBox(height: 16),
                    for (final candidate in analysis.learningCandidates.take(
                      10,
                    ))
                      Padding(
                        padding: const EdgeInsets.only(bottom: 6),
                        child: Text(
                          '• ${candidate.field.storageName}: '
                          '${candidate.sourceValue ?? 'null'} → '
                          '${candidate.targetValue ?? 'null'} · '
                          '${candidate.decision.name} '
                          '(${candidate.confirmedCorrectionCount}건)',
                        ),
                      ),
                  ],
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              key: const Key('copy-product-learning-json-button'),
              onPressed: () async {
                await Clipboard.setData(
                  ClipboardData(
                    text: const JsonEncoder.withIndent(
                      '  ',
                    ).convert(analysis.toJson()),
                  ),
                );
              },
              child: const Text('JSON 복사'),
            ),
            FilledButton(
              key: const Key('close-product-learning-dialog-button'),
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: const Text('확인'),
            ),
          ],
        ),
      );
    } on Object catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('로컬 학습 점검 실패: ${redactSensitiveText(error)}')),
        );
      }
    } finally {
      if (mounted && _learningReviewRunning) {
        setState(() => _learningReviewRunning = false);
      }
    }
  }

  Future<void> _autoFillAll(
    List<ProductListing> items,
    List<BunjangClothingCategory> categories,
  ) async {
    if (_batchAutoFillRunning) return;
    setState(() => _batchAutoFillRunning = true);
    var cursor = 0;
    String? fatalError;

    Future<void> worker() async {
      while (cursor < items.length && fatalError == null) {
        final item = items[cursor++];
        final error = await _autoFillOne(item, categories, showResult: false);
        if (error != null && _isBatchFatalAutoFillFailure(error)) {
          fatalError ??= error;
        }
      }
    }

    await Future.wait([
      for (var index = 0; index < 2 && index < items.length; index++) worker(),
    ]);
    if (!mounted) return;
    setState(() => _batchAutoFillRunning = false);
    final stopped = fatalError;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          stopped != null
              ? '전체 자동 입력을 중단했습니다: $stopped'
              : '전체 자동 입력 완료 · 적용 ${widget.workspace.autoFillAppliedCount}개 · '
                    '확인 필요 ${widget.workspace.autoFillReviewCount}개',
        ),
      ),
    );
  }

  static bool _isBatchFatalAutoFillFailure(String message) =>
      RegExp(r'HTTP\s*(?:400|401|403|404|429)').hasMatch(message) ||
      message.contains('API 키') ||
      message.contains('모델을 사용할 수 없습니다');

  Future<void> _deleteItem(ProductListing item) async {
    final confirmed =
        await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('상품 삭제'),
            content: Text(
              '상품 ${item.displayOrder}을 상품 분석 및 엑셀 내보내기 목록에서 삭제할까요?\n'
              '원본 사진 파일은 삭제되지 않습니다.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(context).pop(false),
                child: const Text('취소'),
              ),
              FilledButton(
                key: const Key('confirm-delete-product-button'),
                onPressed: () => Navigator.of(context).pop(true),
                child: const Text('삭제'),
              ),
            ],
          ),
        ) ??
        false;
    if (confirmed) widget.workspace.deleteItem(item.id);
  }

  static final RegExp _thousandsSeparator = RegExp(r'(\d)(?=(\d{3})+(?!\d))');

  static String _formatPrice(int price) {
    return price.toString().replaceAllMapped(
      _thousandsSeparator,
      (match) => '${match[1]},',
    );
  }
}

/// Standalone [StatefulWidget] for the product edit dialog.
///
/// Extracted out of `_editItem` so every [TextEditingController] is owned by
/// this widget's own state: created once in [initState] and released in
/// [dispose]. Because disposal is now tied to this widget's own lifecycle
/// (rather than a closure captured by the parent's `showDialog` callback),
/// the controllers are guaranteed to outlive the dialog's closing animation
/// and never get touched by a stray rebuild after the route has been popped.
class EditItemDialog extends StatefulWidget {
  const EditItemDialog({
    super.key,
    required this.item,
    required this.categories,
    required this.workspace,
  });

  final ProductListing item;
  final List<BunjangClothingCategory> categories;
  final ProductAnalysisWorkspace workspace;

  @override
  State<EditItemDialog> createState() => _EditItemDialogState();
}

class _EditItemDialogState extends State<EditItemDialog> {
  late final TextEditingController _nameController;
  late final TextEditingController _sizeController;
  late final TextEditingController _userContextController;
  late final TextEditingController _descriptionController;
  late final TextEditingController _priceController;
  late final TextEditingController _tagsController;
  BunjangClothingCategory? _selectedCategory;
  late int _condition;
  String? _validationMessage;

  @override
  void initState() {
    super.initState();
    final item = widget.item;
    _nameController = TextEditingController(text: item.productName);
    _sizeController = TextEditingController(text: item.size);
    _userContextController = TextEditingController(text: item.userContext);
    _descriptionController = TextEditingController(text: item.description);
    _priceController = TextEditingController(text: item.priceKrw.toString());
    _tagsController = TextEditingController(text: item.tags);
    _selectedCategory = item.categoryId == null
        ? null
        : widget.categories.cast<BunjangClothingCategory?>().firstWhere(
            (category) => category?.categoryId == item.categoryId,
            orElse: () => null,
          );
    _condition = item.condition;
  }

  @override
  void dispose() {
    _nameController.dispose();
    _sizeController.dispose();
    _userContextController.dispose();
    _descriptionController.dispose();
    _priceController.dispose();
    _tagsController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final item = widget.item;
    final categories = widget.categories;
    return AlertDialog(
      title: Text('상품 ${item.displayOrder} 수정'),
      content: SizedBox(
        width: 680,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                key: const Key('product-name-field'),
                controller: _nameController,
                maxLength: 40,
                decoration: const InputDecoration(
                  labelText: '상품명',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                key: const Key('product-category-field'),
                initialValue: _selectedCategory?.categoryId,
                isExpanded: true,
                decoration: const InputDecoration(
                  labelText: '카테고리',
                  border: OutlineInputBorder(),
                ),
                items: [
                  for (final category in categories)
                    DropdownMenuItem(
                      value: category.categoryId,
                      child: Text(
                        '${category.displayPath} · ${category.categoryId}',
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
                onChanged: (categoryId) {
                  final selected = categories.firstWhere(
                    (category) => category.categoryId == categoryId,
                  );
                  setState(() {
                    _selectedCategory = selected;
                    _priceController.text = widget.workspace
                        .suggestedPriceFor(
                          selected,
                          productType: item.detectedProductType,
                        )
                        .toString();
                  });
                },
              ),
              const SizedBox(height: 12),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: TextField(
                      key: const Key('product-size-field'),
                      controller: _sizeController,
                      decoration: const InputDecoration(
                        labelText: '사이즈',
                        helperText: '예: Free, M, XL, 28 · 미확정이면 비워두기',
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: DropdownButtonFormField<int>(
                      key: const Key('product-condition-field'),
                      initialValue: _condition,
                      decoration: const InputDecoration(
                        labelText: '상품 상태',
                        border: OutlineInputBorder(),
                      ),
                      items: const [
                        DropdownMenuItem(value: 1, child: Text('1 새 상품')),
                        DropdownMenuItem(value: 2, child: Text('2 사용감 없음')),
                        DropdownMenuItem(value: 3, child: Text('3 사용감 적음')),
                        DropdownMenuItem(value: 4, child: Text('4 사용감 많음')),
                        DropdownMenuItem(value: 5, child: Text('5 고장/파손')),
                      ],
                      onChanged: (value) {
                        if (value != null) {
                          setState(() => _condition = value);
                        }
                      },
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: TextField(
                      key: const Key('product-price-field'),
                      controller: _priceController,
                      keyboardType: TextInputType.number,
                      inputFormatters: [
                        FilteringTextInputFormatter.digitsOnly,
                      ],
                      decoration: const InputDecoration(
                        labelText: '판매 가격',
                        suffixText: '원',
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              TextField(
                key: const Key('product-user-context-field'),
                controller: _userContextController,
                minLines: 2,
                maxLines: 4,
                maxLength: 500,
                decoration: const InputDecoration(
                  labelText: '상품 추가 정보',
                  helperText: '브랜드, 성별, 라벨 정보처럼 사진을 보완할 사실만 입력',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                key: const Key('product-description-field'),
                controller: _descriptionController,
                minLines: 3,
                maxLines: 6,
                maxLength: 2000,
                decoration: const InputDecoration(
                  labelText: '상품 설명',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                key: const Key('product-tags-field'),
                controller: _tagsController,
                decoration: const InputDecoration(
                  labelText: '태그',
                  helperText: '최대 5개, 띄어쓰기로 구분',
                  border: OutlineInputBorder(),
                ),
              ),
              if (_validationMessage != null) ...[
                const SizedBox(height: 12),
                Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    _validationMessage!,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('취소'),
        ),
        FilledButton(
          key: const Key('save-product-edit-button'),
          onPressed: _save,
          child: const Text('저장'),
        ),
      ],
    );
  }

  void _save() {
    final item = widget.item;
    final category = _selectedCategory;
    final price = int.tryParse(_priceController.text);
    if (category == null) {
      setState(() => _validationMessage = '카테고리를 선택해 주세요.');
      return;
    }
    if (price == null) {
      setState(() => _validationMessage = '올바른 가격을 입력해 주세요.');
      return;
    }
    final editedProductName = _nameController.text.trim();
    final editedDescription = _descriptionController.text.trim();
    final editedSize = _sizeController.text.trim();
    final editedTags = _tagsController.text.trim();
    final productNameWasEdited = editedProductName != item.productName;
    final descriptionWasEdited = editedDescription != item.description;
    final sizeWasEdited = editedSize != item.size;
    final tagsWereEdited = editedTags != item.tags;
    final synchronizedProductName = !productNameWasEdited && sizeWasEdited
        ? ProductDescriptionComposer.replaceTitleSize(
            editedProductName,
            previousSize: item.size,
            newSize: editedSize,
          )
        : editedProductName;
    var synchronizedDescription = descriptionWasEdited
        ? editedDescription
        : ProductDescriptionComposer.replacePrice(item.description, price);
    if (!descriptionWasEdited && sizeWasEdited) {
      synchronizedDescription = ProductDescriptionComposer.replaceSize(
        synchronizedDescription,
        previousSize: item.size,
        newSize: editedSize,
      );
    }
    final synchronizedTags =
        !tagsWereEdited &&
            sizeWasEdited &&
            !item.manuallyEditedFields.contains(ProductListingField.tags)
        ? ProductTagGenerator.replaceSize(
            editedTags,
            previousSize: item.size,
            newSize: editedSize,
          )
        : editedTags;
    var candidate = item.withCategory(category, priceKrw: price).copyWith(
      productName: synchronizedProductName,
      size: editedSize,
      condition: _condition,
      userContext: _userContextController.text.trim(),
      description: synchronizedDescription,
      tags: synchronizedTags,
    );
    final manuallyEdited = <ProductListingField>{
      ...item.manuallyEditedFields,
      if (productNameWasEdited) ProductListingField.productName,
      if (candidate.categoryId != item.categoryId)
        ProductListingField.category,
      if (candidate.size != item.size) ProductListingField.size,
      if (candidate.condition != item.condition)
        ProductListingField.condition,
      if (descriptionWasEdited) ProductListingField.description,
      if (tagsWereEdited) ProductListingField.tags,
      if (candidate.priceKrw != item.priceKrw) ProductListingField.price,
    };
    candidate = candidate.copyWith(
      manuallyEditedFields: manuallyEdited,
      autoFillStatus: ProductAutoFillStatus.manualCompleted,
      autoFillMessage: '수동 확인을 완료했습니다.',
    );
    if (!candidate.isExportReady) {
      setState(() => _validationMessage = candidate.validationMessages.first);
      return;
    }
    Navigator.of(context).pop(candidate);
  }
}

class _ProductAnalysisCard extends StatelessWidget {
  const _ProductAnalysisCard({
    required this.item,
    required this.onEdit,
    required this.onAutoFill,
    required this.onDelete,
  });

  final ProductListing item;
  final VoidCallback onEdit;
  final VoidCallback onAutoFill;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final isGenderTieBreaker = item.genderTieBreaker;
    final isComplete =
        !isGenderTieBreaker &&
        item.isExportReady &&
        (item.autoFillStatus == ProductAutoFillStatus.applied ||
            item.autoFillStatus == ProductAutoFillStatus.manualCompleted);
    final isRunning = item.autoFillStatus == ProductAutoFillStatus.running;
    final statusColor = isGenderTieBreaker
        ? Colors.amber.shade800
        : isComplete
        ? Colors.green.shade700
        : isRunning
        ? Theme.of(context).colorScheme.primary
        : Theme.of(context).colorScheme.error;
    final statusLabel = isGenderTieBreaker
        ? '성별 확인 권장'
        : isComplete
        ? item.autoFillStatus == ProductAutoFillStatus.manualCompleted
              ? '수동 확인 완료'
              : '자동 입력 완료'
        : isRunning
        ? '자동 입력 중'
        : item.autoFillStatus == ProductAutoFillStatus.notRun
        ? '분석 필요'
        : '수정 필요';
    return Card(
      key: Key('product-analysis-item-${item.id}'),
      margin: const EdgeInsets.only(bottom: 14),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: statusColor, width: 2),
      ),
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: SizedBox(
                width: 112,
                height: 112,
                child: item.photos.isEmpty
                    ? const ColoredBox(
                        color: Colors.black12,
                        child: Icon(Icons.image_not_supported_outlined),
                      )
                    : Image.file(
                        File(item.photos.first.path),
                        fit: BoxFit.cover,
                        cacheWidth: 224,
                        errorBuilder: (_, _, _) => const ColoredBox(
                          color: Colors.black12,
                          child: Icon(Icons.broken_image_outlined),
                        ),
                      ),
              ),
            ),
            const SizedBox(width: 18),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          item.productName,
                          style: Theme.of(context).textTheme.titleLarge,
                        ),
                      ),
                      Text(
                        item.priceKrw > 0
                            ? '${_ProductAnalysisScreenState._formatPrice(item.priceKrw)}원'
                            : '가격 미입력',
                        style: Theme.of(context).textTheme.titleLarge?.copyWith(
                          color: item.priceKrw > 0 ? null : statusColor,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Chip(
                    avatar: Icon(
                      isGenderTieBreaker
                          ? Icons.warning_amber_outlined
                          : isComplete
                          ? Icons.check_circle_outline
                          : Icons.error_outline,
                      size: 18,
                      color: statusColor,
                    ),
                    label: Text(statusLabel),
                    side: BorderSide(color: statusColor),
                  ),
                  const SizedBox(height: 8),
                  Text(item.categoryDisplayPath ?? '카테고리 미선택'),
                  Text(
                    '${item.size.trim().isEmpty ? '사이즈 확인 필요' : '사이즈 ${item.size}'} '
                    '· 상태 ${item.condition} · 사진 ${item.photos.length}장',
                  ),
                  if (item.tags.trim().isNotEmpty)
                    Text('태그 ${item.tags}', maxLines: 1),
                  const SizedBox(height: 8),
                  Text(
                    item.description,
                    maxLines: 6,
                    overflow: TextOverflow.ellipsis,
                  ),
                  if (!item.isExportReady) ...[
                    const SizedBox(height: 8),
                    Text(
                      item.validationMessages.first,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                  ],
                  if (item.autoFillMessage != null) ...[
                    const SizedBox(height: 8),
                    Text(
                      item.autoFillMessage!,
                      style: TextStyle(
                        color:
                            item.autoFillStatus == ProductAutoFillStatus.applied
                            ? Theme.of(context).colorScheme.primary
                            : Theme.of(context).colorScheme.secondary,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 14),
            Column(
              children: [
                FilledButton.tonalIcon(
                  key: Key('auto-fill-product-${item.id}'),
                  onPressed:
                      item.autoFillStatus == ProductAutoFillStatus.running
                      ? null
                      : onAutoFill,
                  icon: item.autoFillStatus == ProductAutoFillStatus.running
                      ? const SizedBox.square(
                          dimension: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.auto_awesome),
                  label: Text(
                    item.autoFillStatus == ProductAutoFillStatus.running
                        ? '입력 중'
                        : '자동 입력',
                  ),
                ),
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  key: Key('edit-product-${item.id}'),
                  onPressed: onEdit,
                  icon: const Icon(Icons.edit_outlined),
                  label: const Text('수정'),
                ),
                const SizedBox(height: 8),
                TextButton.icon(
                  key: Key('delete-product-${item.id}'),
                  onPressed: onDelete,
                  icon: const Icon(Icons.delete_outline),
                  label: const Text('삭제'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _AnalysisEmptyState extends StatelessWidget {
  const _AnalysisEmptyState({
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
    );
  }
}
