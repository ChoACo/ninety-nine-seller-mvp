enum SellerWorkMode {
  band,
  bunjang;

  String get storageValue => name;

  String get shortLabel => switch (this) {
    SellerWorkMode.band => '밴드',
    SellerWorkMode.bunjang => '번장',
  };

  String get displayLabel => '$shortLabel 모드';

  String get description => switch (this) {
    SellerWorkMode.band => '밴드 가격으로 사진 분류, 상품 분석과 엑셀 내보내기를 준비합니다.',
    SellerWorkMode.bunjang => '번장 상품 분석과 엑셀 등록을 준비합니다.',
  };

  static SellerWorkMode fromStorage(String? value) {
    return SellerWorkMode.values.firstWhere(
      (mode) => mode.storageValue == value,
      orElse: () => SellerWorkMode.band,
    );
  }
}
