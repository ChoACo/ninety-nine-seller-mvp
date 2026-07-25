import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';

import '../models/product_draft.dart';
import '../models/product_repository.dart';
import '../models/workflow_models.dart';
import 'product_editor.dart';

typedef ReviewDraftSave =
    Future<void> Function(
      ProductDraft original,
      ProductDraft updated,
      String reason,
    );

class ReviewWorkspacePage extends StatefulWidget {
  const ReviewWorkspacePage({
    super.key,
    required this.products,
    required this.selectedProductId,
    required this.onSelected,
    required this.onSave,
    required this.onRegister,
    required this.onDelete,
    this.repository,
  });

  final List<ProductDraft> products;
  final ProductRepository? repository;
  final String? selectedProductId;
  final ValueChanged<ProductDraft?> onSelected;
  final ReviewDraftSave onSave;
  final Future<void> Function(ProductDraft product) onRegister;
  final Future<void> Function(ProductDraft product) onDelete;

  @override
  State<ReviewWorkspacePage> createState() => _ReviewWorkspacePageState();
}

class _ReviewWorkspacePageState extends State<ReviewWorkspacePage> {
  var _reloadSequence = 0;
  String? _loadedProductId;
  Future<_ReviewEvidenceBundle>? _evidenceFuture;

  ProductDraft? get _selected {
    for (final product in widget.products) {
      if (product.id == widget.selectedProductId) return product;
    }
    return widget.products.isEmpty ? null : widget.products.first;
  }

