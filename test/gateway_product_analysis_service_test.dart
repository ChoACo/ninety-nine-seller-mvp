import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart';
import 'package:ninety_nine_seller_mvp/config/shop_mode.dart';
import 'package:ninety_nine_seller_mvp/models/product_draft.dart';
import 'package:ninety_nine_seller_mvp/models/product_repository.dart';
import 'package:ninety_nine_seller_mvp/models/workflow_models.dart';
import 'package:ninety_nine_seller_mvp/services/gateway_product_analysis_service.dart';
import 'package:ninety_nine_seller_mvp/services/gateway_image_preprocessor.dart';
import 'package:ninety_nine_seller_mvp/services/managed_media_service.dart';
import 'package:ninety_nine_seller_mvp/services/seller_ai_gateway.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  test('원본을 관리 폴더에 보존하고 같은 사진 재실행은 AI를 중복 호출하지 않는다', () async {
    final root = await Directory.systemTemp.createTemp('gateway-product-');
    final source = File('${root.path}${Platform.pathSeparator}source.png');
    await _writeTestPng(source);
    final repository = ProductRepository(
      databasePathOverride: '${root.path}${Platform.pathSeparator}products.db',
      databaseBackupDirectoryPathOverride:
          '${root.path}${Platform.pathSeparator}backups',
    );
    final gateway = _FakeAnalysisGateway();
    final service = GatewayProductAnalysisService(
      gatewayFactory: () => gateway,
      managedMediaService: ManagedMediaService(
        rootDirectoryOverride: Directory(
          '${root.path}${Platform.pathSeparator}media',
        ),
      ),
      imagePreprocessor: GatewayImagePreprocessor(
        temporaryDirectoryProvider: () async =>
            Directory('${root.path}${Platform.pathSeparator}prepared'),
      ),
      clock: () => DateTime.utc(2026, 7, 22, 9),
    );

    try {
      final List<ProductDraft> first = await service.analyze(
        [XFile(source.path)],
        1,
        shopMode: ShopMode.damiShop,
        repository: repository,
      );
      expect(first, hasLength(1));
      expect(first.single.shopMode, ShopMode.damiShop);
      expect(first.single.reviewRequired, isTrue);
      expect(first.single.price, 0);
      expect(first.single.imagePaths.single, isNot(source.path));
      expect(await File(first.single.imagePaths.single).exists(), isTrue);
      expect(gateway.runCalls, 1);

      final batches = await repository.listWorkBatches();
      expect(batches.single.status, WorkItemStatus.needsReview);
      final items = await repository.listWorkItems(batchId: batches.single.id);
      expect(items.single.productId, first.single.id);
      expect(items.single.status, WorkItemStatus.needsReview);
      final photos = await repository.listWorkItemPhotos(
        workItemId: items.single.id,
      );
      expect(photos.single.role, 'front');
      expect(photos.single.contentHash, matches(RegExp(r'^[A-F0-9]{64}$')));
      final issues = await repository.listReviewIssues(
        workItemId: items.single.id,
        openOnly: true,
      );
      expect(issues, isNotEmpty);
      expect(issues.map((issue) => issue.code), contains('category_unmapped'));

      final second = await service.analyze(
        [XFile(source.path)],
        1,
        shopMode: ShopMode.damiShop,
        repository: repository,
      );
      expect(second.single.id, first.single.id);
      expect(gateway.runCalls, 1, reason: '완료된 같은 사진은 AI를 다시 호출하면 안 됩니다.');
      expect(await source.exists(), isTrue, reason: '원본은 절대 삭제하면 안 됩니다.');
    } finally {
      await repository.close();
      if (await root.exists()) await root.delete(recursive: true);
    }
  });

  test('인식 뒤 검증된 시세와 선택한 가격 모드를 실제 초안에 저장한다', () async {
    final root = await Directory.systemTemp.createTemp('gateway-priced-');
    final source = File('${root.path}${Platform.pathSeparator}source.png');
    await _writeTestPng(source);
    final repository = ProductRepository(
      databasePathOverride: '${root.path}${Platform.pathSeparator}products.db',
      databaseBackupDirectoryPathOverride:
          '${root.path}${Platform.pathSeparator}backups',
    );
    final gateway = _FakeCombinedGateway();
    final service = GatewayProductAnalysisService(
      gatewayFactory: () => gateway,
      managedMediaService: ManagedMediaService(
        rootDirectoryOverride: Directory(
          '${root.path}${Platform.pathSeparator}media',
        ),
      ),
      imagePreprocessor: GatewayImagePreprocessor(
        temporaryDirectoryProvider: () async =>
            Directory('${root.path}${Platform.pathSeparator}prepared'),
      ),
      clock: () => DateTime.utc(2026, 7, 22, 9),
    );

    try {
      final first = await service.analyze(
        [XFile(source.path)],
        1,
        shopMode: ShopMode.myShop,
        saleProfile: SaleProfile.clearance,
        repository: repository,
      );
      expect(first.single.price, 15900);
      expect(first.single.marketTypical, 21900);
      expect(first.single.pricingSource, PricingSource.marketV2);
      expect(first.single.marketEvidence, contains('검증 출처 3개'));
      expect(first.single.reviewRequired, isTrue, reason: '카테고리 검수는 남아야 합니다.');
      expect(gateway.runCalls, 1);
      expect(gateway.marketCalls, 1);

      final batch = (await repository.listWorkBatches()).single;
      expect(batch.saleProfile, SaleProfile.clearance);
      final jobs = await repository.listAnalysisJobs();
      expect(
        jobs.map((job) => job.stage),
        containsAll(['recognition', 'market']),
      );

      final second = await service.analyze(
        [XFile(source.path)],
        1,
        shopMode: ShopMode.myShop,
        saleProfile: SaleProfile.clearance,
        repository: repository,
      );
      expect(second.single.price, 15900);
      expect(gateway.runCalls, 1);
      expect(gateway.marketCalls, 1);
    } finally {
      await repository.close();
      if (await root.exists()) await root.delete(recursive: true);
    }
  });
}

