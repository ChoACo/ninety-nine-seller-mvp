import '../catalog/bunjang_clothing_category.dart';

abstract final class FixedProductPricingService {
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

  static int priceFor(BunjangClothingCategory? category) {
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
