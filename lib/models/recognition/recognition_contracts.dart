/// Stable, API-independent contracts for garment recognition.
///
/// These types deliberately keep missing information as [ObservationStatus.unknown].
/// Normalization (for example converting a photographed size label to a
/// marketplace size) belongs in a separate, catalog-aware layer.
enum ObservationStatus { observed, inferred, unknown, conflict, manual }

/// A competing value retained for review instead of being discarded.
final class ObservationCandidate<T> {
  ObservationCandidate({
    required this.value,
    required this.confidence,
    Iterable<String> evidencePhotoIds = const [],
  }) : evidencePhotoIds = _immutableIds(evidencePhotoIds, 'evidencePhotoIds') {
    _validateValue(value, 'value');
    _requirePositiveConfidence(confidence, 'confidence');
  }

  factory ObservationCandidate.fromJson(
    Map<String, Object?> json, {
    required T Function(Object? value) decodeValue,
  }) {
    return ObservationCandidate<T>(
      value: decodeValue(json['value']),
      confidence: _requiredDouble(json, 'confidence'),
      evidencePhotoIds: _optionalList(
        json,
        'evidence_photo_ids',
      ).map(_stringValue),
    );
  }

  final T value;
  final double confidence;
  final List<String> evidencePhotoIds;

  Map<String, Object?> toJson({
    required Object? Function(T value) encodeValue,
  }) {
    return <String, Object?>{
      'value': encodeValue(value),
      'confidence': confidence,
      'evidence_photo_ids': evidencePhotoIds.toList(growable: false),
    };
  }
}

/// One recognized value together with its provenance and visual evidence.
///
/// Unknown and conflict observations deliberately have no selected value.
/// Observed and inferred values must point to at least one source photo, while
/// manual values are explicit human confirmation at confidence 1.
final class FieldObservation<T> {
  FieldObservation({
    required this.status,
    required this.confidence,
    this.value,
    Iterable<String> evidencePhotoIds = const [],
    String? rawText,
    Iterable<ObservationCandidate<T>> candidates = const [],
  }) : evidencePhotoIds = _immutableIds(evidencePhotoIds, 'evidencePhotoIds'),
       rawText = _optionalNonEmpty(rawText, 'rawText'),
       candidates = _immutableCandidates(candidates) {
    _requireConfidence(confidence, 'confidence');
    if (value != null) _validateValue(value, 'value');

    switch (status) {
      case ObservationStatus.observed:
      case ObservationStatus.inferred:
        if (value == null) {
          throw ArgumentError('$status observations require a value.');
        }
        if (confidence == 0) {
          throw ArgumentError('$status observations require confidence > 0.');
        }
        if (this.evidencePhotoIds.isEmpty) {
          throw ArgumentError('$status observations require photo evidence.');
        }
      case ObservationStatus.unknown:
        if (value != null || confidence != 0) {
          throw ArgumentError(
            'Unknown observations require a null value and zero confidence.',
          );
        }
      case ObservationStatus.conflict:
        if (value != null || confidence != 0) {
          throw ArgumentError(
            'Conflict observations require a null value and zero confidence.',
          );
        }
        if (this.candidates.length < 2) {
          throw ArgumentError(
            'Conflict observations require at least two candidates.',
          );
        }
        if (this.evidencePhotoIds.isEmpty &&
            !this.candidates.any(
              (candidate) => candidate.evidencePhotoIds.isNotEmpty,
            )) {
          throw ArgumentError('Conflict observations require photo evidence.');
        }
      case ObservationStatus.manual:
        if (value == null) {
          throw ArgumentError('Manual observations require a value.');
        }
        if (confidence != 1) {
          throw ArgumentError('Manual observations require confidence 1.');
        }
    }
  }

  factory FieldObservation.observed({
    required T value,
    required double confidence,
    required Iterable<String> evidencePhotoIds,
    String? rawText,
    Iterable<ObservationCandidate<T>> candidates = const [],
  }) {
    return FieldObservation<T>(
      status: ObservationStatus.observed,
      confidence: confidence,
      value: value,
      evidencePhotoIds: evidencePhotoIds,
      rawText: rawText,
      candidates: candidates,
    );
  }