  @override
  void didUpdateWidget(covariant ReviewWorkspacePage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.selectedProductId != widget.selectedProductId ||
        !identical(oldWidget.products, widget.products)) {
      _reloadSequence++;
      _loadedProductId = null;
      _evidenceFuture = null;
    }
  }

  Future<_ReviewEvidenceBundle> _evidenceFor(ProductDraft product) {
    if (_loadedProductId != product.id || _evidenceFuture == null) {
      _loadedProductId = product.id;
      _evidenceFuture = _load(product);
    }
    return _evidenceFuture!;
  }

  Future<_ReviewEvidenceBundle> _load(ProductDraft product) async {
    final repository = widget.repository;
    if (repository == null) return _ReviewEvidenceBundle.fromProduct(product);
    final workItem = await repository.getWorkItemByProductId(product.id);
    if (workItem == null) {
      return _ReviewEvidenceBundle.fromProduct(product);
    }
    final values = await Future.wait<Object>([
      repository.listWorkItemPhotos(workItemId: workItem.id),
      repository.listRecognitionResults(workItemId: workItem.id),
      repository.listCategoryDecisions(workItemId: workItem.id),
      repository.listReviewIssues(workItemId: workItem.id),
      repository.listManualOverrides(workItemId: workItem.id),
      repository.listMarketObservations(workItemId: workItem.id),
      repository.listPriceRecommendations(workItemId: workItem.id),
      repository.listPriceOutcomes(workItemId: workItem.id),
    ]);
    return _ReviewEvidenceBundle(
      workItem: workItem,
      photos: values[0] as List<WorkItemPhoto>,
      recognitions: values[1] as List<RecognitionResultRecord>,
      categories: values[2] as List<CategoryDecisionRecord>,
      issues: values[3] as List<ReviewIssueRecord>,
      overrides: values[4] as List<ManualOverrideRecord>,
      observations: values[5] as List<MarketObservationRecord>,
      recommendations: values[6] as List<PriceRecommendationRecord>,
      outcomes: values[7] as List<PriceOutcomeRecord>,
    );
  }

  @override
  Widget build(BuildContext context) {
    final selected = _selected;
    if (selected == null) {
      return const Center(child: Text('검수가 필요한 상품이 없습니다.'));
    }
    if (widget.selectedProductId == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && widget.selectedProductId == null) {
          widget.onSelected(selected);
        }
      });
    }

    return Column(
      children: [
        _WorkspaceHeader(
          products: widget.products,
          selected: selected,
          onSelected: widget.onSelected,
          onRegister: () => widget.onRegister(selected),
          onDelete: () => widget.onDelete(selected),
        ),
        const Divider(height: 1),
        Expanded(
          child: FutureBuilder<_ReviewEvidenceBundle>(
            key: ValueKey('${selected.id}-$_reloadSequence'),
            future: _evidenceFor(selected),
            builder: (context, snapshot) {
              if (snapshot.hasError) {
                return Center(
                  child: SelectableText(
                    '검수 근거를 불러오지 못했습니다.\n${snapshot.error}',
                  ),
                );
              }
              if (!snapshot.hasData) {
                return const Center(child: CircularProgressIndicator());
              }
              final evidence = snapshot.data!;
              return LayoutBuilder(
                builder: (context, constraints) {
                  if (constraints.maxWidth < 1180 ||
                      constraints.maxHeight < 620) {
                    return _CompactReviewWorkspace(
                      product: selected,
                      evidence: evidence,
                      onSave: _save,
                    );
                  }
                  final marketHeight = (constraints.maxHeight * 0.30).clamp(
                    180.0,
                    260.0,
                  );
                  return Column(
                    children: [
                      Expanded(
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            SizedBox(
                              width: 300,
                              child: _PhotoPane(
                                product: selected,
                                evidence: evidence,
                              ),
                            ),
                            const VerticalDivider(width: 1),
                            Expanded(
                              child: _RecognitionPane(evidence: evidence),
                            ),
                            const VerticalDivider(width: 1),
                            SizedBox(
                              width: 390,
                              child: _EditorPane(
                                product: selected,
                                onSave: _save,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const Divider(height: 1),
                      SizedBox(
                        height: marketHeight,
                        child: _MarketPane(evidence: evidence),
                      ),
                    ],
                  );
                },
              );
            },
          ),
        ),
      ],
    );
  }

  Future<void> _save(ProductDraft updated, String reason) async {
    final original = _selected;
    if (original == null) return;
    await widget.onSave(original, updated, reason);
    if (mounted) {
      setState(() {
        _reloadSequence++;
        _loadedProductId = null;
        _evidenceFuture = null;
      });
    }
  }
}

class _WorkspaceHeader extends StatelessWidget {
  const _WorkspaceHeader({
    required this.products,
    required this.selected,
    required this.onSelected,
    required this.onRegister,
    required this.onDelete,
  });

  final List<ProductDraft> products;
  final ProductDraft selected;
  final ValueChanged<ProductDraft?> onSelected;
  final VoidCallback onRegister;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(12),
      child: Wrap(
        spacing: 12,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          SizedBox(
            width: 420,
            child: DropdownButtonFormField<String>(
              initialValue: selected.id,
              decoration: InputDecoration(
                labelText: '검수 상품 (${products.length}개)',
                border: const OutlineInputBorder(),
              ),
              items: [
                for (final product in products)
                  DropdownMenuItem(
                    value: product.id,
                    child: Text(
                      '${product.brand.isEmpty ? '브랜드 확인 필요' : product.brand} · '
                      '${product.itemName.isEmpty ? product.id : product.itemName}',
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
              ],
              onChanged: (id) {
                if (id == null) return;
                onSelected(products.singleWhere((product) => product.id == id));
              },
            ),
          ),
          SizedBox(
            height: 44,
            child: FilledButton.icon(
              onPressed: onRegister,
              icon: const Icon(Icons.check_circle_outline),
              label: const Text('검수 완료/등록 대기'),
            ),
          ),
          SizedBox(
            height: 44,
            child: OutlinedButton.icon(
              onPressed: onDelete,
              icon: const Icon(Icons.delete_outline),
              label: const Text('휴지통'),
            ),
          ),
        ],
      ),
    );
  }
}

class _CompactReviewWorkspace extends StatelessWidget {
  const _CompactReviewWorkspace({
    required this.product,
    required this.evidence,
    required this.onSave,
  });

