// ignore_for_file: curly_braces_in_flow_control_structures

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../../config/openrouter_ai_config.dart';
import '../../utils/cancellation_token.dart';
import '../image_processing/image_compressor_service.dart';
import 'openrouter_credential_store.dart';
import 'api_quota_monitor.dart';

enum UnifiedLlmRole { system, user, assistant }

final class UnifiedLlmImagePart {
  const UnifiedLlmImagePart({required this.id, required this.jpegBytes});

  final String id;
  final Uint8List jpegBytes;
}

final class UnifiedLlmMessage {
  const UnifiedLlmMessage({
    required this.role,
    required this.text,
    this.images = const <UnifiedLlmImagePart>[],
  });

  final UnifiedLlmRole role;
  final String text;
  final List<UnifiedLlmImagePart> images;

  bool get isVision => images.isNotEmpty;

  Object toRequestBody() {
    final roleKey = switch (role) {
      UnifiedLlmRole.system => 'system',
      UnifiedLlmRole.user => 'user',
      UnifiedLlmRole.assistant => 'assistant',
    };
    final content = isVision
        ? <Object>[
            {'type': 'text', 'text': text},
            for (final image in images)
              <String, Object?>{
                'type': 'image_url',
                'image_url': <String, String>{
                  'url':
                      'data:image/jpeg;base64,${base64Encode(image.jpegBytes)}',
                },
              },
          ]
        : text;
    return <String, Object>{'role': roleKey, 'content': content};
  }
}

/// One normalized request body. Only the model name changes per pipeline stage;
/// every stage shares this client and the single master key.
final class UnifiedLlmRequest {
  const UnifiedLlmRequest({
    required this.model,
    required this.messages,
    this.temperature = OpenRouterAiConfig.defaultTemperature,
    this.maxTokens = OpenRouterAiConfig.maximumOutputTokens,
  });

  final String model;
  final List<UnifiedLlmMessage> messages;
  final double temperature;
  final int maxTokens;

  /// True when any message carries image bytes. Fallback routing must pick a
  /// vision-capable model for these requests.
  bool get isVision => messages.any((message) => message.isVision);

  Map<String, Object?> toBody() => <String, Object?>{
    'model': model,
    'temperature': temperature,
    'max_tokens': maxTokens,
    'response_format': {'type': 'json_object'},
    'messages': [
      for (final message in messages) message.toRequestBody(),
    ],
  };
}

/// OpenRouter rate-limit headers extracted from every HTTP response. The quota
/// dashboard (ApiStatusWidget) and the 429 pause/resume relay consume this.
final class LlmRateLimitSnapshot {
  const LlmRateLimitSnapshot({
    this.limitRequests,
    this.remainingRequests,
    this.limitTokens,
    this.remainingTokens,
    this.resetAt,
    this.remainingSeconds,
  });

  final int? limitRequests;
  final int? remainingRequests;
  final int? limitTokens;
  final int? remainingTokens;
  final DateTime? resetAt;
  final int? remainingSeconds;

  bool get limited =>
      remainingRequests != null && remainingRequests! <= 0;

  static const LlmRateLimitSnapshot empty = LlmRateLimitSnapshot();

  static LlmRateLimitSnapshot fromHeaders(HttpHeaders headers) {
    int? intValue(String name) => int.tryParse(headers.value(name) ?? '');
    double? doubleValue(String name) =>
        double.tryParse(headers.value(name) ?? '');
    final reset = doubleValue('x-ratelimit-reset');
    final resetRequests = doubleValue('x-ratelimit-reset-requests');
    final resetTokens = doubleValue('x-ratelimit-reset-tokens');
    return LlmRateLimitSnapshot(
      limitRequests: intValue('x-ratelimit-limit-requests'),
      remainingRequests: intValue('x-ratelimit-remaining-requests'),
      limitTokens: intValue('x-ratelimit-limit-tokens'),
      remainingTokens: intValue('x-ratelimit-remaining-tokens'),
      resetAt: reset == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch((reset * 1000).round()),
      remainingSeconds:
          resetRequests?.round() ?? resetTokens?.round(),
    );
  }
}

