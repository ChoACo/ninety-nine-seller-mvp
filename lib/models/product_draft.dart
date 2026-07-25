import '../config/shop_mode.dart';
import 'bunjang_clothing_size_rules.dart';

enum PricingSource {
  legacySearch,
  marketV2,
  bunjangAnchor,
  fallback,
  priceTable,
  manual,
  unknown,
}

class ProductDraft {
  ProductDraft({
    required this.id,
    required this.imagePaths,
    required this.brand,
    required this.itemName,
    required this.categoryLarge,
    required this.categorySmall,
    required this.target,
    required this.color,
    required this.labelSize,
    required this.recommendedSize,
    required this.material,
    required this.conditionScore,
    required this.defects,
    required this.innerTagInfo,
    required this.modelNo,
    required this.madeIn,
    required this.estimatedYear,
    required this.price,
    required this.title,
    required this.description,
    required this.tags,
    this.marketLow = 0,
    this.marketTypical = 0,
    this.marketHigh = 0,
    this.marketConfidence = 0,
    this.marketEvidence = '',
    this.seasonDiscountPercent = 0,
    this.reviewRequired = false,
    this.reviewReason = '',
    this.authenticityConfidence = 0,
    this.shopMode = ShopMode.myShop,
    this.pricingSource = PricingSource.unknown,
    this.manualApproved = false,
    this.reanalysisPending = false,
  });

  final String id;
  final List<String> imagePaths;
  String brand;
  String itemName;
  String categoryLarge;
  String categorySmall;
  String target;
  String color;
  String labelSize;
  String recommendedSize;
  String material;
  int conditionScore;
  String defects;
  String innerTagInfo;
  String modelNo;
  String madeIn;
  String estimatedYear;
  int price;
  String title;
  String description;
  List<String> tags;
  int marketLow;
  int marketTypical;
  int marketHigh;
  int marketConfidence;
  String marketEvidence;
  int seasonDiscountPercent;
  bool reviewRequired;
  String reviewReason;
  int authenticityConfidence;
  ShopMode shopMode;
  PricingSource pricingSource;
  bool manualApproved;
  bool reanalysisPending;

  bool get hasVerifiedSearchPrice =>
      pricingSource == PricingSource.marketV2 &&
      price >= 500 &&
      marketLow >= 500 &&
      marketTypical >= 500 &&
      marketHigh >= 500 &&
      !marketEvidence.startsWith('검색 실패') &&
      !marketEvidence.contains('임시 산정');

  bool get hasAcceptedFallbackPrice => false;

  bool get hasAcceptedManualPrice => price > 0 && manualApproved;

  List<String> get missingRegistrationFields {
    final missing = <String>[];
    if (imagePaths.isEmpty) missing.add('사진');
    if (brand.trim().isEmpty) missing.add('브랜드');
    if (itemName.trim().isEmpty) missing.add('상품명');
    if (categorySmall.trim().isEmpty) missing.add('카테고리');
    if (target.trim().isEmpty) missing.add('성별/대상');
    if (color.trim().isEmpty) missing.add('색상');
    if (BunjangClothingSizeRules.isUnavailable(recommendedSize)) {
      missing.add('사이즈');
    }
    if (price < 3000) missing.add('가격(3,000원 이상)');
    if (title.trim().isEmpty) missing.add('제목');
    if (description.trim().isEmpty) missing.add('본문');
    return List.unmodifiable(missing);
  }

  bool get hasRequiredBunjangFields => missingRegistrationFields.isEmpty;

  bool get hasAcceptedBunjangPrice =>
      price >= 3000 &&
      (pricingSource == PricingSource.bunjangAnchor || manualApproved);

  bool get isExportReady {
    if (reanalysisPending) return false;
    if (shopMode == ShopMode.bunjang) {
      return !reviewRequired &&
          hasRequiredBunjangFields &&
          hasAcceptedBunjangPrice;
    }
    return !reviewRequired &&
        (hasVerifiedSearchPrice || hasAcceptedManualPrice);
  }

  ProductDraft copy() => ProductDraft(
    id: id,
    imagePaths: List<String>.from(imagePaths),
    brand: brand,
    itemName: itemName,
    categoryLarge: categoryLarge,
    categorySmall: categorySmall,
    target: target,
    color: color,
    labelSize: labelSize,
    recommendedSize: recommendedSize,
    material: material,
    conditionScore: conditionScore,
    defects: defects,
    innerTagInfo: innerTagInfo,
    modelNo: modelNo,
    madeIn: madeIn,
    estimatedYear: estimatedYear,
    price: price,
    title: title,
    description: description,
    tags: List<String>.from(tags),
    marketLow: marketLow,
    marketTypical: marketTypical,
    marketHigh: marketHigh,
    marketConfidence: marketConfidence,
    marketEvidence: marketEvidence,
    seasonDiscountPercent: seasonDiscountPercent,
    reviewRequired: reviewRequired,
    reviewReason: reviewReason,
    authenticityConfidence: authenticityConfidence,
    shopMode: shopMode,
    pricingSource: pricingSource,
    manualApproved: manualApproved,
    reanalysisPending: reanalysisPending,
  );

