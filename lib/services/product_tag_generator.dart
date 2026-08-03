import '../catalog/bunjang_clothing_category.dart';
import '../models/product_auto_fill.dart';

abstract final class ProductTagGenerator {
  static const int maximumTagCount = 5;
  static const int maximumTagLength = 9;

  static String generate(
    ProductAutoFillResult result,
    BunjangClothingCategory category, {
    required String? acceptedBrand,
    required String? acceptedSize,
  }) {
    final candidates = <String?>[
      acceptedBrand,
      category.item,
      result.primaryColor,
      acceptedSize,
      ...result.features,
    ];
    final tags = <String>[];
    final seen = <String>{};
    for (final candidate in candidates) {
      final normalized = _normalize(candidate);
      if (normalized == null || !seen.add(normalized.toLowerCase())) continue;
      tags.add(normalized);
      if (tags.length == maximumTagCount) break;
    }
    return tags.join(' ');
  }

  static String generateFromFacts(
    ProductAutoFillResult result, {
    required String? acceptedBrand,
    required String? acceptedSize,
  }) {
    return _generate(<String?>[
      acceptedBrand,
      result.productType,
      result.primaryColor,
      acceptedSize,
      ...result.features,
    ]);
  }

  static String replaceSize(
    String tags, {
    required String previousSize,
    required String newSize,
  }) {
    final previous = _normalize(previousSize);
    final next = _normalize(newSize);
    final values = tags
        .split(RegExp(r'\s+'))
        .map(_normalize)
        .whereType<String>()
        .where(
          (tag) =>
              previous == null || tag.toLowerCase() != previous.toLowerCase(),
        )
        .toList(growable: true);
    if (next != null &&
        !values.any((tag) => tag.toLowerCase() == next.toLowerCase())) {
      if (values.length >= maximumTagCount) values.removeLast();
      values.add(next);
    }
    return values.take(maximumTagCount).join(' ');
  }

  static String? _normalize(String? source) {
    if (source == null) return null;
    var value = source
        .replaceAll(RegExp(r'[#,\s/\\|]+'), '')
        .replaceAll(RegExp(r'[^\p{L}\p{N}]', unicode: true), '')
        .trim();
    if (value.isEmpty) return null;
    final runes = value.runes.toList(growable: false);
    if (runes.length > maximumTagLength) {
      value = String.fromCharCodes(runes.take(maximumTagLength));
    }
    return value;
  }

  static String _generate(Iterable<String?> candidates) {
    final tags = <String>[];
    final seen = <String>{};
    for (final candidate in candidates) {
      final normalized = _normalize(candidate);
      if (normalized == null || !seen.add(normalized.toLowerCase())) continue;
      tags.add(normalized);
      if (tags.length == maximumTagCount) break;
    }
    return tags.join(' ');
  }
}
