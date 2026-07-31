import '../catalog/bunjang_clothing_category.dart';
import '../models/product_auto_fill.dart';
import '../models/product_listing.dart';
import 'product_description_normalizer.dart';

abstract final class ProductDescriptionComposer {
  static const String vintageNotice =
      '빈티지 상품 특성상 미세한 사용감이나 확인하지 못한 오염이 있을 수 있습니다.';
  static const String purchaseNotice = '사진과 상품 정보를 확인한 후 신중하게 구매해 주세요.';

  static ProductDescriptionDraft compose({
    required ProductListing product,
    required ProductAutoFillResult result,
    required BunjangClothingCategory category,
    required String sellerNotice,
  }) {
    final parsedSize = _splitSize(product.size);
    final labeledSize = _known(parsedSize.labeled);
    final recommendedSize = _known(
      parsedSize.recommended ??
          _fact(
            result.hasReliableNormalizedSize ||
                    product.manuallyProvidedSize != null
                ? result.reliableRecommendedSize
                : null,
          ),
    );
    final condition =
        product.manuallyEditedFields.contains(ProductListingField.condition)
        ? _manualCondition(product.condition)
        : _detectedCondition(result.detectedCondition);
    final brandResolution = ProductDescriptionNormalizer.resolveBrand(
      brand: result.brand,
      rawBrand: result.rawBrand,
      modelConfidence: result.fieldConfidences['brand'],
    );
    final brand = brandResolution.needsReview
        ? '브랜드 확인 필요'
        : brandResolution.displayName;
    final color = ProductDescriptionNormalizer.color(result.primaryColor);
    final productType = ProductDescriptionNormalizer.productType(
      result.productType,
      category,
    );
    final gender = ProductDescriptionNormalizer.gender(result.gender, category);
    final title = _boundedTitle(
      brand: brand == '브랜드 확인 필요' ? null : brand,
      color: color,
      productType: productType,
      labeledSize: labeledSize == '확인 필요' ? null : labeledSize,
    );
    final feature = result.features
        .map(_fact)
        .whereType<String>()
        .take(3)
        .join(', ');
    final defects = result.defects
        .map(_fact)
        .whereType<String>()
        .take(3)
        .join(', ');
    final normalizedNotice = sellerNotice.trim();

    return ProductDescriptionDraft(
      productName: title.isEmpty ? product.productName : title,
      description: [
        '[상품명]',
        title.isEmpty ? product.productName : title,
        '',
        'DETAIL',
        '- 브랜드 : $brand',
        '- 상품 종류 : $productType',
        '- 상품 구분 : $gender',
        '- 색상 : $color',
        '- 소재 : ${_known(result.material)}',
        '- 상태 : $condition',
        '- 특징 : ${feature.isEmpty ? '확인 필요' : '$feature 특징이 확인됩니다.'}',
        '- 확인사항 : ${defects.isEmpty ? '사진상 뚜렷한 오염이나 손상은 확인되지 않습니다.' : defects}',
        '',
        'SIZE',
        '- 표기 사이즈 : $labeledSize',
        '- 추천 사이즈 : $recommendedSize',
        '',
        'PRICE',
        '- 판매가 : ${_formatPrice(product.priceKrw)}원',
        '',
        'NOTICE',
        vintageNotice,
        purchaseNotice,
        if (normalizedNotice.isNotEmpty) normalizedNotice,
      ].join('\n'),
    );
  }

  static String replacePrice(String description, int priceKrw) {
    return description.replaceFirst(
      RegExp(r'^- 판매가 : [\d,]+원$', multiLine: true),
      '- 판매가 : ${_formatPrice(priceKrw)}원',
    );
  }

  static String replaceSize(
    String description, {
    required String previousSize,
    required String newSize,
  }) {
    final parsed = _splitSize(newSize);
    var synchronized = description.replaceFirstMapped(
      RegExp(r'(^\[상품명\]\r?\n)([^\r\n]*)', multiLine: true),
      (match) =>
          '${match.group(1)}'
          '${replaceTitleSize(match.group(2) ?? '', previousSize: previousSize, newSize: newSize)}',
    );
    synchronized = synchronized.replaceFirst(
      RegExp(r'^- 표기 사이즈 : .*$', multiLine: true),
      '- 표기 사이즈 : ${_known(parsed.labeled)}',
    );
    return synchronized.replaceFirst(
      RegExp(r'^- 추천 사이즈 : .*$', multiLine: true),
      '- 추천 사이즈 : ${_known(parsed.recommended)}',
    );
  }

