import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:ninety_nine_seller_mvp/services/image_processing/image_processing_models.dart';
import 'package:ninety_nine_seller_mvp/services/image_processing/image_worker_pool.dart';
import 'package:ninety_nine_seller_mvp/services/openrouter/api_quota_monitor.dart';
import 'package:ninety_nine_seller_mvp/services/openrouter/unified_llm_client.dart';

void main() {
  test('default worker count leaves one CPU free and never exceeds four', () {
    expect(ImageWorkerPool.defaultWorkerCount, inInclusiveRange(1, 4));
    expect(
      ImageWorkerPool.defaultWorkerCount,
      Platform.numberOfProcessors <= 1
          ? 1
          : Platform.numberOfProcessors - 1 > 4
          ? 4
          : Platform.numberOfProcessors - 1,
    );
  });

  test(
    'worker decodes, resizes, JPEG encodes, hashes and transfers bytes',
    () async {
      final fixture = await _fixture(width: 400, height: 200);
      final pool = ImageWorkerPool(
        workerCount: 1,
        maximumConcurrentDecodes: 1,
        maximumQueuedTasks: 1,
      );
      addTearDown(pool.close);

      final prepared = await pool.process(
        ImageProcessingTask(
          filePath: fixture.path,
          purpose: ImageProcessingPurpose.aiAnalysis,
          policy: const ImageProcessingPolicy(
            maximumDimension: 100,
            jpegQuality: 80,
          ),
        ),
      );

      expect(prepared.sourceWidth, 400);
      expect(prepared.sourceHeight, 200);
      expect(prepared.width, 100);
      expect(prepared.height, 50);
      expect(
        sha256.convert(prepared.jpegBytes).toString(),
        prepared.sha256Hash,
      );
      final decoded = img.decodeJpg(prepared.jpegBytes);
      expect(decoded, isNotNull);
      expect(decoded!.width, 100);
      expect(decoded.height, 50);
    },
  );

  test('backpressure admits only running plus bounded queued tasks', () async {
    final fixture = await _fixture(width: 32, height: 32);
    final pool = ImageWorkerPool(
      workerCount: 1,
      maximumConcurrentDecodes: 1,
      maximumQueuedTasks: 1,
    );
    addTearDown(pool.close);

    final requests = List.generate(
      500,
      (_) => pool.process(
        ImageProcessingTask(
          filePath: fixture.path,
          purpose: ImageProcessingPurpose.uiThumbnail,
        ),
      ),
    );
    await Future<void>.delayed(Duration.zero);

    expect(pool.admittedTaskCount, lessThanOrEqualTo(2));
    expect(pool.queuedTaskCount, lessThanOrEqualTo(1));
    expect(pool.runningTaskCount, lessThanOrEqualTo(1));
    final results = await Future.wait(requests);
    expect(results, hasLength(500));
    expect(results.map((value) => value.sha256Hash).toSet(), hasLength(1));
  });

  test('a task failure is not fatal to the persistent worker', () async {
    final fixture = await _fixture(width: 24, height: 12);
    final pool = ImageWorkerPool(
      workerCount: 1,
      maximumConcurrentDecodes: 1,
      maximumQueuedTasks: 1,
    );
    addTearDown(pool.close);

    await expectLater(
      pool.process(
        ImageProcessingTask(
          filePath: '${fixture.path}.missing',
          purpose: ImageProcessingPurpose.uiThumbnail,
        ),
      ),
      throwsA(
        isA<ImageProcessingException>().having(
          (error) => error.message,
          'message',
          '이미지 파일을 읽지 못했습니다.',
        ),
      ),
    );
    final recovered = await pool.process(
      ImageProcessingTask(
        filePath: fixture.path,
        purpose: ImageProcessingPurpose.uiThumbnail,
      ),
    );

    expect(recovered.width, 24);
    expect(recovered.height, 12);
  });

  test('local feature vector is calculated inside the worker', () async {
    final fixture = await _fixture(width: 80, height: 40);
    final pool = ImageWorkerPool(
      workerCount: 1,
      maximumConcurrentDecodes: 1,
      maximumQueuedTasks: 1,
    );
    addTearDown(pool.close);

    final prepared = await pool.process(
      ImageProcessingTask(
        filePath: fixture.path,
        purpose: ImageProcessingPurpose.localFeature,
      ),
    );

    expect(prepared.width, 64);
    expect(prepared.height, 32);
    expect(prepared.features, isNotNull);
    expect(prepared.features!.histogram, hasLength(12));
    expect(prepared.features!.brightness, inInclusiveRange(0, 1));
  });

  test('contact sheet composition stays inside the worker', () async {
    final first = await _fixture(width: 80, height: 40);
    final second = await _fixture(width: 40, height: 80);
    final pool = ImageWorkerPool(
      workerCount: 1,
      maximumConcurrentDecodes: 1,
      maximumQueuedTasks: 1,
    );
    addTearDown(pool.close);

    final prepared = await pool.process(
      ImageProcessingTask(
        filePath: first.path,
        additionalFilePaths: [second.path],
        purpose: ImageProcessingPurpose.contactSheet,
      ),
    );

    expect(prepared.width, 600);
    expect(prepared.height, 250);
    expect(img.decodeJpg(prepared.jpegBytes), isNotNull);
  });

  test('quota pause holds queued tasks and resume releases them', () async {
    final fixture = await _fixture(width: 32, height: 32);
    final monitor = ApiQuotaMonitor();
    addTearDown(monitor.dispose);
    final pool = ImageWorkerPool(
      workerCount: 1,
      maximumConcurrentDecodes: 1,
      maximumQueuedTasks: 1,
      quotaMonitor: monitor,
    );
    addTearDown(pool.close);

    monitor.reportRateLimited(
      LlmRateLimitSnapshot(
        remainingRequests: 0,
        resetAt: DateTime.now().add(const Duration(seconds: 30)),
      ),
    );

    var completed = false;
    final processing = pool.process(
      ImageProcessingTask(
        filePath: fixture.path,
        purpose: ImageProcessingPurpose.uiThumbnail,
      ),
    );
    processing.then((_) => completed = true);

    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(completed, isFalse);
    expect(pool.queuedTaskCount, 1);

    monitor.resume();

    final prepared = await processing.timeout(const Duration(seconds: 10));
    expect(completed, isTrue);
    expect(prepared.width, 32);
    expect(prepared.height, 32);
  });
}

Future<File> _fixture({required int width, required int height}) async {
  final directory = await Directory.systemTemp.createTemp('image-worker-test-');
  addTearDown(() => directory.delete(recursive: true));
  final image = img.Image(width: width, height: height);
  img.fill(image, color: img.ColorRgb8(30, 90, 180));
  final file = File('${directory.path}${Platform.pathSeparator}fixture.png');
  await file.writeAsBytes(img.encodePng(image), flush: true);
  return file;
}
