import '../models/recognition/recognition_contracts.dart';

final class GatewayPhotoRole {
  GatewayPhotoRole({
    required String photoId,
    PhotoRole? role,
    Iterable<PhotoRole>? roles,
    required this.confidence,
    Iterable<PhotoQualityIssue> qualityIssues = const [],
    this.visibleText,
  }) : photoId = _nonEmptyString(photoId, 'photo_id'),
       roles = List<PhotoRole>.unmodifiable(
         (roles ?? <PhotoRole>[role ?? PhotoRole.unknown]).toSet(),
       ),
       qualityIssues = List<PhotoQualityIssue>.unmodifiable(
         qualityIssues.toSet(),
       ) {
    if (!confidence.isFinite || confidence < 0 || confidence > 1) {
      throw const FormatException(
        'photo role confidence must be between 0 and 1.',
      );
    }
    if (this.roles.isEmpty || this.roles.length > 4) {
      throw const FormatException('a photo must have 1 to 4 roles.');
    }
  }

  final String photoId;
  final List<PhotoRole> roles;
  final double confidence;
  final List<PhotoQualityIssue> qualityIssues;
  final String? visibleText;

  PhotoRole get role => roles.first;

  String get storageValue => roles.map((value) => value.name).join(',');
}

final class GatewayRecognitionEvidence {
  GatewayRecognitionEvidence({
    required this.schemaVersion,
    required this.brand,
    required this.modelNumber,
    required this.itemType,
    required this.target,
    required this.color,
    required this.pattern,
    required this.material,
    required this.labelSize,
    required this.recommendedSize,
    required this.condition,
    required this.defects,
    required this.madeIn,
    required this.estimatedYear,
    required this.categoryLabel,
    FieldObservation<String>? categoryId,
    required this.highRiskBrand,
    required this.authenticityConcern,
    required Iterable<GatewayPhotoRole> photoRoles,
  }) : categoryId = categoryId ?? FieldObservation<String>.unknown(),
       photoRoles = List<GatewayPhotoRole>.unmodifiable(photoRoles) {
    if (schemaVersion != 1) {
      throw FormatException(
        'Unsupported recognition evidence schema: $schemaVersion',
      );
    }
    _validate();
  }

  final int schemaVersion;
  final FieldObservation<String> brand;
  final FieldObservation<String> modelNumber;
  final FieldObservation<String> itemType;
  final FieldObservation<String> target;
  final FieldObservation<String> color;
  final FieldObservation<String> pattern;
  final FieldObservation<String> material;
  final FieldObservation<String> labelSize;
  final FieldObservation<String> recommendedSize;
  final FieldObservation<String> condition;
  final FieldObservation<String> defects;
  final FieldObservation<String> madeIn;
  final FieldObservation<String> estimatedYear;
  final FieldObservation<String> categoryLabel;
  final FieldObservation<String> categoryId;
  final FieldObservation<bool> highRiskBrand;
  final FieldObservation<bool> authenticityConcern;
  final List<GatewayPhotoRole> photoRoles;

  bool get highRisk =>
      highRiskBrand.value == true || authenticityConcern.value == true;

  factory GatewayRecognitionEvidence.fromJson(Map<String, Object?> json) {
    final fields = _requiredMap(json, 'fields');
    FieldObservation<String> text(String name) =>
        FieldObservation<String>.fromJson(
          _requiredMap(fields, name),
          decodeValue: (value) => _requiredStringValue(value, name),
        );
    FieldObservation<bool> flag(String name) => FieldObservation<bool>.fromJson(
      _requiredMap(fields, name),
      decodeValue: (value) {
        if (value is! bool) throw FormatException('$name must be a boolean.');
        return value;
      },
    );

    return GatewayRecognitionEvidence(
      schemaVersion: _requiredInt(json, 'schema_version'),
      brand: text('brand'),
      modelNumber: text('model_number'),
      itemType: text('item_type'),
      target: text('target'),
      color: text('color'),
      pattern: text('pattern'),
      material: text('material'),
      labelSize: text('label_size'),
      recommendedSize: text('recommended_size'),
      condition: text('condition'),
      defects: text('defects'),
      madeIn: text('made_in'),
      estimatedYear: text('estimated_year'),
      categoryLabel: text('category_label'),
      categoryId: fields['category_id'] == null ? null : text('category_id'),
      highRiskBrand: flag('high_risk_brand'),
      authenticityConcern: flag('authenticity_concern'),
      photoRoles: _requiredList(json, 'photo_roles').map((value) {
        final role = _requiredMapValue(value, 'photo_roles');
        final multiRoles = role['roles'];
        return GatewayPhotoRole(
          photoId: _requiredString(role, 'photo_id'),
          roles: multiRoles is List
              ? multiRoles.map((value) => _photoRole(value.toString()))
              : <PhotoRole>[_photoRole(_requiredString(role, 'role'))],
          confidence: _requiredDouble(role, 'confidence'),
          qualityIssues: role['quality_issues'] is List
              ? (role['quality_issues']! as List).map(
                  (value) => _photoQualityIssue(value.toString()),
                )
              : const <PhotoQualityIssue>[],
          visibleText: _optionalString(role['visible_text']),
        );
      }),
    );
  }

