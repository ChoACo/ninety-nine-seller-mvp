import 'dart:io';

import 'package:excel/excel.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ninety_nine_seller_mvp/config/shop_mode.dart';
import 'package:ninety_nine_seller_mvp/models/product_draft.dart';
import 'package:ninety_nine_seller_mvp/services/analysis_excel_exporter.dart';

void main() {
  test('정상 상품과 자동 보류 상품을 별도 시트에 기록한다', () async {
    final root = await Directory.systemTemp.createTemp('analysis_excel_');
    try {
      final ready = _product('ready', reviewRequired: false)
        ..pricingSource = PricingSource.bunjangAnchor
        ..price = 15000
        ..marketLow = 10000
        ..marketTypical = 15000
        ..marketHigh = 20000;
      final deferred = _product('deferred', reviewRequired: true)
        ..reviewReason = 'AUTO_DEFERRED: 카테고리 근거 부족';
      final file = await const AnalysisExcelExporter().export(
        products: <ProductDraft>[ready, deferred],
        outputDirectory: root,
        photoRolesByProductId: <String, Map<String, String>>{
          'ready': <String, String>{
            ready.imagePaths.single: 'front,brandLabel',
          },
        },
        marketUrlsByProductId: const <String, List<String>>{
          'ready': <String>['https://bunjang.co.kr/products/1'],
        },
      );

      final excel = Excel.decodeBytes(await file.readAsBytes());
      expect(excel.tables.keys, containsAll(<String>['정상 상품', '보류 상품']));
      expect(excel['정상 상품'].maxRows, 2);
      expect(excel['보류 상품'].maxRows, 2);
      expect(
        excel['정상 상품'].rows[1][0]?.value.toString(),
        contains('AUTO_RESOLVED'),
      );
      expect(
        excel['정상 상품'].rows[1][4]?.value.toString(),
        contains('front,brandLabel'),
      );
      expect(
        excel['보류 상품'].rows[1][1]?.value.toString(),
        contains('카테고리 근거 부족'),
      );
    } finally {
      await root.delete(recursive: true);
    }
  });
}

ProductDraft _product(String id, {required bool reviewRequired}) =>
    ProductDraft(
      id: id,
      imagePaths: <String>['C:\\photos\\$id.jpg'],
      brand: 'Nike',
      itemName: '셔츠',
      categoryLarge: '남성의류 > 상의 > 셔츠',
      categorySmall: '320210400',
      target: '남성',
      color: '검정',
      labelSize: 'M',
      recommendedSize: 'M',
      material: '면',
      conditionScore: 8,
      defects: '없음',
      innerTagInfo: '',
      modelNo: 'ABC-1',
      madeIn: '',
      estimatedYear: '',
      price: 0,
      title: 'Nike 셔츠',
      description: '테스트',
      tags: const <String>['Nike', '셔츠'],
      reviewRequired: reviewRequired,
      shopMode: ShopMode.bunjang,
    );