  factory FieldObservation.inferred({
    required T value,
    required double confidence,
    required Iterable<String> evidencePhotoIds,
    String? rawText,
    Iterable<ObservationCandidate<T>> candidates = const [],
  }) {
    return FieldObservation<T>(
      status: ObservationStatus.inferred,
      confidence: confidence,
      value: value,
      evidencePhotoIds: evidencePhotoIds,
      rawText: rawText,
      candidates: candidates,
    );
  }

  factory FieldObservation.unknown({
    Iterable<String> evidencePhotoIds = const [],
    String? rawText,
    Iterable<ObservationCandidate<T>> candidates = const [],
  }) {
    return FieldObservation<T>(
      status: ObservationStatus.unknown,
      confidence: 0,
      evidencePhotoIds: evidencePhotoIds,
      rawText: rawText,
      candidates: candidates,
    );
  }

  factory FieldObservation.conflict({
    required Iterable<ObservationCandidate<T>> candidates,
    Iterable<String> evidencePhotoIds = const [],
    String? rawText,
  }) {
    return FieldObservation<T>(
      status: ObservationStatus.conflict,
      confidence: 0,
      evidencePhotoIds: evidencePhotoIds,
      rawText: rawText,
      candidates: candidates,
    );
  }

  factory FieldObservation.manual({
    required T value,
    String? rawText,
    Iterable<String> evidencePhotoIds = const [],
  }) {
    return FieldObservation<T>(
      status: ObservationStatus.manual,
      confidence: 1,
      value: value,
      evidencePhotoIds: evidencePhotoIds,
      rawText: rawText,
    );
  }

  factory FieldObservation.fromJson(
    Map<String, Object?> json, {
    required T Function(Object? value) decodeValue,
  }) {
    return FieldObservation<T>(
      status: _enumFromName(
        ObservationStatus.values,
        _requiredString(json, 'status'),
        'status',
      ),
      confidence: _requiredDouble(json, 'confidence'),
      value: json['value'] == null ? null : decodeValue(json['value']),
      evidencePhotoIds: _optionalList(
        json,
        'evidence_photo_ids',
      ).map(_stringValue),
      rawText: _optionalString(json, 'raw_text'),
      candidates: _optionalList(json, 'candidates').map(
        (value) => ObservationCandidate<T>.fromJson(
          _mapValue(value, 'candidates'),
          decodeValue: decodeValue,
        ),
      ),
    );
  }

  final ObservationStatus status;
  final double confidence;
  final T? value;
  final List<String> evidencePhotoIds;
  final String? rawText;
  final List<ObservationCandidate<T>> candidates;

  bool get isUnknown => status == ObservationStatus.unknown;
  bool get isConflict => status == ObservationStatus.conflict;
  bool get isManual => status == ObservationStatus.manual;
  bool get isConfirmed =>
      status == ObservationStatus.observed ||
      status == ObservationStatus.manual;
  bool get requiresReview => isUnknown || isConflict;

  Map<String, Object?> toJson({
    required Object? Function(T value) encodeValue,
  }) {
    return <String, Object?>{
      'status': status.name,
      'confidence': confidence,
      'value': value == null ? null : encodeValue(value as T),
      'evidence_photo_ids': evidencePhotoIds.toList(growable: false),
      'raw_text': rawText,
      'candidates': candidates
          .map((candidate) => candidate.toJson(encodeValue: encodeValue))
          .toList(growable: false),
    };
  }
}

enum PhotoRole {
  front,
  back,
  brandLabel,
  careLabel,
  sizeLabel,
  modelNumber,
  defect,
  detail,
  unknown,
}

enum PhotoQualityIssue {
  corrupt,
  duplicate,
  blurred,
  tooDark,
  tooBright,
  glare,
  lowResolution,
  cropped,
  rotated,
}

final class PhotoQualityAssessment {
  PhotoQualityAssessment({
    required this.usable,
    required this.confidence,
    Iterable<PhotoQualityIssue> issues = const [],
  }) : issues = List.unmodifiable(issues.toSet()) {
    _requireConfidence(confidence, 'confidence');
    if (usable && this.issues.isNotEmpty) {
      throw ArgumentError(
        'A photo with quality issues cannot be marked as usable.',
      );
    }
  }

