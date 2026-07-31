import '../catalog/bunjang_clothing_category.dart';
import '../models/product_auto_fill.dart';

abstract final class ProductDescriptionNormalizer {
  static const Map<String, String> canonicalBrandDictionary = <String, String>{
    'Stone Island': '스톤아일랜드',
    'Calvin Klein': '캘빈클라인',
    'Polo Ralph Lauren': '폴로 랄프로렌',
    'Ralph Lauren': '랄프로렌',
    'Nike': '나이키',
    'Adidas': '아디다스',
    'New Balance': '뉴발란스',
    'Tommy Hilfiger': '타미힐피거',
    'The North Face': '노스페이스',
    'Champion': '챔피온',
    'Lacoste': '라코스테',
    'Burberry': '버버리',
    'Armani': '아르마니',
    'Emporio Armani': '엠포리오 아르마니',
    'Giorgio Armani': '조르지오 아르마니',
    'Armani Exchange': '아르마니 익스체인지',
    'Carhartt': '칼하트',
    "Levi's": '리바이스',
    'Stussy': '스투시',
    'Supreme': '슈프림',
  };

  static const Map<String, String> brandAliases = <String, String>{
    'stone island': '스톤아일랜드',
    'calvin klein': '캘빈클라인',
    'ck': '캘빈클라인',
    'polo ralph lauren': '폴로 랄프로렌',
    'ralph lauren': '랄프로렌',
    'nike': '나이키',
    'adidas': '아디다스',
    'new balance': '뉴발란스',
    'tommy hilfiger': '타미힐피거',
    'the north face': '노스페이스',
    'champion': '챔피온',
    'lacoste': '라코스테',
    'burberry': '버버리',
    'armani': '아르마니',
    'emporio armani': '엠포리오 아르마니',
    'giorgio armani': '조르지오 아르마니',
    'armani exchange': '아르마니 익스체인지',
    'carhartt': '칼하트',
    "levi's": '리바이스',
    'levis': '리바이스',
    'stussy': '스투시',
    'supreme': '슈프림',
  };

  static const String brandAliasPrompt = '''
Stone Island=스톤아일랜드
Calvin Klein=캘빈클라인
CK=캘빈클라인
Polo Ralph Lauren=폴로 랄프로렌
Ralph Lauren=랄프로렌
Nike=나이키
Adidas=아디다스
New Balance=뉴발란스
Tommy Hilfiger=타미힐피거
The North Face=노스페이스
Champion=챔피온
Lacoste=라코스테
Burberry=버버리
Armani=아르마니
Emporio Armani=엠포리오 아르마니
Giorgio Armani=조르지오 아르마니
Armani Exchange=아르마니 익스체인지
Carhartt=칼하트
Levi's=리바이스
Stussy=스투시
Supreme=슈프림''';

  static const Map<String, String> _colorAliases = <String, String>{
    'navy': '네이비',
    'brown': '브라운',
    'black': '블랙',
    'white': '화이트',
    'gray': '그레이',
    'grey': '그레이',
    'charcoal': '차콜',
    'beige': '베이지',
    'khaki': '카키',
    'cream': '크림',
    'ivory': '아이보리',
    'red': '레드',
    'wine': '와인',
    'burgundy': '버건디',
    'blue': '블루',
    'sky blue': '스카이블루',
    'light blue': '라이트블루',
    'green': '그린',
    'olive': '올리브',
    'yellow': '옐로우',
    'orange': '오렌지',
    'pink': '핑크',
    'purple': '퍼플',
    'lavender': '라벤더',
    'mint': '민트',
    'silver': '실버',
    'gold': '골드',
    'multicolor': '멀티컬러',
  };

  static const Map<String, String> _productTypeAliases = <String, String>{
    'short sleeve t-shirt': '반팔 티셔츠',
    'short-sleeve t-shirt': '반팔 티셔츠',
    't-shirt': '티셔츠',
    'long sleeve t-shirt': '긴팔 티셔츠',
    'long-sleeve t-shirt': '긴팔 티셔츠',
    'sleeveless': '민소매 티셔츠',
    'shirt': '셔츠',
    'blouse': '블라우스',
    'sweatshirt': '맨투맨',
    'hoodie': '후드티',
    'zip-up hoodie': '후드 집업',
    'knit': '니트',
    'cardigan': '가디건',
    'jacket': '재킷',
    'jumper': '점퍼',
    'coat': '코트',
    'padding jacket': '패딩',
    'vest': '조끼',
    'jeans': '데님 팬츠',
    'slacks': '슬랙스',
    'shorts': '반바지',
    'skirt': '스커트',
    'dress': '원피스',
  };

