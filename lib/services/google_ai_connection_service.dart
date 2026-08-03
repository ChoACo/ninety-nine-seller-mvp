import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../config/ai_model_policy.dart';
import '../config/hybrid_boundary_config.dart';
import '../config/product_visual_fact_config.dart';
import '../models/ai_model_availability.dart';
import 'openai_credential_store.dart';

abstract interface class GoogleAiConnectionChecker {
  Future<void> verify(String apiKey);
}

abstract interface class GoogleAiModelAvailabilityChecker {
  Future<AiModelAvailabilityReport> inspectModels(String apiKey);
}

final class GoogleAiConnectionException implements Exception {
  const GoogleAiConnectionException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Checks only the model catalogue. No product text or image is transmitted.
final class GoogleAiConnectionService
    implements GoogleAiConnectionChecker, GoogleAiModelAvailabilityChecker {
  GoogleAiConnectionService({
    Uri? endpoint,
    this.allowInsecureLoopbackForTests = false,
  }) : endpoint =
           endpoint ??
           Uri.parse('https://generativelanguage.googleapis.com/v1beta/models');

  final Uri endpoint;
  final bool allowInsecureLoopbackForTests;

  @override
  Future<void> verify(
    String apiKey, {
    Duration timeout = const Duration(seconds: 15),
  }) async {
    final key = validateGoogleAiApiKey(apiKey);
    final loopback =
        allowInsecureLoopbackForTests &&
        endpoint.scheme == 'http' &&
        (endpoint.host == '127.0.0.1' || endpoint.host == 'localhost');
    if (!loopback &&
        (endpoint.scheme != 'https' ||
            endpoint.host != 'generativelanguage.googleapis.com' ||
            endpoint.userInfo.isNotEmpty ||
            endpoint.fragment.isNotEmpty)) {
      throw const GoogleAiConnectionException('Google AI 연결 주소가 올바르지 않습니다.');
    }
    final client = HttpClient()
      ..userAgent = 'NinetyNineSeller/credential-check';
    try {
      final request = await client.getUrl(endpoint).timeout(timeout);
      request.headers.set('x-goog-api-key', key);
      request.headers.set(HttpHeaders.acceptHeader, 'application/json');
      final response = await request.close().timeout(timeout);
      final body = await utf8.decoder.bind(response).join().timeout(timeout);
      if (response.statusCode == HttpStatus.ok) {
        final report = _parseModels(body);
        if (report.allAvailable) return;
        final unavailable = report.models
            .where((item) => !item.available)
            .map((item) => item.model)
            .join(', ');
        throw GoogleAiConnectionException(
          '현재 계정에서 다음 Gemini 모델의 generateContent 사용을 확인하지 못했습니다: $unavailable',
        );
      }
      if (response.statusCode == HttpStatus.unauthorized ||
          response.statusCode == HttpStatus.forbidden) {
        throw const GoogleAiConnectionException(
          '저장된 Google AI API 키가 유효하지 않습니다.',
        );
      }
      throw GoogleAiConnectionException(
        'Google AI 연결 확인에 실패했습니다. (HTTP ${response.statusCode})',
      );
    } on GoogleAiConnectionException {
      rethrow;
    } on TimeoutException {
      throw const GoogleAiConnectionException('Google AI 연결 확인 시간이 초과되었습니다.');
    } on SocketException {
      throw const GoogleAiConnectionException('Google AI 서버에 연결할 수 없습니다.');
    } on FormatException {
      throw const GoogleAiConnectionException(
        'Google AI 모델 목록 응답을 확인할 수 없습니다.',
      );
    } finally {
      client.close(force: true);
    }
  }

  @override
  Future<AiModelAvailabilityReport> inspectModels(String apiKey) async {
    await verify(apiKey);
    // verify has already validated the complete configured set. Returning the
    // same deterministic report avoids a second network request.
    return AiModelAvailabilityReport([
      for (final model in _configuredModels)
        AiModelAvailability(
          provider: AiProvider.google,
          model: model,
          available: true,
          requiredApi: 'generateContent',
        ),
    ]);
  }

  static List<String> get _configuredModels => <String>{
    HybridBoundaryConfig.model,
    ProductVisualFactConfig.model,
  }.toList(growable: false);

  static AiModelAvailabilityReport _parseModels(String body) {
    final decoded = jsonDecode(body);
    final values = decoded is Map ? decoded['models'] : null;
    if (values is! List) throw const FormatException('models missing');
    final available = <String>{};
    for (final value in values) {
      if (value is! Map) continue;
      final name = value['name']?.toString();
      final methods = value['supportedGenerationMethods'];
      if (name != null &&
          methods is List &&
          methods.any((method) => method.toString() == 'generateContent')) {
        available.add(name.replaceFirst('models/', ''));
      }
    }
    return AiModelAvailabilityReport([
      for (final rawModel in _configuredModels)
        AiModelAvailability(
          provider: AiProvider.google,
          model: AiModelPolicy.validateProviderModel(
            rawModel,
            AiProvider.google,
          ),
          available: available.contains(rawModel),
          requiredApi: 'generateContent',
        ),
    ]);
  }
}
