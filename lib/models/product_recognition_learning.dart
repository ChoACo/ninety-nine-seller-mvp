enum ProductLearningField {
  brand,
  productType,
  gender,
  category,
  rawSize,
  normalizedSize,
  recommendedSize,
  color,
  imageRole,
}

extension ProductLearningFieldStorage on ProductLearningField {
  String get storageName => switch (this) {
    ProductLearningField.brand => 'brand',
    ProductLearningField.productType => 'productType',
    ProductLearningField.gender => 'gender',
    ProductLearningField.category => 'category',
    ProductLearningField.rawSize => 'rawSize',
    ProductLearningField.normalizedSize => 'normalizedSize',
    ProductLearningField.recommendedSize => 'recommendedSize',
    ProductLearningField.color => 'color',
    ProductLearningField.imageRole => 'imageRole',
  };

  static ProductLearningField? tryParse(String value) {
    for (final field in ProductLearningField.values) {
      if (field.storageName == value) return field;
    }
    return null;
  }
}

enum ProductCorrectionSource {
  directEdit,
  acceptedSuggestion,
  finalSaveWithoutEdit,
  aiRetry,
  aiInitial,
}

enum ProductCorrectionConfirmation { excelExportAttempt }

extension ProductCorrectionConfirmationStorage
    on ProductCorrectionConfirmation {
  String get storageName => name;

  static ProductCorrectionConfirmation parse(String value) {
    for (final confirmation in ProductCorrectionConfirmation.values) {
      if (confirmation.name == value) return confirmation;
    }
    throw const FormatException('invalid correction confirmation');
  }
}

extension ProductCorrectionSourceStorage on ProductCorrectionSource {
  String get storageName => name;

  double get weight => switch (this) {
    ProductCorrectionSource.directEdit => 1,
    ProductCorrectionSource.acceptedSuggestion => 0.85,
    ProductCorrectionSource.finalSaveWithoutEdit => 0.30,
    ProductCorrectionSource.aiRetry => 0.10,
    ProductCorrectionSource.aiInitial => 0,
  };

  bool get isDirectUserTruth => this == ProductCorrectionSource.directEdit;

  static ProductCorrectionSource parse(String value) {
    for (final source in ProductCorrectionSource.values) {
      if (source.name == value) return source;
    }
    throw const FormatException('invalid correction source');
  }
}

enum ProductLearningDecision {
  autoApply,
  collectMoreData,
  manualReview,
  reject,
}

final class ProductRecognitionLog {
  const ProductRecognitionLog({
    required this.eventId,
    required this.productGroupId,
    required this.occurredAt,
    required this.brandRaw,
    required this.normalizedBrand,
    required this.productType,
    required this.gender,
    required this.categoryId,
    required this.rawSize,
    required this.normalizedSize,
    required this.recommendedSize,
    required this.primaryColor,
    required this.photoRoles,
    required this.fieldConfidences,
    required this.reanalysisSucceeded,
    required this.promptVersion,
    required this.modelVersion,
    this.isReanalysis = false,
    this.reanalysisOutcomes = const <String, bool>{},
  });

  final String eventId;
  final String productGroupId;
  final DateTime occurredAt;
  final String? brandRaw;
  final String? normalizedBrand;
  final String? productType;
  final String? gender;
  final String? categoryId;
  final String? rawSize;
  final String? normalizedSize;
  final String? recommendedSize;
  final String? primaryColor;
  final Map<String, String> photoRoles;
  final Map<String, double> fieldConfidences;
  final bool isReanalysis;
  final bool reanalysisSucceeded;
  final Map<String, bool> reanalysisOutcomes;
  final String promptVersion;
  final String modelVersion;

