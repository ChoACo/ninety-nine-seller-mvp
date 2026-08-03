import 'dart:convert';

/// Raw, image-grounded evidence produced by Gemini. This deliberately has no
/// Bunjang category ID, price, title, description, or seller notice fields.
final class ProductVisualFacts {
  const ProductVisualFacts({
    required this.productGroupId,
    this.rawBrand,
    this.rawSize,
    this.productType,
    this.gender = 'unknown',
    this.genderEvidence = const <String>[],
    this.femaleShapeSignals = const <String>[],
    this.primaryColor,
    this.pattern,
    this.material,
    this.features = const <String>[],
    this.defects = const <String>[],
    this.photoRoles = const <String>[],
    this.confidences = const <String, double>{},
  });

  final String productGroupId;
  final String? rawBrand;
  final String? rawSize;
  final String? productType;
  final String gender;
  final List<String> genderEvidence;
  final List<String> femaleShapeSignals;
  final String? primaryColor;
  final String? pattern;
  final String? material;
  final List<String> features;
  final List<String> defects;
  final List<String> photoRoles;
  final Map<String, double> confidences;

  factory ProductVisualFacts.fromJson(
    Map<String, Object?> json, {
    required String productGroupId,
  }) {
    String? nullableText(Object? value) {
      if (value == null) return null;
      if (value is! String) throw const FormatException('invalid text');
      return value;
    }

    List<String> stringList(Object? value) {
      if (value is! List || value.any((entry) => entry is! String)) {
        throw const FormatException('invalid string list');
      }
      return List<String>.unmodifiable(value.cast<String>());
    }

    final confidenceJson = json['confidences'];
    if (confidenceJson is! Map) {
      throw const FormatException('invalid confidences');
    }
    final confidences = <String, double>{};
    for (final entry in confidenceJson.entries) {
      if (entry.key is! String || entry.value is! num) {
        throw const FormatException('invalid confidence');
      }
      final value = (entry.value as num).toDouble();
      if (!value.isFinite || value < 0 || value > 1) {
        throw const FormatException('invalid confidence range');
      }
      confidences[entry.key as String] = value;
    }
    final gender = json['gender'];
    if (gender is! String ||
        !const {'female', 'male', 'unisex', 'unknown'}.contains(gender)) {
      throw const FormatException('invalid gender');
    }

    return ProductVisualFacts(
      productGroupId: productGroupId,
      rawBrand: nullableText(json['rawBrand']),
      rawSize: nullableText(json['rawSize']),
      productType: nullableText(json['productType']),
      gender: gender,
      genderEvidence: stringList(json['genderEvidence']),
      femaleShapeSignals: stringList(json['femaleShapeSignals']),
      primaryColor: nullableText(json['primaryColor']),
      pattern: nullableText(json['pattern']),
      material: nullableText(json['material']),
      features: stringList(json['features']),
      defects: stringList(json['defects']),
      photoRoles: stringList(json['photoRoles']),
      confidences: Map<String, double>.unmodifiable(confidences),
    );
  }

  Map<String, Object?> toJson() => {
    'productGroupId': productGroupId,
    'rawBrand': rawBrand,
    'rawSize': rawSize,
    'productType': productType,
    'gender': gender,
    'genderEvidence': genderEvidence,
    'femaleShapeSignals': femaleShapeSignals,
    'primaryColor': primaryColor,
    'pattern': pattern,
    'material': material,
    'features': features,
    'defects': defects,
    'photoRoles': photoRoles,
    'confidences': confidences,
  };

  String toPromptJson() => jsonEncode(toJson());
}
