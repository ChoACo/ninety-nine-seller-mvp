part of '../../product_repository.dart';

final Map<String, Future<void>> _databasePreparationByPath = {};

mixin _ProductDatabase {
  Database? _db;
  Future<Database>? _openingDatabase;

  String? get databasePathOverride;

  String? get databaseBackupDirectoryPathOverride;

  Future<Database> get db async {
    if (_db?.isOpen ?? false) return _db!;
    final opening = _openingDatabase;
    if (opening != null) return opening;

    final newOpening = _openCurrentDatabase();
    _openingDatabase = newOpening;
    try {
      final opened = await newOpening;
      _db = opened;
      return opened;
    } finally {
      if (identical(_openingDatabase, newOpening)) {
        _openingDatabase = null;
      }
    }
  }

  Future<Database> _openCurrentDatabase() async {
    final overridePath = databasePathOverride?.trim();
    late final Directory dataDirectory;
    late final String path;
    if (overridePath != null && overridePath.isNotEmpty) {
      path = overridePath;
      dataDirectory = Directory(p.dirname(path));
    } else {
      final location = await _resolveDefaultDatabaseLocation();
      dataDirectory = location.dataDirectory;
      path = location.databasePath;
    }
    await Directory(p.dirname(path)).create(recursive: true);

    final preparation = _databasePreparationByPath.putIfAbsent(
      p.normalize(p.absolute(path)),
      () => _prepareExistingDatabase(path, dataDirectory),
    );
    try {
      await preparation;
    } catch (_) {
      _databasePreparationByPath.remove(p.normalize(p.absolute(path)));
      rethrow;
    }

    final opened = await openDatabase(
      path,
      version: ProductDatabaseSchema.currentVersion,
      onConfigure: (database) async {
        await database.execute('PRAGMA foreign_keys = ON');
        await database.execute('PRAGMA busy_timeout = 5000');
        await database.rawQuery('PRAGMA journal_mode = WAL');
      },
      onCreate: ProductDatabaseSchema._onCreate,
      onUpgrade: ProductDatabaseSchema._onUpgrade,
      onOpen: ProductDatabaseSchema._onOpen,
    );
    try {
      await _validateDatabaseIntegrity(opened, context: 'v6 마이그레이션 후');
      return opened;
    } catch (_) {
      await opened.close();
      rethrow;
    }
  }

  Future<void> _prepareExistingDatabase(
    String path,
    Directory dataDirectory,
  ) async {
    final sourceFile = File(path);
    if (!await sourceFile.exists()) return;

    int storedVersion;
    final preflight = await openDatabase(path, singleInstance: false);
    try {
      final checkpoint = await preflight.rawQuery(
        'PRAGMA wal_checkpoint(TRUNCATE)',
      );
      final busy = checkpoint.isEmpty
          ? 0
          : _pragmaInt(checkpoint.first['busy']);
      if (busy != 0) {
        throw StateError('SQLite WAL 체크포인트가 사용 중이어서 시작할 수 없습니다.');
      }
      await _validateDatabaseIntegrity(preflight, context: '마이그레이션 전');
      final versionRows = await preflight.rawQuery('PRAGMA user_version');
      storedVersion = versionRows.isEmpty
          ? 0
          : _pragmaInt(versionRows.first.values.firstOrNull);
    } finally {
      await preflight.close();
    }

    if (storedVersion >= ProductDatabaseSchema.currentVersion) return;

    final backupDirectory = Directory(
      databaseBackupDirectoryPathOverride?.trim().isNotEmpty ?? false
          ? databaseBackupDirectoryPathOverride!.trim()
          : p.join(dataDirectory.path, 'db_backups'),
    );
    await backupDirectory.create(recursive: true);
    final timestamp = DateTime.now().toUtc().toIso8601String().replaceAll(
      RegExp(r'[^0-9]'),
      '',
    );
    final backupFile = File(
      p.join(
        backupDirectory.path,
        'pre_migration_v${storedVersion}_to_'
        'v${ProductDatabaseSchema.currentVersion}_$timestamp.db',
      ),
    );
    await sourceFile.copy(backupFile.path);
    if (await backupFile.length() != await sourceFile.length()) {
      await backupFile.delete();
      throw const FileSystemException('SQLite 마이그레이션 백업 크기 검증에 실패했습니다.');
    }
    await _deleteExpiredMigrationBackups(backupDirectory);
  }

  Future<_DatabaseLocation> _resolveDefaultDatabaseLocation() async {
    late final Directory dataDirectory;
    if (Platform.isWindows) {
      final localAppData = Platform.environment['LOCALAPPDATA']?.trim();
      dataDirectory = localAppData != null && localAppData.isNotEmpty
          ? Directory(p.join(localAppData, 'NinetyNineSeller', 'data'))
          : Directory(
              p.join(
                (await getApplicationSupportDirectory()).path,
                'NinetyNineSeller',
                'data',
              ),
            );
    } else {
      dataDirectory = Directory(
        p.join(
          (await getApplicationSupportDirectory()).path,
          'NinetyNineSeller',
          'data',
        ),
      );
    }
    await dataDirectory.create(recursive: true);
    final databasePath = p.join(dataDirectory.path, 'ninety_nine_products.db');

    if (Platform.isWindows && !await File(databasePath).exists()) {
      final legacyDocuments = await getApplicationDocumentsDirectory();
      final legacyPath = p.join(
        legacyDocuments.path,
        'ninety_nine_products.db',
      );
      if (p.normalize(p.absolute(legacyPath)) !=
              p.normalize(p.absolute(databasePath)) &&
          await File(legacyPath).exists()) {
        await _copyLegacyDatabaseToDataDirectory(
          legacyPath: legacyPath,
          databasePath: databasePath,
        );
      }
    }
    return _DatabaseLocation(
      dataDirectory: dataDirectory,
      databasePath: databasePath,
    );
  }

  Future<void> _copyLegacyDatabaseToDataDirectory({
    required String legacyPath,
    required String databasePath,
  }) async {
    final legacyDatabase = await openDatabase(
      legacyPath,
      singleInstance: false,
    );
    try {
      final checkpoint = await legacyDatabase.rawQuery(
        'PRAGMA wal_checkpoint(TRUNCATE)',
      );
      final busy = checkpoint.isEmpty
          ? 0
          : _pragmaInt(checkpoint.first['busy']);
      if (busy != 0) {
        throw StateError('기존 SQLite WAL 체크포인트가 사용 중이어서 이전할 수 없습니다.');
      }
      await _validateDatabaseIntegrity(legacyDatabase, context: '기존 DB 이전 전');
    } finally {
      await legacyDatabase.close();
    }

    final source = File(legacyPath);
    final temporary = File(
      '$databasePath.${DateTime.now().microsecondsSinceEpoch}.migrating',
    );
    try {
      await source.copy(temporary.path);
      if (await source.length() != await temporary.length()) {
        throw const FileSystemException('기존 SQLite DB 복사 크기 검증에 실패했습니다.');
      }
      await temporary.rename(databasePath);
    } finally {
      if (await temporary.exists()) await temporary.delete();
    }
    // The original Documents copy is deliberately retained as a rollback
    // source. The ordinary migration-backup retention policy applies only to
    // versioned copies under the new data directory.
  }

  Future<void> _deleteExpiredMigrationBackups(Directory directory) async {
    final cutoff = DateTime.now().subtract(const Duration(days: 30));
    final pattern = RegExp(r'^pre_migration_v\d+_to_v\d+_\d+\.db$');
    await for (final entity in directory.list(followLinks: false)) {
      if (entity is! File || !pattern.hasMatch(p.basename(entity.path))) {
        continue;
      }
      if ((await entity.lastModified()).isBefore(cutoff)) {
        await entity.delete();
      }
    }
  }

  Future<void> _validateDatabaseIntegrity(
    Database database, {
    required String context,
  }) async {
    final quickCheck = await database.rawQuery('PRAGMA quick_check');
    final result = quickCheck.isEmpty
        ? null
        : quickCheck.first.values.firstOrNull?.toString().toLowerCase();
    if (result != 'ok') {
      throw FormatException('$context SQLite 무결성 검사에 실패했습니다: $result');
    }
  }

  int _pragmaInt(Object? value) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    return int.tryParse(value?.toString() ?? '') ?? 0;
  }

  Future<void> close() => _closeCurrentDatabase();

  Future<void> _closeCurrentDatabase() async {
    final opening = _openingDatabase;
    if (opening != null) {
      try {
        await opening;
      } catch (_) {
        // There is no open handle to close when opening itself failed.
      }
    }
    final current = _db;
    _db = null;
    if (current != null && current.isOpen) {
      await current.close();
    }
  }

  Future<String?> readSetting(String key) async {
    final database = await db;
    final rows = await database.query(
      'app_settings',
      columns: ['value'],
      where: 'setting_key = ?',
      whereArgs: [key],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return rows.first['value'] as String?;
  }

  Future<void> writeSetting(String key, String value) async {
    final database = await db;
    await database.insert('app_settings', {
      'setting_key': key,
      'value': value,
      'updated_at': DateTime.now().toIso8601String(),
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<void> deleteSetting(String key) async {
    final database = await db;
    await database.delete(
      'app_settings',
      where: 'setting_key = ?',
      whereArgs: [key],
    );
  }
}

final class _DatabaseLocation {
  const _DatabaseLocation({
    required this.dataDirectory,
    required this.databasePath,
  });

  final Directory dataDirectory;
  final String databasePath;
}
