part of '../../product_repository.dart';

mixin _PriceCacheStore on _ProductDatabase {
  Future<int?> findCachedPrice({
    required String? brand,
    required String? category,
    required String? size,
    required String? season,
    required String? color,
    required String? design,
    required String? fit,
    required String? condition,
  }) async {
    final cleanBrand = _cleanPriceCacheValue(brand);
    final cleanCategory = _cleanPriceCacheValue(category);
    if (cleanBrand == null || cleanCategory == null) return null;

    final database = await db;
    final rows = await database.query(
      'price_cache',
      columns: [
        'size',
        'season',
        'color',
        'design',
        'fit',
        'condition',
        'final_price',
      ],
      where:
          'brand = ? COLLATE NOCASE AND category = ? COLLATE NOCASE '
          'AND final_price IS NOT NULL',
      whereArgs: [cleanBrand, cleanCategory],
      orderBy: 'rowid DESC',
      limit: 100,
    );

    final requestedValues = <String, String?>{
      'size': _normalizePriceCacheValue(size),
      'season': _normalizePriceCacheValue(season),
      'color': _normalizePriceCacheValue(color),
      'design': _normalizePriceCacheValue(design),
      'fit': _normalizePriceCacheValue(fit),
      'condition': _normalizePriceCacheValue(condition),
    };
    int? bestPrice;
    var bestMatches = -1;
    var bestCompared = -1;

    for (final row in rows) {
      final priceValue = row['final_price'];
      if (priceValue is! num || priceValue <= 0) continue;

      final requestedDesign = requestedValues['design'];
      final cachedDesign = _normalizePriceCacheValue(row['design']?.toString());
      if (requestedDesign != null &&
          cachedDesign != null &&
          !_priceCacheValuesMatch('design', requestedDesign, cachedDesign)) {
        continue;
      }

      var compared = 0;
      var matches = 0;
      for (final entry in requestedValues.entries) {
        final requested = entry.value;
        final cached = _normalizePriceCacheValue(row[entry.key]?.toString());
        if (requested == null || cached == null) continue;
        compared++;
        if (_priceCacheValuesMatch(entry.key, requested, cached)) matches++;
      }

      if (compared < 2) continue;
      final isSimilar = compared <= 3
          ? matches == compared
          : matches >= compared - 1;
      if (!isSimilar) continue;
      if (matches > bestMatches ||
          (matches == bestMatches && compared > bestCompared)) {
        bestPrice = priceValue.toInt();
        bestMatches = matches;
        bestCompared = compared;
      }
    }
    return bestPrice;
  }

  Future<void> insertCachedPrice({
    required String? brand,
    required String? category,
    required String? size,
    required String? season,
    required String? color,
    required String? design,
    required String? fit,
    required String? condition,
    required int? finalPrice,
  }) async {
    final database = await db;
    await database.insert('price_cache', {
      'brand': _cleanPriceCacheValue(brand),
      'category': _cleanPriceCacheValue(category),
      'size': _cleanPriceCacheValue(size),
      'season': _cleanPriceCacheValue(season),
      'color': _cleanPriceCacheValue(color),
      'design': _cleanPriceCacheValue(design),
      'fit': _cleanPriceCacheValue(fit),
      'condition': _cleanPriceCacheValue(condition),
      'final_price': finalPrice,
      'created_at': DateTime.now().toUtc().toIso8601String(),
    });
    unawaited(_autoBackupDatabaseQuietly());
  }

  Future<void> _autoBackupDatabaseQuietly();

  Future<List<Map<String, Object?>>> getAllCaches({String? keyword}) async {
    final database = await db;
    final cleanKeyword = keyword?.trim() ?? '';
    final hasKeyword = cleanKeyword.isNotEmpty;
    return database.rawQuery('''
      SELECT
        rowid AS id,
        brand,
        category,
        size,
        season,
        color,
        design,
        fit,
        condition,
        final_price,
        created_at
      FROM price_cache
      ${hasKeyword ? 'WHERE (brand COLLATE NOCASE LIKE ? OR category COLLATE NOCASE LIKE ?)' : ''}
      ORDER BY datetime(created_at) DESC, rowid DESC
    ''', hasKeyword ? ['%$cleanKeyword%', '%$cleanKeyword%'] : null);
  }

  Future<int> deleteCacheById(int id) async {
    final database = await db;
    return database.delete('price_cache', where: 'rowid = ?', whereArgs: [id]);
  }

  Future<int> deleteOldCaches(int days) async {
    if (days < 1) {
      throw ArgumentError.value(days, 'days', '1 이상의 값이어야 합니다.');
    }
    final database = await db;
    return database.rawDelete(
      '''
        DELETE FROM price_cache
        WHERE datetime(created_at) < datetime('now', ?)
      ''',
      ['-$days days'],
    );
  }

  Future<int> clearAllCaches() async {
    final database = await db;
    return database.delete('price_cache');
  }
}

String? _cleanPriceCacheValue(String? value) {
  final cleaned = value?.trim();
  return cleaned == null || cleaned.isEmpty ? null : cleaned;
}

String? _normalizePriceCacheValue(String? value) {
  return _cleanPriceCacheValue(
    value,
  )?.toLowerCase().replaceAll(RegExp(r'\s+'), ' ');
}

bool _priceCacheValuesMatch(String column, String requested, String cached) {
  if (requested == cached) return true;
  if (column == 'condition') {
    final requestedScore = int.tryParse(requested);
    final cachedScore = int.tryParse(cached);
    return requestedScore != null &&
        cachedScore != null &&
        (requestedScore - cachedScore).abs() <= 1;
  }
  if (column == 'design' && requested.length >= 2 && cached.length >= 2) {
    return requested.contains(cached) || cached.contains(requested);
  }
  return false;
}
