import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ninety_nine_seller_mvp/services/ai_cache/ai_cache_key_builder.dart';

void main() {
  test('same semantic input produces the same SHA-256 cache key', () {
    final first = AiCacheKeyBuilder.build(
      namespace: 'visual-facts',
      model: 'gemini-3.6-flash',
      promptOrPolicyVersion: 'visual-facts-v2',
      imageBytes: [
        Uint8List.fromList([1, 2, 3]),
      ],
      varyBy: const {'userContext': '검정 반팔', 'mode': 'band'},
    );
    final second = AiCacheKeyBuilder.build(
      namespace: 'visual-facts',
      model: 'gemini-3.6-flash',
      promptOrPolicyVersion: 'visual-facts-v2',
      imageBytes: [
        Uint8List.fromList([1, 2, 3]),
      ],
      varyBy: const {'mode': 'band', 'userContext': '검정 반팔'},
    );

    expect(first, second);
    expect(first.value, hasLength(64));
    expect(first.value, matches(RegExp(r'^[a-f0-9]{64}$')));
  });

  test('model version image order and context are cache key boundaries', () {
    final imageA = Uint8List.fromList([1, 2, 3]);
    final imageB = Uint8List.fromList([4, 5, 6]);
    final base = _key(images: [imageA, imageB]);

    expect(_key(model: 'other-model', images: [imageA, imageB]), isNot(base));
    expect(_key(version: 'v3', images: [imageA, imageB]), isNot(base));
    expect(_key(images: [imageB, imageA]), isNot(base));
    expect(_key(images: [imageA, imageB], context: '사용자 추가 정보'), isNot(base));
  });

  test('image SHA-256 is exposed for prepared image metadata', () {
    expect(
      AiCacheKeyBuilder.imageSha256(Uint8List.fromList([1, 2, 3])),
      '039058c6f2c0cb492c533b0a4d14ef77cc0f78abccced5287d84a1a2011cfb81',
    );
  });
}

Object _key({
  String model = 'gemini-3.6-flash',
  String version = 'v2',
  required List<Uint8List> images,
  String context = '',
}) => AiCacheKeyBuilder.build(
  namespace: 'visual-facts',
  model: model,
  promptOrPolicyVersion: version,
  imageBytes: images,
  varyBy: {'userContext': context},
);
