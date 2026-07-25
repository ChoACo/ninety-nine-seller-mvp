String generateBunjangBodyText({
  required String name,
  required String size,
  required String color,
  required int price,
  String caution = '빈티지 제품 특성상 미세한 사용감이나 오염이 있을 수 있습니다.',
}) {
  final priceText = price >= 3000
      ? '${price.toString().replaceAllMapped(RegExp(r'(\d)(?=(\d{3})+(?!\d))'), (match) => '${match[1]},')}원'
      : '보류';
  return '''상품명 : $name
사이즈 : $size
색상 : $color
가격 : $priceText

주의사항 : $caution''';
}