  final ProductDraft product;
  final _ReviewEvidenceBundle evidence;
  final Future<void> Function(ProductDraft product, String reason) onSave;

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 4,
      child: Column(
        children: [
          const TabBar(
            isScrollable: true,
            tabs: [
              Tab(text: '사진'),
              Tab(text: '인식 근거'),
              Tab(text: '상품 편집'),
              Tab(text: '시세·가격'),
            ],
          ),
          Expanded(
            child: TabBarView(
              children: [
                _PhotoPane(product: product, evidence: evidence),
                _RecognitionPane(evidence: evidence),
                _EditorPane(product: product, onSave: onSave),
                _MarketPane(evidence: evidence),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _PhotoPane extends StatelessWidget {
  const _PhotoPane({required this.product, required this.evidence});

  final ProductDraft product;
  final _ReviewEvidenceBundle evidence;

  @override
  Widget build(BuildContext context) {
    final photos = evidence.photos.isEmpty
        ? [
            for (var index = 0; index < product.imagePaths.length; index++)
              WorkItemPhoto(
                id: 'legacy-$index',
                workItemId: evidence.workItem?.id ?? 'legacy',
                path: product.imagePaths[index],
                position: index,
                isCover: index == 0,
                createdAt: DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
              ),
          ]
        : evidence.photos;
    return _PaneScaffold(
      title: '사진과 역할',
      child: photos.isEmpty
          ? const Center(child: Text('연결된 사진이 없습니다.'))
          : GridView.builder(
              padding: const EdgeInsets.all(12),
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 2,
                crossAxisSpacing: 8,
                mainAxisSpacing: 8,
                childAspectRatio: 0.78,
              ),
              itemCount: photos.length,
              itemBuilder: (context, index) {
                final photo = photos[index];
                final file = File(photo.path);
                return Card(
                  clipBehavior: Clip.antiAlias,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(
                        child: file.existsSync()
                            ? Image.file(file, fit: BoxFit.cover)
                            : const ColoredBox(
                                color: Color(0xffeeeeee),
                                child: Icon(Icons.broken_image_outlined),
                              ),
                      ),
                      Padding(
                        padding: const EdgeInsets.all(8),
                        child: Text(
                          '${photo.isCover ? '대표 · ' : ''}'
                          '${_photoRoleLabel(photo.role)}',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
    );
  }
}

class _RecognitionPane extends StatelessWidget {
  const _RecognitionPane({required this.evidence});

  final _ReviewEvidenceBundle evidence;

  @override
  Widget build(BuildContext context) {
    final fields = evidence.recognitionFields;
    final modelReview = evidence.recognitionReview;
    final category = evidence.categories.isEmpty
        ? null
        : evidence.categories.last;
    return _PaneScaffold(
      title: 'AI 인식값 · 근거 · 신뢰도',
      child: ListView(
        padding: const EdgeInsets.all(12),
        children: [
          if (evidence.issues.isNotEmpty) ...[
            Text('차단 사유', style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 6),
            for (final issue in evidence.issues.where(
              (value) => value.status == WorkflowReviewIssueStatus.open,
            ))
              Card(
                color: Theme.of(context).colorScheme.errorContainer,
                child: ListTile(
                  minVerticalPadding: 10,
                  leading: const Icon(Icons.report_problem_outlined),
                  title: Text(issue.message),
                  subtitle: Text('${issue.fieldName} · ${issue.code}'),
                ),
              ),
            const SizedBox(height: 8),
          ],
          if (modelReview != null)
            Card(
              color: Theme.of(context).colorScheme.secondaryContainer,
              child: ListTile(
                minVerticalPadding: 10,
                leading: const Icon(Icons.fact_check_outlined),
                title: const Text('애매한 핵심 필드 1회 재확인 완료'),
                subtitle: Text(
                  '${modelReview.model}\n'
                  '${modelReview.fields.map(_fieldLabel).join(', ')}',
                ),
              ),
            ),
          if (category != null)
            Card(
              child: ListTile(
                minVerticalPadding: 10,
                leading: const Icon(Icons.account_tree_outlined),
                title: Text(
                  category.categoryId == null
                      ? '카테고리 ID 미확정'
                      : '카테고리 ${category.categoryId}',
                ),
                subtitle: Text(
                  '${category.status} · 신뢰도 '
                  '${(category.confidence * 100).toStringAsFixed(0)}%\n'
                  '${category.reason}',
                ),
              ),
            ),
          if (fields.isEmpty)
            const Card(
              child: ListTile(
                title: Text('구조화된 인식 근거가 없습니다.'),
                subtitle: Text('기존 상품은 재분석하거나 사진을 보며 직접 검수해 주세요.'),
              ),
            )
          else
            for (final field in fields)
              Card(
                child: ListTile(
                  minVerticalPadding: 10,
                  title: Text('${_fieldLabel(field.name)}: ${field.value}'),
                  subtitle: Text(
                    '${field.status} · 신뢰도 '
                    '${(field.confidence * 100).toStringAsFixed(0)}%'
                    '${field.evidencePhotoIds.isEmpty ? '' : ' · 사진 ${field.evidencePhotoIds.join(', ')}'}'
                    '${field.candidates.isEmpty ? '' : '\n후보: ${field.candidates.join(', ')}'}',
                  ),
                ),
              ),
          if (evidence.overrides.isNotEmpty) ...[
            const SizedBox(height: 12),
            Text('수동 수정 이력', style: Theme.of(context).textTheme.titleMedium),
            for (final override in evidence.overrides.reversed.take(20))
              ListTile(
                dense: true,
                title: Text(
                  '${override.fieldName}: ${override.previousValueJson} → '
                  '${override.newValueJson}',
                ),
                subtitle: Text(
                  '${override.reason} · ${override.createdAt.toLocal()}',
                ),
              ),
          ],
        ],
      ),
    );
  }
}

class _EditorPane extends StatelessWidget {
  const _EditorPane({required this.product, required this.onSave});

  final ProductDraft product;
  final Future<void> Function(ProductDraft product, String reason) onSave;

  @override
  Widget build(BuildContext context) {
    return _PaneScaffold(
      title: '검증 가능한 상품 편집',
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(12),
        child: ProductEditor(product: product.copy(), onSave: onSave),
      ),
    );
  }
}

class _MarketPane extends StatelessWidget {
  const _MarketPane({required this.evidence});

  final _ReviewEvidenceBundle evidence;

  @override
  Widget build(BuildContext context) {
    final recommendation = evidence.recommendations.isEmpty
        ? null
        : evidence.recommendations.last;
    final outcome = evidence.outcomes.isEmpty ? null : evidence.outcomes.last;
    return _PaneScaffold(
      title: '시세 근거 · 채택/제외 · 최종 가격',
      child: ListView(
        padding: const EdgeInsets.all(12),
        scrollDirection: Axis.horizontal,
        children: [
          SizedBox(
            width: 300,
            child: Card(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('가격 결과'),
                    const SizedBox(height: 8),
                    Text(
                      outcome?.finalPriceKrw == null
                          ? '수동 가격 승인 필요'
                          : '${_won(outcome!.finalPriceKrw!)}원',
                      style: Theme.of(context).textTheme.headlineSmall,
                    ),
                    Text(
                      recommendation == null
                          ? '검증된 시세 추천 없음'
                          : '일반 ${_won(recommendation.generalKrw)} · '
                                '빠른 ${_won(recommendation.fastKrw)} · '
                                '정리 ${_won(recommendation.clearanceKrw)}',
                    ),
                    if (outcome != null && outcome.reason.isNotEmpty)
                      Text('사유: ${outcome.reason}'),
                  ],
                ),
              ),
            ),
          ),
          for (final observation in evidence.observations)
            SizedBox(
              width: 310,
              child: Card(
                color: observation.decisionStatus == 'used'
                    ? Theme.of(context).colorScheme.primaryContainer
                    : Theme.of(context).colorScheme.surfaceContainerHighest,
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${observation.marketplace} · ${observation.decisionStatus}',
                        style: Theme.of(context).textTheme.titleSmall,
                      ),
                      Text(
                        observation.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      Text(
                        '${_won(observation.priceKrw)}원 · ${observation.matchTier}',
                      ),
                      Text(observation.citationVerified ? '출처 검증됨' : '출처 미검증'),
                      SelectableText(
                        observation.canonicalUrl ?? observation.url,
                        maxLines: 2,
                      ),
                      if (observation.reason.isNotEmpty)
                        Text(
                          observation.reason,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                    ],
                  ),
                ),
              ),
            ),
          if (evidence.observations.isEmpty)
            const SizedBox(
              width: 360,
              child: Card(child: Center(child: Text('저장된 시세 관측값이 없습니다.'))),
            ),
        ],
      ),
    );
  }
}

class _PaneScaffold extends StatelessWidget {
  const _PaneScaffold({required this.title, required this.child});

  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
          child: Text(title, style: Theme.of(context).textTheme.titleMedium),
        ),
        Expanded(child: child),
      ],
    );
  }
}

