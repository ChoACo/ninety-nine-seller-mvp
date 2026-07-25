import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart';
import 'package:ninety_nine_seller_mvp/screens/upload_page.dart';

void main() {
  testWidgets('global busy does not expose main-analysis controls', (
    tester,
  ) async {
    Widget buildUpload({required bool analysisBusy}) => MaterialApp(
      home: Scaffold(
        body: UploadPage(
          selectedImages: const [],
          imageGroups: const [],
          busy: true,
          analysisBusy: analysisBusy,
          workingDirectory: null,
          seasonSnapshot: null,
          seasonBusy: false,
          seasonResetTaps: 0,
          batchStatus: null,
          onPickFolder: () {},
          onPickFiles: () {},
          onAnalyze: () {},
          onClearAll: () {},
          analysisPaused: false,
          analysisCancelled: false,
          onTogglePause: () {},
          onCancelAnalysis: () {},
          onRefreshSeason: () {},
          onResetSeason: () {},
          onProductCountChanged: (_) {},
          onMoveFirstToPrevious: (_) {},
          onMoveLastToNext: (_) {},
          onSplit: (_) {},
          onMergeWithNext: (_) {},
          onRemove: (_) {},
          onRemoveImage: (_, __) {},
        ),
      ),
    );

    await tester.pumpWidget(buildUpload(analysisBusy: false));
    expect(find.text('분석 중단'), findsNothing);
    expect(find.text('일시정지'), findsNothing);
    expect(find.text('0개 상품 분석 후 바로 저장'), findsOneWidget);
    final analyzeButton = find.ancestor(
      of: find.text('0개 상품 분석 후 바로 저장'),
      matching: find.byType(FilledButton),
    );
    expect(tester.widget<FilledButton>(analyzeButton).onPressed, isNull);

    await tester.pumpWidget(buildUpload(analysisBusy: true));
    expect(find.text('분석 중단'), findsOneWidget);
    expect(find.text('일시정지'), findsOneWidget);
    expect(find.text('분석 중'), findsOneWidget);
  });

  testWidgets('dragging a photo reports its exact source and target group', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1400, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final firstGroup = List.generate(
      4,
      (index) => XFile('missing-first-$index.png'),
    );
    final secondGroup = List.generate(
      4,
      (index) => XFile('missing-second-$index.png'),
    );
    (int, int, int, XFile)? acceptedMove;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: UploadPage(
            selectedImages: [...firstGroup, ...secondGroup],
            imageGroups: [firstGroup, secondGroup],
            busy: false,
            workingDirectory: null,
            seasonSnapshot: null,
            seasonBusy: false,
            seasonResetTaps: 0,
            batchStatus: null,
            onPickFolder: () {},
            onPickFiles: () {},
            onAnalyze: () {},
            onClearAll: () {},
            analysisPaused: false,
            analysisCancelled: false,
            onTogglePause: () {},
            onCancelAnalysis: () {},
            onRefreshSeason: () {},
            onResetSeason: () {},
            onProductCountChanged: (_) {},
            onMoveFirstToPrevious: (_) {},
            onMoveLastToNext: (_) {},
            onSplit: (_) {},
            onMergeWithNext: (_) {},
            onRemove: (_) {},
            onRemoveImage: (_, __) {},
            onMoveImageToGroup: (sourceGroup, sourceImage, targetGroup, image) {
              acceptedMove = (sourceGroup, sourceImage, targetGroup, image);
            },
          ),
        ),
      ),
    );
    await tester.pump();

    final draggable = find.byKey(const Key('draggable-photo-0-1'));
    final target = find.byKey(const Key('photo-group-drop-target-1'));
    expect(draggable, findsOneWidget);
    expect(target, findsOneWidget);

    final gesture = await tester.startGesture(tester.getCenter(draggable));
    await gesture.moveBy(const Offset(10, 0));
    await tester.pump();
    await gesture.moveTo(tester.getCenter(target));
    await tester.pump();
    await gesture.up();
    await tester.pump();

    expect(acceptedMove, isNotNull);
    expect(acceptedMove!.$1, 0);
    expect(acceptedMove!.$2, 1);
    expect(acceptedMove!.$3, 1);
    expect(identical(acceptedMove!.$4, firstGroup[1]), isTrue);

    await tester.pumpWidget(const SizedBox.shrink());
    PaintingBinding.instance.imageCache.clear();
  });
}
