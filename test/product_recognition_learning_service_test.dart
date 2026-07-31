import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ninety_nine_seller_mvp/catalog/bunjang_clothing_category.dart';
import 'package:ninety_nine_seller_mvp/models/product_auto_fill.dart';
import 'package:ninety_nine_seller_mvp/models/product_listing.dart';
import 'package:ninety_nine_seller_mvp/models/product_recognition_learning.dart';
import 'package:ninety_nine_seller_mvp/services/product_recognition_learning_service.dart';

void main() {
  const analyzer = ProductRecognitionLearningAnalyzer();
  final now = DateTime.utc(2026, 7, 30, 12);

  test('brand alias needs three direct edits and ninety percent agreement', () {
    final insufficient = analyzer.analyze(
      currentProfile: _profile(),
      recognitionLogs: const [],
      correctionLogs: [
        _correction('p1', ProductLearningField.brand, 'Slone Island', '스톤아일랜드'),
        _correction('p2', ProductLearningField.brand, 'Slone Island', '스톤아일랜드'),
      ],
      canonicalBrands: const {'스톤아일랜드'},
      currentBrandAliases: const {},
      canonicalCategoryIds: const {'310260100'},
      now: now,
    );
    final enough = analyzer.analyze(
      currentProfile: _profile(),
      recognitionLogs: const [],
      correctionLogs: [
        _correction('p1', ProductLearningField.brand, 'Slone Island', '스톤아일랜드'),
        _correction('p2', ProductLearningField.brand, 'Slone Island', '스톤아일랜드'),
        _correction('p3', ProductLearningField.brand, 'Slone Island', '스톤아일랜드'),
      ],
      canonicalBrands: const {'스톤아일랜드'},
      currentBrandAliases: const {},
      canonicalCategoryIds: const {'310260100'},
      now: now,
    );

    expect(
      insufficient.learningCandidates.single.decision,
      ProductLearningDecision.collectMoreData,
    );
    expect(
      enough.learningCandidates.single.decision,
      ProductLearningDecision.autoApply,
    );
    expect(
      enough.profilePatch['brandAliasesToAdd'],
      isA<List>().having((values) => values.length, 'length', 1),
    );
  });

  test('conflicts and unknown canonical brands never auto apply', () {
    final result = analyzer.analyze(
      currentProfile: _profile(),
      recognitionLogs: const [],
      correctionLogs: [
        _correction('p1', ProductLearningField.brand, 'SL0NE', '스톤아일랜드'),
        _correction('p2', ProductLearningField.brand, 'SL0NE', '스톤아일랜드'),
        _correction('p3', ProductLearningField.brand, 'SL0NE', '스톤아일랜드'),
        _correction('p4', ProductLearningField.brand, 'SL0NE', '미등록브랜드'),
        _correction('p5', ProductLearningField.brand, 'MYSTERY', '미등록브랜드'),
        _correction('p6', ProductLearningField.brand, 'MYSTERY', '미등록브랜드'),
        _correction('p7', ProductLearningField.brand, 'MYSTERY', '미등록브랜드'),
      ],
      canonicalBrands: const {'스톤아일랜드'},
      currentBrandAliases: const {},
      canonicalCategoryIds: const {'310260100'},
      now: now,
    );

    expect(
      result.learningCandidates.where(
        (candidate) => candidate.decision == ProductLearningDecision.autoApply,
      ),
      isEmpty,
    );
    expect(result.requiresManualReview, isTrue);
    expect(
      result.learningCandidates.map((candidate) => candidate.reasonCode),
      containsAll(['conflictingEvidence', 'unknownCanonicalBrand']),
    );
  });

  test('non-direct evidence is never treated as truth', () {
    final result = analyzer.analyze(
      currentProfile: _profile(),
      recognitionLogs: const [],
      correctionLogs: [
        for (var index = 0; index < 5; index++)
          _correction(
            'p$index',
            ProductLearningField.brand,
            'Slone Island',
            '스톤아일랜드',
            source: ProductCorrectionSource.acceptedSuggestion,
          ),
      ],
      canonicalBrands: const {'스톤아일랜드'},
      currentBrandAliases: const {},
      canonicalCategoryIds: const {'310260100'},
      now: now,
    );

    expect(result.learningCandidates, isEmpty);
    expect(result.analysisSummary['userCorrectionLogCount'], 0);
    expect(result.proposedProfileVersion, isNull);
    final evidenceBySource =
        result.analysisSummary['evidenceBySource']! as Map<String, Object?>;
    expect(
      evidenceBySource['acceptedSuggestion'],
      containsPair('weightedCorrectionCount', 4.25),
    );
  });

  test(
    'category remains locked and size and gender use their own thresholds',
    () {
      const conditions = ProductCorrectionConditions(
        gender: 'female',
        categoryId: '310260100',
        brand: '스톤아일랜드',
        productType: '반팔 티셔츠',
      );
      final logs = <UserProductCorrectionLog>[
        for (var index = 0; index < 5; index++) ...[
          _correction(
            'size-$index',
            ProductLearningField.recommendedSize,
            '90',
            '여성 66',
            conditions: conditions,
          ),
          _correction(
            'gender-$index',
            ProductLearningField.gender,
            'male',
            'female',
            conditions: conditions,
          ),
        ],
        for (var index = 0; index < 3; index++)
          _correction(
            'category-$index',
            ProductLearningField.category,
            '310260200',
            '310260100',
          ),
      ];
      final result = analyzer.analyze(
        currentProfile: _profile(),
        recognitionLogs: const [],
        correctionLogs: logs,
        canonicalBrands: const {'스톤아일랜드'},
        currentBrandAliases: const {},
        canonicalCategoryIds: const {'310260100', '310260200'},
        now: now,
      );

      expect(
        result.learningCandidates
            .where(
              (candidate) =>
                  candidate.field == ProductLearningField.recommendedSize,
            )
            .single
            .decision,
        ProductLearningDecision.autoApply,
      );
      expect(
        result.learningCandidates
            .where(
              (candidate) => candidate.field == ProductLearningField.gender,
            )
            .single
            .decision,
        ProductLearningDecision.autoApply,
      );
      expect(
        result.learningCandidates
            .where(
              (candidate) => candidate.field == ProductLearningField.category,
            )
            .single
            .decision,
        ProductLearningDecision.manualReview,
      );
    },
  );

  test('one analysis proposes at most twenty profile changes', () {
    final corrections = <UserProductCorrectionLog>[
      for (var alias = 0; alias < 25; alias++)
        for (var group = 0; group < 3; group++)
          _correction(
            'p-$alias-$group',
            ProductLearningField.brand,
            'ocr-$alias',
            '공식브랜드-$alias',
          ),
    ];
    final result = analyzer.analyze(
      currentProfile: _profile(),
      recognitionLogs: const [],
      correctionLogs: corrections,
      canonicalBrands: {
        for (var index = 0; index < 25; index++) '공식브랜드-$index',
      },
      currentBrandAliases: const {},
      canonicalCategoryIds: const {'310260100'},
      now: now,
    );

    expect(result.learningCandidates, hasLength(20));
    expect((result.profilePatch['brandAliasesToAdd']! as List), hasLength(20));
  });

  test('manual review candidates are not hidden by the twenty-change cap', () {
    final result = analyzer.analyze(
      currentProfile: _profile(),
      recognitionLogs: const [],
      correctionLogs: <UserProductCorrectionLog>[
        for (var alias = 0; alias < 20; alias++)
          for (var group = 0; group < 3; group++)
            _correction(
              'auto-$alias-$group',
              ProductLearningField.brand,
              'ocr-$alias',
              '공식브랜드-$alias',
            ),
        for (var group = 0; group < 3; group++)
          _correction(
            'review-$group',
            ProductLearningField.brand,
            'unknown-ocr',
            '미등록브랜드',
          ),
      ],
      canonicalBrands: <String>{
        for (var index = 0; index < 20; index++) '공식브랜드-$index',
      },
      currentBrandAliases: const {},
      canonicalCategoryIds: const {'310260100'},
      now: now,
    );

    expect((result.profilePatch['brandAliasesToAdd']! as List), hasLength(20));
    expect(result.requiresManualReview, isTrue);
    expect(
      result.learningCandidates.any(
        (candidate) =>
            candidate.reasonCode == 'unknownCanonicalBrand' &&
            candidate.decision == ProductLearningDecision.manualReview,
      ),
      isTrue,
    );
  });

  test('an existing size normalization conflict requires review', () {
    final result = analyzer.analyze(
      currentProfile: _profile(ocrCorrections: const {'XI': 'XL'}),
      recognitionLogs: const [],
      correctionLogs: [
        _correction('p1', ProductLearningField.rawSize, 'XI', 'L'),
        _correction('p2', ProductLearningField.rawSize, 'XI', 'L'),
        _correction('p3', ProductLearningField.rawSize, 'XI', 'L'),
      ],
      canonicalBrands: const {'스톤아일랜드'},
      currentBrandAliases: const {},
      canonicalCategoryIds: const {'310260100'},
      now: now,
    );

    expect(
      result.learningCandidates.single.decision,
      ProductLearningDecision.manualReview,
    );
    expect(
      result.learningCandidates.single.reasonCode,
      'existingSizeRuleConflict',
    );
    expect(result.profilePatch['ocrCorrectionsToAdd'], isEmpty);
  });

  test(
    'local logs contain only allowlisted data and opaque product IDs',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'product-recognition-learning-',
      );
      addTearDown(() async {
        if (await directory.exists()) await directory.delete(recursive: true);
      });
      var tick = DateTime.utc(2026, 7, 30, 12);
      final service = LocalProductRecognitionLearningService(
        dataDirectory: directory.path,
        clock: () => tick = tick.add(const Duration(seconds: 1)),
      );
      final before = _listing(
        sourceSignature:
            r'C:\Very Secret Customer Folder\private-shirt.jpg|api-key-sk-secret',
        categoryId: '310260100',
        size: 'XI',
        autoFillStatus: ProductAutoFillStatus.applied,
        autoFillConfidence: 0.96,
      );
      const result = ProductAutoFillResult(
        productGroupId: 'group-1',
        categoryId: '310260100',
        suggestedCategoryIds: ['310260100'],
        size: 'XI',
        brand: '스톤아일랜드',
        rawBrand: 'SL0NE ISLAND',
        rawSize: 'XI',
        productType: '반팔 티셔츠',
        gender: ProductDetectedGender.female,
        primaryColor: '네이비',
        material: '면',
        recommendedSize: null,
        fieldConfidences: {
          'brand': 0.92,
          'rawSize': 0.96,
          'normalizedSize': 0.90,
        },
        photoRoles: ['fullGarment', 'brandLabel', 'sizeLabel'],
        detectedCondition: ProductDetectedCondition.lightWear,
        features: [],
        defects: [],
        confidence: 0.95,
        reviewReason: null,
      );
      await service.recordRecognition(before, result, const [_category]);
      await service.recordDirectCorrection(before, before.copyWith(size: 'XL'));

      final contents = <String>[];
      await for (final entity in Directory(
        service.rootPath,
      ).list(recursive: true, followLinks: false)) {
        if (entity is File) contents.add(await entity.readAsString());
      }
      final joined = contents.join('\n');
      expect(joined, isNot(contains('Very Secret Customer Folder')));
      expect(joined, isNot(contains('private-shirt.jpg')));
      expect(joined, isNot(contains('api-key-sk-secret')));
      expect(joined, isNot(contains('priceKrw')));
      expect(joined, isNot(contains('description')));
      expect(joined, contains('"rawSize":"XI"'));
      expect(
        RegExp(r'"productGroupId":"[a-f0-9]{64}"').hasMatch(joined),
        isTrue,
      );
    },
  );

  test(
    'direct edits use the latest AI size and retain other null-source edits',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'product-learning-direct-edit-',
      );
      addTearDown(() async {
        if (await directory.exists()) await directory.delete(recursive: true);
      });
      var tick = now;
      final service = LocalProductRecognitionLearningService(
        dataDirectory: directory.path,
        clock: () => tick = tick.add(const Duration(seconds: 1)),
      );
      final before = _listing(
        sourceSignature: 'direct-edit-product',
        categoryId: '310260200',
        size: 'Free',
        autoFillStatus: ProductAutoFillStatus.reviewRequired,
        autoFillConfidence: 0.55,
      );
      const result = ProductAutoFillResult(
        productGroupId: 'group-1',
        categoryId: null,
        suggestedCategoryIds: [],
        size: 'XL',
        brand: null,
        rawBrand: null,
        rawSize: 'XI',
        productType: '반팔 티셔츠',
        gender: ProductDetectedGender.review,
        primaryColor: null,
        material: null,
        recommendedSize: null,
        fieldConfidences: {
          'rawSize': 0.55,
          'normalizedSize': 0.55,
          'category': 0.20,
        },
        photoRoles: ['fullGarment', 'sizeLabel'],
        detectedCondition: ProductDetectedCondition.review,
        features: [],
        defects: [],
        confidence: 0.55,
        reviewReason: '확인 필요',
      );
      await service.recordRecognition(before, result, const [_category]);
      await service.recordDirectCorrection(
        before,
        before.copyWith(categoryId: '310260100', size: 'XL'),
      );

      final session =
          (await Directory(service.sessionsPath)
                      .list(followLinks: false)
                      .where((entity) => entity is Directory)
                      .toList())
                  .single
              as Directory;
      final line = (await File(
        '${session.path}${Platform.pathSeparator}corrections.jsonl',
      ).readAsLines()).single;
      final decoded = jsonDecode(line) as Map<String, dynamic>;
      final corrections = (decoded['corrections']! as List)
          .cast<Map<String, dynamic>>();
      expect(corrections, hasLength(2));
      final category = corrections.singleWhere(
        (entry) => entry['field'] == 'category',
      );
      final size = corrections.singleWhere(
        (entry) => entry['field'] == 'rawSize',
      );
      expect(category['beforeValue'], isNull);
      expect(category['afterValue'], '310260100');
      expect(size['beforeValue'], 'XI');
      expect(size['afterValue'], 'XL');
      expect(line, isNot(contains('"beforeValue":"Free"')));
    },
  );

  test(
    'export attempts dedupe consecutive states and keep an A-B-A final state',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'product-learning-export-attempt-',
      );
      addTearDown(() async {
        if (await directory.exists()) await directory.delete(recursive: true);
      });
      var tick = now;
      final service = LocalProductRecognitionLearningService(
        dataDirectory: directory.path,
        clock: () => tick = tick.add(const Duration(seconds: 1)),
      );
      final before = _listing(
        sourceSignature: r'C:\private\export-shirt.jpg',
        categoryId: '310260100',
        size: 'XI',
        autoFillStatus: ProductAutoFillStatus.applied,
        autoFillConfidence: 0.95,
      );
      const recognition = ProductAutoFillResult(
        productGroupId: 'group-1',
        categoryId: '310260100',
        suggestedCategoryIds: ['310260100'],
        size: 'XI',
        brand: '스톤아일랜드',
        rawSize: 'XI',
        productType: '반팔 티셔츠',
        gender: ProductDetectedGender.female,
        primaryColor: '블랙',
        material: '면',
        recommendedSize: null,
        fieldConfidences: {
          'rawSize': 0.95,
          'normalizedSize': 0.95,
          'category': 0.95,
        },
        photoRoles: ['fullGarment', 'sizeLabel'],
        detectedCondition: ProductDetectedCondition.good,
        features: [],
        defects: [],
        confidence: 0.95,
        reviewReason: null,
      );
      await service.recordRecognition(before, recognition, const [_category]);
      final edited = before.copyWith(
        categoryId: '310300200',
        size: 'XL',
        priceKrw: 123456,
        description: '내보내기 로그에 포함되면 안 되는 설명',
        manuallyEditedFields: const {
          ProductListingField.category,
          ProductListingField.size,
          ProductListingField.price,
          ProductListingField.description,
        },
      );
      await service.recordDirectCorrection(before, edited);
      await service.recordExportAttempt([edited]);
      await service.recordExportAttempt([edited]);
      await service.recordExportAttempt([before]);

      final session =
          (await Directory(service.sessionsPath)
                      .list(followLinks: false)
                      .where((entity) => entity is Directory)
                      .toList())
                  .single
              as Directory;
      final correctionFile = File(
        '${session.path}${Platform.pathSeparator}corrections.jsonl',
      );
      var lines = await correctionFile.readAsLines();
      expect(lines, hasLength(2));
      final confirmed = jsonDecode(lines.last) as Map<String, dynamic>;
      expect(confirmed['confirmation'], 'excelExportAttempt');
      expect(confirmed['source'], 'directEdit');
      final confirmedCorrections = (confirmed['corrections']! as List)
          .cast<Map<String, dynamic>>();
      expect(
        confirmedCorrections.map((entry) => entry['field']),
        containsAll(<String>['category', 'rawSize']),
      );
      expect(lines.last, isNot(contains('123456')));
      expect(lines.last, isNot(contains('내보내기 로그에 포함되면 안 되는 설명')));
      expect(lines.last, isNot(contains('export-shirt.jpg')));

      final revised = edited.copyWith(size: 'L');
      await service.recordExportAttempt([revised]);
      lines = await correctionFile.readAsLines();
      expect(lines, hasLength(3));
      await service.recordExportAttempt([edited]);
      await service.recordExportAttempt([edited]);
      lines = await correctionFile.readAsLines();
      expect(lines, hasLength(4));
      expect(
        [
          for (final line in lines.skip(1))
            (jsonDecode(line) as Map<String, dynamic>)['confirmationRevision'],
        ],
        <int>[1, 2, 3],
      );

      final analysis = await service.analyze(const [_category]);
      expect(analysis.analysisSummary['exportAttemptConfirmedProductCount'], 1);
      expect(analysis.analysisSummary['effectiveDirectCorrectionLogCount'], 1);
      final sizeCandidate = analysis.learningCandidates.singleWhere(
        (candidate) => candidate.field == ProductLearningField.rawSize,
      );
      expect(sizeCandidate.targetValue, 'XL');
      expect(sizeCandidate.distinctProductGroupCount, 1);
      expect(sizeCandidate.conflictingCorrectionCount, 0);
    },
  );

  test(
    'price-only export attempts never become learnable confirmations',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'product-learning-export-unsupported-',
      );
      addTearDown(() async {
        if (await directory.exists()) await directory.delete(recursive: true);
      });
      final service = LocalProductRecognitionLearningService(
        dataDirectory: directory.path,
        clock: () => now,
      );
      final product = _listing(
        sourceSignature: r'C:\private\price-only.jpg',
        categoryId: '310260100',
        size: 'M',
        autoFillStatus: ProductAutoFillStatus.notRun,
        autoFillConfidence: 0,
        manuallyEditedFields: const <ProductListingField>{
          ProductListingField.price,
          ProductListingField.description,
        },
      ).copyWith(priceKrw: 777777, description: '학습 로그에 저장되면 안 되는 가격 전용 수정');

      await service.recordExportAttempt([product]);
      final analysis = await service.analyze(const [_category]);

      expect(analysis.analysisSummary['exportAttemptConfirmedProductCount'], 0);
      expect(analysis.analysisSummary['userCorrectionLogCount'], 0);
      expect(analysis.learningCandidates, isEmpty);
      final session = (await Directory(
        service.sessionsPath,
      ).list(followLinks: false).toList()).whereType<Directory>().single;
      final line = (await File(
        '${session.path}${Platform.pathSeparator}corrections.jsonl',
      ).readAsLines()).single;
      expect(line, contains('"confirmation":"excelExportAttempt"'));
      expect(line, contains('"corrections":[]'));
      expect(line, isNot(contains('777777')));
      expect(line, isNot(contains('가격 전용 수정')));
      expect(line, isNot(contains('price-only.jpg')));
    },
  );

  test('profiles are immutable and stale proposals are rejected', () async {
    final directory = await Directory.systemTemp.createTemp(
      'product-learning-profile-',
    );
    addTearDown(() async {
      if (await directory.exists()) await directory.delete(recursive: true);
    });
    final service = LocalProductRecognitionLearningService(
      dataDirectory: directory.path,
      clock: () => now,
    );
    await service.loadProfile();
    const recognition = ProductAutoFillResult(
      productGroupId: 'group-1',
      categoryId: '310260100',
      suggestedCategoryIds: ['310260100'],
      size: 'XI',
      brand: '스톤아일랜드',
      rawSize: 'XI',
      productType: '반팔 티셔츠',
      gender: ProductDetectedGender.female,
      primaryColor: '블랙',
      material: '면',
      recommendedSize: null,
      fieldConfidences: {'rawSize': 0.95, 'normalizedSize': 0.95},
      photoRoles: ['fullGarment', 'sizeLabel'],
      detectedCondition: ProductDetectedCondition.good,
      features: [],
      defects: [],
      confidence: 0.95,
      reviewReason: null,
    );
    for (var index = 0; index < 3; index++) {
      final before = _listing(
        sourceSignature: 'profile-product-$index',
        categoryId: '310260100',
        size: 'XI',
        autoFillStatus: ProductAutoFillStatus.applied,
        autoFillConfidence: 0.95,
      );
      await service.recordRecognition(before, recognition, const [_category]);
      await service.recordDirectCorrection(before, before.copyWith(size: 'XL'));
    }
    final proposal = await service.analyze(const [_category]);
    final originalFile = File(
      '${service.profilesPath}${Platform.pathSeparator}1.0.0.json',
    );
    final original = await originalFile.readAsString();

    final applied = await service.approveProposal(proposal);

    expect(applied.ocrCorrections['XI'], 'XL');
    expect(await originalFile.readAsString(), original);
    expect(
      File(
        '${service.profilesPath}${Platform.pathSeparator}'
        '${applied.version}.json',
      ).existsSync(),
      isTrue,
    );
    await expectLater(
      service.approveProposal(proposal),
      throwsA(isA<StateError>()),
    );

    final restored = await service.activateProfileVersion('1.0.0');
    expect(restored.version, '1.0.0');
    expect(restored.brandAliases, isEmpty);
  });

  test('future schemas and unknown correction sources are ignored', () async {
    final directory = await Directory.systemTemp.createTemp(
      'product-learning-schema-',
    );
    addTearDown(() async {
      if (await directory.exists()) await directory.delete(recursive: true);
    });
    final service = LocalProductRecognitionLearningService(
      dataDirectory: directory.path,
      clock: () => now,
    );
    final session = Directory(
      '${service.sessionsPath}${Platform.pathSeparator}opaque',
    )..createSync(recursive: true);
    File(
      '${session.path}${Platform.pathSeparator}session.json',
    ).writeAsStringSync(
      jsonEncode({
        'schemaVersion': 1,
        'sessionId': 'opaque',
        'completed': true,
      }),
    );
    File(
      '${session.path}${Platform.pathSeparator}corrections.jsonl',
    ).writeAsStringSync(
      '${jsonEncode({'schemaVersion': 2, 'source': 'directEdit'})}\n'
      '${jsonEncode({'schemaVersion': 1, 'eventId': 'bad', 'productGroupId': 'opaque', 'occurredAt': now.toIso8601String(), 'source': 'unexpectedSource', 'corrections': []})}\n',
    );

    final result = await service.analyze(const [_category]);

    expect(result.analysisSummary['userCorrectionLogCount'], 0);
    expect(result.learningCandidates, isEmpty);
  });

  test('analyze persists a versioned proposal JSON', () async {
    final directory = await Directory.systemTemp.createTemp(
      'product-learning-proposal-',
    );
    addTearDown(() async {
      if (await directory.exists()) await directory.delete(recursive: true);
    });
    var tick = now;
    final service = LocalProductRecognitionLearningService(
      dataDirectory: directory.path,
      clock: () => tick = tick.add(const Duration(seconds: 1)),
    );
    const result = ProductAutoFillResult(
      productGroupId: 'transient-group',
      categoryId: '310260100',
      suggestedCategoryIds: ['310260100'],
      size: 'XI',
      brand: '스톤아일랜드',
      primaryColor: '블랙',
      material: '면',
      recommendedSize: null,
      productType: '반팔 티셔츠',
      gender: ProductDetectedGender.female,
      rawSize: 'XI',
      detectedCondition: ProductDetectedCondition.good,
      features: [],
      defects: [],
      confidence: 0.95,
      reviewReason: null,
    );
    for (var index = 0; index < 3; index++) {
      final before = _listing(
        sourceSignature: 'proposal-product-$index',
        categoryId: '310260100',
        size: 'XI',
        autoFillStatus: ProductAutoFillStatus.applied,
        autoFillConfidence: 0.95,
      );
      await service.recordRecognition(before, result, const [_category]);
      await service.recordDirectCorrection(before, before.copyWith(size: 'XL'));
    }

    final proposal = await service.analyze(const [_category]);
    final proposedVersion = proposal.proposedProfileVersion;

    expect(proposedVersion, isNotNull);
    final proposalFile = File(
      '${service.proposalsPath}${Platform.pathSeparator}$proposedVersion.json',
    );
    expect(await proposalFile.exists(), isTrue);
    final stored = jsonDecode(await proposalFile.readAsString()) as Map;
    expect(stored['baseProfileVersion'], '1.0.0');
    expect(stored['proposedProfileVersion'], proposedVersion);
  });

  test('one corrupt JSONL line does not hide later valid records', () async {
    final directory = await Directory.systemTemp.createTemp(
      'product-learning-corrupt-line-',
    );
    addTearDown(() async {
      if (await directory.exists()) await directory.delete(recursive: true);
    });
    var tick = now;
    final service = LocalProductRecognitionLearningService(
      dataDirectory: directory.path,
      clock: () => tick = tick.add(const Duration(seconds: 1)),
    );
    final product = _listing(
      sourceSignature: 'same-product-session',
      categoryId: '310260100',
      size: 'M',
      autoFillStatus: ProductAutoFillStatus.applied,
      autoFillConfidence: 0.95,
    );
    const result = ProductAutoFillResult(
      productGroupId: 'transient-group',
      categoryId: '310260100',
      suggestedCategoryIds: ['310260100'],
      size: 'M',
      brand: '스톤아일랜드',
      primaryColor: '블랙',
      material: '면',
      recommendedSize: null,
      productType: '반팔 티셔츠',
      gender: ProductDetectedGender.female,
      detectedCondition: ProductDetectedCondition.good,
      features: [],
      defects: [],
      confidence: 0.95,
      reviewReason: null,
    );
    await service.recordRecognition(product, result, const [_category]);
    await service.recordRecognition(product, result, const [_category]);

    final session =
        (await Directory(service.sessionsPath)
                    .list(followLinks: false)
                    .where((entity) => entity is Directory)
                    .toList())
                .single
            as Directory;
    final logFile = File(
      '${session.path}${Platform.pathSeparator}recognition.jsonl',
    );
    final validLines = await logFile.readAsLines();
    expect(validLines, hasLength(2));
    await logFile.writeAsString(
      '${validLines.first}\n{this-is-not-json\n${validLines.last}\n',
      flush: true,
    );

    final analysis = await service.analyze(const [_category]);

    expect(analysis.analysisSummary['recognitionLogCount'], 2);
  });

  test(
    'queued correction links its recognition event and measures field retry',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'product-learning-retry-link-',
      );
      addTearDown(() async {
        if (await directory.exists()) await directory.delete(recursive: true);
      });
      var tick = now;
      final service = LocalProductRecognitionLearningService(
        dataDirectory: directory.path,
        clock: () => tick = tick.add(const Duration(seconds: 1)),
      );
      final before = _listing(
        sourceSignature: 'retry-linked-product',
        categoryId: '310260100',
        size: 'XI',
        autoFillStatus: ProductAutoFillStatus.applied,
        autoFillConfidence: 0.95,
      );
      const initial = ProductAutoFillResult(
        productGroupId: 'group-1',
        categoryId: '310260100',
        suggestedCategoryIds: ['310260100'],
        size: 'XI',
        brand: '스톤아일랜드',
        rawSize: 'XI',
        primaryColor: '블랙',
        material: '면',
        recommendedSize: null,
        productType: '반팔 티셔츠',
        gender: ProductDetectedGender.female,
        fieldConfidences: {
          'normalizedSize': 0.95,
          'rawSize': 0.95,
          'category': 0.95,
        },
        detectedCondition: ProductDetectedCondition.good,
        features: [],
        defects: [],
        confidence: 0.95,
        reviewReason: null,
      );
      const correctedRetry = ProductAutoFillResult(
        productGroupId: 'group-1',
        categoryId: '310260100',
        suggestedCategoryIds: ['310260100'],
        size: 'XL',
        brand: '스톤아일랜드',
        rawSize: 'XL',
        primaryColor: '블랙',
        material: '면',
        recommendedSize: null,
        productType: '반팔 티셔츠',
        gender: ProductDetectedGender.female,
        fieldConfidences: {
          'normalizedSize': 0.95,
          'rawSize': 0.95,
          'category': 0.95,
        },
        detectedCondition: ProductDetectedCondition.good,
        features: [],
        defects: [],
        confidence: 0.95,
        reviewReason: null,
      );

      final firstWrite = service.recordRecognition(before, initial, const [
        _category,
      ]);
      final correctionWrite = service.recordDirectCorrection(
        before,
        before.copyWith(size: 'XL'),
      );
      final retryWrite = service.recordRecognition(
        before,
        correctedRetry,
        const [_category],
      );
      await Future.wait([firstWrite, correctionWrite, retryWrite]);

      final analysis = await service.analyze(const [_category]);
      final sizeMetric = analysis.fieldMetrics.singleWhere(
        (metric) => metric['field'] == 'size',
      );
      expect(sizeMetric['retrySuccessRate'], 1);

      final sessionEntities = await Directory(
        service.sessionsPath,
      ).list(followLinks: false).toList();
      final session = sessionEntities.whereType<Directory>().single;
      final correctionJson =
          jsonDecode(
                (await File(
                  '${session.path}${Platform.pathSeparator}corrections.jsonl',
                ).readAsLines()).single,
              )
              as Map<String, dynamic>;
      expect(correctionJson['recognitionEventId'], isNotNull);
      final recognitions = await File(
        '${session.path}${Platform.pathSeparator}recognition.jsonl',
      ).readAsLines();
      final retryJson = jsonDecode(recognitions.last) as Map<String, dynamic>;
      expect(retryJson['reanalysisOutcomes'], {'rawSize': true});
      expect(retryJson['reanalysisSucceeded'], isTrue);
    },
  );

  test(
    'recognized field values cannot persist paths credentials or image data',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'product-learning-sensitive-fields-',
      );
      addTearDown(() async {
        if (await directory.exists()) await directory.delete(recursive: true);
      });
      final service = LocalProductRecognitionLearningService(
        dataDirectory: directory.path,
        clock: () => now,
      );
      final product = _listing(
        sourceSignature: 'opaque-sensitive-fields',
        categoryId: '310260100',
        size: 'M',
        autoFillStatus: ProductAutoFillStatus.applied,
        autoFillConfidence: 0.95,
      );
      const pathValue = r'C:\Users\private\Pictures\label.jpg';
      const apiKey =
          'sk-proj-local-test-field-abcdefghijklmnopqrstuvwxyz123456';
      const bearer = 'Bearer local-test-field-authorization-token';
      const imageData = 'data:image/jpeg;base64,PRIVATE_FIELD_IMAGE';
      const result = ProductAutoFillResult(
        productGroupId: 'transient-group',
        categoryId: '310260100',
        suggestedCategoryIds: ['310260100'],
        size: apiKey,
        brand: pathValue,
        primaryColor: imageData,
        material: '면',
        recommendedSize: bearer,
        productType: '반팔 티셔츠',
        gender: ProductDetectedGender.female,
        rawSize: apiKey,
        fieldConfidences: {'brand': 0.91, apiKey: 0.99},
        photoRoles: [pathValue, bearer, 'brandLabel'],
        detectedCondition: ProductDetectedCondition.good,
        features: [],
        defects: [],
        confidence: 0.95,
        reviewReason: null,
      );

      try {
        await service.recordRecognition(product, result, const [_category]);
      } on ArgumentError {
        // Rejecting the entire event is an acceptable safe outcome.
      } on FormatException {
        // Rejecting the entire event is an acceptable safe outcome.
      } on StateError {
        // Rejecting the entire event is an acceptable safe outcome.
      }

      final contents = <String>[];
      if (await Directory(service.rootPath).exists()) {
        await for (final entity in Directory(
          service.rootPath,
        ).list(recursive: true, followLinks: false)) {
          if (entity is File) contents.add(await entity.readAsString());
        }
      }
      final stored = contents.join('\n');
      for (final forbidden in <String>[pathValue, apiKey, bearer, imageData]) {
        expect(stored, isNot(contains(forbidden)), reason: forbidden);
      }
    },
  );

  test('a parent-directory proposal version is rejected', () async {
    final directory = await Directory.systemTemp.createTemp(
      'product-learning-invalid-version-',
    );
    addTearDown(() async {
      if (await directory.exists()) await directory.delete(recursive: true);
    });
    final service = LocalProductRecognitionLearningService(
      dataDirectory: directory.path,
      clock: () => now,
    );
    final base = await service.loadProfile();
    await service.activateProfileVersion(base.version);
    final stateBefore = await File(service.statePath).readAsString();
    final malicious = ProductRecognitionLearningAnalysis(
      baseProfileVersion: base.version,
      proposedProfileVersion: '..',
      analysisSummary: const {},
      fieldMetrics: const [],
      learningCandidates: const [],
      profilePatch: const {},
      rejectedCandidates: const [],
      requiresManualReview: false,
      reviewReasons: const [],
    );

    await expectLater(
      service.approveProposal(malicious),
      throwsA(
        anyOf(isA<ArgumentError>(), isA<FormatException>(), isA<StateError>()),
      ),
    );
    expect(await File(service.statePath).readAsString(), stateBefore);
    expect((await service.loadProfile()).version, base.version);
  });

  test(
    'a stored proposal cannot lower a threshold by more than policy',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'product-learning-threshold-',
      );
      addTearDown(() async {
        if (await directory.exists()) await directory.delete(recursive: true);
      });
      final service = LocalProductRecognitionLearningService(
        dataDirectory: directory.path,
        clock: () => now,
      );
      final base = await service.loadProfile();
      final proposal = ProductRecognitionLearningAnalysis(
        baseProfileVersion: base.version,
        proposedProfileVersion: '1.0.0-proposal-lower-threshold',
        analysisSummary: const {},
        fieldMetrics: const [],
        learningCandidates: const [],
        profilePatch: const {
          'confidenceThresholdAdjustments': [
            {
              'field': 'brand',
              'currentThreshold': 0.82,
              'proposedThreshold': 0.70,
              'evidenceCount': 3,
              'reasonCode': 'highConfidenceCorrectionRate',
            },
          ],
        },
        rejectedCandidates: const [],
        requiresManualReview: false,
        reviewReasons: const [],
      );
      await Directory(service.proposalsPath).create(recursive: true);
      await File(
        '${service.proposalsPath}${Platform.pathSeparator}'
        '${proposal.proposedProfileVersion}.json',
      ).writeAsString(
        const JsonEncoder.withIndent('  ').convert(proposal.toJson()),
        flush: true,
      );

      await expectLater(
        service.approveProposal(proposal),
        throwsA(isA<StateError>()),
      );
      expect((await service.loadProfile()).version, base.version);
    },
  );

  test(
    'rollback rejects a profile whose internal values are invalid',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'product-learning-invalid-rollback-',
      );
      addTearDown(() async {
        if (await directory.exists()) await directory.delete(recursive: true);
      });
      final service = LocalProductRecognitionLearningService(
        dataDirectory: directory.path,
        clock: () => now,
      );
      final base = await service.loadProfile();
      await service.activateProfileVersion(base.version);
      final stateBefore = await File(service.statePath).readAsString();
      final invalid = _profile().toJson()
        ..['version'] = 'bad-profile'
        ..['confidenceThresholds'] = <String, double>{
          'brand': 0.40,
          'size': 0.82,
          'gender': 0.82,
          'category': 0.82,
        };
      await File(
        '${service.profilesPath}${Platform.pathSeparator}bad-profile.json',
      ).writeAsString(jsonEncode(invalid), flush: true);

      await expectLater(
        service.activateProfileVersion('bad-profile'),
        throwsA(isA<StateError>()),
      );
      expect(await File(service.statePath).readAsString(), stateBefore);
      expect((await service.loadProfile()).version, base.version);
    },
  );
}

