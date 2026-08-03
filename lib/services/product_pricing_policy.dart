import '../catalog/bunjang_clothing_category.dart';

abstract interface class ProductPricingPolicy {
  int get defaultPriceKrw;

  String get description;

  int priceFor(BunjangClothingCategory? category, {String? productType});
}

final class BandProductPricingPolicy implements ProductPricingPolicy {
  const BandProductPricingPolicy();

  static const int femalePriceKrw = 3000;
  static const int malePriceKrw = 5000;
  static const int otherPriceKrw = 3000;
  static const int femaleHeavyPriceKrw = 5000;

  static const Set<String> _femaleHeavyKeywords = <String>{
    '패딩',
    '코트',
    '점퍼',
    '무스탕',
    '두꺼운 아우터',
  };

  @override
  int get defaultPriceKrw => otherPriceKrw;

  @override
  String get description =>
      '밴드 가격: 여성복 3,000원 · 남성복 5,000원 · 그 외 3,000원 · '
      '여성 패딩·코트·점퍼 5,000원.';

  @override
  int priceFor(BunjangClothingCategory? category, {String? productType}) {
    if (category == null) return otherPriceKrw;
    if (category.gender == '남성의류') return malePriceKrw;
    if (category.gender != '여성의류') return otherPriceKrw;
    if (_femaleHeavyKeywords.any(
      (keyword) =>
          category.item.contains(keyword) ||
          category.displayPath.contains(keyword),
    )) {
      return femaleHeavyPriceKrw;
    }
    return femalePriceKrw;
  }
}

final class BunjangProductPricingPolicy implements ProductPricingPolicy {
  const BunjangProductPricingPolicy();

  static const int priceIncreaseKrw = 6000;
  static const int _baseDefaultPriceKrw = 3000;

  static const Map<String, int> _outerwearProductTypePrices = <String, int>{
    '가죽자켓': 10000,
    '레더자켓': 10000,
    '청자켓': 8000,
    '데님자켓': 8000,
    '윈드쉘': 6000,
    '윈드브레이커': 6000,
    '바람막이': 6000,
    '플리스': 4000,
    '후리스': 4000,
    '하드쉘': 5000,
    '소프트쉘': 5000,
    '아노락': 4000,
    '블레이저': 3000,
  };

  static const Map<String, int> _topProductTypePrices = <String, int>{
    '후드집업': 5000,
    '후드티': 3000,
    '스웨터': 4000,
    '니트': 3000,
    '져지': 5000,
    '저지': 5000,
    '트랙탑': 5000,
  };

  @override
  int get defaultPriceKrw => _baseDefaultPriceKrw + priceIncreaseKrw;

  @override
  String get description =>
      '번장 가격표에 전체 6,000원 인상액을 적용합니다. '
      '가격을 직접 수정한 상품은 변경하지 않습니다.';

  @override
  int priceFor(BunjangClothingCategory? category, {String? productType}) {
    return _basePriceFor(category, productType: productType) + priceIncreaseKrw;
  }

  int _basePriceFor(BunjangClothingCategory? category, {String? productType}) {
    if (category == null) return _baseDefaultPriceKrw;
    final categoryGroup = _normalize(category.category);
    final categoryItem = _normalize(category.item);
    final normalizedProductType = _normalize(productType);

    if (categoryGroup == '아우터') {
      final subtypePrice = _priceForAlias(
        normalizedProductType,
        _outerwearProductTypePrices,
      );
      if (subtypePrice != null) return subtypePrice;
      if (categoryItem.contains('패딩')) return 8000;
      if (categoryItem.contains('자켓')) return 6000;
      if (categoryItem.contains('가디건')) return 3000;
      return _baseDefaultPriceKrw;
    }

    if (categoryGroup == '상의') {
      final subtypePrice = _priceForAlias(
        normalizedProductType,
        _topProductTypePrices,
      );
      if (subtypePrice != null) return subtypePrice;
      if (categoryItem.contains('긴팔')) return 4000;
      if (categoryItem.contains('반팔')) return 3000;
      if (categoryItem.contains('민소매')) return 3000;
      if (categoryItem.contains('셔츠')) return 3000;
      if (categoryItem.contains('맨투맨')) return 3000;
      if (categoryItem.contains('후드티') || categoryItem.contains('후드집업')) {
        return 3000;
      }
      if (categoryItem.contains('니트') || categoryItem.contains('스웨터')) {
        return 3000;
      }
      return _baseDefaultPriceKrw;
    }

    if (categoryGroup == '바지') {
      if (categoryItem.contains('데님') || categoryItem.contains('청바지')) {
        return 4000;
      }
      return 3000;
    }

    return _baseDefaultPriceKrw;
  }

  static int? _priceForAlias(String value, Map<String, int> prices) {
    for (final entry in prices.entries) {
      if (value.contains(entry.key)) return entry.value;
    }
    return null;
  }

  static String _normalize(String? value) {
    return (value ?? '')
        .toLowerCase()
        .replaceAll('재킷', '자켓')
        .replaceAll(RegExp(r'[\s/_-]+'), '');
  }
}
