import 'package:flutter_test/flutter_test.dart';
import 'package:ninety_nine_seller_mvp/catalog/bunjang_category_catalog.dart';
import 'package:ninety_nine_seller_mvp/catalog/bunjang_category_metadata.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('stores every explicitly confirmed clothing category name', () {
    expect(BunjangCategoryMetadataCatalog.byId, hasLength(54));
    expect(
      BunjangCategoryMetadataCatalog.byCategoryId('310300200')?.displayPath,
      '여성의류 > 아우터 > 패딩',
    );
    expect(
      BunjangCategoryMetadataCatalog.byCategoryId('320120200')?.displayPath,
      '남성의류 > 바지 > 슬랙스',
    );
  });

  test('never makes up metadata for unconfirmed template IDs', () {
    expect(BunjangCategoryMetadataCatalog.byCategoryId('700600400'), isNull);
    expect(BunjangCategoryMetadataCatalog.byCategoryId('999999999'), isNull);
  });

  test(
    'recognized item family corrects a mismatched model category in the same gender',
    () {
      expect(
        BunjangCategoryMetadataCatalog.reconcileWithRecognizedItem(
          categoryId: '310120030',
          itemType: 'short-sleeve polo shirt',
        ),
        '310260100',
      );
      expect(
        BunjangCategoryMetadataCatalog.reconcileWithRecognizedItem(
          categoryId: '320300100',
          itemType: '후드집업',
        ),
        '320210600',
      );
      expect(
        BunjangCategoryMetadataCatalog.reconcileWithRecognizedItem(
          categoryId: '320300100',
          itemType: '분류할 수 없는 의류',
        ),
        '320300100',
      );
      expect(
        BunjangCategoryMetadataCatalog.reconcileWithRecognizedItem(
          categoryId: '999999999',
          itemType: '폴로 셔츠',
        ),
        isNull,
      );
    },
  );

  test(
    'every stored metadata ID is a category in the template catalog',
    () async {
      final catalog = await const BunjangCategoryCatalogLoader()
          .loadVersionedCatalogFromAsset();
      for (final categoryId in BunjangCategoryMetadataCatalog.byId.keys) {
        expect(catalog.categoryById(categoryId), isNotNull, reason: categoryId);
      }
    },
  );
}
