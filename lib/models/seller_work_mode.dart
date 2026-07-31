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
    SellerWorkMode.band => '밴드 작업용 사진을 분류합니다.',
    SellerWorkMode.bunjang => '번장 상품 분석과 엑셀 등록을 준비합니다.',
  };

  static SellerWorkMode fromStorage(String? value) {
    return SellerWorkMode.values.firstWhere(
      (mode) => mode.storageValue == value,
      orElse: () => SellerWorkMode.band,
    );
  }
}