  factory PhotoQualityAssessment.fromJson(Map<String, Object?> json) {
    return PhotoQualityAssessment(
      usable: _requiredBool(json, 'usable'),
      confidence: _requiredDouble(json, 'confidence'),
      issues: _optionalList(json, 'issues').map(
        (value) => _enumFromName(
          PhotoQualityIssue.values,
          _stringValue(value),
          'issues',
        ),
      ),
    );
  }

  final bool usable;
  final double confidence;
  final List<PhotoQualityIssue> issues;

  Map<String, Object?> toJson() {
    return <String, Object?>{
      'usable': usable,
      'confidence': confidence,
      'issues': issues.map((issue) => issue.name).toList(growable: false),
    };
  }
}

final class RecognitionPhoto {
  RecognitionPhoto({
    required String id,
    required this.role,
    required this.quality,
  }) : id = _nonEmpty(id, 'id');

  factory RecognitionPhoto.fromJson(Map<String, Object?> json) {
    return RecognitionPhoto(
      id: _requiredString(json, 'id'),
      role: _enumFromName(
        PhotoRole.values,
        _requiredString(json, 'role'),
        'role',
      ),
      quality: PhotoQualityAssessment.fromJson(_requiredMap(json, 'quality')),
    );
  }

  final String id;
  final PhotoRole role;
  final PhotoQualityAssessment quality;

  Map<String, Object?> toJson() {
    return <String, Object?>{
      'id': id,
      'role': role.name,
      'quality': quality.toJson(),
    };
  }
}

/// Versions required to reproduce and audit a recognition decision.
final class RecognitionVersions {
  RecognitionVersions({
    required String schema,
    required String model,
    required String prompt,
    required String catalog,
  }) : schema = _nonEmpty(schema, 'schema'),
       model = _nonEmpty(model, 'model'),
       prompt = _nonEmpty(prompt, 'prompt'),
       catalog = _nonEmpty(catalog, 'catalog');

  factory RecognitionVersions.fromJson(Map<String, Object?> json) {
    return RecognitionVersions(
      schema: _requiredString(json, 'schema'),
      model: _requiredString(json, 'model'),
      prompt: _requiredString(json, 'prompt'),
      catalog: _requiredString(json, 'catalog'),
    );
  }

  final String schema;
  final String model;
  final String prompt;
  final String catalog;

  Map<String, Object?> toJson() {
    return <String, Object?>{
      'schema': schema,
      'model': model,
      'prompt': prompt,
      'catalog': catalog,
    };
  }
}

/// A leaf-category decision against one exact catalog version.
final class CategoryDecision {
  CategoryDecision({
    required this.status,
    required this.confidence,
    required this.runnerUpConfidence,
    required this.mapped,
    this.leafCategoryId,
    Iterable<String> path = const [],
    Iterable<String> allowedSizes = const [],
    Iterable<String> evidencePhotoIds = const [],
    Iterable<ObservationCandidate<String>> candidates = const [],
  }) : path = _immutableIds(path, 'path'),
       allowedSizes = _immutableIds(allowedSizes, 'allowedSizes'),
       evidencePhotoIds = _immutableIds(evidencePhotoIds, 'evidencePhotoIds'),
       candidates = _immutableCandidates(candidates) {
    _requireConfidence(confidence, 'confidence');
    _requireConfidence(runnerUpConfidence, 'runnerUpConfidence');
    final normalizedLeafCategoryId = leafCategoryId?.trim();
    if (leafCategoryId != null && normalizedLeafCategoryId!.isEmpty) {
      throw ArgumentError.value(
        leafCategoryId,
        'leafCategoryId',
        'Must not be blank.',
      );
    }
    switch (status) {
      case ObservationStatus.observed:
      case ObservationStatus.inferred:
        if (normalizedLeafCategoryId == null) {
          throw ArgumentError('$status category decisions require a value.');
        }
        if (confidence == 0) {
          throw ArgumentError(
            '$status category decisions require confidence > 0.',
          );
        }
        if (this.evidencePhotoIds.isEmpty) {
          throw ArgumentError(
            '$status category decisions require photo evidence.',
          );
        }
      case ObservationStatus.unknown:
        if (normalizedLeafCategoryId != null ||
            confidence != 0 ||
            runnerUpConfidence != 0 ||
            mapped) {
          throw ArgumentError(
            'Unknown category decisions cannot carry a selected mapping.',
          );
        }
      case ObservationStatus.conflict:
        if (normalizedLeafCategoryId != null || confidence != 0 || mapped) {
          throw ArgumentError(
            'Conflict category decisions cannot carry a selected mapping.',
          );
        }
        if (this.candidates.length < 2) {
          throw ArgumentError(
            'Conflict category decisions require at least two candidates.',
          );
        }
        if (this.evidencePhotoIds.isEmpty &&
            !this.candidates.any(
              (candidate) => candidate.evidencePhotoIds.isNotEmpty,
            )) {
          throw ArgumentError(
            'Conflict category decisions require photo evidence.',
          );
        }
      case ObservationStatus.manual:
        if (normalizedLeafCategoryId == null || confidence != 1) {
          throw ArgumentError(
            'Manual category decisions require a value and confidence 1.',
          );
        }
    }
    if (mapped && normalizedLeafCategoryId == null) {
      throw ArgumentError('A mapped category requires a leaf category ID.');
    }
    if (status != ObservationStatus.conflict &&
        runnerUpConfidence > confidence) {
      throw ArgumentError.value(
        runnerUpConfidence,
        'runnerUpConfidence',
        'Runner-up confidence cannot exceed the selected category confidence.',
      );
    }
  }

