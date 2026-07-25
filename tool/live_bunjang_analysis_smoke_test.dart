// Run explicitly with Flutter and NINETY_NINE_SMOKE_IMAGES.
// This test uses a temporary database and never modifies the installed app data.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart';
import 'package:ninety_nine_seller_mvp/config/shop_mode.dart';
import 'package:ninety_nine_seller_mvp/models/product_draft.dart';
import 'package:ninety_nine_seller_mvp/models/product_repository.dart';
import 'package:ninety_nine_seller_mvp/services/gateway_image_preprocessor.dart';
import 'package:ninety_nine_seller_mvp/services/gateway_product_analysis_service.dart';
import 'package:ninety_nine_seller_mvp/services/managed_media_service.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

const _definedImagePaths = String.fromEnvironment('NINETY_NINE_SMOKE_IMAGES');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = _LiveHttpOverrides();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  test(
    'live Bunjang recognition uses one local anchor price and no market job',
    () async {
      final imagePaths = _definedImagePaths.isNotEmpty
          ? _definedImagePaths
          : Platform.environment['NINETY_NINE_SMOKE_IMAGES'] ?? '';
      final images = imagePaths
          .split(';')
          .map((path) => path.trim())
          .where((path) => path.isNotEmpty)
          .map(XFile.new)
          .toList(growable: false);
      expect(images, isNotEmpty, reason: 'NINETY_NINE_SMOKE_IMAGES가 필요합니다.');
      expect(images.length, lessThanOrEqualTo(8));
      for (final image in images) {
        expect(await File(image.path).exists(), isTrue);
      }

      final root = await Directory.systemTemp.createTemp(
        'ninety-nine-live-bunjang-',
      );
      final repository = ProductRepository(
        databasePathOverride:
            '${root.path}${Platform.pathSeparator}products.db',
        databaseBackupDirectoryPathOverride:
            '${root.path}${Platform.pathSeparator}backups',
      );
      final service = GatewayProductAnalysisService(
        managedMediaService: ManagedMediaService(
          rootDirectoryOverride: Directory(
            '${root.path}${Platform.pathSeparator}media',
          ),
        ),
        imagePreprocessor: GatewayImagePreprocessor(
          temporaryDirectoryProvider: () async =>
              Directory('${root.path}${Platform.pathSeparator}prepared'),
        ),
      );
      final watch = Stopwatch()..start();
      try {
        final draft = (await service.analyze(
          images,
          1,
          shopMode: ShopMode.bunjang,
          repository: repository,
        )).single;
        watch.stop();
        final jobs = await repository.listAnalysisJobs();
        final recognitionJob = jobs.singleWhere(
          (job) => job.stage == 'recognition',
        );
        final runs = await repository.listAnalysisRuns(
          jobId: recognitionJob.id,
        );
        final result = jsonDecode(runs.last.resultJson) as Map<String, Object?>;
        final evidence = result['evidence'] as Map<String, Object?>;
        final fields = evidence['fields'] as Map<String, Object?>;
        final category = fields['category_id'] as Map<String, Object?>?;
        final labelSize = fields['label_size'] as Map<String, Object?>?;
        final recommendedSize =
            fields['recommended_size'] as Map<String, Object?>?;
        final target = fields['target'] as Map<String, Object?>?;
        final review = result['review'] as Map<String, Object?>?;

        // Print only non-sensitive verification data.
        // ignore: avoid_print
        print(
          'LIVE_BUNJANG_OK photos=${images.length} '
          'category=${draft.categorySmall} condition=${draft.conditionScore} '
          'brand=${draft.brand} price=${draft.price} '
          'source=${draft.pricingSource.name} review=${draft.reviewRequired} '
          'category_raw=${category?['value']} '
          'category_status=${category?['status']} '
          'category_confidence=${category?['confidence']} '
          'label_size=${labelSize?['value']} '
          'label_status=${labelSize?['status']} '
          'label_confidence=${labelSize?['confidence']} '
          'recommended_size=${recommendedSize?['value']} '
          'target=${target?['value']} '
          'ai_review=${review?['performed']} fields=${review?['fields']} '
          'reason=${draft.reviewReason.replaceAll('\n', ' | ')} '
          'elapsed_ms=${watch.elapsedMilliseconds}',
        );
        expect(draft.pricingSource, PricingSource.bunjangAnchor);
        expect(draft.price, greaterThanOrEqualTo(3000));
        expect(jobs.map((job) => job.stage), isNot(contains('market')));
      } finally {
        await repository.close();
        if (await root.exists()) await root.delete(recursive: true);
      }
    },
    timeout: const Timeout(Duration(minutes: 5)),
  );
}

final class _LiveHttpOverrides extends HttpOverrides {}
