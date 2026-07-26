import 'dart:async';
import 'dart:io';

import 'openai_credential_store.dart';

abstract interface class OpenAiConnectionChecker {
  Future<void> verify(String apiKey);
}

final class OpenAiConnectionException implements Exception {
  const OpenAiConnectionException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Performs only a credential check. It sends no prompt, image, or business data.
final class OpenAiConnectionService implements OpenAiConnectionChecker {
  OpenAiConnectionService({
    Uri? endpoint,
    this.allowInsecureLoopbackForTests = false,
  }) : endpoint = endpoint ?? Uri.parse('https://api.openai.com/v1/models');

  final Uri endpoint;
  final bool allowInsecureLoopbackForTests;

  @override
  Future<void> verify(
    String apiKey, {
    Duration timeout = const Duration(seconds: 15),
  }) async {
    final normalizedKey = validateOpenAiApiKey(apiKey);
    _validateEndpoint();
    final client = HttpClient()
      ..userAgent = 'NinetyNineSeller/credential-check';
    try {
      final request = await client.getUrl(endpoint).timeout(timeout);
      request.headers.set(
        HttpHeaders.authorizationHeader,
        'Bearer $normalizedKey',
      );
      request.headers.set(HttpHeaders.acceptHeader, 'application/json');
      final response = await request.close().timeout(timeout);
      await response.drain<void>().timeout(timeout);
      if (response.statusCode == HttpStatus.ok) return;
      if (response.statusCode == HttpStatus.unauthorized ||
          response.statusCode == HttpStatus.forbidden) {
        throw const OpenAiConnectionException('저장된 OpenAI API 키가 유효하지 않습니다.');
      }
      throw OpenAiConnectionException(
        'OpenAI 연결 확인에 실패했습니다. (HTTP ${response.statusCode})',
      );
    } on OpenAiConnectionException {
      rethrow;
    } on TimeoutException {
      throw const OpenAiConnectionException('OpenAI 연결 확인 시간이 초과되었습니다.');
    } on SocketException {
      throw const OpenAiConnectionException('OpenAI 서버에 연결할 수 없습니다.');
    } on HttpException {
      throw const OpenAiConnectionException('OpenAI 응답을 확인할 수 없습니다.');
    } finally {
      client.close(force: true);
    }
  }

  void _validateEndpoint() {
    final loopbackTestEndpoint =
        allowInsecureLoopbackForTests &&
        endpoint.scheme == 'http' &&
        (endpoint.host == '127.0.0.1' || endpoint.host == 'localhost');
    if (loopbackTestEndpoint) return;
    if (endpoint.scheme != 'https' ||
        endpoint.host.isEmpty ||
        endpoint.userInfo.isNotEmpty ||
        endpoint.fragment.isNotEmpty) {
      throw const OpenAiConnectionException('OpenAI 연결 주소가 올바르지 않습니다.');
    }
  }
}
