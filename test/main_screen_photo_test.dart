import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ninety_nine_seller_mvp/models/boundary_learning.dart';
import 'package:ninety_nine_seller_mvp/models/hybrid_boundary.dart';
import 'package:ninety_nine_seller_mvp/models/local_photo_grouping.dart';
import 'package:ninety_nine_seller_mvp/models/photo_asset.dart';
import 'package:ninety_nine_seller_mvp/models/photo_grouping_correction.dart';
import 'package:ninety_nine_seller_mvp/models/product_analysis_workspace.dart';
import 'package:ninety_nine_seller_mvp/models/product_photo_group.dart';
import 'package:ninety_nine_seller_mvp/screens/main_screen.dart';
import 'package:ninety_nine_seller_mvp/services/boundary_learning_service.dart';
import 'package:ninety_nine_seller_mvp/services/hybrid_boundary_service.dart';
import 'package:ninety_nine_seller_mvp/services/local_boundary_refinement_service.dart';
import 'package:ninety_nine_seller_mvp/services/photo_folder_service.dart';
import 'package:ninety_nine_seller_mvp/services/photo_grouping_correction_service.dart';
import 'package:ninety_nine_seller_mvp/services/thumbnail_service.dart';

void main() {
  testWidgets('shows the folder-not-selected photo classification state', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: MainScreen(
          folderService: _FakePhotoFolderService(const <PhotoAsset>[]),
          thumbnailProvider: _FakeThumbnailProvider(),
          correctionRepository: _MemoryCorrectionRepository(),
          groupingRefiner: const _PassThroughRefiner(),
          boundaryResolver: const _NoOpBoundaryResolver(),
          learningRepository: _MemoryBoundaryLearningRepository(),
        ),
      ),
    );

    expect(find.text('사진 폴더를 선택해 주세요'), findsOneWidget);
    expect(find.text('사진 폴더 선택'), findsOneWidget);
    expect(find.text('사진 0장'), findsOneWidget);
    expect(find.text('상품 그룹 0개'), findsOneWidget);
  });

  testWidgets('selecting a folder displays deterministically grouped cards', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1400, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final photos = <PhotoAsset>[
      for (final second in <int>[0, 2, 4, 6, 8, 10, 12, 14, 16, 18])
        _photo('20260714_1610${second.toString().padLeft(2, '0')}.jpg'),
    ];
    final workspace = ProductAnalysisWorkspace();
    var openedAnalysis = false;
    await tester.pumpWidget(
      MaterialApp(
        home: MainScreen(
          folderService: _FakePhotoFolderService(photos),
          thumbnailProvider: _FakeThumbnailProvider(),
          correctionRepository: _MemoryCorrectionRepository(),
          groupingRefiner: const _PassThroughRefiner(),
          boundaryResolver: const _NoOpBoundaryResolver(),
          learningRepository: _MemoryBoundaryLearningRepository(),
          productWorkspace: workspace,
          onOpenProductAnalysis: () => openedAnalysis = true,
        ),
      ),
    );

    await tester.tap(find.byKey(const Key('select-photo-folder-button')));
    await tester.pumpAndSettle();

    expect(find.text('C:\\test-photos'), findsOneWidget);
    expect(find.text('사진 10장'), findsOneWidget);
    expect(find.text('상품 그룹 2개'), findsOneWidget);
    expect(find.byKey(const Key('photo-group-1')), findsOneWidget);
    expect(find.byKey(const Key('photo-group-2')), findsOneWidget);
    expect(find.text('20260714_161018.jpg'), findsOneWidget);
    expect(workspace.items, hasLength(2));
    await tester.tap(find.byKey(const Key('open-product-analysis-button')));
    expect(openedAnalysis, isTrue);
    expect(
      find.textContaining('로컬 분류를 즉시 표시', findRichText: true),
      findsOneWidget,
    );
  });

  testWidgets(
    'manual grouping enables the correction log save and learning button',
    (tester) async {
      tester.view.physicalSize = const Size(1400, 1800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final repository = _MemoryCorrectionRepository();
      final learningRepository = _MemoryBoundaryLearningRepository();
      final photos = <PhotoAsset>[
        for (final second in <int>[0, 2, 4, 6, 8, 10, 12, 14, 16, 18])
          _photo('20260714_1610${second.toString().padLeft(2, '0')}.jpg'),
      ];
      await tester.pumpWidget(
        MaterialApp(
          home: MainScreen(
            folderService: _FakePhotoFolderService(photos),
            thumbnailProvider: _FakeThumbnailProvider(),
            correctionRepository: repository,
            groupingRefiner: const _PassThroughRefiner(),
            boundaryResolver: const _NoOpBoundaryResolver(),
            learningRepository: learningRepository,
          ),
        ),
      );

      await tester.tap(find.byKey(const Key('select-photo-folder-button')));
      await tester.pumpAndSettle();
      final saveButton = find.byKey(const Key('save-correction-log-button'));
      expect(tester.widget<OutlinedButton>(saveButton).onPressed, isNull);

      final mergeButton = find.text('다음 그룹과 합치기');
      await tester.ensureVisible(mergeButton);
      await tester.tap(mergeButton);
      await tester.pumpAndSettle();

      expect(find.text('사용자 수정 경계 1개'), findsOneWidget);
      expect(tester.widget<OutlinedButton>(saveButton).onPressed, isNotNull);
      await tester.ensureVisible(saveButton);
      await tester.tap(saveButton);
      await tester.pumpAndSettle();
      expect(find.text('수정 로그 저장 및 학습'), findsOneWidget);

      await tester.tap(
        find.byKey(const Key('confirm-save-correction-log-button')),
      );
      await tester.pumpAndSettle();

      expect(learningRepository.commitCalls, 1);
      expect(learningRepository.lastPending?.sortedPhotos, hasLength(10));
      expect(find.text('학습 데이터 10장'), findsOneWidget);
      expect(tester.widget<OutlinedButton>(saveButton).onPressed, isNull);
    },
  );

  testWidgets('accepts exactly 500 photos', (tester) async {
    tester.view.physicalSize = const Size(1400, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final photos = <PhotoAsset>[
      for (var index = 0; index < 500; index++)
        _photo('20260714_${index.toString().padLeft(6, '0')}.jpg'),
    ];
    await tester.pumpWidget(
      MaterialApp(
        home: MainScreen(
          folderService: _FakePhotoFolderService(photos),
          thumbnailProvider: _FakeThumbnailProvider(),
          correctionRepository: _MemoryCorrectionRepository(),
          groupingRefiner: const _PassThroughRefiner(),
          boundaryResolver: const _NoOpBoundaryResolver(),
          learningRepository: _MemoryBoundaryLearningRepository(),
        ),
      ),
    );

    await tester.tap(find.byKey(const Key('select-photo-folder-button')));
    await tester.pumpAndSettle();

    expect(find.text('사진 500장'), findsOneWidget);
    expect(find.text('최대 500장 초과'), findsNothing);
  });

  testWidgets('rejects 501 photos with the exact selected count', (
    tester,
  ) async {
    final photos = <PhotoAsset>[
      for (var index = 0; index < 501; index++)
        _photo('20260714_${index.toString().padLeft(6, '0')}.jpg'),
    ];
    await tester.pumpWidget(
      MaterialApp(
        home: MainScreen(
          folderService: _FakePhotoFolderService(photos),
          thumbnailProvider: _FakeThumbnailProvider(),
          correctionRepository: _MemoryCorrectionRepository(),
          groupingRefiner: const _PassThroughRefiner(),
          boundaryResolver: const _NoOpBoundaryResolver(),
          learningRepository: _MemoryBoundaryLearningRepository(),
        ),
      ),
    );

    await tester.tap(find.byKey(const Key('select-photo-folder-button')));
    await tester.pumpAndSettle();

    expect(find.text('사진 501장'), findsOneWidget);
    expect(find.text('사진 501장이 선택되었습니다. 최대 500장까지 지원합니다.'), findsOneWidget);
    expect(find.byKey(const Key('photo-group-1')), findsNothing);
  });

  testWidgets('a late AI result cannot overwrite a manual grouping edit', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1400, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final resolver = _DelayedBoundaryResolver();
    final photos = <PhotoAsset>[
      for (final second in <int>[0, 2, 4, 6, 8, 10, 12, 14, 16, 18])
        _photo('20260714_1610${second.toString().padLeft(2, '0')}.jpg'),
    ];
    await tester.pumpWidget(
      MaterialApp(
        home: MainScreen(
          folderService: _FakePhotoFolderService(photos),
          thumbnailProvider: _FakeThumbnailProvider(),
          correctionRepository: _MemoryCorrectionRepository(),
          groupingRefiner: const _PassThroughRefiner(),
          boundaryResolver: resolver,
          learningRepository: _MemoryBoundaryLearningRepository(),
        ),
      ),
    );

    await tester.tap(find.byKey(const Key('select-photo-folder-button')));
    await tester.pump();
    await tester.pump();
    expect(resolver.local, isNotNull);
    expect(find.text('상품 그룹 2개'), findsOneWidget);

    final mergeButton = find.text('다음 그룹과 합치기');
    await tester.ensureVisible(mergeButton);
    await tester.tap(mergeButton);
    await tester.pump();
    expect(find.text('상품 그룹 1개'), findsOneWidget);

    resolver.completeWithLocalResult();
    await tester.pumpAndSettle();

    expect(find.text('상품 그룹 1개'), findsOneWidget);
    expect(find.byKey(const Key('photo-group-2')), findsNothing);
  });
}