  static String brand(String? source) {
    final value = _clean(source);
    if (value == null) return '브랜드 확인 필요';
    final unwrapped = value.replaceAll(RegExp(r'^\[|\]$'), '').trim();
    final lower = unwrapped.toLowerCase();
    if (lower == 'unknown' ||
        lower == 'unidentified' ||
        unwrapped == '확인 필요' ||
        unwrapped == '브랜드 확인 필요') {
      return '브랜드 확인 필요';
    }
    if (lower == 'no brand' || lower == 'unbranded' || unwrapped == '노브랜드') {
      return '노브랜드';
    }
    return brandAliases[lower] ?? unwrapped;
  }

  static ProductBrandResolution resolveBrand({
    required String? brand,
    required String? rawBrand,
    num? modelConfidence,
  }) {
    final normalizedBrand = _cleanBrandValue(brand);
    final normalizedRaw = _cleanBrandValue(rawBrand);
    final confidence = (modelConfidence?.toDouble() ?? 0)
        .clamp(0.0, 1.0)
        .toDouble();

    if (normalizedBrand != null &&
        normalizedRaw != null &&
        !_brandsAgree(normalizedBrand, normalizedRaw)) {
      return ProductBrandResolution(
        displayName: normalizedRaw,
        rawText: normalizedRaw,
        status: ProductBrandStatus.conflicting,
        evidence: ProductBrandEvidence.labelText,
        confidence: confidence.clamp(0.0, 0.59).toDouble(),
      );
    }

    if (_isExplicitUnbranded(normalizedRaw)) {
      return ProductBrandResolution(
        displayName: '노브랜드',
        rawText: normalizedRaw,
        status: ProductBrandStatus.unbranded,
        evidence: ProductBrandEvidence.explicitUnbranded,
        confidence: confidence.clamp(0.0, 0.95).toDouble(),
      );
    }

    if (normalizedRaw != null) {
      final canonical =
          _canonicalBrand(normalizedBrand) ?? _canonicalBrand(normalizedRaw);
      if (canonical != null) {
        return ProductBrandResolution(
          displayName: canonical,
          rawText: normalizedRaw,
          status: ProductBrandStatus.canonical,
          evidence: ProductBrandEvidence.labelText,
          confidence: confidence,
        );
      }
      return ProductBrandResolution(
        displayName: normalizedBrand ?? normalizedRaw,
        rawText: normalizedRaw,
        status: ProductBrandStatus.readableUnverified,
        evidence: ProductBrandEvidence.labelText,
        confidence: confidence
            .clamp(0.0, _isPlausibleBrandLabel(normalizedRaw) ? 0.89 : 0.59)
            .toDouble(),
      );
    }

    if (_isExplicitUnbranded(normalizedBrand)) {
      return ProductBrandResolution(
        displayName: '노브랜드',
        rawText: null,
        status: ProductBrandStatus.visualOnly,
        evidence: ProductBrandEvidence.visualInference,
        confidence: confidence.clamp(0.0, 0.69).toDouble(),
      );
    }

    if (normalizedBrand != null) {
      return ProductBrandResolution(
        displayName: _canonicalBrand(normalizedBrand) ?? normalizedBrand,
        rawText: null,
        status: ProductBrandStatus.visualOnly,
        evidence: ProductBrandEvidence.visualInference,
        confidence: confidence.clamp(0.0, 0.69).toDouble(),
      );
    }

    return const ProductBrandResolution(
      displayName: '브랜드 확인 필요',
      rawText: null,
      status: ProductBrandStatus.unknown,
      evidence: ProductBrandEvidence.none,
      confidence: 0,
    );
  }

