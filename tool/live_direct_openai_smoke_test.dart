// Run explicitly with Flutter and a temporary --dart-define-from-file.
// This file contains no credential and is excluded from normal test runs.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ninety_nine_seller_mvp/services/direct_openai_client.dart';
import 'package:ninety_nine_seller_mvp/services/seller_ai_gateway.dart';

const _imagePath = String.fromEnvironment('NINETY_NINE_SMOKE_IMAGE');
const _imagePaths = String.fromEnvironment('NINETY_NINE_SMOKE_IMAGES');
const _skipMarket = bool.fromEnvironment('NINETY_NINE_SMOKE_SKIP_MARKET');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = _LiveHttpOverrides();

  test(
    'live direct OpenAI recognition and market smoke test',
    () async {
      final images = (_imagePaths.trim().isNotEmpty ? _imagePaths : _imagePath)
          .split(';')
          .map((path) => path.trim())
          .where((path) => path.isNotEmpty)
          .map(File.new)
          .toList(growable: false);
      expect(images, isNotEmpty, reason: 'AI 검수 사진 dart define이 필요합니다.');
      expect(images.length, lessThanOrEqualTo(8));
      for (final image in images) {
        expect(await image.exists(), isTrue, reason: '검수 사진을 찾을 수 없습니다.');
        expect(
          await image.length(),
          lessThanOrEqualTo(614400),
          reason: 'AI 검수 사진은 장당 600KiB 이하여야 합니다.',
        );
      }

      final client = await DirectOpenAiClient.fromCredentialStore();
      final session = await client.createAnalysisSession(
        workItemId: 'live-smoke-${DateTime.now().millisecondsSinceEpoch}',
        photoCount: images.length,
      );
      for (var index = 0; index < images.length; index++) {
        await client.uploadAnalysisImage(
          sessionId: session['sessionId']! as String,
          slot: index,
          file: images[index],
        );
      }
      late final Map<String, Object?> recognition;
      final recognitionWatch = Stopwatch()..start();
      try {
        recognition = await client.runAnalysis(
          sessionId: session['sessionId']! as String,
          idempotencyKey: 'live-smoke-recognition',
        );
      } on SellerAiGatewayException catch (error) {
        throw StateError('${error.code}: ${error.messageKo}');
      } finally {
        recognitionWatch.stop();
      }
      final recognitionResult = Map<String, Object?>.from(
        recognition['result']! as Map,
      );
      final evidence = Map<String, Object?>.from(
        recognitionResult['evidence']! as Map,
      );
      final fields = Map<String, Object?>.from(evidence['fields']! as Map);
      final review = recognitionResult['review'] is Map
          ? Map<String, Object?>.from(recognitionResult['review']! as Map)
          : const <String, Object?>{};
      final facts = <String, Object?>{
        'brand': _fieldValue(fields, 'brand'),
        'model_number': _fieldValue(fields, 'model_number'),
        'item_type': _fieldValue(fields, 'item_type'),
        'color': _fieldValue(fields, 'color'),
        'pattern': _fieldValue(fields, 'pattern'),
        'category_label': _fieldValue(fields, 'category_label'),
      };
      if (_skipMarket) {
        expect(evidence['schema_version'], 1);
        // ignore: avoid_print
        print(
          'LIVE_RECOGNITION_OK brand=${facts['brand'] ?? 'unknown'} '
          'item=${facts['item_type'] ?? 'unknown'} '
          'category=${facts['category_label'] ?? 'unknown'} '
          'photos=${images.length} review=${review['performed'] ?? false} '
          'review_fields=${review['fields'] ?? const <Object?>[]} '
          'elapsed_ms=${recognitionWatch.elapsedMilliseconds}',
        );
        return;
      }
      final market = await client.marketQuotes(
        idempotencyKey: 'live-smoke-market',
        facts: facts,
      );
      final marketResult = Map<String, Object?>.from(market['result']! as Map);
      final observations = marketResult['observations'];

      expect(evidence['schema_version'], 1);
      expect(marketResult['schemaVersion'], 1);
      expect(observations, isA<List<Object?>>());
      // Print only the human-review summary; never print credentials or raw API data.
      // ignore: avoid_print
      print(
        'LIVE_SMOKE_OK brand=${facts['brand'] ?? 'unknown'} '
        'item=${facts['item_type'] ?? 'unknown'} '
        'category=${facts['category_label'] ?? 'unknown'} '
        'market_observations=${(observations as List).length}',
      );
    },
    timeout: const Timeout(Duration(minutes: 5)),
  );
}

final class _LiveHttpOverrides extends HttpOverrides {}

Object? _fieldValue(Map<String, Object?> fields, String name) {
  final field = fields[name];
  if (field is! Map) return null;
  return field['value'];
}
