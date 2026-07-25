part of '../../product_repository.dart';

mixin _DatabaseBackupService on _ProductDatabase, _PriceCacheStore {
  static final _databaseBackupFilePattern = RegExp(
    r'^backup_price_cache_\d{8}\.db$',
  );
  static final _tempRestoreFilePattern = RegExp(
    r'^temp_restore_.*\.db$',
    caseSensitive: false,
  );
  static Future<void> _databaseBackupTail = Future<void>.value();

  Future<void> autoBackupDatabase() {
    final backup = _databaseBackupTail.then((_) => _writeDatabaseBackup());
    _databaseBackupTail = backup.then<void>(
      (_) {},
      onError: (Object _, StackTrace __) {},
    );
    return backup;
  }

  @override
  Future<void> _autoBackupDatabaseQuietly() async {
    try {
      await autoBackupDatabase();
    } catch (_) {}
  }

  Future<void> _writeDatabaseBackup() async {
    final database = await db;
    final sourceFile = File(database.path);
    if (!await sourceFile.exists()) {
      throw FileSystemException(
        '백업할 SQLite 데이터베이스 파일을 찾을 수 없습니다.',
        sourceFile.path,
      );
    }

    final checkpoint = await database.rawQuery('PRAGMA wal_checkpoint(FULL)');
    final busy = checkpoint.isEmpty ? 0 : _pragmaInt(checkpoint.first['busy']);
    if (busy != 0) {
      throw StateError('SQLite WAL 체크포인트가 사용 중이어서 백업할 수 없습니다.');
    }
    await _validateDatabaseIntegrity(database, context: '백업 전');

    final backupDirectory = await _getDatabaseBackupDirectory();
    await backupDirectory.create(recursive: true);

    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final destinationFile = File(
      p.join(backupDirectory.path, _databaseBackupFileName(today)),
    );
    await sourceFile.copy(destinationFile.path);
    await _deleteExpiredDatabaseBackups(backupDirectory, today);
  }

  Future<void> _deleteExpiredDatabaseBackups(
    Directory backupDirectory,
    DateTime today,
  ) async {
    final retainedNames = <String>{
      for (var daysAgo = 0; daysAgo < 3; daysAgo++)
        _databaseBackupFileName(today.subtract(Duration(days: daysAgo))),
    };

    await for (final entity in backupDirectory.list(followLinks: false)) {
      if (entity is! File) continue;
      final fileName = p.basename(entity.path);
      if (!_databaseBackupFilePattern.hasMatch(fileName) ||
          retainedNames.contains(fileName)) {
        continue;
      }
      await entity.delete();
    }
  }

  String _databaseBackupFileName(DateTime date) {
    final year = date.year.toString().padLeft(4, '0');
    final month = date.month.toString().padLeft(2, '0');
    final day = date.day.toString().padLeft(2, '0');
    return 'backup_price_cache_$year$month$day.db';
  }

  Future<List<File>> listBackupFiles() async {
    await _databaseBackupTail;
    final backupDirectory = await _getDatabaseBackupDirectory();
    if (!await backupDirectory.exists()) return <File>[];

    final files = <File>[];
    final modifiedByPath = <String, DateTime>{};
    await for (final entity in backupDirectory.list(followLinks: false)) {
      if (entity is! File || p.extension(entity.path).toLowerCase() != '.db') {
        continue;
      }
      try {
        modifiedByPath[entity.path] = await entity.lastModified();
        files.add(entity);
      } on FileSystemException {
        // The file may have been removed by an external process while listing.
      }
    }
    files.sort(
      (left, right) =>
          modifiedByPath[right.path]!.compareTo(modifiedByPath[left.path]!),
    );
    return files;
  }

  Future<void> restoreFromBackup(String backupFilePath) async {
    await cleanupOldTempFiles();
    await _enqueueDatabaseMaintenance(() async {
      final backupDirectory = await _getDatabaseBackupDirectory();
      final sourceFile = await _resolveBackupFile(
        backupFilePath,
        backupDirectory,
      );
      final stagedSource = await _stageRestoreSource(sourceFile);
      final now = DateTime.now();
      final rollbackFile = File(
        p.join(backupDirectory.path, _tempRestoreBackupFileName(now)),
      );
      try {
        await _replaceMainDatabaseFrom(
          stagedSource,
          safetyFile: rollbackFile,
          keepSafetyFile: true,
          safetyTimestamp: now,
        );
      } finally {
        await _deleteFileIfExists(stagedSource);
      }
    });
  }

  Future<void> cleanupOldTempFiles() {
    return _enqueueDatabaseMaintenance(_cleanupOldTempFilesNow);
  }

  Future<void> undoRestore() async {
    await cleanupOldTempFiles();
    await _enqueueDatabaseMaintenance(() async {
      final backupDirectory = await _getDatabaseBackupDirectory();
      final tempFiles = await _listTempRestoreFiles(backupDirectory);
      if (tempFiles.isEmpty) {
        throw StateError('되돌릴 임시 복구 파일이 없습니다.');
      }

      final stagedSource = await _stageRestoreSource(tempFiles.first);
      final temporaryDirectory = await getTemporaryDirectory();
      final safetyFile = File(
        p.join(
          temporaryDirectory.path,
          'ninety_nine_undo_guard_'
          '${DateTime.now().microsecondsSinceEpoch}.tmp',
        ),
      );
      try {
        await _replaceMainDatabaseFrom(
          stagedSource,
          safetyFile: safetyFile,
          keepSafetyFile: false,
        );
      } finally {
        await _deleteFileIfExists(stagedSource);
      }
    });
  }

  Future<T> _enqueueDatabaseMaintenance<T>(Future<T> Function() operation) {
    final queued = _databaseBackupTail.then((_) => operation());
    _databaseBackupTail = queued.then<void>(
      (_) {},
      onError: (Object _, StackTrace __) {},
    );
    return queued;
  }

  Future<Directory> _getDatabaseBackupDirectory() async {
    final override = databaseBackupDirectoryPathOverride?.trim();
    if (override != null && override.isNotEmpty) {
      return Directory(override);
    }
    final documentsDirectory = await getApplicationDocumentsDirectory();
    return Directory(p.join(documentsDirectory.path, 'db_backups'));
  }

  Future<File> _resolveBackupFile(
    String backupFilePath,
    Directory backupDirectory,
  ) async {
    final cleanPath = backupFilePath.trim();
    if (cleanPath.isEmpty) {
      throw ArgumentError.value(
        backupFilePath,
        'backupFilePath',
        '비어 있을 수 없습니다.',
      );
    }
    if (!await backupDirectory.exists()) {
      throw FileSystemException('백업 폴더를 찾을 수 없습니다.', backupDirectory.path);
    }

    final sourceFile = File(cleanPath);
    if (!await sourceFile.exists()) {
      throw FileSystemException('선택한 백업 파일을 찾을 수 없습니다.', cleanPath);
    }
    final resolvedDirectory = await backupDirectory.resolveSymbolicLinks();
    final resolvedSource = await sourceFile.resolveSymbolicLinks();
    if (!p.equals(p.dirname(resolvedSource), resolvedDirectory) ||
        p.extension(resolvedSource).toLowerCase() != '.db') {
      throw ArgumentError.value(
        backupFilePath,
        'backupFilePath',
        'db_backups 폴더의 DB 파일만 복구할 수 있습니다.',
      );
    }
    return File(resolvedSource);
  }

  Future<File> _stageRestoreSource(File sourceFile) async {
    final temporaryDirectory = await getTemporaryDirectory();
    final stagedFile = File(
      p.join(
        temporaryDirectory.path,
        'ninety_nine_restore_source_'
        '${DateTime.now().microsecondsSinceEpoch}.tmp',
      ),
    );
    try {
      await sourceFile.copy(stagedFile.path);
      await _validateSqliteFile(stagedFile);
      return stagedFile;
    } catch (_) {
      await _deleteFileIfExists(stagedFile);
      rethrow;
    }
  }

  Future<void> _replaceMainDatabaseFrom(
    File sourceFile, {
    required File safetyFile,
    required bool keepSafetyFile,
    DateTime? safetyTimestamp,
  }) async {
    var deleteSafetyFile = !keepSafetyFile;
    final database = await db;
    final mainFile = File(database.path);
    if (!await mainFile.exists()) {
      throw FileSystemException(
        '현재 SQLite 데이터베이스 파일을 찾을 수 없습니다.',
        mainFile.path,
      );
    }

    await database.rawQuery('PRAGMA wal_checkpoint(FULL)');
    await _closeCurrentDatabase();
    try {
      await mainFile.copy(safetyFile.path);
      if (safetyTimestamp != null) {
        await safetyFile.setLastModified(safetyTimestamp);
      }
    } catch (_) {
      if (deleteSafetyFile) {
        await _deleteFileIfExists(safetyFile);
      }
      await _openAndValidateMainDatabase();
      rethrow;
    }

    try {
      await _deleteDatabaseSidecars(mainFile.path);
      await sourceFile.copy(mainFile.path);
      await _openAndValidateMainDatabase();
    } catch (error, stackTrace) {
      Object? rollbackError;
      try {
        await _closeCurrentDatabase();
        await _deleteDatabaseSidecars(mainFile.path);
        await safetyFile.copy(mainFile.path);
        await _openAndValidateMainDatabase();
      } catch (error) {
        rollbackError = error;
      }
      if (rollbackError != null) {
        deleteSafetyFile = false;
        throw StateError(
          'DB 복구와 자동 원복이 모두 실패했습니다. '
          '복구 오류: $error / 원복 오류: $rollbackError / '
          '안전 파일: ${safetyFile.path}',
        );
      }
      Error.throwWithStackTrace(error, stackTrace);
    } finally {
      if (deleteSafetyFile) {
        await _deleteFileIfExists(safetyFile);
      }
    }
  }

  Future<void> _openAndValidateMainDatabase() async {
    final database = await db;
    final quickCheck = await database.rawQuery('PRAGMA quick_check');
    final result = quickCheck.isEmpty
        ? null
        : quickCheck.first.values.firstOrNull?.toString().toLowerCase();
    if (result != 'ok') {
      throw const FormatException('복구된 SQLite 데이터베이스가 손상되었습니다.');
    }
    final productsTable = await database.rawQuery(
      "SELECT 1 FROM sqlite_master "
      "WHERE type = 'table' AND name = 'products' LIMIT 1",
    );
    if (productsTable.isEmpty) {
      throw const FormatException('복구 파일에 products 테이블이 없습니다.');
    }
  }

  Future<void> _deleteDatabaseSidecars(String databasePath) async {
    for (final suffix in const ['-wal', '-shm', '-journal']) {
      await _deleteFileIfExists(File('$databasePath$suffix'));
    }
  }

  Future<void> _cleanupOldTempFilesNow() async {
    final backupDirectory = await _getDatabaseBackupDirectory();
    if (!await backupDirectory.exists()) return;

    final cutoff = DateTime.now().subtract(const Duration(hours: 24));
    await for (final entity in backupDirectory.list(followLinks: false)) {
      if (entity is! File ||
          !_tempRestoreFilePattern.hasMatch(p.basename(entity.path))) {
        continue;
      }
      final modified = await entity.lastModified();
      if (modified.isBefore(cutoff)) {
        await entity.delete();
      }
    }
  }

  Future<List<File>> _listTempRestoreFiles(Directory backupDirectory) async {
    if (!await backupDirectory.exists()) return <File>[];

    final files = <File>[];
    final modifiedByPath = <String, DateTime>{};
    await for (final entity in backupDirectory.list(followLinks: false)) {
      if (entity is! File ||
          !_tempRestoreFilePattern.hasMatch(p.basename(entity.path))) {
        continue;
      }
      modifiedByPath[entity.path] = await entity.lastModified();
      files.add(entity);
    }
    files.sort(
      (left, right) =>
          modifiedByPath[right.path]!.compareTo(modifiedByPath[left.path]!),
    );
    return files;
  }

  String _tempRestoreBackupFileName(DateTime date) {
    final year = date.year.toString().padLeft(4, '0');
    final month = date.month.toString().padLeft(2, '0');
    final day = date.day.toString().padLeft(2, '0');
    final hour = date.hour.toString().padLeft(2, '0');
    final minute = date.minute.toString().padLeft(2, '0');
    return 'temp_restore_backup_$year$month$day'
        '_$hour$minute.db';
  }

  Future<void> _validateSqliteFile(File file) async {
    final handle = await file.open();
    try {
      final header = await handle.read(16);
      if (header.length != 16 ||
          String.fromCharCodes(header) != 'SQLite format 3\u0000') {
        throw const FormatException('유효한 SQLite 백업 파일이 아닙니다.');
      }
    } finally {
      await handle.close();
    }
  }

  Future<void> _deleteFileIfExists(File file) async {
    try {
      if (await file.exists()) {
        await file.delete();
      }
    } on FileSystemException {
      // Best-effort cleanup must not hide the primary restore result.
    }
  }
}
