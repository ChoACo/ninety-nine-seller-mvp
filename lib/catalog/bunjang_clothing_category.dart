import 'dart:convert';

import 'package:flutter/services.dart';

class BunjangClothingCategory {
  const BunjangClothingCategory({
    required this.categoryId,
    required this.gender,
    required this.category,
    required this.item,
    required this.displayPath,
  });

  final String categoryId;
  final String gender;
  final String category;
  final String item;
  final String displayPath;

  factory BunjangClothingCategory.fromJson(Map<String, Object?> json) {
    return BunjangClothingCategory(
      categoryId: json['categoryId']! as String,
      gender: json['gender']! as String,
      category: json['category']! as String,
      item: json['item']! as String,
      displayPath: json['displayPath']! as String,
    );
  }

  bool get usesBottomSize =>
      category == '바지' || category == '치마' || item.contains('스커트');

  bool get usesSportsSize =>
      category == '골프' || category == '등산' || categoryId.startsWith('700');
}

abstract interface class BunjangCategoryRepository {
  Future<List<BunjangClothingCategory>> load();
}

class AssetBunjangCategoryRepository implements BunjangCategoryRepository {
  const AssetBunjangCategoryRepository({
    this.assetPath =
        'reference_data/bunjang_confirmed_clothing_categories_202604.json',
  });

  final String assetPath;

  @override
  Future<List<BunjangClothingCategory>> load() async {
    return parse(await rootBundle.loadString(assetPath));
  }

  static List<BunjangClothingCategory> parse(String source) {
    final decoded = jsonDecode(source);
    if (decoded is! Map<String, Object?>) {
      throw const FormatException('카테고리 JSON 최상위 형식이 올바르지 않습니다.');
    }
    final categories = decoded['categories'];
    if (categories is! List<Object?>) {
      throw const FormatException('카테고리 목록을 찾을 수 없습니다.');
    }
    return List<BunjangClothingCategory>.unmodifiable(
      categories.map((entry) {
        if (entry is! Map<String, Object?>) {
          throw const FormatException('카테고리 항목 형식이 올바르지 않습니다.');
        }
        return BunjangClothingCategory.fromJson(entry);
      }),
    );
  }
}
