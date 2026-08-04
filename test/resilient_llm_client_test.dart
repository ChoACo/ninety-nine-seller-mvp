import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ninety_nine_seller_mvp/services/openrouter/api_quota_monitor.dart';
import 'package:ninety_nine_seller_mvp/services/openrouter/resilient_llm_client.dart';
import 'package:ninety_nine_seller_mvp/services/openrouter/unified_llm_client.dart';

const _testKey = 'sk-or-v1-test-local-key-abcdefghijklmnopqrstuvwxyz';

void _rateLimitResponse(HttpResponse response) {
  response
    ..statusCode = HttpStatus.tooManyRequests
    ..headers.contentType = ContentType.json
    ..headers.set('x-ratelimit-remaining-requests', '0')
    ..headers.set('x-ratelimit-reset-requests', '5')
    ..write(jsonEncode({'error': {'message': 'rate limited'}}));
}

void _okResponse(HttpResponse response, String content) {
  response
    ..statusCode = HttpStatus.ok
    ..headers.contentType = ContentType.json
    ..headers.set('x-ratelimit-remaining-requests', '5')
    ..write(
      jsonEncode({
        'choices': [
          {'message': {'content': content}},
        ],
        'usage': {'prompt_tokens': 3, 'completion_tokens': 2},
      }),
    );
}

Future<ResilientLlmClient> _clientFor(
  HttpServer server,
  ApiQuotaMonitor monitor, {
  List<String>? fallbackModels,
  List<String>? visionFallbackModels,
}) async {
  return ResilientLlmClient(
    client: UnifiedLlmClient(
      endpoint: Uri.parse('http://127.0.0.1:${server.port}/v1/chat/completions'),
      allowInsecureLoopbackForTests: true,
      quotaMonitor: monitor,
    ),
    quotaMonitor: monitor,
    fallbackModels: fallbackModels ?? const ['fallback-model-a'],
    visionFallbackModels: visionFallbackModels ?? const ['vision-fallback-a'],
  );
}

