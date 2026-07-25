import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ninety_nine_seller_mvp/catalog/bunjang_category_catalog.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const templateSha256 = BunjangCategoryCatalogLoader.defaultTemplateSha256;
  late BunjangCategoryCatalog catalog;

  setUpAll(() async {
    catalog = await const BunjangCategoryCatalogLoader()
        .loadVersionedCatalogFromAsset();
  });

  test('extracts a pinned catalog only from the real template', () {
    expect(catalog.schemaVersion, 1);
    expect(catalog.catalogVersion, 'bgzt-template-202604/v1');
    expect(catalog.sourceTemplateAsset, 'assets/bgzt_template_202604.xlsx');
    expect(catalog.templateSha256, templateSha256);
    expect(
      catalog.catalogSha256,
      BunjangCategoryCatalogLoader.defaultCatalogSha256,
    );

    // D, E, and F contain 80 category/option bindings. Two IDs occur in two
    // different columns, so the unique category count is 78.
    expect(catalog.categories, hasLength(78));
    expect(
      catalog.categories.fold<int>(
        0,
        (total, category) => total + category.optionBindings.length,
      ),
      80,
    );
  });

  test(
    'generated catalog is identical to a fresh template extraction',
    () async {
      final extracted = await const BunjangCategoryCatalogLoader()
          .loadFromAsset(expectedTemplateSha256: templateSha256);
      expect(catalog.diff(extracted).isEmpty, isTrue);
      expect(extracted.diff(catalog).isEmpty, isTrue);
      expect(extracted.catalogSha256, catalog.catalogSha256);
    },
  );

  test('committed template diff is empty for the pinned release', () async {
    final source = await rootBundle.loadString(
      'assets/bgzt_catalog_202604.diff.json',
    );
    final diff = jsonDecode(source) as Map<String, dynamic>;
    expect(diff['catalog_sha256'], catalog.catalogSha256);
    expect(diff['added_category_ids'], isEmpty);
    expect(diff['removed_category_ids'], isEmpty);
    expect(diff['changed_category_ids'], isEmpty);
  });

  test('keeps exact template headers instead of inventing leaf labels', () {
    final outer = catalog.categoryById('320300300');
    expect(outer, isNotNull);
    expect(outer!.templateLabels, ['여성의류/남성의류 사이즈']);
    expect(outer.optionBindings.single.columnIndex, 3);
    expect(outer.optionBindings.single.columnName, 'D');
    expect(
      outer.optionBindings.single.allowedSizes,
      containsAll(['Free', 'M']),
    );

    final bottom = catalog.categoryById('310150010');
    expect(bottom!.templateLabels, ['여성의류/남성의류 사이즈 (하의)']);
    expect(bottom.optionBindings.single.columnName, 'E');
    expect(
      bottom.optionBindings.single.allowedSizes,
      containsAll(['22', '44']),
    );

    final sports = catalog.categoryById('700600400');
    expect(sports!.templateLabels, ['스포츠의류/등산복 사이즈']);
    expect(sports.optionBindings.single.columnName, 'F');
    expect(sports.optionBindings.single.allowedSizes, contains('3XL'));
  });

  test('preserves a template multi-column conflict for manual review', () {
    final category = catalog.categoryById('310200100');
    expect(category, isNotNull);
    expect(category!.requiresOptionBindingReview, isTrue);
    expect(category.optionBindings.map((binding) => binding.columnName), [
      'D',
      'F',
    ]);
    expect(category.optionBindingsForSize('M'), hasLength(2));
    expect(category.optionBindingsForSize('100').single.columnName, 'D');
  });

  test('resolves exact IDs but leaves broad labels as candidates', () {
    final exact = catalog.resolve(' 320300300 ');
    expect(exact.status, BunjangCategoryResolutionStatus.resolved);
    expect(exact.requiresManualReview, isFalse);
    expect(exact.selected!.categoryId, '320300300');

    final ambiguous = catalog.resolve('여성의류/남성의류 사이즈 (하의)');
    expect(ambiguous.status, BunjangCategoryResolutionStatus.ambiguous);
    expect(ambiguous.requiresManualReview, isTrue);
    expect(ambiguous.selected, isNull);
    expect(ambiguous.candidates, hasLength(16));
    expect(
      ambiguous.candidates.map((candidate) => candidate.categoryId),
      containsAll(['310150010', '320120100']),
    );
  });

  test('unknown and colloquial labels never fall back to a made-up ID', () {
    for (final value in ['', '아우터', '재킷', '기타 바지', '999999999']) {
      final result = catalog.resolve(value);
      expect(
        result.status,
        BunjangCategoryResolutionStatus.unknown,
        reason: 'Unexpected fallback for "$value".',
      );
      expect(result.candidates, isEmpty);
      expect(result.requiresManualReview, isTrue);
    }
  });

  test('validates only sizes present in the exact template bindings', () {
    expect(catalog.validatesCategoryAndSize('320300300', 'M'), isTrue);
    expect(catalog.validatesCategoryAndSize('310150010', '31'), isTrue);
    expect(catalog.validatesCategoryAndSize('700600400', '100'), isFalse);
    expect(catalog.validatesCategoryAndSize('999999999', 'M'), isFalse);
  });

  test('round-trips versioned JSON and verifies both hashes', () {
    final encoded = catalog.encodeJson();
    final decoded = const BunjangCategoryCatalogLoader().decodeJson(
      encoded,
      expectedCatalogVersion: catalog.catalogVersion,
      expectedTemplateSha256: templateSha256,
      expectedCatalogSha256: catalog.catalogSha256,
    );

    expect(decoded.catalogSha256, catalog.catalogSha256);
    expect(decoded.templateSha256, catalog.templateSha256);
    expect(decoded.diff(catalog).isEmpty, isTrue);
  });

  test('rejects a catalog whose canonical content was tampered with', () {
    final tampered = catalog.encodeJson().replaceFirst(
      '"category_id":"310250"',
      '"category_id":"310251"',
    );
    expect(tampered, isNot(catalog.encodeJson()));

    expect(
      () => const BunjangCategoryCatalogLoader().decodeJson(tampered),
      throwsA(
        isA<BunjangCategoryCatalogException>().having(
          (error) => error.code,
          'code',
          'catalog_hash_mismatch',
        ),
      ),
    );
  });

  test(
    'rejects an unexpected template hash before category extraction',
    () async {
      final data = await rootBundle.load(
        BunjangCategoryCatalogLoader.defaultTemplateAsset,
      );
      final bytes = data.buffer.asUint8List(
        data.offsetInBytes,
        data.lengthInBytes,
      );

      expect(
        () => const BunjangCategoryCatalogLoader().extractFromTemplateBytes(
          bytes,
          expectedTemplateSha256: '0' * 64,
        ),
        throwsA(
          isA<BunjangCategoryCatalogException>().having(
            (error) => error.code,
            'code',
            'template_hash_mismatch',
          ),
        ),
      );
    },
  );
}