  factory CategoryDecision.fromJson(Map<String, Object?> json) {
    return CategoryDecision(
      status: _enumFromName(
        ObservationStatus.values,
        _requiredString(json, 'status'),
        'status',
      ),
      confidence: _requiredDouble(json, 'confidence'),
      runnerUpConfidence: _requiredDouble(json, 'runner_up_confidence'),
      mapped: _requiredBool(json, 'mapped'),
      leafCategoryId: _optionalString(json, 'leaf_category_id'),
      path: _optionalList(json, 'path').map(_stringValue),
      allowedSizes: _optionalList(json, 'allowed_sizes').map(_stringValue),
      evidencePhotoIds: _optionalList(
        json,
        'evidence_photo_ids',
      ).map(_stringValue),
      candidates: _optionalList(json, 'candidates').map(
        (value) => ObservationCandidate<String>.fromJson(
          _mapValue(value, 'candidates'),
          decodeValue: _stringValue,
        ),
      ),
    );
  }

  final ObservationStatus status;
  final double confidence;
  final double runnerUpConfidence;
  final bool mapped;
  final String? leafCategoryId;
  final List<String> path;
  final List<String> allowedSizes;
  final List<String> evidencePhotoIds;
  final List<ObservationCandidate<String>> candidates;

  double get confidenceLead => confidence - runnerUpConfidence;

  bool get hasUsableMapping =>
      mapped && (leafCategoryId?.trim().isNotEmpty ?? false);

  Map<String, Object?> toJson() {
    return <String, Object?>{
      'status': status.name,
      'confidence': confidence,
      'runner_up_confidence': runnerUpConfidence,
      'mapped': mapped,
      'leaf_category_id': leafCategoryId,
      'path': path.toList(growable: false),
      'allowed_sizes': allowedSizes.toList(growable: false),
      'evidence_photo_ids': evidencePhotoIds.toList(growable: false),
      'candidates': candidates
          .map((candidate) => candidate.toJson(encodeValue: (value) => value))
          .toList(growable: false),
    };
  }
}

enum ReviewSeverity { warning, blocking }

enum ReviewIssueCode {
  categoryUnknown,
  categoryLowConfidence,
  categoryAmbiguous,
  categoryUnmapped,
  brandUnknown,
  brandLowConfidence,
  brandRequiresConfirmation,
  sizeUnknown,
  sizeLowConfidence,
  sizeRequiresConfirmation,
  invalidSize,
  evidenceConflict,
  highRisk,
  photoQuality,
}

final class ReviewIssue {
  ReviewIssue({
    required this.code,
    required this.severity,
    required String message,
    String? field,
    Iterable<String> evidencePhotoIds = const [],
  }) : message = _nonEmpty(message, 'message'),
       field = _optionalNonEmpty(field, 'field'),
       evidencePhotoIds = _immutableIds(evidencePhotoIds, 'evidencePhotoIds') {
    if ((code == ReviewIssueCode.evidenceConflict ||
            code == ReviewIssueCode.highRisk) &&
        severity != ReviewSeverity.blocking) {
      throw ArgumentError(
        'Conflict and high-risk review issues must be blocking.',
      );
    }
  }