  static String color(String? source) {
    final value = _clean(source);
    if (value == null) return '색상 확인 필요';
    if (value.toLowerCase() == 'unknown' ||
        value == '확인 필요' ||
        value == '색상 확인 필요') {
      return '색상 확인 필요';
    }
    final parts = value
        .split(RegExp(r'\s*(?:/|,|\+|&)\s*'))
        .where((part) => part.isNotEmpty)
        .toList(growable: false);
    final normalized = <String>[];
    for (final part in parts) {
      final alias = _colorAliases[part.toLowerCase()];
      if (alias != null) {
        normalized.add(alias);
        continue;
      }
      if (RegExp(r'[A-Za-z]').hasMatch(part)) return '색상 확인 필요';
      normalized.add(part);
    }
    return normalized.isEmpty ? '색상 확인 필요' : normalized.join('/');
  }

  static String productType(String? source, BunjangClothingCategory category) {
    final value = _clean(source);
    if (value == null) return category.item;
    if (value.toLowerCase() == 'unknown' || value == '확인 필요') {
      return category.item;
    }
    final alias = _productTypeAliases[value.toLowerCase()];
    if (alias != null) return alias;
    if (RegExp(r'[A-Za-z]').hasMatch(value)) return category.item;
    return value;
  }

  static String gender(
    ProductDetectedGender detected,
    BunjangClothingCategory category,
  ) {
    return switch (detected) {
      ProductDetectedGender.female => '여성',
      ProductDetectedGender.male => '남성',
      ProductDetectedGender.unisex => '공용',
      ProductDetectedGender.review => switch (category.gender) {
        '여성의류' => '여성',
        '남성의류' => '남성',
        _ => '확인 필요',
      },
    };
  }

  static String? _clean(String? source) {
    final value = source?.replaceAll(RegExp(r'\s+'), ' ').trim();
    return value == null || value.isEmpty ? null : value;
  }

  static String? _cleanBrandValue(String? source) {
    final value = _clean(source);
    if (value == null) return null;
    final unwrapped = value.replaceAll(RegExp(r'^\[|\]$'), '').trim();
    final lower = unwrapped.toLowerCase();
    if (lower == 'unknown' ||
        lower == 'unidentified' ||
        unwrapped == '확인 필요' ||
        unwrapped == '브랜드 확인 필요') {
      return null;
    }
    return unwrapped;
  }

  static String? _canonicalBrand(String? source) {
    if (source == null) return null;
    final alias = brandAliases[source.toLowerCase()];
    if (alias != null) return alias;
    for (final canonical in canonicalBrandDictionary.values) {
      if (canonical.toLowerCase() == source.toLowerCase()) return canonical;
    }
    return null;
  }

  static bool _isExplicitUnbranded(String? source) {
    if (source == null) return false;
    final lower = source.toLowerCase();
    return lower == 'no brand' || lower == 'unbranded' || source == '노브랜드';
  }

  static bool _brandsAgree(String brand, String rawBrand) {
    if (_isExplicitUnbranded(brand) || _isExplicitUnbranded(rawBrand)) {
      return _isExplicitUnbranded(brand) && _isExplicitUnbranded(rawBrand);
    }
    final normalizedBrand = brand.toLowerCase();
    final normalizedRaw = rawBrand.toLowerCase();
    if (normalizedBrand == normalizedRaw) return true;
    final canonicalBrand = _canonicalBrand(brand);
    final canonicalRaw = _canonicalBrand(rawBrand);
    return canonicalBrand != null &&
        canonicalRaw != null &&
        canonicalBrand == canonicalRaw;
  }

  static bool _isPlausibleBrandLabel(String source) {
    final runes = source.runes.length;
    if (runes < 2 ||
        runes > 30 ||
        !RegExp(r'\p{L}', unicode: true).hasMatch(source)) {
      return false;
    }
    if (RegExp(
      r'https?://|www\.|[\w.+-]+@[\w.-]+|'
      r'\d{2,4}[-\s]\d{3,4}[-\s]\d{4}',
      caseSensitive: false,
    ).hasMatch(source)) {
      return false;
    }
    return !RegExp(
      r'제조(?:자|국)?|수입원|판매원|주소|고객센터|세탁|품질표시|혼용률|'
      r'\bmade\s+in\b|\bmanufactured\b|\bimported\s+by\b|'
      r'\bdistributed\s+by\b',
      caseSensitive: false,
    ).hasMatch(source);
  }
}
