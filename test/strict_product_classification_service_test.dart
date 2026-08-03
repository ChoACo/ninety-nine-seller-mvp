import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ninety_nine_seller_mvp/catalog/bunjang_clothing_category.dart';
import 'package:ninety_nine_seller_mvp/models/product_auto_fill.dart';
import 'package:ninety_nine_seller_mvp/models/product_visual_facts.dart';
import 'package:ninety_nine_seller_mvp/services/strict_product_classification_service.dart';

void main() {
  test('44 55 66 77 labels are absolute female rules', () {
    final result = StrictProductGenderClassifier.resolve(
      _facts(rawSize: '호칭 55 / M'),
    );

    expect(result.gender, ProductDetectedGender.female);
    expect(result.rule, StrictGenderRule.femaleSize);
    expect(result.confidence, 1);
  });

  test('100 105 110 115 labels override female visual shape', () {
    final result = StrictProductGenderClassifier.resolve(
      _facts(rawSize: 'SIZE 105', femaleShapeSignals: ['waist_darts']),
    );

    expect(result.gender, ProductDetectedGender.male);
    expect(result.rule, StrictGenderRule.maleSize);
  });

  test('female visual shape is used after the absolute size rules', () {
    final result = StrictProductGenderClassifier.resolve(
      _facts(rawSize: 'M', femaleShapeSignals: ['cropped_length']),
    );

    expect(result.gender, ProductDetectedGender.female);
    expect(result.rule, StrictGenderRule.femaleVisualShape);
  });

  test('ambiguous products are forced male with confidence at most 0.49', () {
    final result = StrictProductGenderClassifier.resolve(_facts(rawSize: 'XL'));

    expect(result.gender, ProductDetectedGender.male);
    expect(result.rule, StrictGenderRule.maleTieBreaker);
    expect(result.confidence, lessThanOrEqualTo(0.49));
  });

  test('category resolver changes the same item to the strict gender ID', () {
    final category = StrictProductCategoryResolver.resolve(
      result: _result(categoryId: _femaleTShirt.categoryId),
      facts: _facts(rawSize: '105', productType: '반팔 티셔츠'),
      gender: const StrictGenderResolution(
        gender: ProductDetectedGender.male,
        rule: StrictGenderRule.maleSize,
        confidence: 1,
      ),
      allowedCategories: const [_femaleTShirt, _maleTShirt],
    );

    expect(category?.categoryId, _maleTShirt.categoryId);
  });

  test('all 58 clothing categories always resolve to female or male', () async {
    final decoded =
        jsonDecode(
              await File(
                'reference_data/bunjang_confirmed_clothing_categories_202604.json',
              ).readAsString(),
            )
            as Map<String, dynamic>;
    final categories = (decoded['categories'] as List)
        .map(
          (entry) => BunjangClothingCategory.fromJson(
            Map<String, dynamic>.from(entry as Map),
          ),
        )
        .toList(growable: false);
    final clothing = categories
        .where(
          (category) => category.gender == '여성의류' || category.gender == '남성의류',
        )
        .toList(growable: false);
    expect(clothing, hasLength(58));

    for (final source in clothing) {
      for (final targetGender in const [
        ProductDetectedGender.female,
        ProductDetectedGender.male,
      ]) {
        final resolved = StrictProductCategoryResolver.resolve(
          result: _result(categoryId: source.categoryId),
          facts: _facts(rawSize: 'M', productType: source.item),
          gender: StrictGenderResolution(
            gender: targetGender,
            rule: StrictGenderRule.maleTieBreaker,
            confidence: 0.49,
          ),
          allowedCategories: categories,
        );
        expect(
          resolved,
          isNotNull,
          reason: '${source.displayPath} -> $targetGender',
        );
        expect(
          resolved!.gender,
          targetGender == ProductDetectedGender.female ? '여성의류' : '남성의류',
        );
      }
    }
  });
}

ProductVisualFacts _facts({
  required String rawSize,
  String productType = '반팔 티셔츠',
  List<String> femaleShapeSignals = const [],
}) => ProductVisualFacts(
  productGroupId: 'group-1',
  rawSize: rawSize,
  productType: productType,
  femaleShapeSignals: femaleShapeSignals,
  confidences: const {'gender': 0.9},
);

ProductAutoFillResult _result({required String? categoryId}) =>
    ProductAutoFillResult(
      productGroupId: 'group-1',
      categoryId: categoryId,
      suggestedCategoryIds: const [],
      size: 'M',
      brand: null,
      primaryColor: null,
      material: null,
      recommendedSize: null,
      detectedCondition: ProductDetectedCondition.review,
      features: const [],
      defects: const [],
      confidence: 0.9,
      reviewReason: null,
    );

const _femaleTShirt = BunjangClothingCategory(
  categoryId: '310260100',
  gender: '여성의류',
  category: '상의',
  item: '반팔 티셔츠',
  displayPath: '여성의류 > 상의 > 반팔 티셔츠',
);

const _maleTShirt = BunjangClothingCategory(
  categoryId: '320210100',
  gender: '남성의류',
  category: '상의',
  item: '반팔 티셔츠',
  displayPath: '남성의류 > 상의 > 반팔 티셔츠',
);
