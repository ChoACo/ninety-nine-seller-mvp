/// Curated, human-readable metadata for Bunjang clothing category IDs.
///
/// This data is maintained separately from [BunjangCategoryCatalog], whose
/// contents are integrity-checked facts extracted from Bunjang's XLSX template.
/// Only IDs that have been explicitly confirmed are listed here; callers must
/// handle an absent value as unlabelled rather than inferring a category name.
class BunjangCategoryMetadata {
  const BunjangCategoryMetadata({
    required this.categoryId,
    required this.gender,
    required this.category,
    required this.item,
  });

  final String categoryId;
  final String gender;
  final String category;
  final String item;

  String get displayPath => '$gender > $category > $item';
}

/// Explicitly confirmed female and male clothing category names.
class BunjangCategoryMetadataCatalog {
  const BunjangCategoryMetadataCatalog._();

  /// Minimum confidence for accepting an enum-constrained category inference.
  ///
  /// A lower-confidence value stays visible for manual review but must not
  /// trigger a second expensive pass over the same photos.
  static const double minimumAutomaticConfidence = 0.75;

  static const Map<String, BunjangCategoryMetadata> byId =
      <String, BunjangCategoryMetadata>{
        // 여성의류 > 아우터
        '310300200': BunjangCategoryMetadata(
          categoryId: '310300200',
          gender: '여성의류',
          category: '아우터',
          item: '패딩',
        ),
        '310300100': BunjangCategoryMetadata(
          categoryId: '310300100',
          gender: '여성의류',
          category: '아우터',
          item: '점퍼',
        ),
        '310300300': BunjangCategoryMetadata(
          categoryId: '310300300',
          gender: '여성의류',
          category: '아우터',
          item: '코트',
        ),
        '310300400': BunjangCategoryMetadata(
          categoryId: '310300400',
          gender: '여성의류',
          category: '아우터',
          item: '자켓',
        ),
        '310300600': BunjangCategoryMetadata(
          categoryId: '310300600',
          gender: '여성의류',
          category: '아우터',
          item: '가디건',
        ),
        '310300500': BunjangCategoryMetadata(
          categoryId: '310300500',
          gender: '여성의류',
          category: '아우터',
          item: '조끼/베스트',
        ),
        // 여성의류 > 상의
        '310260800': BunjangCategoryMetadata(
          categoryId: '310260800',
          gender: '여성의류',
          category: '상의',
          item: '니트',
        ),
        '310260700': BunjangCategoryMetadata(
          categoryId: '310260700',
          gender: '여성의류',
          category: '상의',
          item: '후드티/후드집업',
        ),
        '310260600': BunjangCategoryMetadata(
          categoryId: '310260600',
          gender: '여성의류',
          category: '상의',
          item: '맨투맨',
        ),
        '310260500': BunjangCategoryMetadata(
          categoryId: '310260500',
          gender: '여성의류',
          category: '상의',
          item: '블라우스',
        ),
        '310260400': BunjangCategoryMetadata(
          categoryId: '310260400',
          gender: '여성의류',
          category: '상의',
          item: '셔츠',
        ),
        '310260100': BunjangCategoryMetadata(
          categoryId: '310260100',
          gender: '여성의류',
          category: '상의',
          item: '반팔 티셔츠',
        ),
        '310260200': BunjangCategoryMetadata(
          categoryId: '310260200',
          gender: '여성의류',
          category: '상의',
          item: '긴팔 티셔츠',
        ),
        '310260300': BunjangCategoryMetadata(
          categoryId: '310260300',
          gender: '여성의류',
          category: '상의',
          item: '민소매 티셔츠',
        ),
        // 여성의류 > 바지
        '310150080': BunjangCategoryMetadata(
          categoryId: '310150080',
          gender: '여성의류',
          category: '바지',
          item: '데님/청바지',
        ),
        '310150010': BunjangCategoryMetadata(
          categoryId: '310150010',
          gender: '여성의류',
          category: '바지',
          item: '슬랙스',
        ),
        '310150030': BunjangCategoryMetadata(
          categoryId: '310150030',
          gender: '여성의류',
          category: '바지',
          item: '면바지',
        ),
        '310150090': BunjangCategoryMetadata(
          categoryId: '310150090',
          gender: '여성의류',
          category: '바지',
          item: '반바지',
        ),
        '310150040': BunjangCategoryMetadata(
          categoryId: '310150040',
          gender: '여성의류',
          category: '바지',
          item: '트레이닝/조거팬츠',
        ),
        '310150070': BunjangCategoryMetadata(
          categoryId: '310150070',
          gender: '여성의류',
          category: '바지',
          item: '레깅스',
        ),
        '310150999': BunjangCategoryMetadata(
          categoryId: '310150999',
          gender: '여성의류',
          category: '바지',
          item: '기타 바지',
        ),
        // 여성의류 > 치마·원피스·점프수트·셋업
        '310130030': BunjangCategoryMetadata(
          categoryId: '310130030',
          gender: '여성의류',
          category: '치마',
          item: '롱스커트',
        ),
        '310130080': BunjangCategoryMetadata(
          categoryId: '310130080',
          gender: '여성의류',
          category: '치마',
          item: '미디스커트',
        ),
        '310130040': BunjangCategoryMetadata(
          categoryId: '310130040',
          gender: '여성의류',
          category: '치마',
          item: '미니스커트',
        ),
        '310120030': BunjangCategoryMetadata(
          categoryId: '310120030',
          gender: '여성의류',
          category: '원피스',
          item: '롱원피스',
        ),
        '310120110': BunjangCategoryMetadata(
          categoryId: '310120110',
          gender: '여성의류',
          category: '원피스',
          item: '미디원피스',
        ),
        '310120020': BunjangCategoryMetadata(
          categoryId: '310120020',
          gender: '여성의류',
          category: '원피스',
          item: '미니원피스',
        ),
        '310250': BunjangCategoryMetadata(
          categoryId: '310250',
          gender: '여성의류',
          category: '점프수트',
          item: '점프수트',
        ),
        '310400100': BunjangCategoryMetadata(
          categoryId: '310400100',
          gender: '여성의류',
          category: '셋업/세트',
          item: '정장 셋업',
        ),
        '310400200': BunjangCategoryMetadata(
          categoryId: '310400200',
          gender: '여성의류',
          category: '셋업/세트',
          item: '트레이닝/스웨터 셋업',
        ),
        '310400999': BunjangCategoryMetadata(
          categoryId: '310400999',
          gender: '여성의류',
          category: '셋업/세트',
          item: '기타 셋업/세트',
        ),
        // 남성의류 > 아우터
        '320300300': BunjangCategoryMetadata(
          categoryId: '320300300',
          gender: '남성의류',
          category: '아우터',
          item: '패딩',
        ),
        '320300200': BunjangCategoryMetadata(
          categoryId: '320300200',
          gender: '남성의류',
          category: '아우터',
          item: '점퍼',
        ),
        '320300100': BunjangCategoryMetadata(
          categoryId: '320300100',
          gender: '남성의류',
          category: '아우터',
          item: '코트',
        ),
        '320300400': BunjangCategoryMetadata(
          categoryId: '320300400',
          gender: '남성의류',
          category: '아우터',
          item: '자켓',
        ),
        '320300600': BunjangCategoryMetadata(
          categoryId: '320300600',
          gender: '남성의류',
          category: '아우터',
          item: '가디건',
        ),
        '320300500': BunjangCategoryMetadata(
          categoryId: '320300500',
          gender: '남성의류',
          category: '아우터',
          item: '조끼/베스트',
        ),
        // 남성의류 > 상의
        '320210600': BunjangCategoryMetadata(
          categoryId: '320210600',
          gender: '남성의류',
          category: '상의',
          item: '후드티/후드집업',
        ),
        '320210500': BunjangCategoryMetadata(
          categoryId: '320210500',
          gender: '남성의류',
          category: '상의',
          item: '맨투맨',
        ),
        '320210700': BunjangCategoryMetadata(
          categoryId: '320210700',
          gender: '남성의류',
          category: '상의',
          item: '니트/스웨터',
        ),
        '320210400': BunjangCategoryMetadata(
          categoryId: '320210400',
          gender: '남성의류',
          category: '상의',
          item: '셔츠',
        ),
        '320210100': BunjangCategoryMetadata(
          categoryId: '320210100',
          gender: '남성의류',
          category: '상의',
          item: '반팔 티셔츠',
        ),
        '320210200': BunjangCategoryMetadata(
          categoryId: '320210200',
          gender: '남성의류',
          category: '상의',
          item: '긴팔 티셔츠',
        ),
        '320210300': BunjangCategoryMetadata(
          categoryId: '320210300',
          gender: '남성의류',
          category: '상의',
          item: '민소매 티셔츠',
        ),
        // 남성의류 > 바지·점프수트·셋업
        '320120600': BunjangCategoryMetadata(
          categoryId: '320120600',
          gender: '남성의류',
          category: '바지',
          item: '데님/청바지',
        ),
        '320120100': BunjangCategoryMetadata(
          categoryId: '320120100',
          gender: '남성의류',
          category: '바지',
          item: '면바지',
        ),
        '320120200': BunjangCategoryMetadata(
          categoryId: '320120200',
          gender: '남성의류',
          category: '바지',
          item: '슬랙스',
        ),
        '320120300': BunjangCategoryMetadata(
          categoryId: '320120300',
          gender: '남성의류',
          category: '바지',
          item: '트레이닝/조거팬츠',
        ),
        '320120700': BunjangCategoryMetadata(
          categoryId: '320120700',
          gender: '남성의류',
          category: '바지',
          item: '반바지',
        ),
        '320120999': BunjangCategoryMetadata(
          categoryId: '320120999',
          gender: '남성의류',
          category: '바지',
          item: '기타 바지',
        ),
        '320400': BunjangCategoryMetadata(
          categoryId: '320400',
          gender: '남성의류',
          category: '점프수트',
          item: '점프수트',
        ),
        '320500100': BunjangCategoryMetadata(
          categoryId: '320500100',
          gender: '남성의류',
          category: '셋업/세트',
          item: '정장 셋업',
        ),
        '320500200': BunjangCategoryMetadata(
          categoryId: '320500200',
          gender: '남성의류',
          category: '셋업/세트',
          item: '트레이닝/스웨터 셋업',
        ),
        '320500999': BunjangCategoryMetadata(
          categoryId: '320500999',
          gender: '남성의류',
          category: '셋업/세트',
          item: '기타 셋업/세트',
        ),
      };

