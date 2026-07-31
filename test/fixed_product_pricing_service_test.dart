import 'package:flutter_test/flutter_test.dart';
import 'package:ninety_nine_seller_mvp/catalog/bunjang_clothing_category.dart';
import 'package:ninety_nine_seller_mvp/services/fixed_product_pricing_service.dart';

void main() {
  test('fixed pricing follows gender and heavy female outerwear rules', () {
    expect(FixedProductPricingService.priceFor(null), 3000);
    expect(
      FixedProductPricingService.priceFor(
        _category(
          id: '310260100',
          gender: '여성의류',
          category: '상의',
          item: '반팔 티셔츠',
        ),
      ),
      3000,
    );
    expect(
      FixedProductPricingService.priceFor(
        _category(id: '310300200', gender: '여성의류', category: '아우터', item: '패딩'),
      ),
      5000,
    );
    expect(
      FixedProductPricingService.priceFor(
        _category(id: '310300300', gender: '여성의류', category: '아우터', item: '코트'),
      ),
      5000,
    );
    expect(
      FixedProductPricingService.priceFor(
        _category(
          id: '320210100',
          gender: '남성의류',
          category: '상의',
          item: '반팔 티셔츠',
        ),
      ),
      5000,
    );
    expect(
      FixedProductPricingService.priceFor(
        _category(id: '999', gender: '기타', category: '기타', item: '기타'),
      ),
      3000,
    );
  });
}

BunjangClothingCategory _category({
  required String id,
  required String gender,
  required String category,
  required String item,
}) {
  return BunjangClothingCategory(
    categoryId: id,
    gender: gender,
    category: category,
    item: item,
    displayPath: '$gender > $category > $item',
  );
}