  factory ProductRecognitionLog.fromJson(Map<dynamic, dynamic> json) {
    final roles = <String, String>{};
    final rawRoles = json['photoRoles'];
    if (rawRoles is Map) {
      for (final entry in rawRoles.entries) {
        roles[entry.key.toString()] = entry.value.toString();
      }
    }
    final confidences = <String, double>{};
    final rawConfidences = json['fieldConfidences'];
    if (rawConfidences is Map) {
      for (final entry in rawConfidences.entries) {
        final value = entry.value;
        if (value is num && value.isFinite) {
          confidences[entry.key.toString()] = value.toDouble().clamp(0, 1);
        }
      }
    }
    final outcomes = <String, bool>{};
    final rawOutcomes = json['reanalysisOutcomes'];
    if (rawOutcomes is Map) {
      for (final entry in rawOutcomes.entries) {
        if (entry.value is bool) {
          outcomes[entry.key.toString()] = entry.value as bool;
        }
      }
    }
    return ProductRecognitionLog(
      eventId: json['eventId']?.toString() ?? '',
      productGroupId: json['productGroupId']?.toString() ?? '',
      occurredAt:
          DateTime.tryParse(json['occurredAt']?.toString() ?? '')?.toUtc() ??
          DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
      brandRaw: _nullableText(json['brandRaw']),
      normalizedBrand: _nullableText(json['normalizedBrand']),
      productType: _nullableText(json['productType']),
      gender: _nullableText(json['gender']),
      categoryId: _nullableText(json['categoryId']),
      rawSize: _nullableText(json['rawSize']),
      normalizedSize: _nullableText(json['normalizedSize']),
      recommendedSize: _nullableText(json['recommendedSize']),
      primaryColor: _nullableText(json['primaryColor']),
      photoRoles: Map<String, String>.unmodifiable(roles),
      fieldConfidences: Map<String, double>.unmodifiable(confidences),
      isReanalysis: json['isReanalysis'] == true,
      reanalysisSucceeded: json['reanalysisSucceeded'] == true,
      reanalysisOutcomes: Map<String, bool>.unmodifiable(outcomes),
      promptVersion: json['promptVersion']?.toString() ?? '',
      modelVersion: json['modelVersion']?.toString() ?? '',
    );
  }

  Object? valueFor(ProductLearningField field) => switch (field) {
    ProductLearningField.brand => normalizedBrand ?? brandRaw,
    ProductLearningField.productType => productType,
    ProductLearningField.gender => gender,
    ProductLearningField.category => categoryId,
    ProductLearningField.rawSize => rawSize,
    ProductLearningField.normalizedSize => normalizedSize,
    ProductLearningField.recommendedSize => recommendedSize,
    ProductLearningField.color => primaryColor,
    ProductLearningField.imageRole => photoRoles.isEmpty ? null : photoRoles,
  };

  Map<String, Object?> toJson() => <String, Object?>{
    'schemaVersion': 1,
    'eventId': eventId,
    'productGroupId': productGroupId,
    'occurredAt': occurredAt.toUtc().toIso8601String(),
    'brandRaw': brandRaw,
    'normalizedBrand': normalizedBrand,
    'productType': productType,
    'gender': gender,
    'categoryId': categoryId,
    'rawSize': rawSize,
    'normalizedSize': normalizedSize,
    'recommendedSize': recommendedSize,
    'primaryColor': primaryColor,
    'photoRoles': photoRoles,
    'fieldConfidences': fieldConfidences,
    'isReanalysis': isReanalysis,
    'reanalysisSucceeded': reanalysisSucceeded,
    'reanalysisOutcomes': reanalysisOutcomes,
    'promptVersion': promptVersion,
    'modelVersion': modelVersion,
  };
}

final class ProductCorrectionConditions {
  const ProductCorrectionConditions({
    this.gender,
    this.categoryId,
    this.brand,
    this.productType,
  });

  final String? gender;
  final String? categoryId;
  final String? brand;
  final String? productType;

  factory ProductCorrectionConditions.fromJson(Map<dynamic, dynamic> json) {
    return ProductCorrectionConditions(
      gender: _nullableText(json['gender']),
      categoryId: _nullableText(json['categoryId']),
      brand: _nullableText(json['brand']),
      productType: _nullableText(json['productType']),
    );
  }

  String get stableKey => <String?>[
    gender,
    categoryId,
    brand,
    productType,
  ].map((value) => value ?? '').join('|');

  Map<String, Object?> toJson() => <String, Object?>{
    'gender': gender,
    'categoryId': categoryId,
    'brand': brand,
    'productType': productType,
  };
}

final class ProductFieldCorrection {
  const ProductFieldCorrection({
    required this.field,
    required this.beforeValue,
    required this.afterValue,
    required this.conditions,
    this.aiConfidence,
  });

  final ProductLearningField field;
  final String? beforeValue;
  final String? afterValue;
  final ProductCorrectionConditions conditions;
  final double? aiConfidence;

