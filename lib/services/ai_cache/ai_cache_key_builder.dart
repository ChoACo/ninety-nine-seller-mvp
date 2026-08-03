import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import 'ai_response_cache.dart';

abstract final class AiCacheKeyBuilder {
  static const int keySchemaVersion = 1;

  static AiCacheKey build({
    required String namespace,
    required String model,
    required String promptOrPolicyVersion,
    required List<Uint8List> imageBytes,
    Map<String, String> varyBy = const <String, String>{},
  }) {
    final normalizedNamespace = _required(namespace, 'namespace');
    final normalizedModel = _required(model, 'model');
    final normalizedVersion = _required(
      promptOrPolicyVersion,
      'promptOrPolicyVersion',
    );
    if (imageBytes.isEmpty) {
      throw ArgumentError('AI 캐시 키에는 이미지가 한 장 이상 필요합니다.');
    }
    final imageHashes = <String>[
      for (final bytes in imageBytes) sha256.convert(bytes).toString(),
    ];
    final sortedVaryBy = <String, String>{
      for (final key in varyBy.keys.toList()..sort()) key: varyBy[key]!,
    };
    final canonical = jsonEncode(<String, Object?>{
      'keySchemaVersion': keySchemaVersion,
      'namespace': normalizedNamespace,
      'model': normalizedModel,
      'promptOrPolicyVersion': normalizedVersion,
      'imageSha256': imageHashes,
      'varyBy': sortedVaryBy,
    });
    return AiCacheKey(sha256.convert(utf8.encode(canonical)).toString());
  }

  static AiCacheKey buildText({
    required String namespace,
    required String model,
    required String promptOrPolicyVersion,
    required String canonicalInput,
    Map<String, String> varyBy = const <String, String>{},
  }) {
    final normalizedInput = _required(canonicalInput, 'canonicalInput');
    final sortedVaryBy = <String, String>{
      for (final key in varyBy.keys.toList()..sort()) key: varyBy[key]!,
    };
    final canonical = jsonEncode(<String, Object?>{
      'keySchemaVersion': keySchemaVersion,
      'namespace': _required(namespace, 'namespace'),
      'model': _required(model, 'model'),
      'promptOrPolicyVersion': _required(
        promptOrPolicyVersion,
        'promptOrPolicyVersion',
      ),
      'inputSha256': sha256.convert(utf8.encode(normalizedInput)).toString(),
      'varyBy': sortedVaryBy,
    });
    return AiCacheKey(sha256.convert(utf8.encode(canonical)).toString());
  }

  static String imageSha256(Uint8List bytes) =>
      sha256.convert(bytes).toString();

  static String _required(String value, String name) {
    final normalized = value.trim();
    if (normalized.isEmpty) throw ArgumentError.value(value, name, '필수 값입니다.');
    return normalized;
  }
}
