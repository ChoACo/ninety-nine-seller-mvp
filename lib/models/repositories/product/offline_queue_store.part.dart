part of '../../product_repository.dart';

mixin _OfflineQueueStore on _ProductDatabase {
  Future<int> enqueueOfflineImage({
    required String imagePath,
    String status = 'pending',
  }) {
    return enqueueOfflineImages(imagePaths: [imagePath], status: status);
  }

  Future<int> enqueueOfflineImages({
    required List<String> imagePaths,
    String status = 'pending',
  }) async {
    final cleanPaths = imagePaths
        .map((path) => path.trim())
        .where((path) => path.isNotEmpty)
        .toList(growable: false);
    final cleanStatus = status.trim();
    if (cleanPaths.isEmpty) {
      throw ArgumentError.value(
        imagePaths,
        'imagePaths',
        '하나 이상의 이미지 경로가 필요합니다.',
      );
    }
    if (cleanStatus.isEmpty) {
      throw ArgumentError.value(status, 'status', '비어 있을 수 없습니다.');
    }

    final encodedPaths = jsonEncode(cleanPaths);
    final database = await db;
    final createdAt = DateTime.now().toUtc().toIso8601String();
    return database.transaction((transaction) async {
      final matchesLegacySinglePath = cleanPaths.length == 1;
      final existing = await transaction.query(
        'offline_queue',
        columns: ['id'],
        where: matchesLegacySinglePath
            ? '(image_path = ? COLLATE NOCASE OR '
                  'image_path = ? COLLATE NOCASE)'
            : 'image_path = ? COLLATE NOCASE',
        whereArgs: matchesLegacySinglePath
            ? [encodedPaths, cleanPaths.first]
            : [encodedPaths],
        limit: 1,
      );
      if (existing.isNotEmpty) {
        final id = existing.first['id'];
        if (id is! num) {
          throw const FormatException('오프라인 큐 ID 형식이 올바르지 않습니다.');
        }
        await transaction.update(
          'offline_queue',
          {
            'image_path': encodedPaths,
            'status': cleanStatus,
            'created_at': createdAt,
          },
          where: 'id = ?',
          whereArgs: [id],
        );
        return id.toInt();
      }
      return transaction.insert('offline_queue', {
        'image_path': encodedPaths,
        'status': cleanStatus,
        'created_at': createdAt,
      });
    });
  }

  Future<List<Map<String, Object?>>> getOfflineQueue() async {
    final database = await db;
    final rows = await database.query(
      'offline_queue',
      columns: ['id', 'image_path', 'status', 'created_at'],
      orderBy: 'datetime(created_at) ASC, id ASC',
    );
    return rows
        .map(
          (row) => <String, Object?>{
            ...row,
            'image_path': _decodeOfflineImagePaths(row['image_path']),
          },
        )
        .toList(growable: false);
  }

  Future<int> deleteOfflineQueueItem(int id) async {
    final database = await db;
    return database.delete('offline_queue', where: 'id = ?', whereArgs: [id]);
  }

  Future<int> deleteOfflineQueueItemsByImagePaths(
    Iterable<String> imagePaths,
  ) async {
    final paths = imagePaths
        .map((path) => path.trim())
        .where((path) => path.isNotEmpty)
        .toSet()
        .toList();
    if (paths.isEmpty) return 0;

    final encodedPaths = jsonEncode(paths);
    final database = await db;
    final where = <String>[
      'image_path = ? COLLATE NOCASE',
      ...List.filled(paths.length, 'image_path = ? COLLATE NOCASE'),
    ].join(' OR ');
    return database.delete(
      'offline_queue',
      where: where,
      whereArgs: [encodedPaths, ...paths],
    );
  }

  List<String> _decodeOfflineImagePaths(Object? storedValue) {
    final storedText = storedValue?.toString().trim() ?? '';
    if (storedText.isEmpty) return <String>[];
    try {
      final decoded = jsonDecode(storedText);
      if (decoded is List) {
        return decoded
            .whereType<String>()
            .map((path) => path.trim())
            .where((path) => path.isNotEmpty)
            .toList(growable: false);
      }
    } on FormatException {
      // Rows written before multi-image queue support contain one raw path.
    }
    return [storedText];
  }
}
