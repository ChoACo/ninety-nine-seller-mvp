import 'package:flutter_test/flutter_test.dart';
import 'package:ninety_nine_seller_mvp/catalog/bunjang_clothing_category.dart';
import 'package:ninety_nine_seller_mvp/services/product_pricing_policy.dart';

void main() {
  const policy = BunjangProductPricingPolicy();

  test('Bunjang prices use existing category metadata instead of IDs', () {
    const cases =
        <({String category, String item, String? productType, int price})>[
          (category: '아우터', item: '패딩', productType: null, price: 14000),
          (category: '아우터', item: '자켓', productType: '가죽 자켓', price: 16000),
          (category: '아우터', item: '자켓', productType: '청자켓', price: 14000),
          (category: '아우터', item: '자켓', productType: null, price: 12000),
          (category: '아우터', item: '점퍼', productType: '윈드쉘', price: 12000),
          (category: '아우터', item: '점퍼', productType: '플리스', price: 10000),
          (category: '아우터', item: '점퍼', productType: '하드쉘', price: 11000),
          (category: '아우터', item: '점퍼', productType: '소프트쉘', price: 11000),
          (category: '아우터', item: '점퍼', productType: '아노락', price: 10000),
          (category: '아우터', item: '가디건', productType: null, price: 9000),
          (category: '아우터', item: '자켓', productType: '블레이저', price: 9000),
          (
            category: '상의',
            item: '후드티/후드집업',
            productType: '후드 집업',
            price: 11000,
          ),
          (category: '상의', item: '후드티/후드집업', productType: '후드티', price: 9000),
          (category: '상의', item: '맨투맨', productType: null, price: 9000),
          (category: '상의', item: '니트/스웨터', productType: '스웨터', price: 10000),
          (category: '상의', item: '니트', productType: '니트', price: 9000),
          (category: '상의', item: '맨투맨', productType: '져지', price: 11000),
          (category: '상의', item: '긴팔 티셔츠', productType: null, price: 10000),
          (category: '상의', item: '반팔 티셔츠', productType: null, price: 9000),
          (category: '상의', item: '셔츠', productType: null, price: 9000),
          (category: '상의', item: '민소매 티셔츠', productType: null, price: 9000),
          (category: '바지', item: '데님/청바지', productType: null, price: 10000),
          (category: '바지', item: '기타 바지', productType: null, price: 9000),
        ];

    for (var index = 0; index < cases.length; index++) {
      final testCase = cases[index];
      final category = _category(
        id: 'arbitrary-${index + 1}',
        category: testCase.category,
        item: testCase.item,
      );
      expect(
        policy.priceFor(category, productType: testCase.productType),
        testCase.price,
        reason:
            '${testCase.category} > ${testCase.item} > ${testCase.productType}',
      );
    }
    expect(policy.defaultPriceKrw, 9000);
  });

  test('product subtype never crosses an existing major category boundary', () {
    expect(
      policy.priceFor(
        _category(id: 'top', category: '상의', item: '셔츠'),
        productType: '가죽자켓',
      ),
      9000,
    );
    expect(
      policy.priceFor(
        _category(id: 'outer', category: '아우터', item: '자켓'),
        productType: '후드집업',
      ),
      12000,
    );
  });

  test('Band policy retains the existing gender pricing system', () {
    const band = BandProductPricingPolicy();
    expect(
      band.priceFor(
        _category(
          id: 'female-padding',
          gender: '여성의류',
          category: '아우터',
          item: '패딩',
        ),
      ),
      5000,
    );
    expect(
      band.priceFor(
        _category(id: 'male-shirt', gender: '남성의류', category: '상의', item: '셔츠'),
      ),
      5000,
    );
  });
}

BunjangClothingCategory _category({
  required String id,
  String gender = '여성의류',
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
