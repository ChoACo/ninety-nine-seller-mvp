import 'package:intl/intl.dart';

class ListingTextService {
  static String title({
    required String size,
    required String brand,
    required String itemName,
    required String color,
  }) {
    final cleanBrand = brand == '브랜드 확인 필요' ? '' : brand;
    var cleanItemName = itemName;
    for (final blocked in const ['중고', '구제', '헌옷', '떨이', '싸구려', '하자', '오염']) {
      cleanItemName = cleanItemName.replaceAll(blocked, '');
    }
    final raw = '[$size] $cleanBrand $cleanItemName $color'
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    return raw.length <= 40 ? raw : raw.substring(0, 40);
  }

  static String comment({
    required String suggested,
    required String brand,
    required String itemName,
    required String color,
    required String categorySmall,
    required int conditionScore,
  }) {
    final cleaned = _cleanSalesCopy(suggested);
    if (cleaned.isNotEmpty) return cleaned;

    final category = switch (categorySmall) {
      '아우터' => '아우터',
      '하의' => '하의',
      '스포츠/등산복' => '스포츠·아웃도어',
      _ => '상의',
    };
    final colorText = _isKnown(color) ? '$color 컬러감이 돋보이는 ' : '';
    final conditionText = switch (conditionScore) {
      >= 8 => '전반적으로 깔끔하게 관리된',
      >= 7 => '자연스러운 사용감이 있는',
      _ => '사용감이 확인되는',
    };
    final brandText = _isKnown(brand) ? '$brand ' : '';
    return '$colorText$brandText$itemName $category 아이템입니다. '
        '$conditionText 제품으로 사진의 디테일을 함께 확인해 주세요.';
  }

  static String detailTip({
    required String suggested,
    required String labelSize,
    required String material,
  }) {
    final cleaned = _cleanSalesCopy(
      suggested,
      reject: RegExp(r'품번|작업|분석|AI|확인해\s*주세요'),
    );
    if (cleaned.isNotEmpty) return cleaned;

    final sizeText = _isKnown(labelSize) ? '표기 사이즈는 $labelSize' : '';
    final materialText = _isKnown(material)
        ? '${_shorten(material, 52)} 소재 표기'
        : '';
    if (sizeText.isNotEmpty && materialText.isNotEmpty) {
      return '$sizeText이며 $materialText를 사진과 함께 확인해 주세요.';
    }
    if (sizeText.isNotEmpty) {
      return '$sizeText입니다. 실제 착용감은 실측과 사진을 함께 확인해 주세요.';
    }
    if (materialText.isNotEmpty) {
      return '$materialText를 사진과 함께 확인해 주세요.';
    }
    return '실제 착용감과 색감은 사진을 함께 확인해 주세요.';
  }

  static String description({
    required String name,
    required String size,
    required int price,
    String? priceFailure,
    required String material,
    required String condition,
    required String comment,
    required String detailTip,
  }) {
    final failure = priceFailure?.trim() ?? '';
    final priceText = failure.isNotEmpty
        ? failure
        : '${NumberFormat.decimalPattern('ko_KR').format(price)}원';
    return '''
#Ninety_nine

•name
$name

•size
$size

•price
$priceText

•comment
$comment

•detail tip
$detailTip

•원단
$material

•상태
$condition

•안내문
중고 의류 특성상 미세한 사용감이 있을 수 있습니다.
실측, 색감, 상태는 사진과 설명을 함께 확인해 주세요.
'''
        .trim();
  }

  static String _cleanSalesCopy(String value, {RegExp? reject}) {
    final normalized = value
        .replaceAll(RegExp(r'[#•]+'), '')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    if (normalized.length < 8 ||
        normalized.contains('확인 필요') ||
        normalized.contains('작업 과정') ||
        (reject?.hasMatch(normalized) ?? false)) {
      return '';
    }
    return _shorten(normalized, 220);
  }

  static bool _isKnown(String value) {
    final normalized = value.trim().toLowerCase();
    return normalized.isNotEmpty &&
        !normalized.contains('확인 필요') &&
        !normalized.contains('미표기') &&
        normalized != '없음';
  }

  static String _shorten(String value, int maxLength) {
    final trimmed = value.trim();
    return trimmed.length <= maxLength
        ? trimmed
        : '${trimmed.substring(0, maxLength).trim()}...';
  }

  static String withPrice(
    String description,
    int price, {
    String? priceFailure,
  }) {
    final failure = priceFailure?.trim() ?? '';
    final priceText = failure.isNotEmpty
        ? failure
        : '${NumberFormat.decimalPattern('ko_KR').format(price)}원';
    final section = RegExp(r'(•price\s*\n)(.*?)(?=\n\s*•|$)', dotAll: true);
    if (!section.hasMatch(description)) return description;
    return description.replaceFirstMapped(
      section,
      (match) => '${match.group(1)}$priceText',
    );
  }

  static List<String> tags({
    required String brand,
    required String itemName,
    required String size,
  }) {
    final normalizedBrand = brand == '브랜드 확인 필요' ? '데일리룩' : brand;
    return [normalizedBrand, itemName, '$size사이즈', '캐주얼', '데일리'];
  }
}
