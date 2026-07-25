import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:excel/excel.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:ninety_nine_seller_mvp/config/shop_mode.dart';
import 'package:ninety_nine_seller_mvp/models/product_draft.dart';
import 'package:ninety_nine_seller_mvp/services/bunjang_excel_exporter.dart';
import 'package:ninety_nine_seller_mvp/services/bunjang_export_package_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('BunjangExportPackageService', () {
    late Directory testRoot;

    setUp(() async {
      testRoot = await Directory.systemTemp.createTemp(
        'ninety_nine_package_test_',
      );
    });

    tearDown(() async {
      if (await testRoot.exists()) {
        await testRoot.delete(recursive: true);
      }
    });

    test('원본을 보존하고 해시가 검증 가능한 완성 패키지만 원자적으로 공개한다', () async {
      final sourceA = Directory(p.join(testRoot.path, 'source-a'));
      final sourceB = Directory(p.join(testRoot.path, 'source-b'));
      await sourceA.create();
      await sourceB.create();
      final first = await _writeImage(sourceA, '20260722_120003.JPG', const [
        1,
        2,
        3,
        4,
      ]);
      final second = await _writeImage(sourceA, '20260722_120001.png', const [
        5,
        6,
        7,
      ]);
      final third = await _writeImage(
        sourceB,
        '20260722_120002.jpg',
        // The same bytes as [first] prove that indices, not just hashes,
        // keep package names unique.
        const [1, 2, 3, 4],
      );
      final originalBytes = <String, List<int>>{
        first.path: await first.readAsBytes(),
        second.path: await second.readAsBytes(),
        third.path: await third.readAsBytes(),
      };
      final outputRoot = Directory(p.join(testRoot.path, 'exports'));
      final service = BunjangExportPackageService(
        clock: () => DateTime.utc(2026, 7, 22, 12, 34, 56),
        idFactory: () => 'fixed-partial-id',
      );

      final package = await service.create(
        batchId: 'batch-42',
        products: [
          _draft(id: 'product-a', imagePaths: [first.path, second.path]),
          _draft(id: 'product-b', imagePaths: [third.path]),
        ],
        outputRoot: outputRoot,
      );

      expect(await package.directory.exists(), isTrue);
      expect(p.basename(package.directory.path), startsWith('Bunjang_'));
      expect(p.basename(package.directory.path), isNot(contains('.partial-')));
      expect(package.productCount, 2);
      expect(package.imageCount, 3);
      expect(await package.workbook.exists(), isTrue);
      expect(await package.manifest.exists(), isTrue);
      expect(await package.validationReport.exists(), isTrue);

      final rootEntries = await outputRoot.list().toList();
      expect(rootEntries.whereType<Directory>(), hasLength(1));
      expect(
        rootEntries.map((entry) => p.basename(entry.path)),
        everyElement(isNot(contains('.partial-'))),
      );

      final manifest =
          jsonDecode(await package.manifest.readAsString())
              as Map<String, dynamic>;
      expect(manifest['schemaVersion'], 1);
      expect(manifest['batchId'], 'batch-42');
      expect(manifest['validationWarnings'], isEmpty);
      final workbookManifest = manifest['workbook'] as Map<String, dynamic>;
      final workbookBytes = await package.workbook.readAsBytes();
      expect(workbookManifest['fileName'], 'bunjang_upload.xlsx');
      expect(workbookManifest['rowCount'], 2);
      expect(workbookManifest['bytes'], workbookBytes.length);
      expect(
        workbookManifest['sha256'],
        sha256.convert(workbookBytes).toString(),
      );

      final imageEntries = (manifest['images'] as List<dynamic>)
          .cast<Map<String, dynamic>>();
      expect(imageEntries, hasLength(3));
      final packagedNames = imageEntries
          .map((entry) => entry['fileName'] as String)
          .toList();
      expect(packagedNames.toSet(), hasLength(packagedNames.length));
      expect(
        packagedNames,
        everyElement(
          matches(
            RegExp(
              r'^[A-Za-z0-9_-]+_\d{3}_\d{2}_[0-9a-f]{8}\.(jpg|jpeg|png|webp)$',
            ),
          ),
        ),
      );

      for (final imageEntry in imageEntries) {
        final packagedImage = File(
          p.join(package.directory.path, imageEntry['fileName'] as String),
        );
        final bytes = await packagedImage.readAsBytes();
        expect(imageEntry['bytes'], bytes.length);
        expect(imageEntry['sha256'], sha256.convert(bytes).toString());
      }

      final workbook = Excel.decodeBytes(workbookBytes);
      final sheet = workbook['시트1'];
      final manifestProducts = (manifest['products'] as List<dynamic>)
          .cast<Map<String, dynamic>>();
      for (var index = 0; index < manifestProducts.length; index++) {
        final expectedNames =
            (manifestProducts[index]['images'] as List<dynamic>)
                .cast<String>()
                .join(',');
        expect(_cellText(sheet, 33, index + 5), expectedNames);
      }

      expect(
        await package.validationReport.readAsString(),
        allOf(
          contains('status: PASS'),
          contains('products: 2'),
          contains('images: 3'),
        ),
      );
      for (final original in originalBytes.entries) {
        final source = File(original.key);
        expect(await source.exists(), isTrue);
        expect(await source.readAsBytes(), original.value);
      }
    });

    test('지원하지 않는 이미지 형식은 이름만 jpg로 바꾸지 않고 차단한다', () async {
      final source = Directory(p.join(testRoot.path, 'source'));
      await source.create();
      final gif = await _writeImage(source, 'animated.gif', const [
        71,
        73,
        70,
        56,
        57,
        97,
      ]);
      final outputRoot = Directory(p.join(testRoot.path, 'exports'));
      final service = BunjangExportPackageService();
      final product = _draft(id: 'unsupported', imagePaths: [gif.path]);

      final issues = await service.validate([product]);
      expect(
        issues,
        contains(
          isA<ExportValidationIssue>().having(
            (issue) => issue.code,
            'code',
            'unsupported_image_format',
          ),
        ),
      );
      await expectLater(
        service.create(
          batchId: 'unsupported',
          products: [product],
          outputRoot: outputRoot,
        ),
        throwsA(
          isA<BunjangExportValidationException>().having(
            (error) => error.issues.map((issue) => issue.code),
            'issue codes',
            contains('unsupported_image_format'),
          ),
        ),
      );

      expect(await outputRoot.exists(), isFalse);
      expect(await gif.exists(), isTrue);
      expect(await gif.readAsBytes(), const [71, 73, 70, 56, 57, 97]);
    });

    test('중간 생성 실패 시 partial 폴더를 지우고 원본은 보존한다', () async {
      final source = Directory(p.join(testRoot.path, 'source'));
      await source.create();
      final image = await _writeImage(source, '20260722_120001.jpg', const [
        9,
        8,
        7,
        6,
      ]);
      final outputRoot = Directory(p.join(testRoot.path, 'exports'));
      final service = BunjangExportPackageService(
        excelExporter: _FailingExcelExporter(),
        idFactory: () => 'failed-export',
      );

      await expectLater(
        service.create(
          batchId: 'failure',
          products: [
            _draft(id: 'failure', imagePaths: [image.path]),
          ],
          outputRoot: outputRoot,
        ),
        throwsA(isA<StateError>()),
      );

      expect(await outputRoot.exists(), isTrue);
      expect(await outputRoot.list().toList(), isEmpty);
      expect(await image.exists(), isTrue);
      expect(await image.readAsBytes(), const [9, 8, 7, 6]);
    });

    test('한글 경로에서 100상품 패키지를 충돌 없이 생성한다', () async {
      final source = Directory(p.join(testRoot.path, '실사진 원본'));
      await source.create(recursive: true);
      final products = <ProductDraft>[];
      for (var index = 0; index < 100; index++) {
        final image = await _writeImage(
          source,
          '중복 이름 ${index.toString().padLeft(3, '0')}.jpg',
          <int>[0xFF, 0xD8, index, index ^ 0x5A, 0xFF, 0xD9],
        );
        products.add(
          _draft(
            id: 'product-${index.toString().padLeft(3, '0')}',
            imagePaths: <String>[image.path],
          ),
        );
      }
      final outputRoot = Directory(p.join(testRoot.path, '내보내기 결과'));
      final stopwatch = Stopwatch()..start();

      final package =
          await BunjangExportPackageService(
            clock: () => DateTime.utc(2026, 7, 22, 13),
            idFactory: () => 'hundred-products',
          ).create(
            batchId: '한글-배치-100',
            products: products,
            outputRoot: outputRoot,
          );
      stopwatch.stop();

      expect(package.productCount, 100);
      expect(package.imageCount, 100);
      expect(await package.directory.exists(), isTrue);
      final manifest =
          jsonDecode(await package.manifest.readAsString())
              as Map<String, dynamic>;
      final manifestProducts = (manifest['products'] as List<dynamic>)
          .cast<Map<String, dynamic>>();
      final images = (manifest['images'] as List<dynamic>)
          .cast<Map<String, dynamic>>();
      expect(manifestProducts, hasLength(100));
      expect(images, hasLength(100));
      expect(images.map((entry) => entry['fileName']).toSet(), hasLength(100));
      final workbook = Excel.decodeBytes(await package.workbook.readAsBytes());
      expect(workbook['시트1'].maxRows, greaterThanOrEqualTo(105));
      expect(
        await package.validationReport.readAsString(),
        allOf(contains('status: PASS'), contains('products: 100')),
      );
      // A generous local regression guard catches accidental quadratic work
      // without pretending to benchmark every staff PC in CI.
      expect(stopwatch.elapsed, lessThan(const Duration(seconds: 30)));
    }, timeout: const Timeout(Duration(minutes: 1)));
  });
}

