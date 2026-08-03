import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../config/ai_model_policy.dart';
import '../config/product_auto_fill_config.dart';
import '../models/ai_model_availability.dart';
import 'openai_credential_store.dart';

abstract interface class OpenAiConnectionChecker {
  Future<void> verify(String apiKey);
}

abstract interface class OpenAiModelAvailabilityChecker {
  Future<AiModelAvailabilityReport> inspectModels(String apiKey);
}

final class OpenAiConnectionException implements Exception {
  const OpenAiConnectionException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Performs only a credential check. It sends no prompt, image, or business data.
final class OpenAiConnectionService
    implements OpenAiConnectionChecker, OpenAiModelAvailabilityChecker {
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
      final body = await utf8.decoder.bind(response).join().timeout(timeout);
      if (response.statusCode == HttpStatus.ok) {
        final report = _parseModels(body);
        if (report.allAvailable) return;
        throw OpenAiConnectionException(
          '현재 계정에서 ${ProductAutoFillConfig.model} 모델의 Responses API 사용을 확인하지 못했습니다.',
        );
      }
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
    } on FormatException {
      throw const OpenAiConnectionException('OpenAI 모델 목록 응답을 확인할 수 없습니다.');
    } on HttpException {
      throw const OpenAiConnectionException('OpenAI 응답을 확인할 수 없습니다.');
    } finally {
      client.close(force: true);
    }
  }

  @override
  Future<AiModelAvailabilityReport> inspectModels(String apiKey) async {
    await verify(apiKey);
    return AiModelAvailabilityReport([
      AiModelAvailability(
        provider: AiProvider.openAi,
        model: ProductAutoFillConfig.model,
        available: true,
        requiredApi: 'Responses API',
      ),
    ]);
  }

  static AiModelAvailabilityReport _parseModels(String body) {
    final decoded = jsonDecode(body);
    final values = decoded is Map ? decoded['data'] : null;
    if (values is! List) throw const FormatException('data missing');
    final ids = <String>{
      for (final value in values)
        if (value is Map && value['id'] is String) value['id'] as String,
    };
    final model = AiModelPolicy.validateProviderModel(
      ProductAutoFillConfig.model,
      AiProvider.openAi,
    );
    final descriptor = AiModelPolicy.verifiedModels[model];
    return AiModelAvailabilityReport([
      AiModelAvailability(
        provider: AiProvider.openAi,
        model: model,
        available:
            ids.contains(model) && descriptor?.supportsRequiredApi == true,
        requiredApi: 'Responses API',
      ),
    ]);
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