  factory ProductFieldCorrection.fromJson(Map<dynamic, dynamic> json) {
    final field = ProductLearningFieldStorage.tryParse(
      json['field']?.toString() ?? '',
    );
    if (field == null) throw const FormatException('invalid learning field');
    final rawConditions = json['conditions'];
    return ProductFieldCorrection(
      field: field,
      beforeValue: _nullableText(json['beforeValue']),
      afterValue: _nullableText(json['afterValue']),
      conditions: rawConditions is Map
          ? ProductCorrectionConditions.fromJson(rawConditions)
          : const ProductCorrectionConditions(),
      aiConfidence: (json['aiConfidence'] as num?)?.toDouble(),
    );
  }

  Map<String, Object?> toJson() => <String, Object?>{
    'field': field.storageName,
    'beforeValue': beforeValue,
    'afterValue': afterValue,
    'conditions': conditions.toJson(),
    'aiConfidence': aiConfidence,
  };
}

final class UserProductCorrectionLog {
  const UserProductCorrectionLog({
    required this.eventId,
    required this.productGroupId,
    required this.occurredAt,
    required this.source,
    required this.corrections,
    this.recognitionEventId,
    this.confirmation,
    this.confirmationRevision,
    this.stateFingerprint,
  });

  final String eventId;
  final String productGroupId;
  final DateTime occurredAt;
  final ProductCorrectionSource source;
  final List<ProductFieldCorrection> corrections;
  final String? recognitionEventId;
  final ProductCorrectionConfirmation? confirmation;
  final int? confirmationRevision;
  final String? stateFingerprint;

  factory UserProductCorrectionLog.fromJson(Map<dynamic, dynamic> json) {
    final rawCorrections = json['corrections'];
    final confirmation = _nullableText(json['confirmation']);
    return UserProductCorrectionLog(
      eventId: json['eventId']?.toString() ?? '',
      productGroupId: json['productGroupId']?.toString() ?? '',
      occurredAt:
          DateTime.tryParse(json['occurredAt']?.toString() ?? '')?.toUtc() ??
          DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
      source: ProductCorrectionSourceStorage.parse(
        json['source']?.toString() ?? '',
      ),
      recognitionEventId: _nullableText(json['recognitionEventId']),
      confirmation: confirmation == null
          ? null
          : ProductCorrectionConfirmationStorage.parse(confirmation),
      confirmationRevision: (json['confirmationRevision'] as num?)?.toInt(),
      stateFingerprint: _nullableText(json['stateFingerprint']),
      corrections: List<ProductFieldCorrection>.unmodifiable(
        rawCorrections is List
            ? rawCorrections.whereType<Map>().map(
                ProductFieldCorrection.fromJson,
              )
            : const <ProductFieldCorrection>[],
      ),
    );
  }

  Map<String, Object?> toJson() => <String, Object?>{
    'schemaVersion': 1,
    'eventId': eventId,
    'productGroupId': productGroupId,
    'occurredAt': occurredAt.toUtc().toIso8601String(),
    'source': source.storageName,
    'weight': source.weight,
    'recognitionEventId': recognitionEventId,
    'confirmation': confirmation?.storageName,
    'confirmationRevision': confirmationRevision,
    'stateFingerprint': stateFingerprint,
    'corrections': [for (final correction in corrections) correction.toJson()],
  };
}

final class ProductRecognitionLearningProfile {
  const ProductRecognitionLearningProfile({
    required this.version,
    required this.createdAt,
    required this.brandAliases,
    required this.ocrCorrections,
    required this.sizeRules,
    required this.genderRules,
    required this.imageRoleWeights,
    required this.confidenceThresholds,
  });

  final String version;
  final DateTime createdAt;
  final Map<String, String> brandAliases;
  final Map<String, String> ocrCorrections;
  final List<Map<String, Object?>> sizeRules;
  final List<Map<String, Object?>> genderRules;
  final Map<String, double> imageRoleWeights;
  final Map<String, double> confidenceThresholds;

  factory ProductRecognitionLearningProfile.fromJson(
    Map<dynamic, dynamic> json,
  ) {
    Map<String, String> strings(Object? source) => source is Map
        ? <String, String>{
            for (final entry in source.entries)
              entry.key.toString(): entry.value.toString(),
          }
        : const <String, String>{};
    Map<String, double> doubles(Object? source) => source is Map
        ? <String, double>{
            for (final entry in source.entries)
              if (entry.value is num)
                entry.key.toString(): (entry.value as num).toDouble(),
          }
        : const <String, double>{};
    List<Map<String, Object?>> objects(Object? source) => source is List
        ? List<Map<String, Object?>>.unmodifiable(
            source.whereType<Map>().map(
              (entry) => <String, Object?>{
                for (final value in entry.entries)
                  value.key.toString(): value.value,
              },
            ),
          )
        : const <Map<String, Object?>>[];
    return ProductRecognitionLearningProfile(
      version: json['version']?.toString() ?? '1.0.0',
      createdAt:
          DateTime.tryParse(json['createdAt']?.toString() ?? '')?.toUtc() ??
          DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
      brandAliases: Map<String, String>.unmodifiable(
        strings(json['brandAliases']),
      ),
      ocrCorrections: Map<String, String>.unmodifiable(
        strings(json['ocrCorrections']),
      ),
      sizeRules: objects(json['sizeRules']),
      genderRules: objects(json['genderRules']),
      imageRoleWeights: Map<String, double>.unmodifiable(
        doubles(json['imageRoleWeights']),
      ),
      confidenceThresholds: Map<String, double>.unmodifiable(
        doubles(json['confidenceThresholds']),
      ),
    );
  }