  factory ReviewIssue.fromJson(Map<String, Object?> json) {
    return ReviewIssue(
      code: _enumFromName(
        ReviewIssueCode.values,
        _requiredString(json, 'code'),
        'code',
      ),
      severity: _enumFromName(
        ReviewSeverity.values,
        _requiredString(json, 'severity'),
        'severity',
      ),
      message: _requiredString(json, 'message'),
      field: _optionalString(json, 'field'),
      evidencePhotoIds: _optionalList(
        json,
        'evidence_photo_ids',
      ).map(_stringValue),
    );
  }

  final ReviewIssueCode code;
  final ReviewSeverity severity;
  final String message;
  final String? field;
  final List<String> evidencePhotoIds;

  bool get blocksReadiness => severity == ReviewSeverity.blocking;

  Map<String, Object?> toJson() {
    return <String, Object?>{
      'code': code.name,
      'severity': severity.name,
      'message': message,
      'field': field,
      'evidence_photo_ids': evidencePhotoIds.toList(growable: false),
    };
  }
}

/// Complete recognition output before pricing or marketplace export.
final class RecognitionResult {
  RecognitionResult({
    required this.versions,
    required this.brand,
    required this.labelSize,
    required this.recommendedSize,
    required this.category,
    FieldObservation<String>? modelNumber,
    FieldObservation<String>? itemType,
    FieldObservation<String>? target,
    FieldObservation<String>? color,
    FieldObservation<String>? pattern,
    FieldObservation<String>? material,
    FieldObservation<String>? condition,
    FieldObservation<String>? defects,
    FieldObservation<String>? madeIn,
    FieldObservation<String>? estimatedYear,
    this.highRisk = false,
    Iterable<String> highRiskReasons = const [],
    Iterable<RecognitionPhoto> photos = const [],
    Iterable<ReviewIssue> reviewIssues = const [],
  }) : modelNumber = modelNumber ?? FieldObservation<String>.unknown(),
       itemType = itemType ?? FieldObservation<String>.unknown(),
       target = target ?? FieldObservation<String>.unknown(),
       color = color ?? FieldObservation<String>.unknown(),
       pattern = pattern ?? FieldObservation<String>.unknown(),
       material = material ?? FieldObservation<String>.unknown(),
       condition = condition ?? FieldObservation<String>.unknown(),
       defects = defects ?? FieldObservation<String>.unknown(),
       madeIn = madeIn ?? FieldObservation<String>.unknown(),
       estimatedYear = estimatedYear ?? FieldObservation<String>.unknown(),
       highRiskReasons = _immutableIds(highRiskReasons, 'highRiskReasons'),
       photos = List.unmodifiable(photos),
       reviewIssues = List.unmodifiable(reviewIssues) {
    _validateNoForcedBrandFallback(brand);
    _validateNoForcedSizeFallback(
      labelSize: labelSize,
      recommendedSize: recommendedSize,
    );
    final photoIds = <String>{};
    for (final photo in this.photos) {
      if (!photoIds.add(photo.id)) {
        throw ArgumentError.value(
          photo.id,
          'photos',
          'Contains a duplicate photo ID.',
        );
      }
    }
  }

  factory RecognitionResult.fromJson(Map<String, Object?> json) {
    FieldObservation<String> observation(String key) {
      return FieldObservation<String>.fromJson(
        _requiredMap(json, key),
        decodeValue: _stringValue,
      );
    }

    return RecognitionResult(
      versions: RecognitionVersions.fromJson(_requiredMap(json, 'versions')),
      brand: observation('brand'),
      labelSize: observation('label_size'),
      recommendedSize: observation('recommended_size'),
      category: CategoryDecision.fromJson(_requiredMap(json, 'category')),
      modelNumber: observation('model_number'),
      itemType: observation('item_type'),
      target: observation('target'),
      color: observation('color'),
      pattern: observation('pattern'),
      material: observation('material'),
      condition: observation('condition'),
      defects: observation('defects'),
      madeIn: observation('made_in'),
      estimatedYear: observation('estimated_year'),
      highRisk: _requiredBool(json, 'high_risk'),
      highRiskReasons: _optionalList(
        json,
        'high_risk_reasons',
      ).map(_stringValue),
      photos: _optionalList(
        json,
        'photos',
      ).map((value) => RecognitionPhoto.fromJson(_mapValue(value, 'photos'))),
      reviewIssues: _optionalList(
        json,
        'review_issues',
      ).map((value) => ReviewIssue.fromJson(_mapValue(value, 'review_issues'))),
    );
  }

