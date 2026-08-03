import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ninety_nine_seller_mvp/catalog/bunjang_clothing_category.dart';
import 'package:ninety_nine_seller_mvp/models/photo_asset.dart';
import 'package:ninety_nine_seller_mvp/models/product_listing.dart';
import 'package:ninety_nine_seller_mvp/services/bunjang_excel_export_service.dart';

void main() {
  test('category catalog preserves confirmed IDs', () {
    final source = File(
      'reference_data/bunjang_confirmed_clothing_categories_202604.json',
    ).readAsStringSync();
    final categories = AssetBunjangCategoryRepository.parse(source);

    expect(categories, hasLength(61));
    expect(
      categories
          .firstWhere((category) => category.categoryId == '310300200')
          .displayPath,
      '여성의류 > 아우터 > 패딩',
    );
    expect(
      categories
          .firstWhere((category) => category.categoryId == '320210100')
          .displayPath,
      '남성의류 > 상의 > 반팔 티셔츠',
    );
    expect(
      categories
          .firstWhere((category) => category.categoryId == '400070999')
          .displayPath,
      '패션잡화 > 모자 > 기타 모자',
    );
    expect(
      categories
          .firstWhere((category) => category.categoryId == '430100999')
          .displayPath,
      '여성용 가방 > 가방 > 기타 여성용 가방',
    );
    expect(
      categories
          .firstWhere((category) => category.categoryId == '430200999')
          .displayPath,
      '남성용 가방 > 가방 > 기타 남성용 가방',
    );
  });

  test('export keeps template and writes product rows from row 6', () async {
    const service = BunjangExcelExportService(
      templateLoader: _FileTemplateLoader(
        'reference_data/bgzt_template_202604.xlsx',
      ),
      savePicker: _UnusedSavePicker(),
    );
    final bytes = await service.buildWorkbookBytes([
      _listing(
        id: 'female-top',
        order: 1,
        category: const BunjangClothingCategory(
          categoryId: '310260100',
          gender: '여성의류',
          category: '상의',
          item: '반팔 티셔츠',
          displayPath: '여성의류 > 상의 > 반팔 티셔츠',
        ),
        price: 3000,
        fileName: '20260714_161040.jpg',
        tags: '라코스테 #반팔, 폴로',
      ),
      _listing(
        id: 'male-top',
        order: 2,
        category: const BunjangClothingCategory(
          categoryId: '320210100',
          gender: '남성의류',
          category: '상의',
          item: '반팔 티셔츠',
          displayPath: '남성의류 > 상의 > 반팔 티셔츠',
        ),
        price: 5000,
        fileName: '20260714_161042.jpg',
      ),
      _listing(
        id: 'female-padding',
        order: 3,
        category: const BunjangClothingCategory(
          categoryId: '310300200',
          gender: '여성의류',
          category: '아우터',
          item: '패딩',
          displayPath: '여성의류 > 아우터 > 패딩',
        ),
        price: 5000,
        fileName: '20260714_161044.jpg',
      ),
    ]);

    final output = File(
      'outputs/019f9e3d-702f-7f63-95fb-7c729e26c4c5/'
      '밴드용_판매상품_검증.xlsx',
    );
    output.parent.createSync(recursive: true);
    output.writeAsBytesSync(bytes);

    expect(bytes.sublist(0, 2), [0x50, 0x4b]);
    final archive = ZipDecoder().decodeBytes(bytes);
    final worksheet = archive.findFile(BunjangExcelExportService.worksheetPath);
    expect(worksheet, isNotNull);
    final xml = utf8.decode(worksheet!.content);

    expect(xml, contains('r="A1"'));
    expect(xml, contains('r="A5"'));
    expect(xml, contains('r="A6"'));
    expect(xml, contains('상품 1'));
    expect(xml, contains('상품 2'));
    expect(xml, contains('상품 3'));
    expect(xml, contains('<v>310260100</v>'));
    expect(xml, contains('<v>320210100</v>'));
    expect(xml, contains('<v>3000</v>'));
    expect(xml, contains('<v>5000</v>'));
    expect(xml, contains('20260714_161040.jpg'));
    expect(xml, contains('20260714_161042.jpg'));
    expect(xml, contains('20260714_161044.jpg'));
    expect(xml, contains('불가능'));
    expect(xml, contains('#라코스테 #반팔 #폴로'));
  });

  test('export rejects products with missing category', () async {
    const service = BunjangExcelExportService(
      templateLoader: _FileTemplateLoader(
        'reference_data/bgzt_template_202604.xlsx',
      ),
      savePicker: _UnusedSavePicker(),
    );
    final item = _listing(
      id: 'invalid',
      order: 1,
      category: const BunjangClothingCategory(
        categoryId: '310260100',
        gender: '여성의류',
        category: '상의',
        item: '반팔 티셔츠',
        displayPath: '여성의류 > 상의 > 반팔 티셔츠',
      ),
      price: 3000,
      fileName: 'photo.jpg',
    );
    final invalid = ProductListing(
      id: item.id,
      sourceSignature: item.sourceSignature,
      displayOrder: item.displayOrder,
      photos: item.photos,
      productName: item.productName,
      categoryId: null,
      gender: null,
      category: null,
      item: null,
      categoryDisplayPath: null,
      size: item.size,
      condition: item.condition,
      description: item.description,
      priceKrw: item.priceKrw,
      tags: item.tags,
    );

    await expectLater(
      service.buildWorkbookBytes([invalid]),
      throwsA(isA<ProductExcelExportException>()),
    );
  });
}

ProductListing _listing({
  required String id,
  required int order,
  required BunjangClothingCategory category,
  required int price,
  required String fileName,
  String tags = '',
}) {
  final photo = PhotoAsset(
    path: 'C:\\photos\\$fileName',
    fileName: fileName,
    modifiedAt: DateTime.utc(2026, 7, 14),
  );
  return ProductListing(
    id: id,
    sourceSignature: photo.path,
    displayOrder: order,
    photos: [photo],
    productName: '상품 $order',
    categoryId: category.categoryId,
    gender: category.gender,
    category: category.category,
    item: category.item,
    categoryDisplayPath: category.displayPath,
    size: 'Free',
    condition: 3,
    description: '중고 의류 상품입니다. 사진으로 상태를 확인해 주세요.',
    priceKrw: price,
    tags: tags,
  );
}

class _FileTemplateLoader implements ProductWorkbookTemplateLoader {
  const _FileTemplateLoader(this.path);

  final String path;

  @override
  Future<Uint8List> load() => File(path).readAsBytes();
}

class _UnusedSavePicker implements ProductWorkbookSavePicker {
  const _UnusedSavePicker();

  @override
  Future<String?> save(Uint8List bytes, {required String suggestedName}) {
    throw UnsupportedError('not used');
  }
}
