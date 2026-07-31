import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ninety_nine_seller_mvp/config/hybrid_boundary_config.dart';
import 'package:ninety_nine_seller_mvp/models/hybrid_boundary.dart';
import 'package:ninety_nine_seller_mvp/services/boundary_ai_api.dart';

void main() {
  test('sends low-detail structured requests without persistence', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final received = <String, Object?>{};
    final handled = server.first.then((request) async {
      received['authorization'] = request.headers.value(
        HttpHeaders.authorizationHeader,
      );
      received['body'] = jsonDecode(await utf8.decoder.bind(request).join());
      request.response
        ..statusCode = HttpStatus.ok
        ..headers.contentType = ContentType.json
        ..write(
          jsonEncode({
            'output': [
              {
                'type': 'message',
                'content': [
                  {
                    'type': 'output_text',
                    'text': jsonEncode({
                      'boundaryId': 'boundary-test',
                      'decision': 'new_product',
                      'confidence': 0.9,
                      'reasonCode': 'new_front_view',
                    }),
                  },
                ],
              },
            ],
            'usage': {'input_tokens': 42, 'output_tokens': 9},
          }),
        );
      await request.response.close();
    });
    final api = OpenAiBoundaryApi(
      endpoint: Uri.parse('http://127.0.0.1:${server.port}/v1/responses'),
      allowInsecureLoopbackForTests: true,
    );
    const apiKey = 'sk-local-test-boundary-abcdefghijklmnopqrstuvwxyz123456';

    final response = await api.classify(
      const BoundaryAiRequest(
        boundaryId: 'boundary-test',
        localDecision: ProductBoundaryDecision.sameProduct,
        model: HybridBoundaryConfig.defaultModel,
        images: [
          BoundaryAiImage(id: 'before-1', jpegBytes: [1, 2, 3]),
          BoundaryAiImage(id: 'after-1', jpegBytes: [4, 5, 6]),
        ],
      ),
      apiKey: apiKey,
    );
    await handled;

    expect(response.inputTokens, 42);
    expect(response.outputTokens, 9);
    expect(received['authorization'], 'Bearer $apiKey');
    final body = received['body']! as Map<String, dynamic>;
    expect(body['store'], isFalse);
    expect(body['model'], HybridBoundaryConfig.defaultModel);
    expect(body['max_output_tokens'], HybridBoundaryConfig.maximumOutputTokens);
    final input = body['input']! as List<dynamic>;
    final content =
        (input.single as Map<String, dynamic>)['content']! as List<dynamic>;
    final images = content
        .whereType<Map<String, dynamic>>()
        .where((item) => item['type'] == 'input_image')
        .toList();
    expect(images, hasLength(2));
    expect(
      images.every(
        (image) => image['detail'] == HybridBoundaryConfig.imageDetail,
      ),
      isTrue,
    );
    final format =
        ((body['text'] as Map<String, dynamic>)['format']
            as Map<String, dynamic>);
    expect(format['type'], 'json_schema');
    expect(format['strict'], isTrue);
  });

  test(
    'rejects non-OpenAI production endpoints before sending a key',
    () async {
      final api = OpenAiBoundaryApi(
        endpoint: Uri.parse('https://example.com/v1/responses'),
      );

      await expectLater(
        api.classify(
          const BoundaryAiRequest(
            boundaryId: 'boundary-test',
            localDecision: ProductBoundaryDecision.sameProduct,
            model: HybridBoundaryConfig.defaultModel,
            images: [],
          ),
          apiKey: 'sk-local-test-boundary-abcdefghijklmnopqrstuvwxyz123456',
        ),
        throwsA(isA<BoundaryAiException>()),
      );
    },
  );
}