  static String replaceTitleSize(
    String productName, {
    required String previousSize,
    required String newSize,
  }) {
    final previous = _splitSize(previousSize).labeled;
    final next = _splitSize(newSize).labeled;
    var base = productName.trim();
    if (previous != null) {
      base = base.replaceFirst(
        RegExp(
          r'\s+'
          '${RegExp.escape(previous)}'
          r'$',
        ),
        '',
      );
    }
    if (next == null) return base;
    final nextRunes = next.runes.toList(growable: false);
    final maximumBaseLength = 40 - nextRunes.length - 1;
    if (maximumBaseLength < 1) {
      return String.fromCharCodes(nextRunes.take(40));
    }
    final baseRunes = base.runes.toList(growable: false);
    if (baseRunes.length > maximumBaseLength) {
      base = String.fromCharCodes(
        baseRunes.take(maximumBaseLength),
      ).trimRight();
    }
    return '$base $next'.trim();
  }

  static String _known(String? value) {
    return _fact(value) ?? '확인 필요';
  }

  static String? _fact(String? value) {
    final normalized = value?.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (normalized == null || normalized.isEmpty) return null;
    if (RegExp(
      r'가슴\s*단면|총장|어깨\s*너비|소매\s*길이|허리\s*단면|밑위|밑단|'
      r'인치|inch|\d+(?:\.\d+)?\s*(?:cm|센티)|하자\s*없음|'
      r'완벽한\s*상태|새\s*상품과\s*동일',
      caseSensitive: false,
    ).hasMatch(normalized)) {
      return null;
    }
    return normalized;
  }

  static ({String? labeled, String? recommended}) _splitSize(String? value) {
    final normalized = _fact(value);
    if (normalized == null) return (labeled: null, recommended: null);
    final match = RegExp(r'^([^()]+)\(([^()]+)\)$').firstMatch(normalized);
    if (match == null) return (labeled: normalized, recommended: null);
    return (labeled: _fact(match.group(1)), recommended: _fact(match.group(2)));
  }

  static String _detectedCondition(ProductDetectedCondition value) {
    return switch (value) {
      ProductDetectedCondition.nearUnused => '미사용에 가까움',
      ProductDetectedCondition.good => '상태 좋음',
      ProductDetectedCondition.lightWear => '사용감 적음',
      ProductDetectedCondition.normalWear => '일반적인 사용감',
      ProductDetectedCondition.defect => '오염·하자 있음',
      ProductDetectedCondition.review => '상태 확인 필요',
    };
  }

  static String _manualCondition(int value) {
    return switch (value) {
      1 => '미사용에 가까움',
      2 => '상태 좋음',
      3 => '사용감 적음',
      4 => '일반적인 사용감',
      5 => '오염·하자 있음',
      _ => '상태 확인 필요',
    };
  }

  static String _formatPrice(int value) {
    return value.toString().replaceAllMapped(
      RegExp(r'(\d)(?=(\d{3})+(?!\d))'),
      (match) => '${match[1]},',
    );
  }

  static String _boundedTitle({
    required String? brand,
    required String color,
    required String productType,
    required String? labeledSize,
  }) {
    final parts = <List<int>>[
      if (brand != null) brand.runes.toList(),
      color.runes.toList(),
      productType.runes.toList(),
      if (labeledSize != null) labeledSize.runes.toList(),
    ];
    int length() =>
        parts.fold<int>(0, (total, part) => total + part.length) +
        (brand == null ? 0 : 2) +
        parts.length -
        1;
    while (length() > 40) {
      final candidates = [
        for (var index = 0; index < parts.length; index++)
          if (parts[index].length > 1) index,
      ];
      if (candidates.isEmpty) break;
      final longest = candidates.reduce(
        (left, right) =>
            parts[left].length >= parts[right].length ? left : right,
      );
      parts[longest].removeLast();
    }
    if (brand == null) {
      return parts.map(String.fromCharCodes).join(' ');
    }
    return <String>[
      '[${String.fromCharCodes(parts.first)}]',
      for (final part in parts.skip(1)) String.fromCharCodes(part),
    ].join(' ');
  }
}

final class ProductDescriptionDraft {
  const ProductDescriptionDraft({
    required this.productName,
    required this.description,
  });

  final String productName;
  final String description;
}
