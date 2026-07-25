/// Conservative brand normalizer used only after a brand was visibly observed.
///
/// Unknown input remains null. The alias table never turns missing evidence
/// into "unbranded" and intentionally stays small enough for a personal app.
final class BrandNormalizer {
  const BrandNormalizer();

  static const Map<String, String> _aliases = <String, String>{
    '나이키': 'Nike',
    'nike': 'Nike',
    '아디다스': 'Adidas',
    'adidas': 'Adidas',
    '뉴발란스': 'New Balance',
    'newbalance': 'New Balance',
    'new balance': 'New Balance',
    '노스페이스': 'The North Face',
    'thenorthface': 'The North Face',
    'the north face': 'The North Face',
    '파타고니아': 'Patagonia',
    'patagonia': 'Patagonia',
    '폴로랄프로렌': 'Polo Ralph Lauren',
    'polo ralph lauren': 'Polo Ralph Lauren',
    '유니클로': 'Uniqlo',
    'uniqlo': 'Uniqlo',
    '자라': 'Zara',
    'zara': 'Zara',
  };

  String? normalize(String? observed) {
    final value = observed?.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (value == null || value.isEmpty) return null;
    final key = value
        .toLowerCase()
        .replaceAll(RegExp(r'[®™©]'), '')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    return _aliases[key] ?? value;
  }
}