  void _validate() {
    if (photoRoles.isEmpty || photoRoles.length > 8) {
      throw const FormatException('Recognition must contain 1 to 8 photos.');
    }
    final photoIds = <String>{};
    for (final photo in photoRoles) {
      if (!photoIds.add(photo.photoId)) {
        throw FormatException('Duplicate photo role: ${photo.photoId}');
      }
    }

    for (final observation in <FieldObservation<Object?>>[
      brand,
      modelNumber,
      itemType,
      target,
      color,
      pattern,
      material,
      labelSize,
      recommendedSize,
      condition,
      defects,
      madeIn,
      estimatedYear,
      categoryLabel,
      categoryId,
      highRiskBrand,
      authenticityConcern,
    ]) {
      if (observation.status == ObservationStatus.manual) {
        throw const FormatException(
          'AI recognition cannot return manual data.',
        );
      }
      final referencedIds = <String>{
        ...observation.evidencePhotoIds,
        for (final candidate in observation.candidates)
          ...candidate.evidencePhotoIds,
      };
      if (!photoIds.containsAll(referencedIds)) {
        throw const FormatException(
          'Recognition evidence references an unknown photo.',
        );
      }
    }

    const inventedBrands = <String>{
      '무브랜드',
      '노브랜드',
      '브랜드 없음',
      'unbranded',
      'no brand',
      'none',
    };
    final brandValue = brand.value?.trim().toLowerCase();
    if (brandValue != null && inventedBrands.contains(brandValue)) {
      throw const FormatException(
        'Unbranded status requires explicit human confirmation.',
      );
    }
    _validateFreeSize(labelSize);
    _validateFreeSize(recommendedSize);
  }
}

final class GatewayRecognitionReview {
  const GatewayRecognitionReview({
    required this.performed,
    required this.model,
    required this.promptVersion,
    required this.fields,
    required this.usage,
  });

  const GatewayRecognitionReview.none()
    : performed = false,
      model = null,
      promptVersion = null,
      fields = const <String>[],
      usage = const <String, Object?>{};

  final bool performed;
  final String? model;
  final String? promptVersion;
  final List<String> fields;
  final Map<String, Object?> usage;

  factory GatewayRecognitionReview.fromJson(Map<String, Object?> json) {
    final performed = json['performed'];
    if (performed is! bool) {
      throw const FormatException('review.performed must be a boolean.');
    }
    final fieldsValue = json['fields'];
    if (fieldsValue is! List) {
      throw const FormatException('review.fields must be an array.');
    }
    final fields = fieldsValue
        .map((value) {
          if (value is! String || value.trim().isEmpty) {
            throw const FormatException(
              'review.fields contains an invalid name.',
            );
          }
          return value.trim();
        })
        .toList(growable: false);
    final model = _optionalString(json['model']);
    final promptVersion = _optionalString(json['promptVersion']);
    if (performed &&
        (model == null || promptVersion == null || fields.isEmpty)) {
      throw const FormatException(
        'A performed recognition review requires model, promptVersion and fields.',
      );
    }
    if (!performed &&
        (model != null || promptVersion != null || fields.isNotEmpty)) {
      throw const FormatException(
        'A skipped recognition review cannot contain review results.',
      );
    }
    final usageValue = json['usage'];
    return GatewayRecognitionReview(
      performed: performed,
      model: model,
      promptVersion: promptVersion,
      fields: List<String>.unmodifiable(fields),
      usage: usageValue == null
          ? const <String, Object?>{}
          : Map<String, Object?>.unmodifiable(
              _requiredMapValue(usageValue, 'review.usage'),
            ),
    );
  }
}

