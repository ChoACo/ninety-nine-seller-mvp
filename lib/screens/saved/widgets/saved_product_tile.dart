import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../../config/shop_mode.dart';
import '../../../models/product_draft.dart';
import '../../../widgets/cached_thumbnail_image.dart';

class SavedProductTile extends StatelessWidget {
  const SavedProductTile({
    super.key,
    required this.product,
    required this.selected,
    required this.showReviewReason,
    required this.statusChangePending,
    required this.onToggleReviewRequired,
    required this.onEdit,
    required this.onDelete,
    this.onTap,
    this.selectionMode = false,
    this.selectionSelected = false,
    this.onSelectionChanged,
    this.productActionsEnabled = true,
  });

  final ProductDraft product;
  final bool selected;
  final bool showReviewReason;
  final bool statusChangePending;
  final Future<void> Function(ProductDraft product) onToggleReviewRequired;
  final ValueChanged<ProductDraft> onEdit;
  final Future<void> Function(ProductDraft product) onDelete;
  final VoidCallback? onTap;
  final bool selectionMode;
  final bool selectionSelected;
  final ValueChanged<bool>? onSelectionChanged;
  final bool productActionsEnabled;

  @override
  Widget build(BuildContext context) {
    return ListTile(
      selected: selected,
      selectedTileColor: Theme.of(
        context,
      ).colorScheme.primaryContainer.withValues(alpha: 0.35),
      onTap: selectionMode && onSelectionChanged != null
          ? () => onSelectionChanged!(!selectionSelected)
          : onTap,
      leading: product.imagePaths.isEmpty
          ? const Icon(Icons.checkroom)
          : CachedThumbnailImage(
              imagePath: product.imagePaths.first,
              width: 56,
              height: 56,
              fit: BoxFit.cover,
              maxDimension: 140,
            ),
      title: Text(product.title),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            '${product.target} · ${product.categorySmall} · ${product.recommendedSize} · 사진 ${product.imagePaths.length}장 · ${product.priceFailureMessage.isEmpty
                ? '${NumberFormat.decimalPattern('ko_KR').format(product.price)}원'
                : product.shopMode == ShopMode.bunjang
                ? '등록 보류'
                : '가격 검색 실패'}',
          ),
          if (product.shopMode == ShopMode.bunjang &&
              product.hasAcceptedBunjangPrice)
            Text(
              '${product.manualApproved
                  ? '수동 승인 가격'
                  : product.pricingSource == PricingSource.bunjangAnchor
                  ? '번장 단일 기준 가격'
                  : '검증된 시세'} · ${NumberFormat.decimalPattern('ko_KR').format(product.price)}원',
              style: Theme.of(context).textTheme.bodySmall,
            )
          else if (product.hasVerifiedSearchPrice)
            Text(
              '시세 ${NumberFormat.decimalPattern('ko_KR').format(product.marketLow)}-${NumberFormat.decimalPattern('ko_KR').format(product.marketHigh)}원 · 신뢰도 ${product.marketConfidence}%',
              style: Theme.of(context).textTheme.bodySmall,
            )
          else if (product.hasAcceptedFallbackPrice)
            Text(
              '대체 시세 · ${NumberFormat.decimalPattern('ko_KR').format(product.price)}원',
              style: Theme.of(context).textTheme.bodySmall,
            )
          else if (product.hasAcceptedManualPrice)
            Text(
              '수동 승인 가격 · ${NumberFormat.decimalPattern('ko_KR').format(product.price)}원',
              style: Theme.of(context).textTheme.bodySmall,
            )
          else if (product.priceFailureMessage.isNotEmpty)
            Text(
              product.priceFailureMessage,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          if (showReviewReason &&
              product.reviewReason.isNotEmpty &&
              product.reviewReason != product.priceFailureMessage)
            Text(
              product.reviewReason,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          if (showReviewReason &&
              product.shopMode == ShopMode.bunjang &&
              product.missingRegistrationFields.isNotEmpty)
            Text(
              '필수 입력: ${product.missingRegistrationFields.join(', ')}',
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
        ],
      ),
      isThreeLine: true,
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (selectionMode)
            Checkbox(
              key: ValueKey('selection-checkbox-${product.id}'),
              value: selectionSelected,
              onChanged: onSelectionChanged == null
                  ? null
                  : (value) => onSelectionChanged!(value ?? false),
            )
          else ...[
            IconButton(
              tooltip: product.reviewRequired ? '등록 가능으로 이동' : '분석 필요로 보류',
              onPressed: statusChangePending || !productActionsEnabled
                  ? null
                  : () => onToggleReviewRequired(product),
              icon: Icon(
                product.reviewRequired
                    ? Icons.check_circle_outline
                    : Icons.pause_circle_outline,
                color: product.reviewRequired ? Colors.green : Colors.orange,
              ),
            ),
            IconButton(
              tooltip: '수정',
              onPressed: productActionsEnabled ? () => onEdit(product) : null,
              icon: const Icon(Icons.edit),
            ),
            IconButton(
              tooltip: '삭제',
              onPressed: productActionsEnabled ? () => onDelete(product) : null,
              icon: const Icon(Icons.delete_outline),
            ),
          ],
        ],
      ),
    );
  }
}
