import 'package:flutter/material.dart';

import '../../../config/shop_mode.dart';
import '../../../models/product_draft.dart';
import 'saved_product_list.dart';
import 'saved_reanalysis_controls.dart';
import 'saved_reanalysis_run_controls.dart';

enum SavedPageScope { ready, review, reanalysis }

class SavedPageContent extends StatefulWidget {
  const SavedPageContent({
    super.key,
    required this.products,
    required this.onEdit,
    required this.onDelete,
    required this.onToggleReviewRequired,
    required this.selectedReviewProductId,
    required this.onReviewProductSelected,
    required this.onRegisterReviewProduct,
    this.onReanalyzeSelected,
    this.onMoveSelectedToReview,
    this.onMoveSelectedToReady,
    this.onCancelReanalysisSelected,
    this.reanalysisBusy = false,
    this.reanalysisPaused = false,
    this.onToggleReanalysisPause,
    this.onStopReanalysis,
    this.initialScope = SavedPageScope.ready,
  });

  final List<ProductDraft> products;
  final ValueChanged<ProductDraft> onEdit;
  final Future<void> Function(ProductDraft product) onDelete;
  final Future<void> Function(ProductDraft product) onToggleReviewRequired;
  final String? selectedReviewProductId;
  final ValueChanged<ProductDraft?> onReviewProductSelected;
  final Future<void> Function(ProductDraft product) onRegisterReviewProduct;
  final Future<void> Function(Set<String> productIds)? onReanalyzeSelected;
  final Future<void> Function(Set<String> productIds)? onMoveSelectedToReview;
  final Future<void> Function(Set<String> productIds)? onMoveSelectedToReady;
  final Future<void> Function(Set<String> productIds)?
  onCancelReanalysisSelected;
  final bool reanalysisBusy;
  final bool reanalysisPaused;
  final VoidCallback? onToggleReanalysisPause;
  final VoidCallback? onStopReanalysis;
  final SavedPageScope initialScope;

  @override
  State<SavedPageContent> createState() => _SavedPageContentState();
}

class _SavedPageContentState extends State<SavedPageContent> {
  final _updatingProductIds = <String>{};
  final _selectedIds = <SavedPageScope, Set<String>>{
    SavedPageScope.ready: <String>{},
    SavedPageScope.review: <String>{},
    SavedPageScope.reanalysis: <String>{},
  };
  final _selectionScopes = <SavedPageScope>{};
  final _submittingScopes = <SavedPageScope>{};
  var _submittingAiReanalysis = false;

  Set<String> _selectionFor(SavedPageScope scope) => _selectedIds[scope]!;

  List<ProductDraft> _productsFor(SavedPageScope scope) {
    return widget.products.where((product) {
      if (product.reanalysisPending) {
        return scope == SavedPageScope.reanalysis;
      }
      return switch (scope) {
        SavedPageScope.ready => !product.reviewRequired,
        SavedPageScope.review => product.reviewRequired,
        SavedPageScope.reanalysis => false,
      };
    }).toList();
  }

  @override
  void didUpdateWidget(covariant SavedPageContent oldWidget) {
    super.didUpdateWidget(oldWidget);
    for (final scope in SavedPageScope.values) {
      final visibleIds = _productsFor(
        scope,
      ).map((product) => product.id).toSet();
      _selectionFor(scope).removeWhere((id) => !visibleIds.contains(id));
    }
  }

  bool _canStartSelection(SavedPageScope scope) {
    return switch (scope) {
      SavedPageScope.ready => widget.onMoveSelectedToReview != null,
      SavedPageScope.review =>
        widget.onMoveSelectedToReady != null ||
            widget.onReanalyzeSelected != null,
      SavedPageScope.reanalysis => widget.onCancelReanalysisSelected != null,
    };
  }

  bool _scopeBusy(SavedPageScope scope) {
    if (_submittingScopes.contains(scope)) return true;
    if (scope == SavedPageScope.review) {
      return _submittingAiReanalysis || widget.reanalysisBusy;
    }
    return false;
  }

  void _startSelection(SavedPageScope scope) {
    setState(() => _selectionScopes.add(scope));
  }

  void _cancelSelection(SavedPageScope scope) {
    setState(() {
      _selectionScopes.remove(scope);
      _selectionFor(scope).clear();
    });
  }

  void _setProductSelected({
    required SavedPageScope scope,
    required ProductDraft product,
    required bool selected,
  }) {
    final visibleIds = _productsFor(scope).map((item) => item.id).toSet();
    if (!visibleIds.contains(product.id)) return;
    setState(() {
      if (selected) {
        _selectionFor(scope).add(product.id);
      } else {
        _selectionFor(scope).remove(product.id);
      }
    });
  }

