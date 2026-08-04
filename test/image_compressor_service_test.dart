import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:ninety_nine_seller_mvp/services/image_processing/image_compressor_service.dart';
import 'package:ninety_nine_seller_mvp/services/openrouter/unified_llm_client.dart';

Uint8List _jpeg({required int width, required int height, int quality = 100}) {
  final image = img.Image(width: width, height: height);
  for (var y = 0; y < height; y++) {
    for (var x = 0; x < width; x++) {
      image.setPixelRgb(x, y, x % 256, y % 256, (x + y) % 256);
    }
  }
  return Uint8List.fromList(img.encodeJpg(image, quality: quality));
}

void main() {
  const compressor = ImageCompressorService();

  test('returns the exact original instance for non-image bytes', () async {
    final bytes = Uint8List.fromList(const [1, 2, 3]);
    final result = await compressor.compress(bytes);
    expect(identical(result, bytes), isTrue);
  });

  test('downsizes a large photo to the max dimension preserving ratio',
      () async {
    final original = _jpeg(width: 2000, height: 1500);
    final result = await compressor.compress(original);
    final decoded = img.decodeImage(result)!;
    expect(decoded.width, 1024);
    expect(decoded.height, 768);
    expect(result.length, lessThan(original.length));
  });

  test('leaves a small photo untouched when re-encoding cannot save bytes',
      () async {
    final original = _jpeg(width: 64, height: 64, quality: 5);
    final result = await compressor.compress(original);
    expect(identical(result, original), isTrue);
  });

  test('keeps the aspect ratio when only one side exceeds the max', () async {
    final original = _jpeg(width: 300, height: 2048);
    final decoded = img.decodeImage(await compressor.compress(original))!;
    expect(decoded.width, 150);
    expect(decoded.height, 1024);
  });

  test('UnifiedLlmClient sends compressed image bytes for vision requests',
      () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final received = <Object?>[];
    final handled = server.first.then((request) async {
      final body =
          jsonDecode(await utf8.decoder.bind(request).join()) as Map;
      final message =
          (body['messages'] as List).single as Map<String, dynamic>;
      received.addAll(message['content'] as List);
      request.response
        ..statusCode = HttpStatus.ok
        ..headers.contentType = ContentType.json
        ..write(
          jsonEncode({
            'choices': [
              {'message': {'content': '[]'}},
            ],
          }),
        );
      await request.response.close();
    });

    final client = UnifiedLlmClient(
      endpoint: Uri.parse(
        'http://127.0.0.1:${server.port}/v1/chat/completions',
      ),
      allowInsecureLoopbackForTests: true,
    );
    final original = _jpeg(width: 2048, height: 2048);
    await client.complete(
      apiKey: 'sk-or-v1-test-local-key-abcdefghijklmnopqrstuvwxyz',
      request: UnifiedLlmRequest(
        model: 'google/gemini-2.5-flash',
        messages: [
          UnifiedLlmMessage(
            role: UnifiedLlmRole.user,
            text: 'photo',
            images: [UnifiedLlmImagePart(id: 'p', jpegBytes: original)],
          ),
        ],
      ),
    );
    await handled;

    final imageUrl = received
        .whereType<Map<String, dynamic>>()
        .firstWhere((item) => item['type'] == 'image_url')['image_url']
        as Map;
    final payload = (imageUrl['url'] as String).split(',').last;
    final transmitted = Uint8List.fromList(base64Decode(payload));
    expect(transmitted.length, lessThan(original.length));
    final decoded = img.decodeImage(transmitted)!;
    expect(decoded.width, 1024);
    expect(decoded.height, 1024);
  });
}