/// Credit balance of the master key as reported by `GET /api/v1/key`.
///
/// OpenRouter deliberately omits `X-RateLimit-*` headers from successful
/// inference responses, so the remaining "HP" must come from the key endpoint
/// instead. `limit`/`remaining` describe the optional per-key credit cap and
/// are null when the key is unlimited.
final class LlmCreditSnapshot {
  const LlmCreditSnapshot({
    this.remaining,
    this.limit,
    this.usage,
    this.isFreeTier,
    this.label,
  });

  final double? remaining;
  final double? limit;
  final double? usage;
  final bool? isFreeTier;
  final String? label;

  bool get hasCreditInfo => remaining != null || limit != null || usage != null;

  static const LlmCreditSnapshot empty = LlmCreditSnapshot();

  static LlmCreditSnapshot fromJson(dynamic decoded) {
    final root = decoded is Map ? decoded : null;
    final data = root?['data'];
    final Map source = data is Map ? data : (root ?? const <Object?, Object?>{});
    double? number(dynamic value) {
      if (value is num) return value.toDouble();
      if (value is String) return double.tryParse(value.trim());
      return null;
    }

    final isFreeTier = source['is_free_tier'];
    return LlmCreditSnapshot(
      remaining: number(source['limit_remaining']),
      limit: number(source['limit']),
      usage: number(source['usage']),
      isFreeTier: isFreeTier is bool ? isFreeTier : null,
      label: source['label']?.toString(),
    );
  }
}

final class UnifiedLlmResponse {
  const UnifiedLlmResponse({
    required this.text,
    required this.inputTokens,
    required this.outputTokens,
    required this.rateLimit,
  });

  final String text;
  final int inputTokens;
  final int outputTokens;
  final LlmRateLimitSnapshot rateLimit;
}

final class UnifiedLlmException implements Exception {
  const UnifiedLlmException(
    this.message, {
    this.statusCode,
    this.rateLimit = LlmRateLimitSnapshot.empty,
    this.retryable = false,
  });

  final String message;
  final int? statusCode;
  final LlmRateLimitSnapshot rateLimit;
  final bool retryable;

  bool get isRateLimited => statusCode == HttpStatus.tooManyRequests;

  @override
  String toString() => message;
}

/// The single HTTP bridge to OpenRouter. All three ensemble phases call
/// [complete] and only swap the `model` field of the request.
final class UnifiedLlmClient {
  UnifiedLlmClient({
    Uri? endpoint,
    this.allowInsecureLoopbackForTests = false,
    ApiQuotaMonitor? quotaMonitor,
    this.compressor = const ImageCompressorService(),
  }) : endpoint = endpoint ?? defaultEndpoint(),
       quotaMonitor = quotaMonitor ?? ApiQuotaMonitor.instance;

  final Uri endpoint;
  final bool allowInsecureLoopbackForTests;
  final ApiQuotaMonitor quotaMonitor;
  final ImageCompressor compressor;

  static Uri defaultEndpoint() => Uri.parse(
    '${OpenRouterAiConfig.baseUrl}${OpenRouterAiConfig.chatCompletionsPath}',
  );

