import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('reference data retains exactly 54 confirmed full category paths', () {
    final reference =
        jsonDecode(
              File(
                'reference_data/bunjang_confirmed_clothing_categories_202604.json',
              ).readAsStringSync(),
            )
            as Map<String, Object?>;
    final categories = (reference['categories']! as List<Object?>)
        .cast<Map<String, Object?>>();
    expect(reference['confirmedCount'], 54);
    expect(categories, hasLength(54));
    expect(
      categories.map((entry) => entry['categoryId']).toSet(),
      hasLength(54),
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
