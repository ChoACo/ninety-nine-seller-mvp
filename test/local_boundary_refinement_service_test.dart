import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ninety_nine_seller_mvp/models/photo_asset.dart';
import 'package:ninety_nine_seller_mvp/services/fast_local_photo_grouping_service.dart';
import 'package:ninety_nine_seller_mvp/services/local_boundary_refinement_service.dart';

void main() {
  test(
    '42 photos extract no more than 30 percent and decode at most two',
    () async {
      final photos = <PhotoAsset>[
        for (var index = 0; index < 42; index++)
          PhotoAsset(
            path: 'C:/photos/$index.jpg',
            fileName: _captureName(index * 2),
            modifiedAt: null,
          ),
      ];
      final initial = const FastLocalPhotoGroupingService().group(photos);
      final extractor = _CountingExtractor();
      final result = await LocalBoundaryRefinementService(
        featureExtractor: extractor,
      ).refine(initial);

      expect(extractor.calls, 12);
      expect(result.decodedPhotoCount, extractor.calls);
      expect(extractor.maximumActive, lessThanOrEqualTo(2));
      // ignore: avoid_print
      print('LOCAL_REFINEMENT_42_DECODED=${result.decodedPhotoCount}');
    },
  );

  test(
    'classification source has no external API or network dependency',
    () async {
      final sources = [
        File(
          'lib/services/fast_local_photo_grouping_service.dart',
        ).readAsStringSync(),
        File(
          'lib/services/local_boundary_refinement_service.dart',
        ).readAsStringSync(),
        File('lib/screens/main_screen.dart').readAsStringSync(),
      ].join('\n');

      expect(sources, isNot(contains('api.openai.com')));
      expect(sources, isNot(contains('HttpClient')));
      expect(sources, isNot(contains('SmartPhotoGrouping')));
      expect(sources, isNot(contains('OpenRouterCredentialStore')));

      final overrides = _CountingHttpOverrides();
      HttpOverrides.global = overrides;
      try {
        final initial = const FastLocalPhotoGroupingService().group([
          for (var index = 0; index < 10; index++)
            PhotoAsset(
              path: 'C:/photos/$index.jpg',
              fileName: _captureName(index * 2),
              modifiedAt: null,
            ),
        ]);
        await LocalBoundaryRefinementService(
          featureExtractor: _CountingExtractor(),
        ).refine(initial);
        expect(overrides.createdClients, 0);
      } finally {
        HttpOverrides.global = null;
      }
    },
  );
}

final class _CountingHttpOverrides extends HttpOverrides {
  int createdClients = 0;

  @override
  HttpClient createHttpClient(SecurityContext? context) {
    createdClients++;
    return super.createHttpClient(context);
  }
}

String _captureName(int offsetSeconds) {
  final value = DateTime(2026, 7, 14, 16).add(Duration(seconds: offsetSeconds));
  String two(int number) => number.toString().padLeft(2, '0');
  return '${value.year}${two(value.month)}${two(value.day)}_'
      '${two(value.hour)}${two(value.minute)}${two(value.second)}.jpg';
}

final class _CountingExtractor implements TinyPhotoFeatureExtractor {
  int calls = 0;
  int active = 0;
  int maximumActive = 0;

  @override
  Future<TinyPhotoFeature> extract(PhotoAsset photo) async {
    calls++;
    active++;
    if (active > maximumActive) maximumActive = active;
    await Future<void>.delayed(const Duration(milliseconds: 1));
    active--;
    return const TinyPhotoFeature(
      histogram: <double>[
        0.1,
        0.1,
        0.1,
        0.1,
        0.1,
        0.1,
        0.1,
        0.1,
        0.1,
        0.1,
        0.1,
        0.1,
      ],
      averageRed: 0.4,
      averageGreen: 0.4,
      averageBlue: 0.4,
      brightness: 0.4,
      hash: 1,
      subjectArea: 0.5,
      edgeDensity: 0.04,
    );
  }
}