  final RecognitionVersions versions;
  final FieldObservation<String> brand;
  final FieldObservation<String> labelSize;
  final FieldObservation<String> recommendedSize;
  final CategoryDecision category;
  final FieldObservation<String> modelNumber;
  final FieldObservation<String> itemType;
  final FieldObservation<String> target;
  final FieldObservation<String> color;
  final FieldObservation<String> pattern;
  final FieldObservation<String> material;
  final FieldObservation<String> condition;
  final FieldObservation<String> defects;
  final FieldObservation<String> madeIn;
  final FieldObservation<String> estimatedYear;
  final bool highRisk;
  final List<String> highRiskReasons;
  final List<RecognitionPhoto> photos;
  final List<ReviewIssue> reviewIssues;

  Map<String, FieldObservation<String>> get observations =>
      Map.unmodifiable(<String, FieldObservation<String>>{
        'brand': brand,
        'label_size': labelSize,
        'recommended_size': recommendedSize,
        'model_number': modelNumber,
        'item_type': itemType,
        'target': target,
        'color': color,
        'pattern': pattern,
        'material': material,
        'condition': condition,
        'defects': defects,
        'made_in': madeIn,
        'estimated_year': estimatedYear,
      });

  Map<String, Object?> toJson() {
    Map<String, Object?> stringObservation(FieldObservation<String> value) {
      return value.toJson(encodeValue: (item) => item);
    }

    return <String, Object?>{
      'versions': versions.toJson(),
      'brand': stringObservation(brand),
      'label_size': stringObservation(labelSize),
      'recommended_size': stringObservation(recommendedSize),
      'category': category.toJson(),
      'model_number': stringObservation(modelNumber),
      'item_type': stringObservation(itemType),
      'target': stringObservation(target),
      'color': stringObservation(color),
      'pattern': stringObservation(pattern),
      'material': stringObservation(material),
      'condition': stringObservation(condition),
      'defects': stringObservation(defects),
      'made_in': stringObservation(madeIn),
      'estimated_year': stringObservation(estimatedYear),
      'high_risk': highRisk,
      'high_risk_reasons': highRiskReasons.toList(growable: false),
      'photos': photos.map((photo) => photo.toJson()).toList(growable: false),
      'review_issues': reviewIssues
          .map((issue) => issue.toJson())
          .toList(growable: false),
    };
  }
}

void _validateNoForcedBrandFallback(FieldObservation<String> observation) {
  final value = observation.value;
  if (value == null) return;
  final normalized = _normalizedSentinel(value);
  const unknownValues = {'unknown', '알수없음', '미상'};
  const unbrandedValues = {
    '무브랜드',
    '브랜드없음',
    '노브랜드',
    'unbranded',
    'nobrand',
    'none',
  };
  if (unknownValues.contains(normalized)) {
    throw ArgumentError(
      'An unrecognized brand must be unknown, not a text fallback.',
    );
  }
  if (unbrandedValues.contains(normalized) &&
      observation.status != ObservationStatus.manual) {
    throw ArgumentError(
      'An unbranded value must be explicitly confirmed by a person.',
    );
  }
}

void _validateNoForcedSizeFallback({
  required FieldObservation<String> labelSize,
  required FieldObservation<String> recommendedSize,
}) {
  for (final entry in <String, FieldObservation<String>>{
    'labelSize': labelSize,
    'recommendedSize': recommendedSize,
  }.entries) {
    final value = entry.value.value;
    if (value == null) continue;
    if (const {'unknown', '알수없음', '미상'}.contains(_normalizedSentinel(value))) {
      throw ArgumentError('${entry.key} must be unknown, not a text fallback.');
    }
  }

  if (_isFreeSize(labelSize.value) &&
      labelSize.status == ObservationStatus.inferred) {
    throw ArgumentError(
      'An unreadable size label must not be inferred as Free.',
    );
  }

  if (!_isFreeSize(recommendedSize.value) ||
      recommendedSize.status == ObservationStatus.manual) {
    return;
  }
  final labelExplicitlySaysFree =
      _isFreeSize(labelSize.value) &&
      (labelSize.status == ObservationStatus.observed ||
          labelSize.status == ObservationStatus.manual);
  if (!labelExplicitlySaysFree) {
    throw ArgumentError(
      'Free may only be recommended from a readable Free label or manual '
      'confirmation.',
    );
  }
}

