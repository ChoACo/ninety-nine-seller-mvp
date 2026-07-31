import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ninety_nine_seller_mvp/catalog/bunjang_clothing_category.dart';
import 'package:ninety_nine_seller_mvp/models/photo_asset.dart';
import 'package:ninety_nine_seller_mvp/models/product_analysis_workspace.dart';
import 'package:ninety_nine_seller_mvp/models/product_auto_fill.dart';
import 'package:ninety_nine_seller_mvp/models/product_listing.dart';
import 'package:ninety_nine_seller_mvp/models/product_photo_group.dart';
import 'package:ninety_nine_seller_mvp/models/product_recognition_learning.dart';
import 'package:ninety_nine_seller_mvp/screens/excel_export_screen.dart';
import 'package:ninety_nine_seller_mvp/services/bunjang_excel_export_service.dart';
import 'package:ninety_nine_seller_mvp/services/product_recognition_learning_service.dart';

void main() {
  testWidgets('a cancelled save picker still records the export attempt', (
    tester,
  ) async {
    final workspace = _readyWorkspace();
    final actions = <String>[];
    final learning = _RecordingLearningRepository(actions);
    final exporter = _FakeExportService(actions, result: null);
    await tester.pumpWidget(
      MaterialApp(
        home: ExcelExportScreen(
          workspace: workspace,
          onOpenProductAnalysis: () {},
          exportService: exporter,
          learningRepository: learning,
        ),
      ),
    );

    await tester.tap(find.byKey(const Key('export-excel-file-button')));
    await tester.pumpAndSettle();

    expect(actions, <String>['learning', 'export']);
    expect(learning.attempts, hasLength(1));
    expect(learning.attempts.single, hasLength(1));
    expect(
      learning.attempts.single.single.manuallyEditedFields,
      containsAll(<ProductListingField>[
        ProductListingField.category,
        ProductListingField.size,
      ]),
    );
  });

  testWidgets('a learning log failure never blocks the actual export', (
    tester,
  ) async {
    final workspace = _readyWorkspace();
    final actions = <String>[];
    final learning = _RecordingLearningRepository(actions, failRecording: true);
    final exporter = _FakeExportService(
      actions,
      result: r'C:\exports\products.xlsx',
    );
    await tester.pumpWidget(
      MaterialApp(
        home: ExcelExportScreen(
          workspace: workspace,
          onOpenProductAnalysis: () {},
          exportService: exporter,
          learningRepository: learning,
        ),
      ),
    );

    await tester.tap(find.byKey(const Key('export-excel-file-button')));
    await tester.pumpAndSettle();

    expect(actions, <String>['learning', 'export']);
    expect(find.text(r'C:\exports\products.xlsx'), findsOneWidget);
    expect(find.text('엑셀 파일을 저장했습니다.'), findsOneWidget);
  });

  testWidgets('an export failure is recorded as an attempt', (tester) async {
    final workspace = _readyWorkspace();
    final actions = <String>[];
    final learning = _RecordingLearningRepository(actions);
    final exporter = _FakeExportService(
      actions,
      error: const ProductExcelExportException('테스트 저장 실패'),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: ExcelExportScreen(
          workspace: workspace,
          onOpenProductAnalysis: () {},
          exportService: exporter,
          learningRepository: learning,
        ),
      ),
    );

    await tester.tap(find.byKey(const Key('export-excel-file-button')));
    await tester.pumpAndSettle();

    expect(actions, <String>['learning', 'export']);
    expect(learning.attempts, hasLength(1));
    expect(find.text('테스트 저장 실패'), findsOneWidget);
  });

  testWidgets('a pending learning write does not delay the export', (
    tester,
  ) async {
    final workspace = _readyWorkspace();
    final actions = <String>[];
    final pending = Completer<void>();
    final learning = _RecordingLearningRepository(
      actions,
      recordFuture: pending.future,
    );
    final exporter = _FakeExportService(actions, result: null);
    await tester.pumpWidget(
      MaterialApp(
        home: ExcelExportScreen(
          workspace: workspace,
          onOpenProductAnalysis: () {},
          exportService: exporter,
          learningRepository: learning,
        ),
      ),
    );

    await tester.tap(find.byKey(const Key('export-excel-file-button')));
    await tester.pump();

    expect(actions, <String>['learning', 'export']);
    pending.complete();
    await tester.pump();
  });
}

ProductAnalysisWorkspace _readyWorkspace() {
  final workspace = ProductAnalysisWorkspace()
    ..syncGroups([
      ProductPhotoGroup(
        groupId: 'group-1',
        displayOrder: 1,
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
      ),
    ], sourceFolderPath: r'C:\photos');
  final ready = workspace.items.single
      .withCategory(_category, priceKrw: 3000)
      .copyWith(
        size: 'M',
        manuallyEditedFields: const <ProductListingField>{
          ProductListingField.category,
          ProductListingField.size,
        },
      );
  workspace.updateItem(ready);
  return workspace;
}

const _category = BunjangClothingCategory(
  categoryId: '310260100',
  gender: '여성의류',
  category: '상의',
  item: '반팔 티셔츠',
  displayPath: '여성의류 > 상의 > 반팔 티셔츠',
);

final class _FakeExportService extends BunjangExcelExportService {
  _FakeExportService(this.actions, {this.result, this.error});

  final List<String> actions;
  final String? result;
  final Object? error;

  @override
  Future<String?> export(List<ProductListing> items) async {
    actions.add('export');
    final failure = error;
    if (failure != null) throw failure;
    return result;
  }
}

final class _RecordingLearningRepository
    implements ProductRecognitionLearningRepository {
  _RecordingLearningRepository(
    this.actions, {
    this.failRecording = false,
    this.recordFuture,
  });

  final List<String> actions;
  final bool failRecording;
  final Future<void>? recordFuture;
  final List<List<ProductListing>> attempts = <List<ProductListing>>[];

  @override
  Future<void> recordExportAttempt(List<ProductListing> products) async {
    actions.add('learning');
    attempts.add(List<ProductListing>.unmodifiable(products));
    if (failRecording) throw StateError('test learning failure');
    final pending = recordFuture;
    if (pending != null) await pending;
  }

  @override
  Future<void> recordRecognition(
    ProductListing product,
    ProductAutoFillResult result,
    List<BunjangClothingCategory> categories,
  ) async {}

  @override
  Future<void> recordDirectCorrection(
    ProductListing before,
    ProductListing after,
  ) async {}

  @override
  Future<ProductRecognitionLearningAnalysis> analyze(
    List<BunjangClothingCategory> categories,
  ) async {
    return const NoOpProductRecognitionLearningRepository().analyze(categories);
  }

  @override
  Future<ProductRecognitionLearningProfile> loadProfile() {
    return const NoOpProductRecognitionLearningRepository().loadProfile();
  }

  @override
  Future<ProductRecognitionLearningProfile> approveProposal(
    ProductRecognitionLearningAnalysis proposal,
  ) {
    return const NoOpProductRecognitionLearningRepository().approveProposal(
      proposal,
    );
  }

  @override
  Future<ProductRecognitionLearningProfile> activateProfileVersion(
    String version,
  ) {
    return const NoOpProductRecognitionLearningRepository()
        .activateProfileVersion(version);
  }
}
