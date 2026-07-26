import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:ninety_nine_seller_mvp/config/smart_grouping_config.dart';
import 'package:ninety_nine_seller_mvp/models/photo_asset.dart';
import 'package:ninety_nine_seller_mvp/models/smart_grouping.dart';
import 'package:ninety_nine_seller_mvp/services/grouping_cache_service.dart';
import 'package:ninety_nine_seller_mvp/services/grouping_image_preprocessor.dart';
import 'package:ninety_nine_seller_mvp/services/smart_grouping_response_validator.dart';
import 'package:ninety_nine_seller_mvp/services/smart_photo_grouping_api.dart';

void main() {
  test('preprocessor resizes to 640 JPEG and creates a content hash', () async {
    final directory = await Directory.systemTemp.createTemp('smart-image-');
    addTearDown(() => directory.delete(recursive: true));
    final source = File('${directory.path}/private_original_name.png');
    await source.writeAsBytes(
      img.encodePng(img.Image(width: 1000, height: 500)),
    );

    final prepared = await const GroupingImagePreprocessor().prepare(
      PhotoAsset(
        path: source.path,
        fileName: source.uri.pathSegments.last,
        modifiedAt: null,
      ),
      id: 'image-1',
    );
    final decoded = img.decodeJpg(prepared.jpegBytes)!;

    expect(decoded.width, SmartGroupingConfig.imageLongestSide);
    expect(decoded.height, 320);
    expect(prepared.hash, hasLength(64));
    expect(prepared.id, 'image-1');
  });

  test(
    'preprocessor strips EXIF and GPS without changing the original',
    () async {
      final directory = await Directory.systemTemp.createTemp('smart-exif-');
      addTearDown(() => directory.delete(recursive: true));
      final sourceImage = img.Image(width: 900, height: 600);
      sourceImage.exif.imageIfd.imageDescription = 'private description';
      sourceImage.exif.gpsIfd.setGpsLocation(
        latitude: 37.5665,
        longitude: 126.9780,
      );
      final source = File('${directory.path}/original-private-name.jpg');
      await source.writeAsBytes(img.encodeJpg(sourceImage));
      final fixedTime = DateTime(2026, 1, 2, 3, 4, 5);
      await source.setLastModified(fixedTime);
      final beforeBytes = await source.readAsBytes();
      final beforeLength = await source.length();
      final beforeModified = await source.lastModified();
      final decodedSource = img.decodeJpg(beforeBytes)!;
      expect(decodedSource.exif.imageIfd.isEmpty, isFalse);
      expect(decodedSource.exif.gpsIfd.isEmpty, isFalse);

      final prepared = await const GroupingImagePreprocessor().prepare(
        PhotoAsset(
          path: source.path,
          fileName: source.uri.pathSegments.last,
          modifiedAt: beforeModified,
        ),
        id: 'image-safe',
      );
      final sanitized = img.decodeJpg(prepared.jpegBytes)!;

      expect(sanitized.exif.imageIfd.isEmpty, isTrue);
      expect(sanitized.exif.gpsIfd.isEmpty, isTrue);
      expect(await source.readAsBytes(), beforeBytes);
      expect(await source.length(), beforeLength);
      expect(await source.lastModified(), beforeModified);
    },
  );

  test(
    'cache persists only safe decision metadata and can be cleared',
    () async {
      final directory = await Directory.systemTemp.createTemp('smart-cache-');
      addTearDown(() => directory.delete(recursive: true));
      final path = '${directory.path}/cache.json';
      final cache = GroupingCacheService(cachePath: path);
      const sourcePath = r'C:\private\person\IMG_1234.jpg';
      const apiKey = 'sk-should-never-be-written-abcdefghijklmnopqrstuvwxyz';
      await cache.write(
        'safe-hash-key',
        CachedBoundaryDecision(
          decision: BoundaryDecision.same,
          confidence: 0.9,
          reason: 'same garment',
          model: SmartGroupingConfig.defaultModel,
          promptVersion: SmartGroupingConfig.promptVersion,
          inputTokens: 10,
          outputTokens: 2,
          createdAt: DateTime.utc(2026),
        ),
      );

      final raw = await File(path).readAsString();
      expect(raw, isNot(contains(sourcePath)));
      expect(raw, isNot(contains(apiKey)));
      expect(
        (await cache.read('safe-hash-key'))!.decision,
        BoundaryDecision.same,
      );
      await cache.clear();
      expect(await File(path).exists(), isFalse);
    },
  );

  test('cache key changes with model and surrounding image hashes', () async {
    final first = await GroupingCacheService.createKey(
      imageHashes: ['a', 'b', 'c'],
      model: 'model-a',
    );
    final changedImage = await GroupingCacheService.createKey(
      imageHashes: ['a', 'b', 'd'],
      model: 'model-a',
    );
    final changedModel = await GroupingCacheService.createKey(
      imageHashes: ['a', 'b', 'c'],
      model: 'model-b',
    );

    expect(first, isNot(changedImage));
    expect(first, isNot(changedModel));
  });

  test('validator accepts only exact same/new/uncertain schema', () {
    const validator = SmartGroupingResponseValidator();
    final result = validator.validate(
      {
        'schemaVersion': 1,
        'boundaries': [
          {
            'boundaryId': 'boundary-1',
            'decision': 'new_product',
            'confidence': 0.91,
            'reasonCode': 'NEW_OVERVIEW_DIFFERENT_GARMENT',
          },
        ],
      },
      expectedBoundaryIds: {'boundary-1'},
      inputTokens: 4,
      outputTokens: 2,
    );

    expect(result.decisions.single.decision, BoundaryDecision.newProduct);
    expect(result.inputTokens, 4);
  });

  test(
    'validator rejects extra fields, missing ids, and invalid confidence',
    () {
      const validator = SmartGroupingResponseValidator();
      for (final invalid in [
        {
          'schemaVersion': 1,
          'boundaries': [
            {
              'boundaryId': 'boundary-1',
              'decision': 'same_product',
              'confidence': 0.9,
              'reasonCode': 'SAME_GARMENT_DIFFERENT_VIEW',
              'extra': true,
            },
          ],
        },
        {'schemaVersion': 1, 'boundaries': <Object>[]},
        {
          'schemaVersion': 1,
          'boundaries': [
            {
              'boundaryId': 'boundary-1',
              'decision': 'same_product',
              'confidence': 2,
              'reasonCode': 'SAME_GARMENT_DIFFERENT_VIEW',
            },
          ],
        },
        {
          'schemaVersion': 1,
          'boundaries': [
            {
              'boundaryId': 'boundary-1',
              'decision': 'same_product',
              'confidence': 0.9,
              'reasonCode': 'SAME_GARMENT_DIFFERENT_VIEW',
            },
            {
              'boundaryId': 'boundary-1',
              'decision': 'same_product',
              'confidence': 0.9,
              'reasonCode': 'SAME_GARMENT_DIFFERENT_VIEW',
            },
          ],
        },
      ]) {
        expect(
          () => validator.validate(
            invalid,
            expectedBoundaryIds: (invalid['boundaries'] as List).length == 2
                ? {'boundary-1', 'boundary-2'}
                : {'boundary-1'},
            inputTokens: 0,
            outputTokens: 0,
          ),
          throwsFormatException,
        );
      }
    },
  );

  test(
    'API body uses low detail and does not expose source paths or names',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      late String captured;
      final responseFuture = server.first.then((request) async {
        captured = await utf8.decoder.bind(request).join();
        request.response
          ..statusCode = 200
          ..headers.contentType = ContentType.json
          ..write(
            jsonEncode({
              'output': [
                {
                  'type': 'message',
                  'content': [
                    {
                      'type': 'output_text',
                      'text': jsonEncode({
                        'schemaVersion': 1,
                        'boundaries': [
                          {
                            'boundaryId': 'boundary-0',
                            'decision': 'same_product',
                            'confidence': 0.8,
                            'reasonCode': 'SAME_GARMENT_DIFFERENT_VIEW',
                          },
                        ],
                      }),
                    },
                  ],
                },
              ],
              'usage': {'input_tokens': 5, 'output_tokens': 3},
            }),
          );
        await request.response.close();
      });
      final api = OpenAiSmartPhotoGroupingApi(
        endpoint: Uri.parse('http://127.0.0.1:${server.port}/v1/responses'),
        allowInsecureLoopbackForTests: true,
      );
      await api.classify(
        SmartGroupingRequest(
          model: SmartGroupingConfig.defaultModel,
          boundaries: const [
            SmartBoundaryInput(
              boundaryId: 'boundary-0',
              beforeImageIds: ['image-1'],
              afterImageIds: ['image-1'],
              localProbability: 0.5,
              beforeIndex: 0,
              afterIndex: 1,
              secondsGap: 10,
              beforeRole: LocalPhotoRole.careLabel,
              afterRole: LocalPhotoRole.frontOverview,
            ),
          ],
          images: [
            PreparedSmartImage(
              id: 'image-1',
              hash: 'hash',
              jpegBytes: Uint8List.fromList([1, 2, 3]),
            ),
          ],
        ),
        apiKey: 'sk-local-test-secret-abcdefghijklmnopqrstuvwxyz',
      );
      await responseFuture;

      expect(captured, contains('"detail":"low"'));
      expect(captured, contains('"effort":"minimal"'));
      expect(captured, contains('"strict":true'));
      expect(captured, isNot(contains('C:\\')));
      expect(captured, isNot(contains('IMG_')));
      expect(captured, isNot(contains('sk-local')));
    },
  );
}