bool _isFreeSize(String? value) {
  if (value == null) return false;
  return const {
    'free',
    'f',
    '프리',
    'onesize',
  }.contains(_normalizedSentinel(value));
}

String _normalizedSentinel(String value) =>
    value.trim().toLowerCase().replaceAll(RegExp(r'[\s_-]+'), '');

void _requireConfidence(double value, String name) {
  if (!value.isFinite || value < 0 || value > 1) {
    throw RangeError.range(value, 0, 1, name);
  }
}

void _requirePositiveConfidence(double value, String name) {
  _requireConfidence(value, name);
  if (value == 0) {
    throw RangeError.value(value, name, 'Must be greater than zero.');
  }
}

void _validateValue(Object? value, String name) {
  if (value is String && value.trim().isEmpty) {
    throw ArgumentError.value(value, name, 'Must not be blank.');
  }
}

List<ObservationCandidate<T>> _immutableCandidates<T>(
  Iterable<ObservationCandidate<T>> values,
) {
  final result = List<ObservationCandidate<T>>.unmodifiable(values);
  final seen = <Object?>{};
  for (final candidate in result) {
    final value = candidate.value;
    final key = value is String ? value.trim().toLowerCase() : value;
    if (!seen.add(key)) {
      throw ArgumentError.value(
        value,
        'candidates',
        'Contains a duplicate value.',
      );
    }
  }
  return result;
}

List<String> _immutableIds(Iterable<String> values, String name) {
  final result = <String>[];
  final seen = <String>{};
  for (final value in values) {
    final normalized = _nonEmpty(value, name);
    if (!seen.add(normalized)) {
      throw ArgumentError.value(value, name, 'Contains a duplicate.');
    }
    result.add(normalized);
  }
  return List<String>.unmodifiable(result);
}

String _nonEmpty(String value, String name) {
  final normalized = value.trim();
  if (normalized.isEmpty) {
    throw ArgumentError.value(value, name, 'Must not be empty.');
  }
  return normalized;
}

String? _optionalNonEmpty(String? value, String name) {
  return value == null ? null : _nonEmpty(value, name);
}

String _requiredString(Map<String, Object?> json, String key) {
  if (!json.containsKey(key)) {
    throw FormatException('Missing required field: $key');
  }
  return _stringValue(json[key]);
}

String? _optionalString(Map<String, Object?> json, String key) {
  final value = json[key];
  return value == null ? null : _stringValue(value);
}

String _stringValue(Object? value) {
  if (value is! String) {
    throw FormatException('Expected a string, got ${value.runtimeType}.');
  }
  return value;
}

double _requiredDouble(Map<String, Object?> json, String key) {
  final value = json[key];
  if (value is! num) {
    throw FormatException('Expected a number for $key.');
  }
  return value.toDouble();
}

bool _requiredBool(Map<String, Object?> json, String key) {
  final value = json[key];
  if (value is! bool) {
    throw FormatException('Expected a boolean for $key.');
  }
  return value;
}

List<Object?> _optionalList(Map<String, Object?> json, String key) {
  final value = json[key];
  if (value == null) return const [];
  if (value is! List) {
    throw FormatException('Expected a list for $key.');
  }
  return List<Object?>.from(value);
}

Map<String, Object?> _requiredMap(Map<String, Object?> json, String key) {
  if (!json.containsKey(key)) {
    throw FormatException('Missing required field: $key');
  }
  return _mapValue(json[key], key);
}

Map<String, Object?> _mapValue(Object? value, String name) {
  if (value is! Map) {
    throw FormatException('Expected an object for $name.');
  }
  return Map<String, Object?>.from(value);
}

E _enumFromName<E extends Enum>(List<E> values, String name, String field) {
  for (final value in values) {
    if (value.name == name) return value;
  }
  throw FormatException('Unsupported $field value: $name');
}
