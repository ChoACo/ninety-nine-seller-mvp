import '../catalog/bunjang_clothing_category.dart';
import '../models/product_auto_fill.dart';
import '../models/product_visual_facts.dart';

enum StrictGenderRule {
  femaleSize,
  maleSize,
  femaleVisualShape,
  maleTieBreaker,
}

final class StrictGenderResolution {
  const StrictGenderResolution({
    required this.gender,
    required this.rule,
    required this.confidence,
  });

  final ProductDetectedGender gender;
  final StrictGenderRule rule;
  final double confidence;

  bool get isTieBreaker => rule == StrictGenderRule.maleTieBreaker;
  String get promptValue =>
      gender == ProductDetectedGender.female ? 'female' : 'male';
  String get ruleName => switch (rule) {
    StrictGenderRule.femaleSize => 'female_size_absolute',
    StrictGenderRule.maleSize => 'male_size_absolute',
    StrictGenderRule.femaleVisualShape => 'female_visual_shape',
    StrictGenderRule.maleTieBreaker => 'male_tie_breaker',
  };
}

abstract final class StrictProductGenderClassifier {
  static const Set<String> _femaleSizes = {'44', '55', '66', '77'};
  static const Set<String> _maleSizes = {'100', '105', '110', '115'};

  static StrictGenderResolution resolve(ProductVisualFacts facts) {
    final sizeTokens = RegExp(r'(?<!\d)(44|55|66|77|100|105|110|115)(?!\d)')
        .allMatches(facts.rawSize ?? '')
        .map((match) => match.group(1))
        .whereType<String>()
        .toSet();
    final hasFemaleSize = sizeTokens.any(_femaleSizes.contains);
    final hasMaleSize = sizeTokens.any(_maleSizes.contains);
    if (hasFemaleSize && !hasMaleSize) {
      return const StrictGenderResolution(
        gender: ProductDetectedGender.female,
        rule: StrictGenderRule.femaleSize,
        confidence: 1,
      );
    }
    if (hasMaleSize && !hasFemaleSize) {
      return const StrictGenderResolution(
        gender: ProductDetectedGender.male,
        rule: StrictGenderRule.maleSize,
        confidence: 1,
      );
    }
    if (facts.femaleShapeSignals.isNotEmpty && !hasMaleSize) {
      return StrictGenderResolution(
        gender: ProductDetectedGender.female,
        rule: StrictGenderRule.femaleVisualShape,
        confidence: (facts.confidences['gender'] ?? 0.82).clamp(0.82, 1),
      );
    }
    return const StrictGenderResolution(
      gender: ProductDetectedGender.male,
      rule: StrictGenderRule.maleTieBreaker,
      confidence: 0.49,
    );
  }
}

abstract final class StrictProductCategoryResolver {
  static BunjangClothingCategory? resolve({
    required ProductAutoFillResult result,
    required ProductVisualFacts facts,
    required StrictGenderResolution gender,
    required List<BunjangClothingCategory> allowedCategories,
  }) {
    final byId = <String, BunjangClothingCategory>{
      for (final category in allowedCategories) category.categoryId: category,
    };
    final selected = result.categoryId == null ? null : byId[result.categoryId];
    if (selected != null && !_isClothing(selected)) return selected;

    final accessory = _accessoryCategory(facts, gender, byId);
    if (accessory != null) return accessory;

    final targetGender = gender.gender == ProductDetectedGender.female
        ? '여성의류'
        : '남성의류';
    final target = allowedCategories
        .where((category) => category.gender == targetGender)
        .toList(growable: false);
    if (target.isEmpty) return null;

    final semanticBase =
        selected ??
        result.suggestedCategoryIds
            .map((id) => byId[id])
            .whereType<BunjangClothingCategory>()
            .where(_isClothing)
            .cast<BunjangClothingCategory?>()
            .firstWhere((category) => category != null, orElse: () => null);
    if (semanticBase != null) {
      if (semanticBase.category == '골프' || semanticBase.category == '등산') {
        final sameSpecialGroup = target
            .cast<BunjangClothingCategory?>()
            .firstWhere(
              (category) => category?.category == semanticBase.category,
              orElse: () => null,
            );
        if (sameSpecialGroup != null) return sameSpecialGroup;
      }
      final sameItem = _findItem(target, semanticBase.item);
      if (sameItem != null) return sameItem;
    }

    final productType = _normalize(
      facts.productType ?? result.productType ?? '',
    );
    final inferredItem = _itemForProductType(productType);
    final inferred = _findItem(target, inferredItem);
    if (inferred != null) return inferred;

    final fallbackItem = _looksLikeBottom(productType)
        ? '기타 바지'
        : _looksLikeOuter(productType)
        ? '자켓'
        : '반팔 티셔츠';
    return _findItem(target, fallbackItem) ?? target.first;
  }

