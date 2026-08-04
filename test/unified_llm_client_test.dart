import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ninety_nine_seller_mvp/services/openrouter/api_quota_monitor.dart';
import 'package:ninety_nine_seller_mvp/services/openrouter/unified_llm_client.dart';
import 'package:ninety_nine_seller_mvp/utils/cancellation_token.dart';

void main() {
  const testKey = 'sk-or-v1-test-local-key-abcdefghijklmnopqrstuvwxyz';

  tearDown(ApiQuotaMonitor.resetForTesting);

  test('sends OpenAI-style body and parses content, usage and quota headers',
      () async {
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
        ..headers.set('x-ratelimit-limit-requests', '20')
        ..headers.set('x-ratelimit-remaining-requests', '7')
        ..headers.set('x-ratelimit-reset', '1750000000')
        ..write(
          jsonEncode({
            'choices': [
              {'message': {'content': '{"ok": true}'}},
            ],
            'usage': {'prompt_tokens': 11, 'completion_tokens': 3},
          }),
        );
      await request.response.close();
    });

    final client = UnifiedLlmClient(
      endpoint: Uri.parse(
        'http://127.0.0.1:${server.port}/api/v1/chat/completions',
      ),
      allowInsecureLoopbackForTests: true,
    );
    final response = await client.complete(
      apiKey: testKey,
      request: const UnifiedLlmRequest(
        model: 'google/gemini-2.5-flash',
        messages: [
          UnifiedLlmMessage(role: UnifiedLlmRole.user, text: 'hello'),
        ],
      ),
    );
    await handled;

    expect(response.text, '{"ok": true}');
    expect(response.inputTokens, 11);
    expect(response.outputTokens, 3);
    expect(response.rateLimit.remainingRequests, 7);
    expect(response.rateLimit.limitRequests, 20);
    expect(
      response.rateLimit.resetAt,
      DateTime.fromMillisecondsSinceEpoch(1750000000 * 1000),
    );
    expect(received['authorization'], 'Bearer $testKey');
    final body = received['body']! as Map<String, dynamic>;
    expect(body['model'], 'google/gemini-2.5-flash');
    expect(body['response_format'], {'type': 'json_object'});
    final message =
        (body['messages'] as List<dynamic>).single as Map<String, dynamic>;
    expect(message['role'], 'user');
    expect(message['content'], 'hello');
  });

  test('sends vision images as base64 data urls', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    Map<String, Object?>? receivedBody;
    final handled = server.first.then((request) async {
      receivedBody = Map<String, Object?>.from(
        jsonDecode(await utf8.decoder.bind(request).join()) as Map,
      );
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
      endpoint: Uri.parse('http://127.0.0.1:${server.port}/v1/chat/completions'),
      allowInsecureLoopbackForTests: true,
    );
    await client.complete(
      apiKey: testKey,
      request: UnifiedLlmRequest(
        model: 'qwen/qwen3-vl-8b-instruct',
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
    await handled;

    final message =
        (receivedBody!['messages']! as List<dynamic>).single
            as Map<String, dynamic>;
    final content = message['content'] as List<dynamic>;
    final image = content
        .whereType<Map<String, dynamic>>()
        .firstWhere((item) => item['type'] == 'image_url');
    expect(
      (image['image_url'] as Map<String, dynamic>)['url'],
      'data:image/jpeg;base64,${base64Encode([1, 2, 3])}',
    );
  });

  test('429 surfaces a rate-limited exception with the reset window', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final handled = server.first.then((request) async {
      await utf8.decoder.bind(request).join();
      request.response
        ..statusCode = HttpStatus.tooManyRequests
        ..headers.contentType = ContentType.json
        ..headers.set('x-ratelimit-remaining-requests', '0')
        ..headers.set('x-ratelimit-reset-requests', '34')
        ..write(
          jsonEncode({
            'error': {
              'message': 'rate limited sk-or-v1-SECRETKEY1234567890abcdef',
            },
          }),
        );
      await request.response.close();
    });

    final client = UnifiedLlmClient(
      endpoint: Uri.parse('http://127.0.0.1:${server.port}/v1/chat/completions'),
      allowInsecureLoopbackForTests: true,
    );
    await expectLater(
      client.complete(
        apiKey: testKey,
        request: const UnifiedLlmRequest(
          model: 'google/gemini-2.5-flash',
          messages: [
            UnifiedLlmMessage(role: UnifiedLlmRole.user, text: 'hello'),
          ],
        ),
      ),
      throwsA(
        isA<UnifiedLlmException>()
            .having((error) => error.isRateLimited, 'isRateLimited', isTrue)
            .having(
              (error) => error.rateLimit.remainingRequests,
              'remainingRequests',
              0,
            )
            .having((error) => error.rateLimit.remainingSeconds, 'reset', 34)
            .having((error) => error.message, 'message', contains('sk-or-v1-***'))
            .having(
              (error) => error.message,
              'message',
              isNot(contains('SECRETKEY')),
            ),
      ),
    );
    await handled;
  });

  test(
    'cancelling the token aborts the in-flight HTTP request instead of only '
    'giving up on the caller-side Future',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final serverSawRequest = Completer<void>();
      final subscription = server.listen((request) {
        // Intentionally never write a response, simulating a slow/hanging
        // background AI call that keeps running unless the connection
        // itself is forcibly dropped.
        if (!serverSawRequest.isCompleted) serverSawRequest.complete();
      });
      addTearDown(subscription.cancel);

      final client = UnifiedLlmClient(
        endpoint: Uri.parse(
          'http://127.0.0.1:${server.port}/v1/chat/completions',
        ),
        allowInsecureLoopbackForTests: true,
      );
      final token = CancellationToken();
      final future = client.complete(
        apiKey: testKey,
        request: const UnifiedLlmRequest(
          model: 'google/gemini-2.5-flash',
          messages: [
            UnifiedLlmMessage(role: UnifiedLlmRole.user, text: 'hello'),
          ],
        ),
        cancellationToken: token,
      );

      await serverSawRequest.future;
      expect(token.isCancelled, isFalse);
      token.cancel();

      await expectLater(future, throwsA(isA<OperationCancelledException>()));
    },
    timeout: const Timeout(Duration(seconds: 10)),
  );

  test('fetchCreditSnapshot GETs /api/v1/key and parses credit fields',
      () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final handled = server.first.then((request) async {
      expect(request.uri.path, '/api/v1/key');
      expect(
        request.headers.value(HttpHeaders.authorizationHeader),
        'Bearer $testKey',
      );
      request.response
        ..statusCode = HttpStatus.ok
        ..headers.contentType = ContentType.json
        ..write(
          jsonEncode({
            'data': {
              'label': 'main',
              'limit': 100,
              'limit_remaining': 87.66,
              'usage': 12.34,
              'is_free_tier': false,
            },
          }),
        );
      await request.response.close();
    });

    final client = UnifiedLlmClient(
      endpoint: Uri.parse(
        'http://127.0.0.1:${server.port}/api/v1/chat/completions',
      ),
      allowInsecureLoopbackForTests: true,
    );
    final credit = await client.fetchCreditSnapshot(apiKey: testKey);
    await handled;

    expect(credit.remaining, 87.66);
    expect(credit.limit, 100);
    expect(credit.usage, 12.34);
    expect(credit.isFreeTier, isFalse);
    expect(credit.label, 'main');
    expect(credit.hasCreditInfo, isTrue);
  });

  test('fetchCreditSnapshot surfaces an invalid key as a failure', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.first.then((request) async {
      request.response
        ..statusCode = HttpStatus.unauthorized
        ..headers.contentType = ContentType.json
        ..write(jsonEncode({'error': {'message': 'Invalid API key'}}));
      await request.response.close();
    });

    final client = UnifiedLlmClient(
      endpoint: Uri.parse(
        'http://127.0.0.1:${server.port}/api/v1/chat/completions',
      ),
      allowInsecureLoopbackForTests: true,
    );
    await expectLater(
      client.fetchCreditSnapshot(apiKey: testKey),
      throwsA(
        isA<UnifiedLlmException>()
            .having((e) => e.statusCode, 'statusCode', HttpStatus.unauthorized),
      ),
    );
  });
}