  Map<String, Object?> toJson() => <String, Object?>{
    'schemaVersion': 1,
    'version': version,
    'createdAt': createdAt.toUtc().toIso8601String(),
    'brandAliases': brandAliases,
    'ocrCorrections': ocrCorrections,
    'sizeRules': sizeRules,
    'genderRules': genderRules,
    'imageRoleWeights': imageRoleWeights,
    'confidenceThresholds': confidenceThresholds,
  };
}

final class ProductLearningCandidate {
  const ProductLearningCandidate({
    required this.candidateId,
    required this.field,
    required this.candidateType,
    required this.sourceValue,
    required this.targetValue,
    required this.conditions,
    required this.distinctProductGroupCount,
    required this.confirmedCorrectionCount,
    required this.conflictingCorrectionCount,
    required this.agreementRate,
    required this.confidence,
    required this.decision,
    required this.reasonCode,
  });

  final String candidateId;
  final ProductLearningField field;
  final String candidateType;
  final String? sourceValue;
  final String? targetValue;
  final ProductCorrectionConditions conditions;
  final int distinctProductGroupCount;
  final int confirmedCorrectionCount;
  final int conflictingCorrectionCount;
  final double agreementRate;
  final double confidence;
  final ProductLearningDecision decision;
  final String reasonCode;

  Map<String, Object?> toJson() => <String, Object?>{
    'candidateId': candidateId,
    'field': field.storageName,
    'candidateType': candidateType,
    'sourceValue': sourceValue,
    'targetValue': targetValue,
    'conditions': conditions.toJson(),
    'distinctProductGroupCount': distinctProductGroupCount,
    'confirmedCorrectionCount': confirmedCorrectionCount,
    'conflictingCorrectionCount': conflictingCorrectionCount,
    'agreementRate': agreementRate,
    'confidence': confidence,
    'decision': decision.name,
    'reasonCode': reasonCode,
  };
}

final class ProductRecognitionLearningAnalysis {
  const ProductRecognitionLearningAnalysis({
    required this.baseProfileVersion,
    required this.proposedProfileVersion,
    required this.analysisSummary,
    required this.fieldMetrics,
    required this.learningCandidates,
    required this.profilePatch,
    required this.rejectedCandidates,
    required this.requiresManualReview,
    required this.reviewReasons,
  });

  final String baseProfileVersion;
  final String? proposedProfileVersion;
  final Map<String, Object?> analysisSummary;
  final List<Map<String, Object?>> fieldMetrics;
  final List<ProductLearningCandidate> learningCandidates;
  final Map<String, Object?> profilePatch;
  final List<Map<String, Object?>> rejectedCandidates;
  final bool requiresManualReview;
  final List<String> reviewReasons;

  bool get hasAutoApplyCandidates => learningCandidates.any(
    (candidate) => candidate.decision == ProductLearningDecision.autoApply,
  );

  Map<String, Object?> toJson() => <String, Object?>{
    'schemaVersion': 1,
    'baseProfileVersion': baseProfileVersion,
    'proposedProfileVersion': proposedProfileVersion,
    'analysisSummary': analysisSummary,
    'fieldMetrics': fieldMetrics,
    'learningCandidates': [
      for (final candidate in learningCandidates) candidate.toJson(),
    ],
    'profilePatch': profilePatch,
    'rejectedCandidates': rejectedCandidates,
    'requiresManualReview': requiresManualReview,
    'reviewReasons': reviewReasons,
  };
}

String? _nullableText(Object? value) {
  if (value == null) return null;
  final text = value.toString().replaceAll(RegExp(r'\s+'), ' ').trim();
  return text.isEmpty ? null : text;
}