class _ReviewEvidenceBundle {
  const _ReviewEvidenceBundle({
    required this.workItem,
    required this.photos,
    required this.recognitions,
    required this.categories,
    required this.issues,
    required this.overrides,
    required this.observations,
    required this.recommendations,
    required this.outcomes,
  });

  factory _ReviewEvidenceBundle.fromProduct(ProductDraft product) =>
      const _ReviewEvidenceBundle(
        workItem: null,
        photos: [],
        recognitions: [],
        categories: [],
        issues: [],
        overrides: [],
        observations: [],
        recommendations: [],
        outcomes: [],
      );

  final WorkItem? workItem;
  final List<WorkItemPhoto> photos;
  final List<RecognitionResultRecord> recognitions;
  final List<CategoryDecisionRecord> categories;
  final List<ReviewIssueRecord> issues;
  final List<ManualOverrideRecord> overrides;
  final List<MarketObservationRecord> observations;
  final List<PriceRecommendationRecord> recommendations;
  final List<PriceOutcomeRecord> outcomes;

  _RecognitionReviewView? get recognitionReview {
    if (recognitions.isEmpty) return null;
    try {
      final root = jsonDecode(recognitions.last.evidenceJson);
      if (root is! Map) return null;
      final review = root['review'];
      if (review is! Map || review['performed'] != true) return null;
      final model = review['model'];
      final fields = review['fields'];
      if (model is! String || model.trim().isEmpty || fields is! List) {
        return null;
      }
      final names = fields
          .whereType<String>()
          .map((value) => value.trim())
          .where((value) => value.isNotEmpty)
          .toList(growable: false);
      if (names.isEmpty) return null;
      return _RecognitionReviewView(model: model.trim(), fields: names);
    } on FormatException {
      return null;
    }
  }

