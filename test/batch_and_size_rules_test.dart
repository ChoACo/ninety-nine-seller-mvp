import 'dart:io';

import 'package:excel/excel.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ninety_nine_seller_mvp/models/bunjang_clothing_size_rules.dart';
import 'package:ninety_nine_seller_mvp/models/photo_workflow_rules.dart';
import 'package:ninety_nine_seller_mvp/models/product_draft.dart';
import 'package:ninety_nine_seller_mvp/models/product_repository.dart';
import 'package:ninety_nine_seller_mvp/services/bunjang_excel_exporter.dart';
import 'package:ninety_nine_seller_mvp/services/listing_text_service.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('ProductDatabaseSchema', () {
    test(
      'skips market_low when a partial legacy migration already added it',
      () async {
        sqfliteFfiInit();
        final tempDirectory = await Directory.systemTemp.createTemp(
          'ninety_nine_schema_test_',
        );
        final databasePath =
            '${tempDirectory.path}${Platform.pathSeparator}products.db';

        try {
          final legacyDatabase = await databaseFactoryFfi.openDatabase(
            databasePath,
            options: OpenDatabaseOptions(
              version: 1,
              onCreate: (database, version) async {
                await database.execute('''
                CREATE TABLE products (
                  id TEXT PRIMARY KEY,
                  market_low INTEGER DEFAULT 0
                )
              ''');
              },
            ),
          );
          await legacyDatabase.close();

          final upgradedDatabase = await databaseFactoryFfi.openDatabase(
            databasePath,
            options: OpenDatabaseOptions(
              version: 2,
              onUpgrade: (database, oldVersion, newVersion) async {
                await ProductDatabaseSchema.ensureMarketColumns(database);
              },
            ),
          );
          try {
            await ProductDatabaseSchema.ensureMarketColumns(upgradedDatabase);
            final columns = await upgradedDatabase.rawQuery(
              'PRAGMA table_info(products)',
            );
            final columnNames = columns
                .map((row) => row['name']?.toString())
                .whereType<String>()
                .toList();

            expect(
              columnNames.where((name) => name == 'market_low'),
              hasLength(1),
            );
            expect(
              columnNames.toSet(),
              containsAll(ProductDatabaseSchema.marketColumns.keys),
            );
          } finally {
            await upgradedDatabase.close();
          }
        } finally {
          if (await tempDirectory.exists()) {
            await tempDirectory.delete(recursive: true);
          }
        }
      },
    );
  });

  group('BatchPhotoGrouper', () {
    test('uses a large capture-time gap as the product boundary', () {
      final start = DateTime(2026, 7, 4, 14, 24, 29);
      final times = <DateTime>[
        for (var index = 0; index < 6; index++)
          start.add(Duration(seconds: index * 2)),
        for (var index = 0; index < 6; index++)
          start.add(Duration(seconds: 90 + index * 2)),
      ];

      expect(BatchPhotoGrouper.inferGroupSizes(times), [6, 6]);
    });

    test('keeps every inferred product within three to eight photos', () {
      expect(BatchPhotoGrouper.minPhotos, 3);
      expect(BatchPhotoGrouper.maxPhotos, 8);
      final start = DateTime(2026, 7, 4, 14);
      final times = <DateTime>[
        for (var product = 0; product < 10; product++)
          for (var photo = 0; photo < 6; photo++)
            start.add(Duration(seconds: product * 60 + photo * 2)),
      ];

      final sizes = BatchPhotoGrouper.inferGroupSizes(times);
      expect(sizes.fold<int>(0, (sum, size) => sum + size), times.length);
      expect(
        sizes.every(
          (size) =>
              size >= BatchPhotoGrouper.minPhotos &&
              size <= BatchPhotoGrouper.maxPhotos,
        ),
        isTrue,
      );
    });

    test('allows one-photo removal only while three photos remain', () {
      expect(BatchPhotoGrouper.canRemovePhoto(4), isTrue);
      expect(BatchPhotoGrouper.canRemovePhoto(3), isFalse);
      expect(BatchPhotoGrouper.canRemovePhoto(2), isFalse);
    });

    test('validates cross-group drag moves against both group limits', () {
      expect(
        BatchPhotoGrouper.validatePhotoMove(
          sourceGroupIndex: 0,
          targetGroupIndex: 1,
          sourcePhotoCount: 4,
          targetPhotoCount: 7,
        ),
        PhotoGroupMoveValidation.allowed,
      );
      expect(
        BatchPhotoGrouper.validatePhotoMove(
          sourceGroupIndex: 0,
          targetGroupIndex: 0,
          sourcePhotoCount: 4,
          targetPhotoCount: 4,
        ),
        PhotoGroupMoveValidation.sameGroup,
      );
      expect(
        BatchPhotoGrouper.validatePhotoMove(
          sourceGroupIndex: 0,
          targetGroupIndex: 1,
          sourcePhotoCount: 3,
          targetPhotoCount: 4,
        ),
        PhotoGroupMoveValidation.sourceWouldBeTooSmall,
      );
      expect(
        BatchPhotoGrouper.validatePhotoMove(
          sourceGroupIndex: 0,
          targetGroupIndex: 1,
          sourcePhotoCount: 4,
          targetPhotoCount: 8,
        ),
        PhotoGroupMoveValidation.targetWouldBeTooLarge,
      );
    });
  });

  group('ImageChronology', () {
    test('sorts original camera names from oldest to newest', () {
      final sorted = ImageChronology.sortPaths([
        r'C:\photos\20260704_142504.jpg',
        r'C:\photos\20260704_142429.jpg',
        r'C:\photos\20260704_142433.jpg',
      ]);

      expect(sorted, [
        r'C:\photos\20260704_142429.jpg',
        r'C:\photos\20260704_142433.jpg',
        r'C:\photos\20260704_142504.jpg',
      ]);
    });
  });

  group('BunjangClothingSizeRules', () {
    test('reads a visible numeric top size instead of confirmation text', () {
      expect(
        BunjangClothingSizeRules.normalize(
          categorySmall: '상의',
          recommended: '확인 필요',
          label: '100호',
        ),
        '100',
      );
    });

    test('normalizes waist notation for the bottom-size column', () {
      expect(
        BunjangClothingSizeRules.normalize(
          categorySmall: '하의',
          recommended: '확인 필요',
          label: 'W32',
        ),
        '32',
      );
      expect(
        BunjangClothingSizeRules.sizeColumn(
          '하의',
          BunjangClothingSizeRules.categoryId('하의'),
        ),
        4,
      );
    });

    test(
      'converts waist circumference centimeters to the nearest inch size',
      () {
        expect(
          BunjangClothingSizeRules.normalize(
            categorySmall: '하의',
            recommended: '확인 필요',
            label: '허리 86cm',
          ),
          '34',
        );
        expect(
          BunjangClothingSizeRules.normalize(
            categorySmall: '하의',
            recommended: '90cm',
            label: '',
          ),
          '36',
        );
      },
    );

    test(
      'keeps automatic missing, unreadable, and other size values unknown',
      () {
        expect(
          BunjangClothingSizeRules.normalize(
            categorySmall: '상의',
            recommended: '기타',
            label: '2',
          ),
          '2',
        );
        expect(
          BunjangClothingSizeRules.normalize(
            categorySmall: '상의',
            recommended: '기타',
            label: '확인 필요',
          ),
          '',
        );
        for (final value in <String?>[
          null,
          '',
          '   ',
          '사이즈 인식 불가',
          '라벨 판독 불가',
          '알 수 없음',
          '사이즈 확인 필요',
          '표기 없음',
          'size unknown',
          '기타',
          'Other',
        ]) {
          expect(
            BunjangClothingSizeRules.normalize(
              categorySmall: '상의',
              recommended: value,
              label: null,
            ),
            '',
            reason: 'Unknown size was forced for "$value".',
          );
        }
      },
    );

    test('allows 기타 only for an explicit manual editor choice', () {
      expect(
        BunjangClothingSizeRules.normalize(
          categorySmall: '상의',
          recommended: '기타',
          label: '확인 필요',
          allowManualOther: true,
        ),
        '기타',
      );
      expect(
        BunjangClothingSizeRules.uploadValue(
          categorySmall: '상의',
          size: '기타',
          label: '확인 필요',
        ),
        '',
      );
      expect(
        BunjangClothingSizeRules.uploadValue(
          categorySmall: '상의',
          size: '기타',
          label: '확인 필요',
          allowManualOther: true,
        ),
        '기타',
      );
    });

    test('separates a descriptive Free recommendation from upload size', () {
      expect(
        BunjangClothingSizeRules.uploadValue(
          categorySmall: '상의',
          size: 'Free (여성 55~66 추천)',
          label: '확인 필요',
          target: '여성',
        ),
        'Free',
      );
      expect(
        generateExcelBodyText({
          'name': '여성 블라우스',
          'size': 'Free',
          'size_recommend': 'Free (여성 55~66 추천)',
          'price': '5,000원',
          'comment': '테스트',
          'detail_tip': '테스트',
          'fabric': '면',
          'condition': '8/10',
        }),
        contains('Size : Free (여성 55~66 추천)'),
      );
    });

    test('uses the target-specific Bunjang category IDs', () {
      expect(
        BunjangClothingSizeRules.categoryId('상의', target: '여성'),
        310260100,
      );
      expect(
        BunjangClothingSizeRules.categoryId('하의', target: '여성'),
        310150010,
      );
      expect(
        BunjangClothingSizeRules.categoryId('아우터', target: '남성'),
        320300300,
      );
      expect(
        BunjangClothingSizeRules.categoryId('상의', target: '아동'),
        500118006,
      );
    });

    test('normalizes sports letter sizes and rejects unsupported numbers', () {
      expect(
        BunjangClothingSizeRules.normalize(
          categorySmall: '스포츠/등산복',
          recommended: 'XXL',
          label: '',
        ),
        '2XL',
      );
      expect(
        BunjangClothingSizeRules.normalize(
          categorySmall: '스포츠/등산복',
          recommended: '100',
          label: '100',
        ),
        '',
      );
      expect(
        BunjangClothingSizeRules.sizeColumn(
          '스포츠/등산복',
          BunjangClothingSizeRules.categoryId('스포츠/등산복'),
        ),
        5,
      );
    });
  });

  test('listing description uses product-specific comment and detail tip', () {
    final description = ListingTextService.description(
      name: '테스트 셔츠 네이비',
      size: 'M',
      price: 12900,
      material: '면 100%',
      condition: '8/10, 큰 오염 없음',
      comment: '네이비 컬러감이 돋보이는 셔츠입니다.',
      detailTip: '표기 사이즈는 M이며 실측과 사진을 함께 확인해 주세요.',
    );

    expect(description, contains('네이비 컬러감이 돋보이는 셔츠입니다.'));
    expect(description, contains('표기 사이즈는 M이며'));
    expect(description, isNot(contains('데일리로 활용하기 좋은 컨디션')));
  });

  test('listing description prints the API failure instead of 0 won', () {
    const failure = '검색 실패 (HTTP 429, rate_limit_exceeded)';
    final description = ListingTextService.description(
      name: '테스트 상품',
      size: 'M',
      price: 0,
      priceFailure: failure,
      material: '면 100%',
      condition: '8/10, 큰 오염 없음',
      comment: '테스트 상품입니다.',
      detailTip: '표기 사이즈는 M입니다.',
    );

    expect(description, contains(failure));
    expect(description, isNot(contains('\n0원')));
  });

  test('old fallback-priced products remain excluded from Excel', () {
    final product = _pricingDraft(
      price: 59900,
      marketEvidence: '실제 시세 근거 부족: 브랜드·카테고리 기본가로 임시 산정',
    );
    product.reviewRequired = false;

    expect(product.hasVerifiedSearchPrice, isFalse);
    expect(product.isExportReady, isFalse);
    expect(product.priceFailureMessage, startsWith('검색 실패 ('));
  });

  test(
    'export preserves template rows and writes product data at row six',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'ninety_nine_export_test_',
      );
      addTearDown(() async {
        if (await directory.exists()) {
          await directory.delete(recursive: true);
        }
      });

      final description = ListingTextService.description(
        name: '테스트 상품',
        size: '32',
        price: 29900,
        material: '면 100%',
        condition: '8/10, 큰 오염 없음',
        comment: '블루 컬러감이 돋보이는 데님 팬츠입니다.',
        detailTip: '표기 사이즈는 W32이며 실측과 사진을 함께 확인해 주세요.',
      );
      final product = ProductDraft(
        id: 'test-product',
        imagePaths: const [
          r'C:\photos\20260704_142504.jpg',
          r'C:\photos\20260704_142429.jpg',
          r'C:\photos\20260704_142433.jpg',
        ],
        brand: '테스트브랜드',
        itemName: '데님 팬츠',
        categoryLarge: '패션의류',
        categorySmall: '320120100',
        target: '남녀공용',
        color: '블루',
        labelSize: 'W32',
        recommendedSize: '32',
        material: '면 100%',
        conditionScore: 8,
        defects: '없음',
        innerTagInfo: '표기 확인',
        modelNo: 'TEST-001',
        madeIn: '대한민국',
        estimatedYear: '2024',
        price: 29900,
        title: '[32] 테스트브랜드 데님 팬츠 블루',
        description: description,
        tags: const ['테스트브랜드', '데님팬츠', '32사이즈', '캐주얼', '데일리'],
        marketLow: 25000,
        marketTypical: 30000,
        marketHigh: 35000,
        marketConfidence: 80,
        marketEvidence: '동일제품 검색 시세 확인',
        pricingSource: PricingSource.marketV2,
      );
      final freeDescription = generateExcelBodyText({
        'name': '테스트 여성 블라우스',
        'size': 'Free',
        'size_recommend': 'Free (여성 55~66 추천)',
        'price': '12,900원',
        'comment': '여성용 실루엣의 블라우스입니다.',
        'detail_tip': '55~66 사이즈에 추천합니다.',
        'fabric': '면',
        'condition': '8/10',
      });
      final freeProduct = ProductDraft(
        id: 'free-size-product',
        imagePaths: const [r'C:\photos\free_size.jpg'],
        brand: '테스트브랜드',
        itemName: '블라우스',
        categoryLarge: '패션의류',
        categorySmall: '310260100',
        target: '여성',
        color: '화이트',
        labelSize: '확인 필요',
        recommendedSize: 'Free',
        material: '면',
        conditionScore: 8,
        defects: '없음',
        innerTagInfo: '확인 필요',
        modelNo: '확인 필요',
        madeIn: '확인 필요',
        estimatedYear: '확인 필요',
        price: 12900,
        title: '[Free] 테스트 여성 블라우스',
        description: freeDescription,
        tags: const ['블라우스'],
        pricingSource: PricingSource.manual,
        manualApproved: true,
      );
      final manuallyOtherSizedProduct = ProductDraft(
        id: 'manual-other-size-product',
        imagePaths: const [r'C:\photos\manual_other_size.jpg'],
        brand: '테스트브랜드',
        itemName: '빈티지 셔츠',
        categoryLarge: '패션의류',
        categorySmall: '310260100',
        target: '남녀공용',
        color: '베이지',
        labelSize: '확인 필요',
        recommendedSize: '기타',
        material: '면',
        conditionScore: 8,
        defects: '없음',
        innerTagInfo: '확인 필요',
        modelNo: '확인 필요',
        madeIn: '확인 필요',
        estimatedYear: '확인 필요',
        price: 12900,
        title: '[기타] 테스트 빈티지 셔츠',
        description: '사용자가 기타 사이즈를 직접 선택한 상품입니다.',
        tags: const ['빈티지셔츠'],
        pricingSource: PricingSource.manual,
        manualApproved: true,
      );

      expect(product.isExportReady, isTrue);

      final templateData = await rootBundle.load(
        'assets/bgzt_template_202604.xlsx',
      );
      final template = Excel.decodeBytes(
        templateData.buffer.asUint8List(
          templateData.offsetInBytes,
          templateData.lengthInBytes,
        ),
      );
      final outputFile = await BunjangExcelExporter().export([
        product,
        freeProduct,
        manuallyOtherSizedProduct,
      ], outputDirectory: directory);
      expect(outputFile.parent.absolute.path, directory.absolute.path);
      final generated = Excel.decodeBytes(await outputFile.readAsBytes());
      final templateSheet = template['시트1'];
      final outputSheet = generated['시트1'];

      for (var row = 0; row < 5; row++) {
        for (var column = 0; column < 36; column++) {
          expect(
            _cellText(outputSheet, column, row),
            _cellText(templateSheet, column, row),
            reason:
                'Template cell changed at row ${row + 1}, column ${column + 1}',
          );
        }
      }

      expect(_cellText(outputSheet, 0, 5), product.title);
      expect(_cellText(outputSheet, 1, 5), '320120100');
      expect(_cellText(outputSheet, 3, 5), isNull);
      expect(_cellText(outputSheet, 4, 5), '32');
      expect(_cellText(outputSheet, 5, 5), isNull);
      expect(_cellText(outputSheet, 23, 5), description);
      expect(_cellText(outputSheet, 23, 5)!.split('\n').first, '#Ninety_nine');
      expect(_cellText(outputSheet, 23, 5), isNot(contains(product.title)));
      expect(
        _cellText(outputSheet, 33, 5),
        '20260704_142429.jpg,20260704_142433.jpg,20260704_142504.jpg',
      );
      expect(_cellText(outputSheet, 3, 6), 'Free');
      expect(_cellText(outputSheet, 4, 6), isNull);
      expect(_cellText(outputSheet, 5, 6), isNull);
      expect(_cellText(outputSheet, 23, 6), contains('Free (여성 55~66 추천)'));
      expect(_cellText(outputSheet, 3, 6), isNot(contains('여성 55~66 추천')));
      expect(_cellText(outputSheet, 3, 7), '기타');
    },
  );
}

ProductDraft _pricingDraft({
  required int price,
  required String marketEvidence,
}) {
  return ProductDraft(
    id: 'pricing-test',
    imagePaths: const [],
    brand: '테스트브랜드',
    itemName: '테스트 상품',
    categoryLarge: '의류',
    categorySmall: '상의',
    target: '남녀공용',
    color: '블랙',
    labelSize: 'M',
    recommendedSize: 'M',
    material: '면 100%',
    conditionScore: 8,
    defects: '없음',
    innerTagInfo: '확인 필요',
    modelNo: '확인 필요',
    madeIn: '확인 필요',
    estimatedYear: '확인 필요',
    price: price,
    title: '[M] 테스트 상품',
    description: '테스트 설명',
    tags: const ['테스트'],
    marketEvidence: marketEvidence,
  );
}

String? _cellText(Sheet sheet, int column, int row) {
  return sheet
      .cell(CellIndex.indexByColumnRow(columnIndex: column, rowIndex: row))
      .value
      ?.toString();
}
