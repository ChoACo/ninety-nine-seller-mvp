import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ninety_nine_seller_mvp/services/openai_connection_service.dart';

void main() {
  test(
    'credential check sends only an authenticated GET with no body',
    () async {
      const apiKey = 'sk-local-test-connection-abcdefghijklmnopqrstuvwxyz';
      final requestSeen = Completer<void>();
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      server.listen((request) async {
        expect(request.method, 'GET');
        expect(request.uri.path, '/v1/models');
        expect(
          request.headers.value(HttpHeaders.authorizationHeader),
          'Bearer $apiKey',
        );
        expect(
          await request.fold<int>(0, (total, bytes) => total + bytes.length),
          0,
        );
        request.response.statusCode = HttpStatus.ok;
        request.response.headers.contentType = ContentType.json;
        request.response.write('{"data":[{"id":"gpt-5-mini"}]}');
        await request.response.close();
        requestSeen.complete();
      });
      final service = OpenAiConnectionService(
        endpoint: Uri.parse('http://127.0.0.1:${server.port}/v1/models'),
        allowInsecureLoopbackForTests: true,
      );

      await service.verify(apiKey);
      await requestSeen.future;
    },
  );

  test('server response bodies and API keys never enter exceptions', () async {
    const apiKey = 'sk-local-test-private-value-abcdefghijklmnopqrstuvwxyz';
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) async {
      request.response.statusCode = HttpStatus.unauthorized;
      request.response.write('invalid credential: $apiKey');
      await request.response.close();
    });
    final service = OpenAiConnectionService(
      endpoint: Uri.parse('http://127.0.0.1:${server.port}/v1/models'),
      allowInsecureLoopbackForTests: true,
    );

    try {
      await service.verify(apiKey);
      fail('The credential check must reject HTTP 401.');
    } on OpenAiConnectionException catch (error) {
      expect(error.toString(), isNot(contains(apiKey)));
      expect(error.toString(), isNot(contains('invalid credential')));
    }
  });
}
