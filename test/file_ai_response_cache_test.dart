import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ninety_nine_seller_mvp/services/ai_cache/ai_cache_key_builder.dart';
import 'package:ninety_nine_seller_mvp/services/ai_cache/ai_response_cache.dart';
import 'package:ninety_nine_seller_mvp/services/ai_cache/file_ai_response_cache.dart';

void main() {
  late Directory temporary;
  late FileAiResponseCache cache;

  setUp(() async {
    temporary = await Directory.systemTemp.createTemp('nn-ai-cache-test-');
    cache = FileAiResponseCache(cacheDirectory: temporary.path);
  });

  tearDown(() async {
    if (await temporary.exists()) await temporary.delete(recursive: true);
  });

  test('default path uses the versioned NinetyNineSeller data directory', () {
    expect(
      FileAiResponseCache.defaultCacheDirectory().replaceAll('\\', '/'),
      endsWith('/NinetyNineSeller/data/ai-cache-v1'),
    );
  });

  test('valid JSON payload is atomically stored and read', () async {
    final key = _key('one');
    await cache.write(key, {
      'productGroupId': 'group-1',
      'brand': 'STONE ISLAND',
      'confidence': 0.95,
    });

    final result = await cache.read(key);
    expect(result, isNotNull);
    expect(result!.payload['brand'], 'STONE ISLAND');
    expect(result.createdAt.isUtc, isTrue);
    final entries = await temporary.list().toList();
    expect(entries.whereType<File>(), hasLength(1));
    expect(entries.single.path, endsWith('${key.value}.json'));
    expect(entries.any((entry) => entry.path.endsWith('.tmp')), isFalse);
  });

  test(
    'concurrent writers leave one complete cache entry without temp files',
    () async {
      final key = _key('same-content');
      await Future.wait([
        for (var index = 0; index < 20; index++)
          cache.write(key, {'writer': index, 'valid': true}),
      ]);

      final result = await cache.read(key);
      expect(result?.payload['valid'], isTrue);
      expect(result?.payload['writer'], isA<int>());
      final entries = await temporary.list().toList();
      expect(entries.whereType<File>(), hasLength(1));
      expect(entries.any((entry) => entry.path.endsWith('.tmp')), isFalse);
    },
  );

  test('malformed entries fail closed and removal clears the key', () async {
    final key = _key('broken');
    final file = File(
      '${temporary.path}${Platform.pathSeparator}${key.value}.json',
    );
    await file.writeAsString('{broken');

    expect(await cache.read(key), isNull);
    await cache.remove(key);
    expect(await file.exists(), isFalse);
  });
}

AiCacheKey _key(String value) => AiCacheKeyBuilder.build(
  namespace: 'test',
  model: 'test-model',
  promptOrPolicyVersion: 'v1',
  imageBytes: [Uint8List.fromList(value.codeUnits)],
);
