// Run explicitly with Flutter and a temporary --dart-define-from-file.
// This file contains no credential and is excluded from normal test runs.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ninety_nine_seller_mvp/services/direct_openai_client.dart';
import 'package:ninety_nine_seller_mvp/services/seller_ai_gateway.dart';

const _imagePath = String.fromEnvironment('NINETY_NINE_SMOKE_IMAGE');
const _skipMarket = bool.fromEnvironment('NINETY_NINE_SMOKE_SKIP_MARKET');
const _smokeApiKey = String.fromEnvironment('NINETY_NINE_OPENAI_KEY');

void main() {
  test(
    'live direct OpenAI recognition and market smoke test',
    () async {
      expect(
        _imagePath,
        isNotEmpty,
        reason: 'NINETY_NINE_SMOKE_IMAGE dart define이 필요합니다.',
      );
      final image = File(_imagePath);
      expect(await image.exists(), isTrue, reason: '검수 사진을 찾을 수 없습니다.');
      expect(
        await image.length(),
        lessThanOrEqualTo(614400),
        reason: 'AI 검수 사진은 600KiB 이하여야 합니다.',
      );

      final client = DirectOpenAiClient(apiKey: _smokeApiKey);
      final session = await client.createAnalysisSession(
        workItemId: 'live-smoke-${DateTime.now().millisecondsSinceEpoch}',
        photoCount: 1,
      );
      await client.uploadAnalysisImage(
        sessionId: session['sessionId']! as String,
        slot: 0,
        file: image,
      );
      late final Map<String, Object?> recognition;
      try {
        recognition = await client.runAnalysis(
          sessionId: session['sessionId']! as String,
          idempotencyKey: 'live-smoke-recognition',
        );
      } on SellerAiGatewayException catch (error) {
        throw StateError('${error.code}: ${error.cause ?? error.messageKo}');
      }
      final recognitionResult = Map<String, Object?>.from(
        recognition['result']! as Map,
      );
      final evidence = Map<String, Object?>.from(
        recognitionResult['evidence']! as Map,
      );
      final fields = Map<String, Object?>.from(evidence['fields']! as Map);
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
          'category=${facts['category_label'] ?? 'unknown'}',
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

Object? _fieldValue(Map<String, Object?> fields, String name) {
  final field = fields[name];
  if (field is! Map) return null;
  return field['value'];
}
