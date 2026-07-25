import 'package:flutter/material.dart';

import '../../../config/shop_mode.dart';
import '../../../models/product_draft.dart';
import 'saved_product_tile.dart';

class SavedProductList extends StatelessWidget {
  const SavedProductList({
    super.key,
    required this.products,
    required this.emptyText,
    required this.onEdit,
    required this.onDelete,
    required this.onToggleReviewRequired,
    required this.updatingProductIds,
    this.showReviewReason = false,
    this.selectedProductId,
    this.onSelect,
    this.selectionMode = false,
    this.selectedIds = const <String>{},
    this.onSelectionChanged,
    this.productActionsEnabled = true,
  });

  final List<ProductDraft> products;
  final String emptyText;
  final ValueChanged<ProductDraft> onEdit;
  final Future<void> Function(ProductDraft product) onDelete;
  final Future<void> Function(ProductDraft product) onToggleReviewRequired;
  final Set<String> updatingProductIds;
  final bool showReviewReason;
  final String? selectedProductId;
  final ValueChanged<ProductDraft>? onSelect;
  final bool selectionMode;
  final Set<String> selectedIds;
  final void Function(ProductDraft product, bool selected)? onSelectionChanged;
  final bool productActionsEnabled;

  @override
  Widget build(BuildContext context) {
    if (products.isEmpty) return Center(child: Text(emptyText));
    return ListView.separated(
      padding: const EdgeInsets.all(16),
      itemCount: products.length,
      separatorBuilder: (_, __) => const Divider(),
      itemBuilder: (context, index) {
        final product = products[index];
        final canSelectForRegistration =
            !selectionMode &&
            onSelect != null &&
            product.shopMode == ShopMode.bunjang;
        final selectedForAction = selectedIds.contains(product.id);
        return SavedProductTile(
          product: product,
          selected:
              selectedForAction ||
              (canSelectForRegistration && selectedProductId == product.id),
          onTap: canSelectForRegistration ? () => onSelect!(product) : null,
          selectionMode: selectionMode,
          selectionSelected: selectedForAction,
          onSelectionChanged: onSelectionChanged == null
              ? null
              : (selected) => onSelectionChanged!(product, selected),
          showReviewReason: showReviewReason,
          statusChangePending: updatingProductIds.contains(product.id),
          productActionsEnabled: productActionsEnabled,
          onToggleReviewRequired: onToggleReviewRequired,
          onEdit: onEdit,
          onDelete: onDelete,
        );
      },
    );
  }
}
