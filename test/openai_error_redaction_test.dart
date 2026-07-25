import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ninety_nine_seller_mvp/services/direct_openai_client.dart';
import 'package:ninety_nine_seller_mvp/services/openai_credential_store.dart';
import 'package:ninety_nine_seller_mvp/services/seller_ai_gateway.dart';

void main() {
  test('화면용 오류 문자열에서 키와 인증 토큰 값을 제거한다', () {
    final apiKey = <String>[
      'sk',
      'proj',
      'sensitive-key-abcdefghijklmnopqrstuvwxyz123456',
    ].join('-');
    const bearerToken = 'bearer-sensitive-token';
    const accessToken = 'access-sensitive-token';
    const refreshToken = 'refresh-sensitive-token';

    final redacted = redactSensitiveText(
      'api_key="$apiKey", Authorization: Bearer $bearerToken; '
      'access_token=$accessToken&refresh-token=$refreshToken',
    );

    for (final secret in <String>[
      apiKey,
      bearerToken,
      accessToken,
      refreshToken,
    ]) {
      expect(redacted, isNot(contains(secret)));
    }
    expect(redacted, contains('api_key=***'));
    expect(redacted, contains('Authorization: ***'));
  });

  test('OpenAI가 키를 오류에 반사해도 예외 진단에는 code와 type만 남긴다', () async {
    final apiKey = <String>[
      'sk',
      'proj',
      'reflected-key-abcdefghijklmnopqrstuvwxyz123456',
    ].join('-');
    final directory = await Directory.systemTemp.createTemp(
      'openai_error_redaction_',
    );
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final serverDone = Completer<void>();
    unawaited(() async {
      try {
        await for (final request in server) {
          final authorization = request.headers.value(
            HttpHeaders.authorizationHeader,
          );
          await request.drain<void>();
          request.response
            ..statusCode = HttpStatus.badRequest
            ..headers.contentType = ContentType.json
            ..write(
              jsonEncode(<String, Object?>{
                'error': <String, Object?>{
                  'type': 'invalid_request_error',
                  'code': 'invalid_api_key',
                  'message': 'api_key="$apiKey"; authorization=$authorization',
                },
              }),
            );
          await request.response.close();
        }
        serverDone.complete();
      } catch (error, stackTrace) {
        serverDone.completeError(error, stackTrace);
      }
    }());

    try {
      final image = File('${directory.path}${Platform.pathSeparator}photo.jpg');
      await image.writeAsBytes(<int>[0xff, 0xd8, 0xff, 0xd9]);
      final client = DirectOpenAiClient(
        apiKey: apiKey,
        responsesUri: Uri.parse('http://127.0.0.1:${server.port}/v1/responses'),
        allowInsecureLoopbackForTesting: true,
      );
      final session = await client.createAnalysisSession(
        workItemId: 'redaction-test',
        photoCount: 1,
      );
      await client.uploadAnalysisImage(
        sessionId: session['sessionId']! as String,
        slot: 0,
        file: image,
      );

      try {
        await client.runAnalysis(
          sessionId: session['sessionId']! as String,
          idempotencyKey: 'redaction-test',
        );
        fail('OpenAI 오류가 예외로 변환되어야 합니다.');
      } on SellerAiGatewayException catch (error) {
        final exceptionText = '$error ${error.cause}';
        expect(exceptionText, isNot(contains(apiKey)));
        expect(exceptionText, isNot(contains('Bearer $apiKey')));
        expect(
          error.cause,
          'type=invalid_request_error · code=invalid_api_key',
        );
      }
    } finally {
      await server.close(force: true);
      await serverDone.future;
      await directory.delete(recursive: true);
    }
  });
}