  List<_RecognitionFieldView> get recognitionFields {
    if (recognitions.isEmpty) return const [];
    try {
      final root = jsonDecode(recognitions.last.evidenceJson);
      if (root is! Map) return const [];
      final evidence = root['evidence'];
      if (evidence is! Map) return const [];
      final fields = evidence['fields'];
      if (fields is! Map) return const [];
      final result = <_RecognitionFieldView>[];
      for (final entry in fields.entries) {
        final value = entry.value;
        if (value is! Map) continue;
        final candidates = value['candidates'];
        result.add(
          _RecognitionFieldView(
            name: entry.key.toString(),
            value: value['value']?.toString() ?? '확인 필요',
            status: value['status']?.toString() ?? 'unknown',
            confidence: value['confidence'] is num
                ? (value['confidence'] as num).toDouble()
                : 0,
            evidencePhotoIds: value['evidence_photo_ids'] is List
                ? (value['evidence_photo_ids'] as List)
                      .map((item) => item.toString())
                      .toList(growable: false)
                : const [],
            candidates: candidates is List
                ? candidates
                      .whereType<Map>()
                      .map((item) => item['value']?.toString() ?? '')
                      .where((item) => item.isNotEmpty)
                      .toList(growable: false)
                : const [],
          ),
        );
      }
      return result;
    } on FormatException {
      return const [];
    }
  }
}

class _RecognitionReviewView {
  const _RecognitionReviewView({required this.model, required this.fields});

  final String model;
  final List<String> fields;
}

class _RecognitionFieldView {
  const _RecognitionFieldView({
    required this.name,
    required this.value,
    required this.status,
    required this.confidence,
    required this.evidencePhotoIds,
    required this.candidates,
  });

  final String name;
  final String value;
  final String status;
  final double confidence;
  final List<String> evidencePhotoIds;
  final List<String> candidates;
}

String _photoRoleLabel(String role) => switch (role) {
  'front' => '정면',
  'back' => '후면',
  'brandLabel' => '브랜드택',
  'careLabel' => '케어택',
  'sizeLabel' => '사이즈택',
  'modelNumber' => '품번',
  'defect' => '하자',
  'detail' => '디테일',
  _ => '역할 확인 필요',
};

String _fieldLabel(String name) => switch (name) {
  'brand' => '브랜드',
  'model_number' => '품번',
  'item_type' => '의류 종류',
  'target' => '대상',
  'color' => '색상',
  'pattern' => '패턴',
  'material' => '소재',
  'label_size' => '표기 사이즈',
  'recommended_size' => '추천 사이즈',
  'condition' => '상태',
  'defects' => '하자',
  'made_in' => '제조국',
  'estimated_year' => '연식',
  'category_label' => '카테고리 관측',
  'high_risk_brand' => '고위험 브랜드',
  'authenticity_concern' => '정품 우려',
  _ => name,
};

String _won(int? value) {
  if (value == null) return '-';
  return value.toString().replaceAllMapped(
    RegExp(r'\B(?=(\d{3})+(?!\d))'),
    (_) => ',',
  );
}
