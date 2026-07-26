import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('reference data retains exactly 58 confirmed full category paths', () {
    final reference =
        jsonDecode(
              File(
                'reference_data/bunjang_confirmed_clothing_categories_202604.json',
              ).readAsStringSync(),
            )
            as Map<String, Object?>;
    final categories = (reference['categories']! as List<Object?>)
        .cast<Map<String, Object?>>();
    expect(reference['confirmedCount'], 58);
    expect(categories, hasLength(58));
    expect(
      categories.map((entry) => entry['categoryId']).toSet(),
      hasLength(58),
    );
    expect(
      categories.singleWhere(
        (entry) => entry['categoryId'] == '700600500',
      )['displayPath'],
      '남성의류 > 골프 > 골프 남성 의류',
    );
    expect(
      categories.singleWhere(
        (entry) => entry['categoryId'] == '700700200',
      )['displayPath'],
      '여성의류 > 등산 > 여성 등산복',
    );
    for (final entry in categories) {
      expect(entry.keys, {
        'categoryId',
        'gender',
        'category',
        'item',
        'displayPath',
      });
      expect(
        entry['displayPath'],
        '${entry['gender']} > ${entry['category']} > ${entry['item']}',
      );
    }
  });

  test('all confirmed IDs exist in the pinned source catalog', () {
    final reference =
        jsonDecode(
              File(
                'reference_data/bunjang_confirmed_clothing_categories_202604.json',
              ).readAsStringSync(),
            )
            as Map<String, Object?>;
    final catalog =
        jsonDecode(
              File(
                'reference_data/bgzt_catalog_202604.json',
              ).readAsStringSync(),
            )
            as Map<String, Object?>;
    final confirmedIds = (reference['categories']! as List<Object?>)
        .cast<Map<String, Object?>>()
        .map((entry) => entry['categoryId'])
        .toSet();
    final catalogIds = (catalog['categories']! as List<Object?>)
        .cast<Map<String, Object?>>()
        .map((entry) => entry['category_id'])
        .toSet();
    expect(catalogIds, containsAll(confirmedIds));
  });

  test('reference data is not registered as a Flutter runtime asset', () {
    final pubspec = File('pubspec.yaml').readAsStringSync();
    expect(pubspec, isNot(contains('reference_data/')));
    expect(pubspec, isNot(contains('bgzt_catalog_202604')));
    expect(pubspec, isNot(contains('bgzt_template_202604')));
  });
}
