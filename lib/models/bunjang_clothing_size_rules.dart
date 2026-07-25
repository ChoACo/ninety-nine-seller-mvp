class BunjangClothingSizeRules {
  static const standardOptions = <String>[
    'Free',
    '2XS',
    'XS',
    'S',
    'M',
    'L',
    'XL',
    '2XL',
    '3XL',
    '80',
    '85',
    '90',
    '95',
    '100',
    '105',
    '110',
    '115',
    '32',
    '34',
    '36',
    '38',
    '40',
    '42',
    '44',
    '46',
    '48',
    '50',
    '52',
    '54',
    '56',
    '0',
    '1',
    '2',
    '3',
    '4',
    '5',
    '6',
    '7',
    '8',
    '10',
    '12',
    '14',
    '16',
    '18',
    '20',
    '22',
    '기타',
  ];

  static const bottomOptions = <String>[
    'Free',
    '2XS',
    'XS',
    'S',
    'M',
    'L',
    'XL',
    '2XL',
    '3XL',
    '0',
    '1',
    '2',
    '3',
    '4',
    '5',
    '22',
    '23',
    '24',
    '25',
    '26',
    '27',
    '28',
    '29',
    '30',
    '31',
    '32',
    '34',
    '36',
    '38',
    '40',
    '42',
    '44',
    '기타',
  ];

  static const sportsOptions = <String>[
    'Free',
    '2XS',
    'XS',
    'S',
    'M',
    'L',
    'XL',
    '2XL',
    '3XL',
    '기타',
  ];

  static const standardCategoryIds = <int>{
    310300200,
    310300100,
    310300300,
    310300400,
    310300600,
    310300500,
    310260800,
    310260700,
    310260600,
    310260500,
    310260400,
    310260100,
    310260200,
    310260300,
    310120030,
    310120110,
    310120020,
    310250,
    310400100,
    310400200,
    310400999,
    310200200,
    310200100,
    310220300,
    310220100,
    310220200,
    310220998,
    500118006,
    320300300,
    320300200,
    320300100,
    320300400,
    320300600,
    320300500,
    320210600,
    320210500,
    320210700,
    320210400,
    320210100,
    320210200,
    320210300,
    320400,
    320500100,
    320500200,
    320500999,
    320160700,
    320160800,
    320180700,
    320180600,
    320180998,
  };

  static const bottomCategoryIds = <int>{
    310150080,
    310150010,
    310150030,
    310150090,
    310150040,
    310150070,
    310150999,
    310130030,
    310130080,
    310130040,
    320120600,
    320120100,
    320120200,
    320120300,
    320120700,
    320120999,
  };

  static const sportsCategoryIds = <int>{
    310200100,
    320160700,
    700600400,
    700700200,
    700650200,
    700800100,
    700600500,
    700110200,
    700120200,
    700130200,
    700350900,
    700700100,
    700900300,
    700800200,
  };

  static int categoryId(String categorySmall, {String target = '남녀공용'}) {
    final normalizedTarget = _normalizeTarget(target);
    if (normalizedTarget == '아동') return 500118006;

    final female = normalizedTarget == '여성';
    if (categorySmall == '하의') return female ? 310150010 : 320120100;
    if (categorySmall == '아우터') return female ? 310300300 : 320300300;
    if (categorySmall == '스포츠/등산복') {
      return female ? 310200100 : 320160700;
    }
    return female ? 310260100 : 320210100;
  }

  static int sizeColumn(String categorySmall, int categoryId) {
    if (categorySmall == '스포츠/등산복' || sportsCategoryIds.contains(categoryId)) {
      return 5;
    }
    if (bottomCategoryIds.contains(categoryId)) return 4;
    return 3;
  }

  static List<String> options(String categorySmall, int categoryId) {
    final column = sizeColumn(categorySmall, categoryId);
    if (column == 4) return bottomOptions;
    if (column == 5) return sportsOptions;
    return standardOptions;
  }

  static String normalize({
    required String categorySmall,
    required String? recommended,
    required String? label,
    String target = '남녀공용',
    bool allowManualOther = false,
  }) {
    final categoryIdValue = categoryId(categorySmall, target: target);
    final allowed = options(categorySmall, categoryIdValue);
    return _normalizeToOptions(
      recommended: recommended,
      label: label,
      allowed: allowed,
      usesBottomSizing: sizeColumn(categorySmall, categoryIdValue) == 4,
      allowManualOther: allowManualOther,
    );
  }

  /// Normalizes against the size column of an already confirmed category ID.
  ///
  /// This avoids mapping a detailed Bunjang category back through a generic
  /// category label such as `상의` or `하의`. Unknown IDs stay unresolved.
  static String normalizeForCategoryId({
    required int categoryId,
    required String categorySmall,
    required String? recommended,
    required String? label,
    bool allowManualOther = false,
  }) {
    if (!standardCategoryIds.contains(categoryId) &&
        !bottomCategoryIds.contains(categoryId) &&
        !sportsCategoryIds.contains(categoryId)) {
      return '';
    }
    final allowed = options(categorySmall, categoryId);
    return _normalizeToOptions(
      recommended: recommended,
      label: label,
      allowed: allowed,
      usesBottomSizing: sizeColumn(categorySmall, categoryId) == 4,
      allowManualOther: allowManualOther,
    );
  }

  static String _normalizeToOptions({
    required String? recommended,
    required String? label,
    required List<String> allowed,
    required bool usesBottomSizing,
    required bool allowManualOther,
  }) {
    final recommendedValue = recommended ?? '';
    final labelValue = label ?? '';

    // "기타" is valid only when a user explicitly chose it in the editor.
    // Automatic AI normalization never emits it.
    if (allowManualOther && _canonical(recommendedValue) == '기타') {
      return '기타';
    }

    for (final source in [recommendedValue, labelValue]) {
      final canonical = _canonical(source);
      if (canonical == '기타' || isUnavailable(source)) continue;
      if (allowed.contains(canonical)) {
        return canonical;
      }
      if (usesBottomSizing) {
        final waistSize = _waistCentimetersToInches(source, allowed);
        if (waistSize != null) return waistSize;
      }
      final upper = source.toUpperCase();
      final numberMatch = RegExp(
        r'(?:^|[^0-9])(?:W|WAIST)?\s*(\d{1,3})(?:[^0-9]|$)',
        caseSensitive: false,
      ).firstMatch(upper);
      final numericSize = numberMatch?.group(1);
      if (numericSize != null && allowed.contains(numericSize)) {
        return numericSize;
      }
      for (final option in allowed.where((value) => value != '기타')) {
        final aliases = _aliases(option);
        if (aliases.any((alias) => _containsToken(upper, alias))) {
          return option;
        }
      }
    }
    // Missing or unreadable evidence is not the same as an explicitly
    // observed Free size. Keep it unknown so the review gate can stop export.
    return '';
  }

  /// Returns only a single value accepted by Bunjang's dedicated size column.
  /// Descriptive recommendation text belongs in the listing body, never here.
  static String uploadValue({
    required String categorySmall,
    required String? size,
    required String? label,
    String target = '남녀공용',
    bool allowManualOther = false,
  }) {
    final categoryIdValue = categoryId(categorySmall, target: target);
    final allowed = options(categorySmall, categoryIdValue);
    final normalized = normalize(
      categorySmall: categorySmall,
      recommended: size,
      label: label,
      target: target,
      allowManualOther: allowManualOther,
    );
    return allowed.contains(normalized) ? normalized : '';
  }

  static bool isUnavailable(Object? value) {
    if (value is! String) return true;
    final normalized = value.trim().toLowerCase().replaceAll(
      RegExp(r'[\s_./()\[\]-]+'),
      '',
    );
    if (normalized.isEmpty) return true;
    if (const {
      '확인필요',
      '확인불가',
      '기타',
      '없음',
      '미표기',
      '미확인',
      '미상',
      'unknown',
      'unrecognized',
      'unreadable',
      'unavailable',
      'other',
      'others',
      'notvisible',
      'illegible',
      'cannotread',
      'na',
      'none',
    }.contains(normalized)) {
      return true;
    }
    return normalized.startsWith('기타') ||
        normalized.contains('인식불가') ||
        normalized.contains('판독불가') ||
        normalized.contains('식별불가') ||
        normalized.contains('알수없') ||
        normalized.contains('확인필요') ||
        normalized.contains('확인불가') ||
        normalized.contains('표기없') ||
        normalized.contains('정보없') ||
        normalized.contains('라벨없') ||
        normalized.contains('태그유실') ||
        normalized.contains('라벨유실') ||
        normalized.contains('unknown') ||
        normalized.contains('notfound') ||
        normalized.contains('notspecified') ||
        normalized.contains('notdetected');
  }

  static String _normalizeTarget(String target) {
    final normalized = target.trim().toLowerCase().replaceAll(' ', '');
    if (normalized.contains('아동') ||
        normalized.contains('키즈') ||
        normalized.contains('유아') ||
        normalized.contains('kids')) {
      return '아동';
    }
    if (normalized.contains('여성') ||
        normalized.contains('여자') ||
        normalized.contains('women') ||
        normalized == 'w') {
      return '여성';
    }
    if (normalized.contains('남성') ||
        normalized.contains('남자') ||
        normalized.contains('men') ||
        normalized == 'm') {
      return '남성';
    }
    return '남녀공용';
  }

  static String? _waistCentimetersToInches(
    String source,
    List<String> allowed,
  ) {
    final match = RegExp(
      r'(?<!\d)(\d{2,3}(?:[\.,]\d+)?)\s*cm(?:\b|\s|$)',
      caseSensitive: false,
    ).firstMatch(source);
    if (match == null) return null;
    final centimeters = double.tryParse(match.group(1)!.replaceAll(',', '.'));
    if (centimeters == null || centimeters < 50 || centimeters > 150) {
      return null;
    }
    final inches = centimeters / 2.54;
    final candidates = allowed
        .where((size) => RegExp(r'^\d{2}$').hasMatch(size))
        .map(int.parse)
        .toList();
    if (candidates.isEmpty) return null;
    candidates.sort((a, b) => (a - inches).abs().compareTo((b - inches).abs()));
    return candidates.first.toString();
  }

  static String _canonical(String value) {
    final clean = value
        .trim()
        .toUpperCase()
        .replaceAll('사이즈', '')
        .replaceAll('SIZE', '')
        .trim();
    if (clean == 'F' ||
        clean == 'FREE' ||
        clean == 'ONE' ||
        clean == 'ONE SIZE' ||
        clean == 'OS' ||
        clean.contains('프리')) {
      return 'Free';
    }
    if (clean == 'XXS') return '2XS';
    if (clean == 'XXL') return '2XL';
    if (clean == 'XXXL' || clean == '3XXL') return '3XL';
    return clean;
  }

  static List<String> _aliases(String option) {
    if (option == 'Free') return ['FREE', 'ONE SIZE', 'ONESIZE', 'OS', '프리'];
    if (option == '2XS') return ['2XS', 'XXS'];
    if (option == '2XL') return ['2XL', 'XXL'];
    if (option == '3XL') return ['3XL', 'XXXL', '3XXL'];
    return [option.toUpperCase()];
  }

  static bool _containsToken(String source, String token) {
    final escaped = RegExp.escape(token);
    return RegExp(
      '(^|[^0-9A-Z])$escaped([^0-9A-Z]|\$)',
      caseSensitive: false,
    ).hasMatch(source);
  }
}