  static bool _isClothing(BunjangClothingCategory category) =>
      category.gender == '여성의류' || category.gender == '남성의류';

  static BunjangClothingCategory? _accessoryCategory(
    ProductVisualFacts facts,
    StrictGenderResolution gender,
    Map<String, BunjangClothingCategory> byId,
  ) {
    final type = _normalize(facts.productType ?? '');
    if (type.contains('모자') || type.contains('캡') || type.contains('비니')) {
      return byId['400070999'];
    }
    if (type.contains('가방') ||
        type.contains('백팩') ||
        type.contains('숄더백') ||
        type.contains('토트백')) {
      return gender.gender == ProductDetectedGender.female
          ? byId['430100999']
          : byId['430200999'];
    }
    return null;
  }

  static BunjangClothingCategory? _findItem(
    List<BunjangClothingCategory> categories,
    String? item,
  ) {
    if (item == null) return null;
    final normalized = _normalize(
      item,
    ).replaceAll('스웨터', '니트').replaceAll('티셔츠', '티');
    return categories.cast<BunjangClothingCategory?>().firstWhere((category) {
      if (category == null) return false;
      final candidate = _normalize(
        category.item,
      ).replaceAll('스웨터', '니트').replaceAll('티셔츠', '티');
      return candidate == normalized ||
          candidate.contains(normalized) ||
          normalized.contains(candidate);
    }, orElse: () => null);
  }

  static String? _itemForProductType(String type) {
    const rules = <(List<String>, String)>[
      (['패딩', '다운'], '패딩'),
      (['코트'], '코트'),
      (['가디건'], '가디건'),
      (['조끼', '베스트'], '조끼/베스트'),
      (['점퍼', '바람막이', '윈드쉘', '아노락'], '점퍼'),
      (['자켓', '재킷', '블레이저'], '자켓'),
      (['후드'], '후드티/후드집업'),
      (['맨투맨', '스웨트셔츠'], '맨투맨'),
      (['니트', '스웨터'], '니트/스웨터'),
      (['민소매', '나시'], '민소매 티셔츠'),
      (['반팔'], '반팔 티셔츠'),
      (['긴팔'], '긴팔 티셔츠'),
      (['셔츠', '블라우스'], '셔츠'),
      (['청바지', '데님'], '데님/청바지'),
      (['반바지', '쇼츠'], '반바지'),
      (['슬랙스'], '슬랙스'),
      (['조거', '트레이닝바지', '스웨트팬츠'], '트레이닝/조거팬츠'),
      (['면바지', '치노'], '면바지'),
      (['점프수트'], '점프수트'),
      (['셋업', '세트'], '기타 셋업/세트'),
      (['골프'], '골프 남성 의류'),
      (['등산'], '남성 등산복'),
    ];
    for (final rule in rules) {
      if (rule.$1.any(type.contains)) return rule.$2;
    }
    return null;
  }

  static bool _looksLikeBottom(String type) =>
      ['바지', '팬츠', '스커트', '치마', '레깅스'].any(type.contains);

  static bool _looksLikeOuter(String type) =>
      ['아우터', '자켓', '재킷', '점퍼', '코트', '패딩'].any(type.contains);

  static String _normalize(String value) =>
      value.toLowerCase().replaceAll(RegExp(r'[^0-9a-z가-힣]'), '');
}
