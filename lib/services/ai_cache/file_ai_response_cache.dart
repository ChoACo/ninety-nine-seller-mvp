import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import 'ai_response_cache.dart';

final class FileAiResponseCache implements AiResponseCache {
  FileAiResponseCache({String? cacheDirectory})
    : cacheDirectory = cacheDirectory ?? defaultCacheDirectory();

  static const int schemaVersion = 1;
  static int _temporarySequence = 0;
  final String cacheDirectory;

  static String defaultCacheDirectory() {
    final localAppData = Platform.environment['LOCALAPPDATA']?.trim();
    final root = localAppData == null || localAppData.isEmpty
        ? Directory.systemTemp.path
        : localAppData;
    return p.join(root, 'NinetyNineSeller', 'data', 'ai-cache-v1');
  }

  @override
  Future<AiCachedResponse?> read(AiCacheKey key) async {
    final file = _fileFor(key);
    if (!await file.exists()) return null;
    try {
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is! Map ||
          decoded['schemaVersion'] != schemaVersion ||
          decoded['key'] != key.value ||
          decoded['payload'] is! Map) {
        return null;
      }
      final createdAt = DateTime.tryParse(
        decoded['createdAt']?.toString() ?? '',
      );
      if (createdAt == null) return null;
      return AiCachedResponse(
        payload: Map<String, Object?>.unmodifiable(
          Map<String, Object?>.from(decoded['payload'] as Map),
        ),
        createdAt: createdAt.toUtc(),
      );
    } on FormatException {
      return null;
    } on FileSystemException {
      return null;
    }
  }

  @override
  Future<void> write(AiCacheKey key, Map<String, Object?> payload) async {
    final target = _fileFor(key);
    await target.parent.create(recursive: true);
    if (await target.exists()) return;
    final sequence = _temporarySequence++;
    final temporary = File(
      '${target.path}.$pid.${DateTime.now().microsecondsSinceEpoch}.$sequence.tmp',
    );
    try {
      await temporary.writeAsString(
        jsonEncode(<String, Object?>{
          'schemaVersion': schemaVersion,
          'key': key.value,
          'createdAt': DateTime.now().toUtc().toIso8601String(),
          'payload': payload,
        }),
        encoding: utf8,
        flush: true,
      );
      try {
        await temporary.rename(target.path);
      } on FileSystemException {
        // Cache entries are immutable. A concurrent process or isolate that
        // atomically committed this content key first is the winner.
        if (!await target.exists()) rethrow;
      }
    } finally {
      try {
        if (await temporary.exists()) await temporary.delete();
      } on FileSystemException {
        // A successful rename removes the temporary path. A competing cleanup
        // may observe it between exists() and delete(); either outcome is safe.
      }
    }
  }

  @override
  Future<void> remove(AiCacheKey key) async {
    final file = _fileFor(key);
    if (await file.exists()) await file.delete();
  }

  File _fileFor(AiCacheKey key) =>
      File(p.join(cacheDirectory, '${key.value}.json'));
}
