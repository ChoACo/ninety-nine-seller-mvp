import 'product_draft.dart';

/// Replaces AI-derived fields while preserving the stored product identity.
class ProductReanalysisMerge {
  const ProductReanalysisMerge._();

  static ProductDraft merge({
    required ProductDraft existing,
    required ProductDraft analyzed,
  }) {
    if (existing.shopMode != analyzed.shopMode) {
      throw StateError(
        '재분석 결과의 판매처 모드가 기존 상품과 다릅니다: '
        '${existing.shopMode.name} != ${analyzed.shopMode.name}',
      );
    }

    return ProductDraft(
      id: existing.id,
      imagePaths: List<String>.unmodifiable(existing.imagePaths),
      brand: analyzed.brand,
      itemName: analyzed.itemName,
      categoryLarge: analyzed.categoryLarge,
      categorySmall: analyzed.categorySmall,
      target: analyzed.target,
      color: analyzed.color,
      labelSize: analyzed.labelSize,
      recommendedSize: analyzed.recommendedSize,
      material: analyzed.material,
      conditionScore: analyzed.conditionScore,
      defects: analyzed.defects,
      innerTagInfo: analyzed.innerTagInfo,
      modelNo: analyzed.modelNo,
      madeIn: analyzed.madeIn,
      estimatedYear: analyzed.estimatedYear,
      price: analyzed.price,
      title: analyzed.title,
      description: analyzed.description,
      tags: List<String>.of(analyzed.tags),
      marketLow: analyzed.marketLow,
      marketTypical: analyzed.marketTypical,
      marketHigh: analyzed.marketHigh,
      marketConfidence: analyzed.marketConfidence,
      marketEvidence: analyzed.marketEvidence,
      seasonDiscountPercent: analyzed.seasonDiscountPercent,
      reviewRequired: analyzed.reviewRequired,
      reviewReason: analyzed.reviewReason,
      authenticityConfidence: analyzed.authenticityConfidence,
      shopMode: existing.shopMode,
      pricingSource: analyzed.pricingSource,
      manualApproved: analyzed.manualApproved,
      reanalysisPending: false,
    );
  }
}