  String get priceFailureMessage {
    if (shopMode == ShopMode.bunjang) {
      if (reviewRequired && reviewReason.trim().isNotEmpty) {
        return reviewReason.trim();
      }
      if (price < 3000) return '가격을 3,000원 이상 입력해 주세요.';
      if (!hasAcceptedBunjangPrice) {
        return '번장 기준 가격 또는 수동 승인이 필요합니다.';
      }
      return '';
    }
    if (hasAcceptedManualPrice) return '';
    if (hasVerifiedSearchPrice) return '';
    if (marketEvidence.startsWith('검색 실패')) return marketEvidence;
    return '검색 실패 (검증된 검색 가격 없음)';
  }

  Map<String, Object?> toDb() {
    return {
      'id': id,
      'image_paths': imagePaths.join('|'),
      'brand': brand,
      'item_name': itemName,
      'category_large': categoryLarge,
      'category_small': categorySmall,
      'target': target,
      'color': color,
      'label_size': labelSize,
      'recommended_size': recommendedSize,
      'material': material,
      'condition_score': conditionScore,
      'defects': defects,
      'inner_tag_info': innerTagInfo,
      'model_no': modelNo,
      'made_in': madeIn,
      'estimated_year': estimatedYear,
      'price': price,
      'title': title,
      'description': description,
      'tags': tags.join(','),
      'market_low': marketLow,
      'market_typical': marketTypical,
      'market_high': marketHigh,
      'market_confidence': marketConfidence,
      'market_evidence': marketEvidence,
      'season_discount_percent': seasonDiscountPercent,
      'review_required': reviewRequired ? 1 : 0,
      'review_reason': reviewReason,
      'authenticity_confidence': authenticityConfidence,
      'shop_mode': shopMode.name,
      'pricing_source': pricingSource.name,
      'manual_approved': manualApproved ? 1 : 0,
      'reanalysis_pending': reanalysisPending ? 1 : 0,
      'excel_created': 0,
      'created_at': DateTime.now().toIso8601String(),
    };
  }

  static ProductDraft fromDb(Map<String, Object?> row) {
    return ProductDraft(
      id: row['id'] as String,
      imagePaths: ((row['image_paths'] as String?) ?? '')
          .split('|')
          .where((e) => e.isNotEmpty)
          .toList(),
      brand: row['brand'] as String? ?? '',
      itemName: row['item_name'] as String? ?? '',
      categoryLarge: row['category_large'] as String? ?? '',
      categorySmall: row['category_small'] as String? ?? '',
      target: row['target'] as String? ?? '',
      color: row['color'] as String? ?? '',
      labelSize: row['label_size'] as String? ?? '',
      recommendedSize: row['recommended_size'] as String? ?? '',
      material: row['material'] as String? ?? '',
      conditionScore: row['condition_score'] as int? ?? 0,
      defects: row['defects'] as String? ?? '',
      innerTagInfo: row['inner_tag_info'] as String? ?? '',
      modelNo: row['model_no'] as String? ?? '',
      madeIn: row['made_in'] as String? ?? '',
      estimatedYear: row['estimated_year'] as String? ?? '',
      price: row['price'] as int? ?? 0,
      title: row['title'] as String? ?? '',
      description: row['description'] as String? ?? '',
      tags: ((row['tags'] as String?) ?? '')
          .split(',')
          .where((e) => e.isNotEmpty)
          .toList(),
      marketLow: _dbInt(row['market_low']),
      marketTypical: _dbInt(row['market_typical']),
      marketHigh: _dbInt(row['market_high']),
      marketConfidence: _dbInt(row['market_confidence']),
      marketEvidence: row['market_evidence'] as String? ?? '',
      seasonDiscountPercent: _dbInt(row['season_discount_percent']),
      reviewRequired: _dbInt(row['review_required']) == 1,
      reviewReason: row['review_reason'] as String? ?? '',
      authenticityConfidence: _dbInt(row['authenticity_confidence']),
      shopMode: _dbShopMode(row['shop_mode']),
      pricingSource: _dbPricingSource(row['pricing_source']),
      manualApproved: _dbInt(row['manual_approved']) == 1,
      reanalysisPending: _dbInt(row['reanalysis_pending']) == 1,
    );
  }

  static int _dbInt(Object? value) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    return int.tryParse(value?.toString() ?? '') ?? 0;
  }

  static ShopMode _dbShopMode(Object? value) {
    final stored = value?.toString().trim();
    return ShopMode.values.firstWhere(
      (mode) => mode.name == stored,
      orElse: () => ShopMode.myShop,
    );
  }

  static PricingSource _dbPricingSource(Object? value) {
    final stored = value?.toString().trim();
    return PricingSource.values.firstWhere(
      (source) => source.name == stored,
      orElse: () => PricingSource.unknown,
    );
  }
}