class _FakeAnalysisGateway implements SellerAnalysisGateway {
  var runCalls = 0;

  @override
  Future<Map<String, Object?>> createAnalysisSession({
    required String workItemId,
    required int photoCount,
  }) async => <String, Object?>{
    'sessionId': 'session-stable',
    'expectedPhotoCount': photoCount,
  };

  @override
  Future<Map<String, Object?>> uploadAnalysisImage({
    required String sessionId,
    required int slot,
    required File file,
  }) async => <String, Object?>{'uploaded': true};

  @override
  Future<Map<String, Object?>> runAnalysis({
    required String sessionId,
    required String idempotencyKey,
    bool confirmRetry = false,
  }) async {
    runCalls++;
    return _recognitionResponse();
  }

  @override
  Future<Map<String, Object?>> job(String jobId) => throw UnimplementedError();
}

final class _FakeCombinedGateway extends _FakeAnalysisGateway
    implements SellerMarketGateway {
  var marketCalls = 0;

  @override
  Future<Map<String, Object?>> marketQuotes({
    required String idempotencyKey,
    required Map<String, Object?> facts,
    bool confirmRetry = false,
  }) async {
    marketCalls++;
    final observations = <Map<String, Object?>>[
      _marketObservation('bunjang', 'https://bunjang.co.kr/products/1', 20000),
      _marketObservation(
        'fruitsfamily',
        'https://fruitsfamily.com/product/2',
        22000,
      ),
      _marketObservation('bunjang', 'https://bunjang.co.kr/products/3', 24000),
    ];
    return <String, Object?>{
      'jobId': 'market-server-job',
      'result': <String, Object?>{
        'kind': 'marketQuotes',
        'model': 'market-test',
        'promptVersion': 'market-v1',
        'serverConfigVersion': 'config-v1',
        'schemaVersion': 1,
        'observations': observations,
        'rejectedObservationCount': 0,
        'verifiedSources': observations
            .map((observation) => observation['url'])
            .toList(),
        'usage': <String, Object?>{},
      },
    };
  }
}

Map<String, Object?> _marketObservation(
  String marketplace,
  String url,
  int price,
) => <String, Object?>{
  'marketplace': marketplace,
  'url': url,
  'title': 'Nike 후드티',
  'price_krw': price,
  'shipping_krw': 0,
  'listing_status': 'sold',
  'posted_at': '2026-07-20T00:00:00Z',
  'observed_at': '2026-07-22T00:00:00Z',
  'brand': 'Nike',
  'model_number': null,
  'item_type': '후드티',
  'match_tier': 'exact',
  'reason': '브랜드와 품목 일치',
};

Map<String, Object?> _recognitionResponse() => <String, Object?>{
  'jobId': 'server-job',
  'result': <String, Object?>{
    'kind': 'recognition',
    'model': 'gpt-test',
    'promptVersion': 'recognition-v1',
    'serverConfigVersion': 'config-v1',
    'evidence': <String, Object?>{
      'schema_version': 1,
      'fields': <String, Object?>{
        'brand': _observed('Nike'),
        'model_number': _unknown(),
        'item_type': _observed('후드티'),
        'target': _observed('남성'),
        'color': _observed('검정'),
        'pattern': _unknown(),
        'material': _observed('면'),
        'label_size': _observed('M'),
        'recommended_size': _observed('M'),
        'condition': _observed('사용감 있음'),
        'defects': _unknown(),
        'made_in': _unknown(),
        'estimated_year': _unknown(),
        'category_label': _observed('후드티'),
        'high_risk_brand': _unknown(),
        'authenticity_concern': _unknown(),
      },
      'photo_roles': <Object?>[
        <String, Object?>{
          'photo_id': 'photo-0',
          'role': 'front',
          'confidence': 0.99,
        },
      ],
    },
    'usage': <String, Object?>{},
  },
};

Map<String, Object?> _observed(String value) => <String, Object?>{
  'value': value,
  'confidence': 0.95,
  'status': 'observed',
  'evidence_photo_ids': <Object?>['photo-0'],
  'raw_text': value,
  'candidates': <Object?>[],
};

Map<String, Object?> _unknown() => <String, Object?>{
  'value': null,
  'confidence': 0.0,
  'status': 'unknown',
  'evidence_photo_ids': <Object?>[],
  'raw_text': null,
  'candidates': <Object?>[],
};

Future<void> _writeTestPng(File file) async {
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder);
  canvas.drawRect(
    const ui.Rect.fromLTWH(0, 0, 800, 800),
    ui.Paint()..color = const ui.Color(0xff334455),
  );
  final image = await recorder.endRecording().toImage(800, 800);
  try {
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    if (data == null) throw StateError('테스트 PNG 생성 실패');
    await file.writeAsBytes(
      data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
      flush: true,
    );
  } finally {
    image.dispose();
  }
}