  Future<UnifiedLlmResponse> complete({
    required UnifiedLlmRequest request,
    required String apiKey,
    bool waitForQuota = true,
    CancellationToken? cancellationToken,
  }) async {
    cancellationToken?.throwIfCancelled();
    final key = validateOpenRouterApiKey(apiKey);
    _validateEndpoint();
    if (waitForQuota) {
      await quotaMonitor.waitWhilePaused();
    }
    cancellationToken?.throwIfCancelled();
    final client = HttpClient()..userAgent = 'NinetyNineSeller/openrouter-v1';
    // Forcing the close on cancel immediately drops the underlying socket,
    // which aborts the in-flight request instead of only giving up on the
    // Future while the real network call and remote AI work keep running.
    final unregisterCancel = cancellationToken?.onCancel(
      () => client.close(force: true),
    );
    try {
      final httpRequest = await client
          .postUrl(endpoint)
          .timeout(OpenRouterAiConfig.connectTimeout);
      httpRequest.headers.set(HttpHeaders.authorizationHeader, 'Bearer $key');
      httpRequest.headers.set(HttpHeaders.acceptHeader, 'application/json');
      httpRequest.headers.set(
        'HTTP-Referer',
        'https://github.com/ninety-nineseller',
      );
      httpRequest.headers.set('X-Title', 'NinetyNineSeller');
      httpRequest.headers.contentType = ContentType.json;
      httpRequest.write(jsonEncode((await _compress(request)).toBody()));
      final response = await httpRequest
          .close()
          .timeout(OpenRouterAiConfig.responseTimeout);
      final body = await utf8.decoder
          .bind(response)
          .join()
          .timeout(OpenRouterAiConfig.readTimeout);
      final rateLimit = LlmRateLimitSnapshot.fromHeaders(response.headers);
      quotaMonitor.update(rateLimit);
      if (response.statusCode != HttpStatus.ok) {
        if (response.statusCode == HttpStatus.tooManyRequests) {
          quotaMonitor.reportRateLimited(rateLimit);
        }
        throw UnifiedLlmException(
          _errorMessage(response.statusCode, body),
          statusCode: response.statusCode,
          rateLimit: rateLimit,
          retryable: response.statusCode == HttpStatus.tooManyRequests,
        );
      }
      final decoded = jsonDecode(body);
      final usage = decoded is Map ? decoded['usage'] : null;
      return UnifiedLlmResponse(
        text: _outputText(decoded),
        inputTokens: usage is Map
            ? (usage['prompt_tokens'] as num?)?.toInt() ?? 0
            : 0,
        outputTokens: usage is Map
            ? (usage['completion_tokens'] as num?)?.toInt() ?? 0
            : 0,
        rateLimit: rateLimit,
      );
    } on UnifiedLlmException {
      rethrow;
    } on TimeoutException {
      if (cancellationToken?.isCancelled ?? false) {
        throw const OperationCancelledException();
      }
      throw const UnifiedLlmException(
        'AI 요청 시간이 초과되었습니다.',
        retryable: true,
      );
    } on SocketException {
      if (cancellationToken?.isCancelled ?? false) {
        throw const OperationCancelledException();
      }
      throw const UnifiedLlmException(
        '인터넷 연결을 확인해 주세요.',
        retryable: true,
      );
    } on FormatException {
      throw const UnifiedLlmException('AI 응답 형식을 검증하지 못했습니다.');
    } on HttpException {
      if (cancellationToken?.isCancelled ?? false) {
        throw const OperationCancelledException();
      }
      rethrow;
    } finally {
      unregisterCancel?.call();
      client.close(force: true);
    }
  }

  /// Queries `GET /api/v1/key` to read the current key's credit balance. This
  /// is the only reliable way to show remaining quota: OpenRouter omits the
  /// `X-RateLimit-*` headers from successful inference responses.
  Future<LlmCreditSnapshot> fetchCreditSnapshot({
    required String apiKey,
    CancellationToken? cancellationToken,
  }) async {
    cancellationToken?.throwIfCancelled();
    final key = validateOpenRouterApiKey(apiKey);
    _validateEndpoint();
    final client = HttpClient()..userAgent = 'NinetyNineSeller/openrouter-v1';
    final unregisterCancel = cancellationToken?.onCancel(
      () => client.close(force: true),
    );
    try {
      final httpRequest = await client
          .getUrl(_keyEndpoint())
          .timeout(OpenRouterAiConfig.connectTimeout);
      httpRequest.headers.set(HttpHeaders.authorizationHeader, 'Bearer $key');
      httpRequest.headers.set(HttpHeaders.acceptHeader, 'application/json');
      httpRequest.headers.set(
        'HTTP-Referer',
        'https://github.com/ninety-nineseller',
      );
      httpRequest.headers.set('X-Title', 'NinetyNineSeller');
      final response = await httpRequest
          .close()
          .timeout(OpenRouterAiConfig.responseTimeout);
      final body = await utf8.decoder
          .bind(response)
          .join()
          .timeout(OpenRouterAiConfig.readTimeout);
      if (response.statusCode != HttpStatus.ok) {
        throw UnifiedLlmException(
          _errorMessage(response.statusCode, body),
          statusCode: response.statusCode,
        );
      }
      try {
        return LlmCreditSnapshot.fromJson(jsonDecode(body));
      } on FormatException {
        return LlmCreditSnapshot.empty;
      }
    } on UnifiedLlmException {
      rethrow;
    } on TimeoutException {
      if (cancellationToken?.isCancelled ?? false) {
        throw const OperationCancelledException();
      }
      throw const UnifiedLlmException(
        'AI 요청 시간이 초과되었습니다.',
        retryable: true,
      );
    } on SocketException {
      if (cancellationToken?.isCancelled ?? false) {
        throw const OperationCancelledException();
      }
      throw const UnifiedLlmException(
        '인터넷 연결을 확인해 주세요.',
        retryable: true,
      );
    } finally {
      unregisterCancel?.call();
      client.close(force: true);
    }
  }

