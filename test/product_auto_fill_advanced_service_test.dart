import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ninety_nine_seller_mvp/services/product_auto_fill_advanced_service.dart';

void main() {
  const apiKey = 'sk-local-test-autofill-abcdefghijklmnopqrstuvwxyz123456';

  test('photo role selection is bounded and uses no search tool', () async {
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
                      'overallPhotoId': 'photo-2',
                      'brandPhotoId': 'photo-4',
                      'sizePhotoId': 'photo-5',
                    }),
                  },
                ],
              },
            ],
          }),
        );
      await request.response.close();
    });
    final api = OpenAiProductAutoFillAdvancedApi(
      endpoint: Uri.parse('http://127.0.0.1:${server.port}/v1/responses'),
      allowInsecureLoopbackForTests: true,
    );

    final selection = await api.selectPhotoRoles(
      ProductPhotoRoleSelectionRequest(
        productGroupId: 'group-1',
        model: 'test-model',
        contactSheetJpegBytes: Uint8List.fromList([1, 2, 3]),
        photoIds: const ['photo-1', 'photo-2', 'photo-3', 'photo-4', 'photo-5'],
      ),
      apiKey: apiKey,
    );
    await handled;

    expect(selection.overallPhotoId, 'photo-2');
    expect(selection.brandPhotoId, 'photo-4');
    expect(selection.sizePhotoId, 'photo-5');
    expect(received['authorization'], 'Bearer $apiKey');
    final body = received['body']! as Map<String, dynamic>;
    expect(body['store'], isFalse);
    expect(body.containsKey('tools'), isFalse);
    final input = body['input']! as List<dynamic>;
    final user = input.last as Map<String, dynamic>;
    final images = (user['content'] as List<dynamic>)
        .whereType<Map<String, dynamic>>()
        .where((entry) => entry['type'] == 'input_image')
        .toList();
    expect(images, hasLength(1));
    expect(images.single['detail'], 'high');
    final format =
        (body['text'] as Map<String, dynamic>)['format']
            as Map<String, dynamic>;
    expect(format['strict'], isTrue);
  });

  test(
    'targeted recovery returns only verified brand and size fields',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final received = <String, Object?>{};
      final handled = server.first.then((request) async {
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
                        'productGroupId': 'group-1',
                        'brand': 'eider',
                        'rawBrand': 'eider',
                        'normalizedSize': 'L',
                        'rawSize': '호칭: L',
                        'fieldConfidences': {
                          'brand': 0.98,
                          'rawSize': 0.99,
                          'normalizedSize': 0.98,
                        },
                      }),
                    },
                  ],
                },
              ],
            }),
          );
        await request.response.close();
      });
      final api = OpenAiProductAutoFillAdvancedApi(
        endpoint: Uri.parse('http://127.0.0.1:${server.port}/v1/responses'),
        allowInsecureLoopbackForTests: true,
      );

      final result = await api.recoverMissingFields(
        ProductAutoFillRecoveryRequest(
          productGroupId: 'group-1',
          model: 'test-model',
          images: [
            ProductAutoFillRecoveryImage(
              id: 'photo-4-brand',
              jpegBytes: Uint8List.fromList([1, 2, 3]),
            ),
            ProductAutoFillRecoveryImage(
              id: 'photo-5-size',
              jpegBytes: Uint8List.fromList([4, 5, 6]),
            ),
          ],
          recoverBrand: true,
          recoverSize: true,
          userContext: '',
        ),
        apiKey: apiKey,
      );
      await handled;

      expect(result.brand, 'eider');
      expect(result.rawBrand, 'eider');
      expect(result.normalizedSize, 'L');
      expect(result.rawSize, '호칭: L');
      expect(result.fieldConfidences['normalizedSize'], 0.98);
      final body = received['body']! as Map<String, dynamic>;
      expect(body['store'], isFalse);
      expect(body.containsKey('tools'), isFalse);
      final user =
          (body['input'] as List<dynamic>).last as Map<String, dynamic>;
      final images = (user['content'] as List<dynamic>)
          .whereType<Map<String, dynamic>>()
          .where((entry) => entry['type'] == 'input_image')
          .toList();
      expect(images, hasLength(2));
      expect(images.every((image) => image['detail'] == 'high'), isTrue);
    },
  );
}
