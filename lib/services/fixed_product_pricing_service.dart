import '../catalog/bunjang_clothing_category.dart';
import 'product_pricing_policy.dart';

abstract final class FixedProductPricingService {
  static const ProductPricingPolicy _bandPolicy = BandProductPricingPolicy();
  static const int femalePriceKrw = BandProductPricingPolicy.femalePriceKrw;
  static const int malePriceKrw = BandProductPricingPolicy.malePriceKrw;
  static const int otherPriceKrw = BandProductPricingPolicy.otherPriceKrw;
  static const int femaleHeavyPriceKrw =
      BandProductPricingPolicy.femaleHeavyPriceKrw;

  static int priceFor(BunjangClothingCategory? category) {
    return _bandPolicy.priceFor(category);
  }
}