  /// Resolves the credit-probe URL. The key endpoint lives on the same origin
  /// as the chat completions endpoint, so `endpoint.resolve('/key')` would drop
  /// the `/api/v1` prefix; instead the known `/chat/completions` suffix is
  /// swapped for `/key`.
  Uri _keyEndpoint() {
    final path = endpoint.path;
    if (path.endsWith(OpenRouterAiConfig.chatCompletionsPath)) {
      final prefix = path.substring(
        0,
        path.length - OpenRouterAiConfig.chatCompletionsPath.length,
      );
      return endpoint.replace(path: '$prefix${OpenRouterAiConfig.keyPath}');
    }
    return Uri.parse('${OpenRouterAiConfig.baseUrl}${OpenRouterAiConfig.keyPath}');
  }

  /// Returns the request with every image part passed through [compressor].
  /// Non-vision requests are returned untouched.
  Future<UnifiedLlmRequest> _compress(UnifiedLlmRequest request) async {
    var changed = false;
    final messages = <UnifiedLlmMessage>[];
    for (final message in request.messages) {
      final images = <UnifiedLlmImagePart>[];
      for (final image in message.images) {
        final compressed = await compressor.compress(image.jpegBytes);
        changed = changed || !identical(compressed, image.jpegBytes);
        images.add(UnifiedLlmImagePart(id: image.id, jpegBytes: compressed));
      }
      messages.add(
        UnifiedLlmMessage(
          role: message.role,
          text: message.text,
          images: images,
        ),
      );
    }
    if (!changed) return request;
    return UnifiedLlmRequest(
      model: request.model,
      messages: messages,
      temperature: request.temperature,
      maxTokens: request.maxTokens,
    );
  }

  static String _outputText(dynamic decoded) {
    if (decoded is! Map) throw const FormatException('response');
    final choices = decoded['choices'];
    if (choices is! List || choices.isEmpty || choices.first is! Map) {
      throw const FormatException('choices');
    }
    final message = (choices.first as Map)['message'];
    final content = message is Map ? message['content'] : null;
    if (content is String && content.trim().isNotEmpty) return content;
    throw const FormatException('content');
  }

  static String _errorMessage(int statusCode, String body) {
    String? detail;
    try {
      final decoded = jsonDecode(body);
      if (decoded is Map && decoded['error'] is Map) {
        detail = ((decoded['error'] as Map)['message'])?.toString();
      }
    } on FormatException {
      detail = null;
    }
    final safeDetail = redactSensitiveText(
      detail ?? '',
    ).replaceAll(RegExp(r'\s+'), ' ').trim();
    final suffix = safeDetail.isEmpty ? '' : ' - $safeDetail';
    return switch (statusCode) {
      HttpStatus.unauthorized ||
      HttpStatus.forbidden =>
        '저장된 OpenRouter API 키가 유효하지 않습니다.',
      HttpStatus.tooManyRequests =>
        'OpenRouter API 호출 한도가 초과되었습니다.$suffix',
      _ => 'OpenRouter API 요청 실패 (HTTP $statusCode)$suffix',
    };
  }

  void _validateEndpoint() {
    final loopback =
        allowInsecureLoopbackForTests &&
        endpoint.scheme == 'http' &&
        (endpoint.host == 'localhost' || endpoint.host == '127.0.0.1');
    if (loopback) return;
    if (endpoint.scheme != 'https' ||
        endpoint.host.isEmpty ||
        endpoint.userInfo.isNotEmpty ||
        endpoint.fragment.isNotEmpty) {
      throw const UnifiedLlmException('OpenRouter 연결 주소가 올바르지 않습니다.');
    }
  }
}