PhotoAsset _photo(String name) {
  return PhotoAsset(
    path: 'C:/test-photos/$name',
    fileName: name,
    modifiedAt: DateTime(2026, 7, 14, 16),
  );
}

final class _FakePhotoFolderService implements PhotoFolderService {
  _FakePhotoFolderService(this.photos);

  final List<PhotoAsset> photos;

  @override
  Future<List<PhotoAsset>> scanFolder(String folderPath) async => photos;

  @override
  Future<String?> selectFolder() async => r'C:\test-photos';
}

final class _FakeThumbnailProvider implements PhotoThumbnailProvider {
  static final Uint8List _pixel = base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk'
    '+A8AAQUBAScY42YAAAAASUVORK5CYII=',
  );

  @override
  void clear() {}

  @override
  Future<Uint8List> loadThumbnail(PhotoAsset photo) async => _pixel;
}

final class _MemoryCorrectionRepository
    implements PhotoGroupingCorrectionRepository {
  int saveCalls = 0;
  List<PhotoAsset> savedPhotos = const <PhotoAsset>[];
  List<ManualGroupingEdit> savedEdits = const <ManualGroupingEdit>[];

  @override
  Future<GroupingLearningProfile> loadProfile() async =>
      const GroupingLearningProfile();

  @override
  Future<GroupingCorrectionSaveResult> saveAndLearn({
    required String sessionId,
    required String folderPath,
    required List<PhotoAsset> sortedPhotos,
    required List<ProductPhotoGroup> automaticGroups,
    required List<ProductPhotoGroup> correctedGroups,
    required List<ManualGroupingEdit> edits,
  }) async {
    saveCalls++;
    savedPhotos = sortedPhotos;
    savedEdits = edits;
    return const GroupingCorrectionSaveResult(
      logPath: r'C:\local\photo-grouping-corrections.jsonl',
      profilePath: r'C:\local\photo-grouping-learning-profile.json',
      photoCount: 10,
      groupCount: 1,
      editCount: 1,
      profile: GroupingLearningProfile(
        sampleSessionCount: 1,
        samplePhotoCount: 10,
        sampleBoundaryCount: 9,
        groupSizeCounts: <int, int>{10: 1},
        learningWeight: 0.1,
      ),
    );
  }
}

