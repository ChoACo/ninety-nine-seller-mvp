import 'package:flutter/material.dart';

import '../models/product_draft.dart';
import 'saved/widgets/saved_page_content.dart';

export 'saved/widgets/saved_page_content.dart' show SavedPageScope;

class SavedPage extends StatelessWidget {
  const SavedPage({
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
  Widget build(BuildContext context) {
    return SavedPageContent(
      products: products,
      onEdit: onEdit,
      onDelete: onDelete,
      onToggleReviewRequired: onToggleReviewRequired,
      selectedReviewProductId: selectedReviewProductId,
      onReviewProductSelected: onReviewProductSelected,
      onRegisterReviewProduct: onRegisterReviewProduct,
      onReanalyzeSelected: onReanalyzeSelected,
      onMoveSelectedToReview: onMoveSelectedToReview,
      onMoveSelectedToReady: onMoveSelectedToReady,
      onCancelReanalysisSelected: onCancelReanalysisSelected,
      reanalysisBusy: reanalysisBusy,
      reanalysisPaused: reanalysisPaused,
      onToggleReanalysisPause: onToggleReanalysisPause,
      onStopReanalysis: onStopReanalysis,
      initialScope: initialScope,
    );
  }
}