const _category = BunjangClothingCategory(
  categoryId: '310260100',
  gender: '여성의류',
  category: '상의',
  item: '반팔 티셔츠',
  displayPath: '여성의류 > 상의 > 반팔 티셔츠',
);

ProductRecognitionLearningProfile _profile({
  Map<String, String> ocrCorrections = const {},
}) {
  return ProductRecognitionLearningProfile(
    version: '1.0.0',
    createdAt: DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
    brandAliases: const {},
    ocrCorrections: ocrCorrections,
    sizeRules: const [],
    genderRules: const [],
    imageRoleWeights: const {
      'fullGarment': 1,
      'brandLabel': 1,
      'sizeLabel': 1,
      'careLabel': 1,
      'defect': 1,
      'unknown': 1,
    },
    confidenceThresholds: const {
      'brand': 0.82,
      'size': 0.82,
      'gender': 0.82,
      'category': 0.82,
    },
  );
}

UserProductCorrectionLog _correction(
  String productId,
  ProductLearningField field,
  String sourceValue,
  String targetValue, {
  ProductCorrectionSource source = ProductCorrectionSource.directEdit,
  ProductCorrectionConditions conditions = const ProductCorrectionConditions(),
}) {
  return UserProductCorrectionLog(
    eventId: 'event-$productId-${field.storageName}',
    productGroupId: productId,
    occurredAt: DateTime.utc(2026, 7, 30),
    source: source,
    corrections: [
      ProductFieldCorrection(
        field: field,
        beforeValue: sourceValue,
        afterValue: targetValue,
        conditions: conditions,
        aiConfidence: 0.95,
      ),
    ],
  );
}

ProductListing _listing({
  required String sourceSignature,
  required String categoryId,
  required String size,
  required ProductAutoFillStatus autoFillStatus,
  required double autoFillConfidence,
  Set<ProductListingField> manuallyEditedFields = const <ProductListingField>{},
}) {
  return ProductListing(
    id: 'group-1',
    sourceSignature: sourceSignature,
    displayOrder: 1,
    photos: const [],
    productName: '비공개 상품명',
    categoryId: categoryId,
    gender: _category.gender,
    category: _category.category,
    item: _category.item,
    categoryDisplayPath: _category.displayPath,
    size: size,
    condition: 3,
    description: '절대 저장하면 안 되는 비공개 상품 설명',
    priceKrw: 987654,
    tags: '비공개태그',
    manuallyEditedFields: manuallyEditedFields,
    autoFillStatus: autoFillStatus,
    autoFillConfidence: autoFillConfidence,
  );
}