  void _toggleSelectAll(
    SavedPageScope scope,
    List<ProductDraft> visibleProducts,
  ) {
    final visibleIds = visibleProducts.map((product) => product.id).toSet();
    setState(() {
      final selection = _selectionFor(scope);
      if (visibleIds.isNotEmpty && selection.containsAll(visibleIds)) {
        selection.removeAll(visibleIds);
      } else {
        selection.addAll(visibleIds);
      }
    });
  }

  Set<String> _validatedSelection(SavedPageScope scope) {
    final visibleIds = _productsFor(scope).map((product) => product.id).toSet();
    return Set<String>.unmodifiable(
      _selectionFor(scope).intersection(visibleIds),
    );
  }

  Future<void> _runScopeAction({
    required SavedPageScope scope,
    required Future<void> Function(Set<String>)? callback,
    required String failureLabel,
  }) async {
    final selectedIds = _validatedSelection(scope);
    if (callback == null ||
        selectedIds.isEmpty ||
        _submittingScopes.contains(scope)) {
      return;
    }

    setState(() => _submittingScopes.add(scope));
    try {
      await callback(selectedIds);
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('$failureLabel에 실패했습니다: $error')),
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _submittingScopes.remove(scope);
          _selectionScopes.remove(scope);
          _selectionFor(scope).clear();
        });
      }
    }
  }

  Future<void> _runAiReanalysis() async {
    final callback = widget.onReanalyzeSelected;
    final selectedIds = _validatedSelection(SavedPageScope.review);
    if (callback == null ||
        selectedIds.isEmpty ||
        _submittingAiReanalysis ||
        widget.reanalysisBusy) {
      return;
    }

    setState(() => _submittingAiReanalysis = true);
    try {
      await callback(selectedIds);
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('AI 재검색 실행에 실패했습니다: $error')));
      }
    } finally {
      if (mounted) {
        setState(() {
          _submittingAiReanalysis = false;
          _selectionScopes.remove(SavedPageScope.review);
          _selectionFor(SavedPageScope.review).clear();
        });
      }
    }
  }

  Future<void> _toggleReviewRequired(ProductDraft product) async {
    if (product.reanalysisPending || _updatingProductIds.contains(product.id)) {
      return;
    }
    setState(() => _updatingProductIds.add(product.id));

    try {
      await widget.onToggleReviewRequired(product);
      if (!mounted) return;
      setState(() => _updatingProductIds.remove(product.id));
    } catch (error) {
      if (!mounted) return;
      setState(() => _updatingProductIds.remove(product.id));
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('상태 변경에 실패했습니다: $error')));
    }
  }

  SavedSelectionControls _selectionControls({
    required SavedPageScope scope,
    required String scopeKey,
    required List<ProductDraft> products,
    required String primaryLabel,
    required IconData primaryIcon,
    required Future<void> Function(Set<String>)? primaryCallback,
    String? secondaryLabel,
    IconData? secondaryIcon,
    Key? secondaryKey,
    VoidCallback? onSecondary,
  }) {
    final selection = _selectionFor(scope);
    return SavedSelectionControls(
      scopeKey: scopeKey,
      selectionMode: _selectionScopes.contains(scope),
      totalCount: products.length,
      selectedCount: selection.length,
      busy: _scopeBusy(scope),
      primaryLabel: primaryLabel,
      primaryIcon: primaryIcon,
      onStartSelection: _canStartSelection(scope)
          ? () => _startSelection(scope)
          : null,
      onToggleSelectAll: () => _toggleSelectAll(scope, products),
      onPrimary: primaryCallback == null
          ? null
          : () => _runScopeAction(
              scope: scope,
              callback: primaryCallback,
              failureLabel: '상품 상태 변경',
            ),
      onCancel: () => _cancelSelection(scope),
      secondaryLabel: secondaryLabel,
      secondaryIcon: secondaryIcon,
      secondaryKey: secondaryKey,
      onSecondary: onSecondary,
    );
  }

  @override
  Widget build(BuildContext context) {
    final ready = _productsFor(SavedPageScope.ready);
    final review = _productsFor(SavedPageScope.review);
    final reanalysis = _productsFor(SavedPageScope.reanalysis);

    ProductDraft? selectedReviewProduct;
    for (final product in review) {
      if (product.shopMode == ShopMode.bunjang &&
          product.id == widget.selectedReviewProductId) {
        selectedReviewProduct = product;
        break;
      }
    }

    if (widget.products.isEmpty) {
      return const Center(child: Text('저장된 상품이 없습니다.'));
    }

    return DefaultTabController(
      length: 3,
      initialIndex: widget.initialScope.index,
      child: Column(
        children: [
          TabBar(
            tabs: [
              Tab(text: '등록 가능 ${ready.length}'),
              Tab(text: '상품 분석 필요 ${review.length}'),
              Tab(text: '재분석 상품 ${reanalysis.length}'),
            ],
          ),
          Expanded(
            child: TabBarView(
              children: [
                Column(
                  children: [
                    _selectionControls(
                      scope: SavedPageScope.ready,
                      scopeKey: 'ready',
                      products: ready,
                      primaryLabel: '상품 분석 하기',
                      primaryIcon: Icons.search,
                      primaryCallback: widget.onMoveSelectedToReview,
                    ),
                    Expanded(
                      child: SavedProductList(
                        products: ready,
                        emptyText: '등록 가능한 상품이 없습니다.',
                        onEdit: widget.onEdit,
                        onDelete: widget.onDelete,
                        onToggleReviewRequired: _toggleReviewRequired,
                        updatingProductIds: _updatingProductIds,
                        selectionMode: _selectionScopes.contains(
                          SavedPageScope.ready,
                        ),
                        selectedIds: _selectionFor(SavedPageScope.ready),
                        onSelectionChanged: (product, selected) =>
                            _setProductSelected(
                              scope: SavedPageScope.ready,
                              product: product,
                              selected: selected,
                            ),
                      ),
                    ),
                  ],
                ),
                Column(
                  children: [
                    _selectionControls(
                      scope: SavedPageScope.review,
                      scopeKey: 'review',
                      products: review,
                      primaryLabel: '등록 하기',
                      primaryIcon: Icons.check_circle_outline,
                      primaryCallback: widget.onMoveSelectedToReady,
                      secondaryLabel: 'AI 재검색 실행',
                      secondaryIcon: Icons.rocket_launch,
                      secondaryKey: const ValueKey('review-ai-reanalysis'),
                      onSecondary: _runAiReanalysis,
                    ),
                    Expanded(
                      child: SavedProductList(
                        products: review,
                        emptyText: '추가 검증이 필요한 상품이 없습니다.',
                        onEdit: widget.onEdit,
                        onDelete: widget.onDelete,
                        onToggleReviewRequired: _toggleReviewRequired,
                        updatingProductIds: _updatingProductIds,
                        showReviewReason: true,
                        selectedProductId: widget.selectedReviewProductId,
                        onSelect: (product) => widget.onReviewProductSelected(
                          product.id == widget.selectedReviewProductId
                              ? null
                              : product,
                        ),
                        selectionMode: _selectionScopes.contains(
                          SavedPageScope.review,
                        ),
                        selectedIds: _selectionFor(SavedPageScope.review),
                        onSelectionChanged: (product, selected) =>
                            _setProductSelected(
                              scope: SavedPageScope.review,
                              product: product,
                              selected: selected,
                            ),
                      ),
                    ),
                    if (selectedReviewProduct != null)
                      SafeArea(
                        top: false,
                        minimum: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                        child: SizedBox(
                          width: double.infinity,
                          child: FilledButton.icon(
                            onPressed: () => widget.onRegisterReviewProduct(
                              selectedReviewProduct!,
                            ),
                            icon: const Icon(Icons.publish),
                            label: const Text('등록하기'),
                          ),
                        ),
                      ),
                  ],
                ),
                Column(
                  children: [
                    SavedReanalysisRunControls(
                      running: widget.reanalysisBusy,
                      paused: widget.reanalysisPaused,
                      onTogglePause: widget.onToggleReanalysisPause,
                      onStop: widget.onStopReanalysis,
                    ),
                    _selectionControls(
                      scope: SavedPageScope.reanalysis,
                      scopeKey: 'reanalysis',
                      products: reanalysis,
                      primaryLabel: '보류 하기',
                      primaryIcon: Icons.pause_circle_outline,
                      primaryCallback: widget.onCancelReanalysisSelected,
                    ),
                    Expanded(
                      child: SavedProductList(
                        products: reanalysis,
                        emptyText: '재분석 중인 상품이 없습니다.',
                        onEdit: widget.onEdit,
                        onDelete: widget.onDelete,
                        onToggleReviewRequired: _toggleReviewRequired,
                        updatingProductIds: _updatingProductIds,
                        showReviewReason: true,
                        selectionMode: _selectionScopes.contains(
                          SavedPageScope.reanalysis,
                        ),
                        selectedIds: _selectionFor(SavedPageScope.reanalysis),
                        onSelectionChanged: (product, selected) =>
                            _setProductSelected(
                              scope: SavedPageScope.reanalysis,
                              product: product,
                              selected: selected,
                            ),
                        productActionsEnabled: false,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