final class GatewayRecognitionResult {
  GatewayRecognitionResult({
    required String model,
    required String promptVersion,
    required String serverConfigVersion,
    required this.evidence,
    this.review = const GatewayRecognitionReview.none(),
    Map<String, Object?> usage = const <String, Object?>{},
  }) : model = _nonEmptyString(model, 'model'),
       promptVersion = _nonEmptyString(promptVersion, 'promptVersion'),
       serverConfigVersion = _nonEmptyString(
         serverConfigVersion,
         'serverConfigVersion',
       ),
       usage = Map<String, Object?>.unmodifiable(usage);

  final String model;
  final String promptVersion;
  final String serverConfigVersion;
  final GatewayRecognitionEvidence evidence;
  final GatewayRecognitionReview review;
  final Map<String, Object?> usage;

  factory GatewayRecognitionResult.fromGatewayResponse(
    Map<String, Object?> response,
  ) {
    final result = _requiredMap(response, 'result');
    if (_requiredString(result, 'kind') != 'recognition') {
      throw const FormatException('Gateway result is not recognition data.');
    }
    final usageValue = result['usage'];
    final usage = usageValue == null
        ? const <String, Object?>{}
        : _requiredMapValue(usageValue, 'usage');
    return GatewayRecognitionResult(
      model: _requiredString(result, 'model'),
      promptVersion: _requiredString(result, 'promptVersion'),
      serverConfigVersion: _requiredString(result, 'serverConfigVersion'),
      evidence: GatewayRecognitionEvidence.fromJson(
        _requiredMap(result, 'evidence'),
      ),
      review: result['review'] == null
          ? const GatewayRecognitionReview.none()
          : GatewayRecognitionReview.fromJson(
              _requiredMapValue(result['review'], 'review'),
            ),
      usage: usage,
    );
  }
}

void _validateFreeSize(FieldObservation<String> observation) {
  const freeValues = <String>{'free', 'f', '프리'};
  final value = observation.value?.trim().toLowerCase();
  if (value == null || !freeValues.contains(value)) return;
  final raw = observation.rawText?.trim().toLowerCase() ?? '';
  if (!freeValues.any(raw.contains)) {
    throw const FormatException(
      'Free size requires text that is visibly read from a photo.',
    );
  }
}

PhotoRole _photoRole(String value) {
  for (final role in PhotoRole.values) {
    if (role.name == value) return role;
  }
  throw FormatException('Unsupported photo role: $value');
}

PhotoQualityIssue _photoQualityIssue(String value) {
  for (final issue in PhotoQualityIssue.values) {
    if (issue.name == value) return issue;
  }
  throw FormatException('Unsupported photo quality issue: $value');
}

Map<String, Object?> _requiredMap(Map<String, Object?> json, String key) {
  if (!json.containsKey(key)) throw FormatException('Missing field: $key');
  return _requiredMapValue(json[key], key);
}

Map<String, Object?> _requiredMapValue(Object? value, String name) {
  if (value is! Map) throw FormatException('$name must be an object.');
  return Map<String, Object?>.from(value);
}

List<Object?> _requiredList(Map<String, Object?> json, String key) {
  final value = json[key];
  if (value is! List) throw FormatException('$key must be an array.');
  return List<Object?>.from(value);
}

String _requiredString(Map<String, Object?> json, String key) =>
    _requiredStringValue(json[key], key);

String _requiredStringValue(Object? value, String name) {
  if (value is! String || value.trim().isEmpty) {
    throw FormatException('$name must be a non-empty string.');
  }
  return value.trim();
}

String _nonEmptyString(String value, String name) {
  final normalized = value.trim();
  if (normalized.isEmpty) {
    throw FormatException('$name must be a non-empty string.');
  }
  return normalized;
}

String? _optionalString(Object? value) {
  if (value == null) return null;
  if (value is! String || value.trim().isEmpty) {
    throw const FormatException('Optional string must be non-empty when set.');
  }
  return value.trim();
}

int _requiredInt(Map<String, Object?> json, String key) {
  final value = json[key];
  if (value is int) return value;
  throw FormatException('$key must be an integer.');
}

double _requiredDouble(Map<String, Object?> json, String key) {
  final value = json[key];
  if (value is num) return value.toDouble();
  throw FormatException('$key must be a number.');
}