final class _MemoryBoundaryLearningRepository
    implements BoundaryLearningRepository {
  int commitCalls = 0;
  PendingBoundaryLearning? lastPending;

  @override
  Future<GroupingLearningProfile> loadProfile() async =>
      const GroupingLearningProfile();

  @override
  Future<BoundaryLearningCommitResult> commitPendingBoundaryLearning(
    PendingBoundaryLearning pending,
  ) async {
    commitCalls++;
    lastPending = pending;
    return const BoundaryLearningCommitResult(
      saved: true,
      recordCount: 1,
      humanRecordCount: 1,
      aiRecordCount: 0,
      profile: GroupingLearningProfile(
        sampleSessionCount: 1,
        samplePhotoCount: 10,
        sampleBoundaryCount: 1,
        groupSizeCounts: <int, int>{10: 1},
      ),
    );
  }
}

final class _PassThroughRefiner implements LocalPhotoGroupingRefiner {
  const _PassThroughRefiner();

  @override
  Future<LocalGroupingRefinement> refine(
    FastLocalGroupingResult initial,
  ) async => LocalGroupingRefinement(
    groups: initial.groups,
    boundaries: initial.boundaries,
    decodedPhotoCount: 0,
    changed: false,
  );
}

final class _NoOpBoundaryResolver implements HybridBoundaryResolver {
  const _NoOpBoundaryResolver();

  @override
  Future<HybridBoundaryResult> resolve(FastLocalGroupingResult local) async {
    return HybridBoundaryResult(
      groups: local.groups,
      boundaries: local.boundaries,
      aiChanges: const <AiBoundaryChange>[],
      usage: HybridBoundaryUsage(
        localConfirmedBoundaries: local.boundaries.length,
      ),
    );
  }
}

final class _DelayedBoundaryResolver implements HybridBoundaryResolver {
  final Completer<HybridBoundaryResult> _completer =
      Completer<HybridBoundaryResult>();
  FastLocalGroupingResult? local;

  @override
  Future<HybridBoundaryResult> resolve(FastLocalGroupingResult value) {
    local = value;
    return _completer.future;
  }

  void completeWithLocalResult() {
    final value = local!;
    _completer.complete(
      HybridBoundaryResult(
        groups: value.groups,
        boundaries: value.boundaries,
        aiChanges: const <AiBoundaryChange>[],
        usage: HybridBoundaryUsage(
          localConfirmedBoundaries: value.boundaries.length,
        ),
      ),
    );
  }
}