void main() {
  test('retries a rate-limited primary on a fallback model', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final modelsSeen = <String>[];
    server.listen((request) async {
      final body = Map<String, Object?>.from(
        jsonDecode(await utf8.decoder.bind(request).join()) as Map,
      );
      final model = body['model'] as String;
      modelsSeen.add(model);
      if (model == 'primary-model') {
        _rateLimitResponse(request.response);
      } else {
        _okResponse(request.response, '{"ok": true}');
      }
      await request.response.close();
    });

    final monitor = ApiQuotaMonitor();
    addTearDown(monitor.dispose);
    final client = await _clientFor(server, monitor);

    final response = await client.complete(
      apiKey: _testKey,
      request: const UnifiedLlmRequest(
        model: 'primary-model',
        messages: [
          UnifiedLlmMessage(role: UnifiedLlmRole.user, text: 'hello'),
        ],
      ),
    );

    expect(response.text, '{"ok": true}');
    expect(modelsSeen, <String>['primary-model', 'fallback-model-a']);
    expect(monitor.fallbackUsedCount, 1);
    expect(monitor.lastFallbackModel, 'fallback-model-a');
    expect(monitor.isPaused, isTrue);
    expect(monitor.rateLimitHitCount, 1);
  });

  test('skips fallback when the primary succeeds', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final modelsSeen = <String>[];
    server.listen((request) async {
      final body = Map<String, Object?>.from(
        jsonDecode(await utf8.decoder.bind(request).join()) as Map,
      );
      modelsSeen.add(body['model'] as String);
      _okResponse(request.response, '{"ok": true}');
      await request.response.close();
    });

    final monitor = ApiQuotaMonitor();
    addTearDown(monitor.dispose);
    final client = await _clientFor(server, monitor);

    final response = await client.complete(
      apiKey: _testKey,
      request: const UnifiedLlmRequest(
        model: 'primary-model',
        messages: [
          UnifiedLlmMessage(role: UnifiedLlmRole.user, text: 'hello'),
        ],
      ),
    );

    expect(response.text, '{"ok": true}');
    expect(modelsSeen, <String>['primary-model']);
    expect(monitor.fallbackUsedCount, 0);
    expect(monitor.isPaused, isFalse);
  });

  test('throws the 429 after every candidate is exhausted and pauses', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final modelsSeen = <String>[];
    server.listen((request) async {
      final body = Map<String, Object?>.from(
        jsonDecode(await utf8.decoder.bind(request).join()) as Map,
      );
      modelsSeen.add(body['model'] as String);
      _rateLimitResponse(request.response);
      await request.response.close();
    });

    final monitor = ApiQuotaMonitor();
    addTearDown(monitor.dispose);
    final client = await _clientFor(
      server,
      monitor,
      fallbackModels: const ['fallback-model-a', 'fallback-model-b'],
    );

    await expectLater(
      client.complete(
        apiKey: _testKey,
        request: const UnifiedLlmRequest(
          model: 'primary-model',
          messages: [
            UnifiedLlmMessage(role: UnifiedLlmRole.user, text: 'hello'),
          ],
        ),
      ),
      throwsA(
        isA<UnifiedLlmException>()
            .having((error) => error.isRateLimited, 'isRateLimited', isTrue),
      ),
    );

    expect(modelsSeen, <String>[
      'primary-model',
      'fallback-model-a',
      'fallback-model-b',
    ]);
    expect(monitor.isPaused, isTrue);

    var resumed = false;
    final waiter = monitor.waitWhilePaused().then((_) => resumed = true);
    await Future<void>.delayed(const Duration(milliseconds: 120));
    expect(resumed, isFalse);
    monitor.resume();
    await waiter;
    expect(resumed, isTrue);
  });

  test('vision requests route through vision fallbacks only', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final modelsSeen = <String>[];
    server.listen((request) async {
      final body = Map<String, Object?>.from(
        jsonDecode(await utf8.decoder.bind(request).join()) as Map,
      );
      final model = body['model'] as String;
      modelsSeen.add(model);
      if (model == 'primary-model') {
        _rateLimitResponse(request.response);
      } else {
        _okResponse(request.response, '{"ok": true}');
      }
      await request.response.close();
    });

    final monitor = ApiQuotaMonitor();
    addTearDown(monitor.dispose);
    final client = await _clientFor(
      server,
      monitor,
      fallbackModels: const ['text-fallback-a'],
      visionFallbackModels: const ['vision-fallback-a'],
    );

    final response = await client.complete(
      apiKey: _testKey,
      request: UnifiedLlmRequest(
        model: 'primary-model',
        messages: [
          UnifiedLlmMessage(
            role: UnifiedLlmRole.user,
            text: 'photo-1',
            images: [
              UnifiedLlmImagePart(
                id: 'photo-1',
                jpegBytes: Uint8List.fromList(const [1, 2, 3]),
              ),
            ],
          ),
        ],
      ),
    );

    expect(response.text, '{"ok": true}');
    expect(modelsSeen, <String>['primary-model', 'vision-fallback-a']);
    expect(monitor.lastFallbackModel, 'vision-fallback-a');
  });

  test('propagates a non-rate-limit error without trying fallbacks', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final modelsSeen = <String>[];
    server.listen((request) async {
      final body = Map<String, Object?>.from(
        jsonDecode(await utf8.decoder.bind(request).join()) as Map,
      );
      modelsSeen.add(body['model'] as String);
      request.response
        ..statusCode = HttpStatus.internalServerError
        ..headers.contentType = ContentType.json
        ..write(jsonEncode({'error': {'message': 'boom'}}));
      await request.response.close();
    });

    final monitor = ApiQuotaMonitor();
    addTearDown(monitor.dispose);
    final client = await _clientFor(server, monitor);

    await expectLater(
      client.complete(
        apiKey: _testKey,
        request: const UnifiedLlmRequest(
          model: 'primary-model',
          messages: [
            UnifiedLlmMessage(role: UnifiedLlmRole.user, text: 'hello'),
          ],
        ),
      ),
      throwsA(
        isA<UnifiedLlmException>()
            .having((error) => error.isRateLimited, 'isRateLimited', isFalse),
      ),
    );

    expect(modelsSeen, <String>['primary-model']);
    expect(monitor.isPaused, isFalse);
    expect(monitor.fallbackUsedCount, 0);
  });
}
