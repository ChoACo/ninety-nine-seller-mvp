import 'dart:convert';
import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:path/path.dart' as p;

import '../config/smart_grouping_config.dart';
import '../models/smart_grouping.dart';

final class CachedBoundaryDecision {
  const CachedBoundaryDecision({
    required this.decision,
    required this.confidence,
    required this.reason,
    required this.model,
    required this.promptVersion,
    required this.inputTokens,
    required this.outputTokens,
    required this.createdAt,
  });

  final BoundaryDecision decision;
  final double confidence;
  final String reason;
  final String model;
  final String promptVersion;
  final int inputTokens;
  final int outputTokens;
  final DateTime createdAt;

  Map<String, Object?> toJson() => {
    'decision': decision.name,
    'confidence': confidence,
    'reasonCode': reason,
    'model': model,
    'promptVersion': promptVersion,
    'usage': {'inputTokens': inputTokens, 'outputTokens': outputTokens},
    'created': createdAt.toUtc().toIso8601String(),
  };

  static CachedBoundaryDecision? fromJson(Object? value) {
    if (value is! Map) return null;
    final json = Map<String, Object?>.from(value);
    final decision = switch (json['decision']) {
      'same' => BoundaryDecision.same,
      'newProduct' => BoundaryDecision.newProduct,
      'uncertain' => BoundaryDecision.uncertain,
      _ => null,
    };
    final usage = json['usage'];
    final created = DateTime.tryParse(json['created']?.toString() ?? '');
    if (decision == null ||
        json['confidence'] is! num ||
        json['reasonCode'] is! String ||
        json['model'] is! String ||
        json['promptVersion'] is! String ||
        usage is! Map ||
        created == null) {
      return null;
    }
    return CachedBoundaryDecision(
      decision: decision,
      confidence: (json['confidence']! as num).toDouble(),
      reason: json['reasonCode']! as String,
      model: json['model']! as String,
      promptVersion: json['promptVersion']! as String,
      inputTokens: (usage['inputTokens'] as num?)?.toInt() ?? 0,
      outputTokens: (usage['outputTokens'] as num?)?.toInt() ?? 0,
      createdAt: created,
    );
  }
}

abstract interface class GroupingCache {
  Future<CachedBoundaryDecision?> read(String key);
  Future<void> write(String key, CachedBoundaryDecision value);
  Future<void> clear();
}

final class GroupingCacheService implements GroupingCache {
  GroupingCacheService({String? cachePath})
    : cachePath = cachePath ?? defaultCachePath();

  final String cachePath;

  static String defaultCachePath() {
    final localAppData = Platform.environment['LOCALAPPDATA'];
    if (localAppData == null || localAppData.trim().isEmpty) {
      throw StateError('Windows 사용자 데이터 폴더를 찾지 못했습니다.');
    }
    return p.join(
      localAppData,
      'NinetyNineSeller',
      'data',
      'smart_grouping_cache.json',
    );
  }

  static Future<String> createKey({
    required List<String> imageHashes,
    required String model,
  }) async {
    final canonical = jsonEncode({
      'hashes': imageHashes,
      'prompt': SmartGroupingConfig.promptVersion,
      'model': model,
      'detail': SmartGroupingConfig.imageDetail,
      'schema': SmartGroupingConfig.schemaVersion,
    });
    final digest = await Sha256().hash(utf8.encode(canonical));
    return digest.bytes
        .map((value) => value.toRadixString(16).padLeft(2, '0'))
        .join();
  }

  @override
  Future<CachedBoundaryDecision?> read(String key) async {
    final values = await _readAll();
    return CachedBoundaryDecision.fromJson(values[key]);
  }

  @override
  Future<void> write(String key, CachedBoundaryDecision value) async {
    final values = await _readAll();
    values[key] = value.toJson();
    await _writeAll(values);
  }

  @override
  Future<void> clear() async {
    final file = File(cachePath);
    if (await file.exists()) await file.delete();
  }

  Future<Map<String, Object?>> _readAll() async {
    final file = File(cachePath);
    if (!await file.exists()) return <String, Object?>{};
    try {
      final decoded = jsonDecode(await file.readAsString());
      return decoded is Map
          ? Map<String, Object?>.from(decoded)
          : <String, Object?>{};
    } on Object {
      return <String, Object?>{};
    }
  }

  Future<void> _writeAll(Map<String, Object?> values) async {
    final file = File(cachePath);
    await file.parent.create(recursive: true);
    final temporary = File('$cachePath.tmp');
    try {
      await temporary.writeAsString(
        jsonEncode(values),
        encoding: utf8,
        flush: true,
      );
      if (await file.exists()) await file.delete();
      await temporary.rename(cachePath);
    } finally {
      if (await temporary.exists()) await temporary.delete();
    }
  }
}
