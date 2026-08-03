import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ninety_nine_seller_mvp/services/google_ai_connection_service.dart';

void main() {
  test(
    'configured Gemini models must list generateContent capability',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final requestSeen = Completer<void>();
      server.listen((request) async {
        expect(request.method, 'GET');
        expect(
          await request.fold<int>(0, (sum, bytes) => sum + bytes.length),
          0,
        );
        request.response
          ..statusCode = HttpStatus.ok
          ..headers.contentType = ContentType.json
          ..write(
            jsonEncode({
              'models': [
                {
                  'name': 'models/gemini-3.1-flash-lite',
                  'supportedGenerationMethods': ['generateContent'],
                },
                {
                  'name': 'models/gemini-2.5-flash-lite',
                  'supportedGenerationMethods': ['generateContent'],
                },
              ],
            }),
          );
        await request.response.close();
        requestSeen.complete();
      });
      final service = GoogleAiConnectionService(
        endpoint: Uri.parse('http://127.0.0.1:${server.port}/v1beta/models'),
        allowInsecureLoopbackForTests: true,
      );

      await service.verify('AQ-test-google-key-123456789012345678901234');
      await requestSeen.future;
    },
  );

  test('a listed model without generateContent is rejected safely', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) async {
      request.response
        ..statusCode = HttpStatus.ok
        ..headers.contentType = ContentType.json
        ..write('{"models":[]}');
      await request.response.close();
    });
    final service = GoogleAiConnectionService(
      endpoint: Uri.parse('http://127.0.0.1:${server.port}/v1beta/models'),
      allowInsecureLoopbackForTests: true,
    );

    await expectLater(
      service.verify('AQ-test-google-key-123456789012345678901234'),
      throwsA(
        isA<GoogleAiConnectionException>().having(
          (error) => error.message,
          'message',
          isNot(contains('AQ-test')),
        ),
      ),
    );
  });
}
