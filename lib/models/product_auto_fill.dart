enum ProductAutoFillStatus {
  notRun,
  running,
  applied,
  manualCompleted,
  reviewRequired,
  failed,
}

enum ProductListingField {
  productName,
  category,
  size,
  condition,
  description,
  tags,
  price,
}

enum ProductDetectedCondition {
  nearUnused,
  good,
  lightWear,
  normalWear,
  defect,
  review,
}

enum ProductDetectedGender { female, male, unisex, review }

enum ProductBrandStatus {
  canonical,
  readableUnverified,
  visualOnly,
  conflicting,
  unknown,
  unbranded,
}

enum ProductBrandEvidence {
  labelText,
  visualInference,
  explicitUnbranded,
  none,
}

final class ProductBrandResolution {
  const ProductBrandResolution({
    required this.displayName,
    required this.rawText,
    required this.status,
    required this.evidence,
    required this.confidence,
  });

  final String displayName;
  final String? rawText;
  final ProductBrandStatus status;
  final ProductBrandEvidence evidence;
  final double confidence;

  bool get needsReview => switch (status) {
    ProductBrandStatus.canonical ||
    ProductBrandStatus.readableUnverified ||
    ProductBrandStatus.unbranded =>
      confidence < ProductAutoFillResult.autoApplyFieldConfidence,
    ProductBrandStatus.visualOnly ||
    ProductBrandStatus.conflicting ||
    ProductBrandStatus.unknown => true,
  };
}

final class ProductAutoFillResult {
  const ProductAutoFillResult({
    required this.productGroupId,
    required this.categoryId,
    required this.suggestedCategoryIds,
    required this.size,
    required this.brand,
    required this.primaryColor,
    required this.material,
    required this.recommendedSize,
    required this.detectedCondition,
    required this.features,
    required this.defects,
    required this.confidence,
    required this.reviewReason,
    this.productType,
    this.gender = ProductDetectedGender.review,
    this.rawBrand,
    this.rawSize,
    this.fieldConfidences = const <String, double>{},
    this.photoRoles = const <String>[],
    this.productNameDraft,
    this.descriptionDraft,
    this.tagsDraft,
    this.strictCategoryAssignment = false,
    this.genderTieBreaker = false,
  });

  final String productGroupId;
  final String? categoryId;
  final List<String> suggestedCategoryIds;
  final String? size;
  final String? brand;
  final String? primaryColor;
  final String? material;
  final String? recommendedSize;
  final String? productType;
  final ProductDetectedGender gender;
  final String? rawBrand;
  final String? rawSize;
  final Map<String, double> fieldConfidences;
  final List<String> photoRoles;
  final String? productNameDraft;
  final String? descriptionDraft;
  final String? tagsDraft;
  final bool strictCategoryAssignment;
  final bool genderTieBreaker;
  final ProductDetectedCondition detectedCondition;
  final List<String> features;
  final List<String> defects;
  final double confidence;
  final String? reviewReason;

  static const double reviewFieldConfidence = 0.60;
  static const double autoApplyFieldConfidence = 0.82;

  bool get hasHighConfidence => confidence >= 0.82;
  bool get hasMediumConfidence => confidence >= 0.60;

  String? get normalizedSize => _normalizedText(size);

  String? get effectiveBrand =>
      _normalizedText(brand) ?? _normalizedText(rawBrand);

  double confidenceFor(String field) {
    final value = fieldConfidences[field];
    if (value == null || !value.isFinite) return 0;
    return value.clamp(0.0, 1.0).toDouble();
  }

  bool get hasReliableNormalizedSize {
    // Gemini fact extraction can confidently normalize a readable size label
    // while omitting the optional verbatim `rawSize` field. The normalized
    // value is what is written to the listing, so do not reject it solely for
    // that omission. When raw text is supplied, it must still clear review.
    final raw = _normalizedText(rawSize);
    return normalizedSize != null &&
        confidenceFor('normalizedSize') >= autoApplyFieldConfidence &&
        (raw == null || confidenceFor('rawSize') >= reviewFieldConfidence);
  }

  String? get reliableNormalizedSize =>
      hasReliableNormalizedSize ? normalizedSize : null;

  String? get reliableRecommendedSize {
    final value = _normalizedText(recommendedSize);
    if (value == null ||
        confidenceFor('recommendedSize') < autoApplyFieldConfidence) {
      return null;
    }
    return value;
  }

  ProductAutoFillResult copyWith({
    String? categoryId,
    bool clearCategoryId = false,
    List<String>? suggestedCategoryIds,
    String? size,
    String? brand,
    String? rawBrand,
    String? rawSize,
    ProductDetectedGender? gender,
    Map<String, double>? fieldConfidences,
    List<String>? photoRoles,
    double? confidence,
    String? productNameDraft,
    String? descriptionDraft,
    String? tagsDraft,
    bool? strictCategoryAssignment,
    bool? genderTieBreaker,
  }) {
    return ProductAutoFillResult(
      productGroupId: productGroupId,
      categoryId: clearCategoryId ? null : categoryId ?? this.categoryId,
      suggestedCategoryIds: suggestedCategoryIds ?? this.suggestedCategoryIds,
      size: size ?? this.size,
      brand: brand ?? this.brand,
      primaryColor: primaryColor,
      material: material,
      recommendedSize: recommendedSize,
      detectedCondition: detectedCondition,
      features: features,
      defects: defects,
      confidence: confidence ?? this.confidence,
      reviewReason: reviewReason,
      productType: productType,
      gender: gender ?? this.gender,
      rawBrand: rawBrand ?? this.rawBrand,
      rawSize: rawSize ?? this.rawSize,
      fieldConfidences: fieldConfidences ?? this.fieldConfidences,
      photoRoles: photoRoles ?? this.photoRoles,
      productNameDraft: productNameDraft ?? this.productNameDraft,
      descriptionDraft: descriptionDraft ?? this.descriptionDraft,
      tagsDraft: tagsDraft ?? this.tagsDraft,
      strictCategoryAssignment:
          strictCategoryAssignment ?? this.strictCategoryAssignment,
      genderTieBreaker: genderTieBreaker ?? this.genderTieBreaker,
    );
  }
}

String? _normalizedText(String? value) {
  final normalized = value?.replaceAll(RegExp(r'\s+'), ' ').trim();
  return normalized == null || normalized.isEmpty ? null : normalized;
}
