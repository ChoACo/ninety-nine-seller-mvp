import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ninety_nine_seller_mvp/catalog/bunjang_clothing_category.dart';
import 'package:ninety_nine_seller_mvp/models/photo_asset.dart';
import 'package:ninety_nine_seller_mvp/models/product_auto_fill.dart';
import 'package:ninety_nine_seller_mvp/models/product_analysis_workspace.dart';
import 'package:ninety_nine_seller_mvp/models/product_listing.dart';
import 'package:ninety_nine_seller_mvp/models/product_photo_group.dart';
import 'package:ninety_nine_seller_mvp/models/product_recognition_learning.dart';
import 'package:ninety_nine_seller_mvp/screens/product_analysis_screen.dart';
import 'package:ninety_nine_seller_mvp/services/product_auto_fill_service.dart';
import 'package:ninety_nine_seller_mvp/services/product_pricing_policy.dart';
import 'package:ninety_nine_seller_mvp/services/product_recognition_learning_service.dart';
import 'package:ninety_nine_seller_mvp/utils/cancellation_token.dart';

void main() {
  testWidgets(
    'product can be reviewed, repriced by category, edited and deleted',
    (tester) async {
      final workspace = ProductAnalysisWorkspace()
        ..syncGroups([_group()], sourceFolderPath: r'C:\photos');
      final learningRepository = _FakeLearningRepository();
      await tester.pumpWidget(
        MaterialApp(
          home: ProductAnalysisScreen(
            workspace: workspace,
            onOpenExport: () {},
            categoryRepository: const _CategoryRepository(),
            learningRepository: learningRepository,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('상품 1'), findsOneWidget);
      expect(find.text('가격 미입력'), findsOneWidget);
      expect(find.text('분석 필요'), findsOneWidget);
      expect(find.text('카테고리 미선택'), findsOneWidget);
      final pendingCard = tester.widget<Card>(
        find.byKey(const Key('product-analysis-item-group-1')),
      );
      final pendingShape = pendingCard.shape! as RoundedRectangleBorder;
      expect(
        pendingShape.side.color,
        Theme.of(tester.element(find.byType(Card))).colorScheme.error,
      );

      await tester.tap(find.byKey(const Key('edit-product-group-1')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('product-category-field')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('여성의류 > 아우터 > 패딩 · 310300200').last);
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('product-user-context-field')),
        '라벨 표기 여성용',
      );
      await tester.enterText(
        find.byKey(const Key('product-size-field')),
        'Free',
      );

      expect(
        tester
            .widget<TextField>(find.byKey(const Key('product-price-field')))
            .controller!
            .text,
        '5000',
      );
      await tester.tap(find.byKey(const Key('save-product-edit-button')));
      await tester.pumpAndSettle();

      expect(find.text('5,000원'), findsOneWidget);
      expect(find.text('수동 확인 완료'), findsOneWidget);
      final completedCard = tester.widget<Card>(
        find.byKey(const Key('product-analysis-item-group-1')),
      );
      final completedShape = completedCard.shape! as RoundedRectangleBorder;
      expect(completedShape.side.color, Colors.green.shade700);
      expect(find.text('여성의류 > 아우터 > 패딩'), findsOneWidget);
      expect(workspace.items.single.userContext, '라벨 표기 여성용');
      expect(learningRepository.directCorrectionCount, 1);
      expect(learningRepository.correctionBefore?.categoryId, isNull);
      expect(learningRepository.correctionAfter?.categoryId, '310300200');

      await tester.tap(find.byKey(const Key('delete-product-group-1')));
      await tester.pumpAndSettle();
      expect(find.textContaining('원본 사진 파일은 삭제되지 않습니다.'), findsOneWidget);
      await tester.tap(find.byKey(const Key('confirm-delete-product-button')));
      await tester.pumpAndSettle();

      expect(find.text('확인할 상품이 없습니다'), findsOneWidget);
    },
  );

  testWidgets('Bunjang workspace uses Bunjang price when category changes', (
    tester,
  ) async {
    final workspace = ProductAnalysisWorkspace(
      pricingPolicy: const BunjangProductPricingPolicy(),
    )..syncGroups([_group()], sourceFolderPath: r'C:\photos');
    await tester.pumpWidget(
      MaterialApp(
        home: ProductAnalysisScreen(
          workspace: workspace,
          onOpenExport: () {},
          categoryRepository: const _CategoryRepository(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('edit-product-group-1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('product-category-field')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('여성의류 > 아우터 > 패딩 · 310300200').last);
    await tester.pumpAndSettle();

    expect(
      tester
          .widget<TextField>(find.byKey(const Key('product-price-field')))
          .controller!
          .text,
      '14000',
    );
  });

  testWidgets('gender tie-breaker is a yellow advisory, not a repair state', (
    tester,
  ) async {
    final workspace = ProductAnalysisWorkspace()
      ..syncGroups([_group()], sourceFolderPath: r'C:\photos');
    workspace.updateItem(
      workspace.items.single.copyWith(
        autoFillStatus: ProductAutoFillStatus.reviewRequired,
        autoFillMessage: '성별 단서가 없어 남성복으로 강제 할당했습니다.',
        genderTieBreaker: true,
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: ProductAnalysisScreen(
          workspace: workspace,
          onOpenExport: () {},
          categoryRepository: const _CategoryRepository(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('성별 확인 권장'), findsOneWidget);
    expect(find.text('수정 필요'), findsNothing);
    final card = tester.widget<Card>(
      find.byKey(const Key('product-analysis-item-group-1')),
    );
    final shape = card.shape! as RoundedRectangleBorder;
    expect(shape.side.color, Colors.amber.shade800);
  });

  testWidgets('one product can auto-fill category size and tags', (
    tester,
  ) async {
    final workspace = ProductAnalysisWorkspace()
      ..syncGroups([_group()], sourceFolderPath: r'C:\photos');
    final learningRepository = _FakeLearningRepository();
    await tester.pumpWidget(
      MaterialApp(
        home: ProductAnalysisScreen(
          workspace: workspace,
          onOpenExport: () {},
          categoryRepository: const _CategoryRepository(),
          autoFillAnalyzer: const _FakeAutoFillAnalyzer(),
          learningRepository: learningRepository,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('auto-fill-all-products-button')), findsOne);
    await tester.tap(find.byKey(const Key('edit-seller-notice-button')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('seller-notice-field')),
      '주말 발송은 어렵습니다.',
    );
    await tester.tap(find.byKey(const Key('save-seller-notice-button')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('auto-fill-product-group-1')));
    await tester.pumpAndSettle();

    expect(find.text('여성의류 > 상의 > 반팔 티셔츠'), findsOne);
    expect(find.textContaining('사이즈 M'), findsOne);
    expect(find.textContaining('태그 스톤아일랜드'), findsOne);
    expect(workspace.items.single.categoryId, '310260100');
    expect(workspace.items.single.description, endsWith('주말 발송은 어렵습니다.'));
    expect(workspace.items.single.description, isNot(contains('가슴단면')));
    expect(
      workspace.items.single.autoFillStatus,
      ProductAutoFillStatus.applied,
    );
    expect(learningRepository.recognitionCount, 1);
    expect(learningRepository.recognitionProduct?.categoryId, isNull);
    expect(learningRepository.recognitionProduct?.size, isEmpty);
    expect(learningRepository.recognitionResult?.size, 'M');

    await tester.tap(find.byKey(const Key('edit-product-group-1')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('product-size-field')), 'L');
    await tester.tap(find.byKey(const Key('save-product-edit-button')));
    await tester.pumpAndSettle();

    final edited = workspace.items.single;
    expect(edited.size, 'L');
    expect(edited.productName, endsWith(' L'));
    expect(edited.productName, isNot(endsWith(' M')));
    expect(edited.description, contains('- 표기 사이즈 : L'));
    expect(edited.description, contains('- 추천 사이즈 : 확인 필요'));
    expect(edited.tags.split(' '), contains('L'));
    expect(edited.tags.split(' '), isNot(contains('M')));
  });

  testWidgets(
    'cancelling the edit dialog discards changes and disposes its own '
    'controllers so reopening it starts from a clean state',
    (tester) async {
      final workspace = ProductAnalysisWorkspace()
        ..syncGroups([_group()], sourceFolderPath: r'C:\photos');
      await tester.pumpWidget(
        MaterialApp(
          home: ProductAnalysisScreen(
            workspace: workspace,
            onOpenExport: () {},
            categoryRepository: const _CategoryRepository(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('edit-product-group-1')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('product-name-field')),
        '취소될 이름',
      );
      await tester.tap(find.text('취소'));
      await tester.pumpAndSettle();

      expect(workspace.items.single.productName, isNot('취소될 이름'));

      // Reopening the dialog must build a brand-new EditItemDialog state
      // (and therefore brand-new controllers) instead of reusing anything
      // left over from the cancelled instance.
      await tester.tap(find.byKey(const Key('edit-product-group-1')));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<TextField>(find.byKey(const Key('product-name-field')))
            .controller!
            .text,
        workspace.items.single.productName,
      );
      await tester.tap(find.text('취소'));
      await tester.pumpAndSettle();
    },
  );

  testWidgets(
    'leaving the analysis screen while auto-fill is running cancels the '
    'background AI/HTTP work instead of leaving it to run unattended',
    (tester) async {
      final workspace = ProductAnalysisWorkspace()
        ..syncGroups([_group()], sourceFolderPath: r'C:\photos');
      final analyzer = _CancellationTrackingAnalyzer();
      await tester.pumpWidget(
        MaterialApp(
          home: ProductAnalysisScreen(
            workspace: workspace,
            onOpenExport: () {},
            categoryRepository: const _CategoryRepository(),
            autoFillAnalyzer: analyzer,
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('auto-fill-product-group-1')));
      await tester.pump();
      await analyzer.started.future;

      expect(analyzer.lastToken, isNotNull);
      expect(analyzer.lastToken!.isCancelled, isFalse);

      // Replacing the whole widget tree tears down ProductAnalysisScreen's
      // state, exactly like navigating away from it would.
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();

      expect(analyzer.lastToken!.isCancelled, isTrue);
    },
  );

  testWidgets('batch auto-fill stops after a provider-wide request error', (
    tester,
  ) async {
    final workspace = ProductAnalysisWorkspace()
      ..syncGroups([
        for (var index = 1; index <= 5; index++)
          _group(id: 'group-$index', displayOrder: index),
      ], sourceFolderPath: r'C:\photos');
    final analyzer = _UnavailableModelAnalyzer();
    await tester.pumpWidget(
      MaterialApp(
        home: ProductAnalysisScreen(
          workspace: workspace,
          onOpenExport: () {},
          categoryRepository: const _CategoryRepository(),
          autoFillAnalyzer: analyzer,
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('auto-fill-all-products-button')));
    await tester.pumpAndSettle();

    expect(analyzer.calls, lessThanOrEqualTo(2));
    expect(
      find.text(
        '전체 자동 입력을 중단했습니다: 상품 자동 입력 실패 '
        '(HTTP 400: 추론 옵션 호환 오류)',
      ),
      findsOneWidget,
    );
  });

  testWidgets('local learning review is read-only and exposes JSON', (
    tester,
  ) async {
    final workspace = ProductAnalysisWorkspace()
      ..syncGroups([_group()], sourceFolderPath: r'C:\photos');
    final learningRepository = _FakeLearningRepository();
    await tester.pumpWidget(
      MaterialApp(
        home: ProductAnalysisScreen(
          workspace: workspace,
          onOpenExport: () {},
          categoryRepository: const _CategoryRepository(),
          learningRepository: learningRepository,
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('review-product-learning-button')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.text('로컬 학습 점검 결과'), findsOneWidget);
    expect(find.textContaining('인식 로그 2건'), findsOneWidget);
    expect(
      find.byKey(const Key('copy-product-learning-json-button')),
      findsOneWidget,
    );
    expect(learningRepository.analyzeCount, 1);
    expect(learningRepository.approvalCount, 0);

    await tester.tap(
      find.byKey(const Key('close-product-learning-dialog-button')),
    );
    await tester.pumpAndSettle();
  });
}

ProductPhotoGroup _group({String id = 'group-1', int displayOrder = 1}) {
  return ProductPhotoGroup(
    groupId: id,
    displayOrder: displayOrder,
    photos: [
      PhotoAsset(
        path: r'C:\photos\20260714_161040.jpg',
        fileName: '20260714_161040.jpg',
        modifiedAt: DateTime.utc(2026, 7, 14),
      ),
    ],
    confidence: PhotoGroupConfidence.likely,
    separationReason: 'test',
    userModified: false,
  );
}

/// Records the [CancellationToken] passed to [analyze] and only resolves
/// once that token is cancelled, mirroring how a real leaf implementation
/// (an aborted HTTP client) reacts to cancellation instead of continuing to
/// run in the background forever.
final class _CancellationTrackingAnalyzer implements ProductAutoFillAnalyzer {
  final Completer<void> started = Completer<void>();
  CancellationToken? lastToken;

  @override
  Future<ProductAutoFillResult> analyze(
    ProductListing product,
    List<BunjangClothingCategory> allowedCategories, {
    CancellationToken? cancellationToken,
  }) {
    lastToken = cancellationToken;
    if (!started.isCompleted) started.complete();
    final completer = Completer<ProductAutoFillResult>();
    cancellationToken?.onCancel(() {
      if (!completer.isCompleted) {
        completer.completeError(const OperationCancelledException());
      }
    });
    return completer.future;
  }
}

final class _UnavailableModelAnalyzer implements ProductAutoFillAnalyzer {
  int calls = 0;

  @override
  Future<ProductAutoFillResult> analyze(
    ProductListing product,
    List<BunjangClothingCategory> allowedCategories, {
    CancellationToken? cancellationToken,
  }) async {
    calls++;
    throw const ProductAutoFillException('상품 자동 입력 실패 (HTTP 400: 추론 옵션 호환 오류)');
  }
}

class _CategoryRepository implements BunjangCategoryRepository {
  const _CategoryRepository();

  @override
  Future<List<BunjangClothingCategory>> load() async {
    return const [
      BunjangClothingCategory(
        categoryId: '310260100',
        gender: '여성의류',
        category: '상의',
        item: '반팔 티셔츠',
        displayPath: '여성의류 > 상의 > 반팔 티셔츠',
      ),
      BunjangClothingCategory(
        categoryId: '310300200',
        gender: '여성의류',
        category: '아우터',
        item: '패딩',
        displayPath: '여성의류 > 아우터 > 패딩',
      ),
    ];
  }
}

final class _FakeAutoFillAnalyzer implements ProductAutoFillAnalyzer {
  const _FakeAutoFillAnalyzer();

  @override
  Future<ProductAutoFillResult> analyze(
    ProductListing product,
    List<BunjangClothingCategory> allowedCategories, {
    CancellationToken? cancellationToken,
  }) async {
    return ProductAutoFillResult(
      productGroupId: product.id,
      categoryId: '310260100',
      suggestedCategoryIds: const ['310260100'],
      size: 'M',
      brand: 'Stone Island',
      rawBrand: 'STONE ISLAND',
      rawSize: 'M',
      productType: 'short sleeve T-shirt',
      gender: ProductDetectedGender.female,
      primaryColor: 'Black',
      material: 'Cotton',
      recommendedSize: null,
      detectedCondition: ProductDetectedCondition.lightWear,
      features: const ['와펜'],
      defects: const [],
      confidence: 0.95,
      reviewReason: null,
      fieldConfidences: const {
        'brand': 0.98,
        'productType': 0.95,
        'gender': 0.94,
        'category': 0.97,
        'rawSize': 0.96,
        'normalizedSize': 0.96,
        'recommendedSize': 0,
        'color': 0.9,
      },
    );
  }
}

final class _FakeLearningRepository
    implements ProductRecognitionLearningRepository {
  int recognitionCount = 0;
  int directCorrectionCount = 0;
  int analyzeCount = 0;
  int approvalCount = 0;
  ProductListing? recognitionProduct;
  ProductAutoFillResult? recognitionResult;
  ProductListing? correctionBefore;
  ProductListing? correctionAfter;

  @override
  Future<void> recordRecognition(
    ProductListing product,
    ProductAutoFillResult result,
    List<BunjangClothingCategory> categories,
  ) async {
    recognitionCount += 1;
    recognitionProduct = product;
    recognitionResult = result;
  }

  @override
  Future<void> recordDirectCorrection(
    ProductListing before,
    ProductListing after,
  ) async {
    directCorrectionCount += 1;
    correctionBefore = before;
    correctionAfter = after;
  }

  @override
  Future<void> recordExportAttempt(List<ProductListing> products) async {}

  @override
  Future<ProductRecognitionLearningAnalysis> analyze(
    List<BunjangClothingCategory> categories,
  ) async {
    analyzeCount += 1;
    return const ProductRecognitionLearningAnalysis(
      baseProfileVersion: '1.0.0',
      proposedProfileVersion: null,
      analysisSummary: {
        'recognitionLogCount': 2,
        'userCorrectionLogCount': 1,
        'distinctProductGroupCount': 1,
      },
      fieldMetrics: [],
      learningCandidates: [],
      profilePatch: {},
      rejectedCandidates: [],
      requiresManualReview: false,
      reviewReasons: [],
    );
  }

  @override
  Future<ProductRecognitionLearningProfile> loadProfile() async {
    return ProductRecognitionLearningProfile(
      version: '1.0.0',
      createdAt: DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
      brandAliases: const {},
      ocrCorrections: const {},
      sizeRules: const [],
      genderRules: const [],
      imageRoleWeights: const {},
      confidenceThresholds: const {},
    );
  }

  @override
  Future<ProductRecognitionLearningProfile> approveProposal(
    ProductRecognitionLearningAnalysis proposal,
  ) {
    approvalCount += 1;
    throw UnsupportedError('Read-only test repository.');
  }

  @override
  Future<ProductRecognitionLearningProfile> activateProfileVersion(
    String version,
  ) {
    throw UnsupportedError('Read-only test repository.');
  }
}