  static BunjangCategoryMetadata? byCategoryId(String categoryId) =>
      byId[categoryId.trim()];

  /// Keeps a model-selected gender while correcting an item-family mismatch
  /// with the already recognized product type.
  ///
  /// The returned ID always comes from [byId]. Unknown source IDs and product
  /// descriptions that do not contain a stable clothing keyword are not
  /// guessed.
  static String? reconcileWithRecognizedItem({
    required String categoryId,
    String? itemType,
    String? categoryLabel,
  }) {
    final metadata = byCategoryId(categoryId);
    if (metadata == null) return null;
    final recognizedItem = itemType?.trim().isNotEmpty == true
        ? itemType!
        : categoryLabel ?? '';
    final text = recognizedItem
        .toLowerCase()
        .replaceAll(RegExp(r'[_/]+'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    if (text.isEmpty) return metadata.categoryId;

    String gendered(String family, String femaleId, String maleId) {
      if (metadata.category == family) return metadata.categoryId;
      return metadata.gender == '여성의류' ? femaleId : maleId;
    }

    String femaleOnly(String family, String femaleId) =>
        metadata.category == family ? metadata.categoryId : femaleId;

    bool hasAny(Iterable<String> values) =>
        values.any((value) => text.contains(value));

    if (hasAny(const ['패딩', 'puffer', 'down jacket', 'down coat'])) {
      return gendered('아우터', '310300200', '320300300');
    }
    if (hasAny(const ['점퍼', '블루종', '바람막이', 'windbreaker', 'bomber'])) {
      return gendered('아우터', '310300100', '320300200');
    }
    if (hasAny(const ['코트', 'overcoat', 'trench coat'])) {
      return gendered('아우터', '310300300', '320300100');
    }
    if (hasAny(const ['가디건', 'cardigan'])) {
      return gendered('아우터', '310300600', '320300600');
    }
    if (hasAny(const ['조끼', '베스트', ' vest'])) {
      return gendered('아우터', '310300500', '320300500');
    }
    if (hasAny(const ['자켓', '재킷', ' jacket'])) {
      return gendered('아우터', '310300400', '320300400');
    }
    if (hasAny(const ['후드티', '후드집업', 'hoodie', 'hooded'])) {
      return gendered('상의', '310260700', '320210600');
    }
    if (hasAny(const ['맨투맨', 'sweatshirt'])) {
      return gendered('상의', '310260600', '320210500');
    }
    if (hasAny(const ['니트', '스웨터', 'knit', 'sweater'])) {
      return gendered('상의', '310260800', '320210700');
    }
    if (hasAny(const ['블라우스', 'blouse'])) {
      return gendered('상의', '310260500', '320210400');
    }
    if (hasAny(const ['민소매', 'sleeveless', 'tank top'])) {
      return gendered('상의', '310260300', '320210300');
    }
    if (hasAny(const ['긴팔 티', 'long-sleeve t', 'long sleeve t'])) {
      return gendered('상의', '310260200', '320210200');
    }
    if (hasAny(const ['폴로', 'polo', '반팔 티', 't-shirt', 't shirt', ' tee'])) {
      return gendered('상의', '310260100', '320210100');
    }
    if (hasAny(const ['셔츠', '남방', 'shirt'])) {
      return gendered('상의', '310260400', '320210400');
    }
    if (hasAny(const ['청바지', '데님', 'jeans', 'denim'])) {
      return gendered('바지', '310150080', '320120600');
    }
    if (hasAny(const ['반바지', '쇼츠', 'shorts'])) {
      return gendered('바지', '310150090', '320120700');
    }
    if (hasAny(const ['조거', '트레이닝 바지', '트레이닝 팬츠', 'jogger'])) {
      return gendered('바지', '310150040', '320120300');
    }
    if (hasAny(const ['레깅스', 'leggings'])) {
      return gendered('바지', '310150070', '320120999');
    }
    if (hasAny(const ['슬랙스', 'slacks', 'trousers'])) {
      return gendered('바지', '310150010', '320120200');
    }
    if (hasAny(const ['면바지', '치노', 'chino'])) {
      return gendered('바지', '310150030', '320120100');
    }
    if (hasAny(const ['롱스커트', 'long skirt'])) {
      return femaleOnly('치마', '310130030');
    }
    if (hasAny(const ['미디스커트', 'midi skirt'])) {
      return femaleOnly('치마', '310130080');
    }
    if (hasAny(const ['미니스커트', 'mini skirt'])) {
      return femaleOnly('치마', '310130040');
    }
    if (hasAny(const ['스커트', '치마', 'skirt'])) {
      return femaleOnly('치마', '310130080');
    }
    if (hasAny(const ['롱원피스', 'long dress', 'maxi dress'])) {
      return femaleOnly('원피스', '310120030');
    }
    if (hasAny(const ['미디원피스', 'midi dress'])) {
      return femaleOnly('원피스', '310120110');
    }
    if (hasAny(const ['미니원피스', 'mini dress'])) {
      return femaleOnly('원피스', '310120020');
    }
    if (hasAny(const ['원피스', ' dress'])) {
      return femaleOnly('원피스', '310120110');
    }
    if (hasAny(const ['점프수트', 'jumpsuit'])) {
      return gendered('점프수트', '310250', '320400');
    }
    if (hasAny(const ['정장 셋업', '수트 셋업', 'suit set'])) {
      return gendered('셋업/세트', '310400100', '320500100');
    }
    if (hasAny(const ['셋업', '세트', 'set-up', 'tracksuit'])) {
      return gendered('셋업/세트', '310400200', '320500200');
    }
    return metadata.categoryId;
  }
}