Future<File> _writeImage(
  Directory directory,
  String name,
  List<int> bytes,
) async {
  final file = File(p.join(directory.path, name));
  await file.writeAsBytes(bytes, flush: true);
  return file;
}

ProductDraft _draft({required String id, required List<String> imagePaths}) {
  return ProductDraft(
    id: id,
    imagePaths: imagePaths,
    brand: '테스트브랜드',
    itemName: '빈티지 셔츠',
    categoryLarge: '패션의류',
    categorySmall: '320210100',
    target: '남녀공용',
    color: '네이비',
    labelSize: 'M',
    recommendedSize: 'M',
    material: '면 100%',
    conditionScore: 8,
    defects: '없음',
    innerTagInfo: '표기 확인',
    modelNo: 'TEST-001',
    madeIn: '대한민국',
    estimatedYear: '2024',
    price: 19900,
    title: '[M] 테스트브랜드 빈티지 셔츠',
    description: '테스트용 상품 설명입니다.',
    tags: const ['테스트브랜드', '빈티지셔츠'],
    shopMode: ShopMode.bunjang,
    pricingSource: PricingSource.bunjangAnchor,
  );
}

String? _cellText(Sheet sheet, int column, int row) {
  return sheet
      .cell(CellIndex.indexByColumnRow(columnIndex: column, rowIndex: row))
      .value
      ?.toString();
}

class _FailingExcelExporter extends BunjangExcelExporter {
  @override
  Future<File> export(
    List<ProductDraft> products, {
    required Directory outputDirectory,
    Map<String, List<String>> imageFileNamesByProductId = const {},
    String? outputFileName,
  }) {
    throw StateError('injected workbook failure');
  }
}
