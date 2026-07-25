import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart';
import 'package:ninety_nine_seller_mvp/config/shop_mode.dart';
import 'package:ninety_nine_seller_mvp/screens/upload_page.dart';

void main() {
  testWidgets('photo delete overlay reports only its group and photo index', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1400, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final images = List.generate(
      4,
      (index) => XFile('missing-preview-$index.png'),
    );
    (int, int)? removed;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: UploadPage(
            selectedImages: images,
            imageGroups: [images],
            busy: false,
            workingDirectory: null,
            batchStatus: null,
            onPickFolder: () {},
            onPickFiles: () {},
            onAnalyze: () {},
            onClearAll: () {},
            analysisPaused: false,
            analysisCancelled: false,
            onTogglePause: () {},
            onCancelAnalysis: () {},
            onProductCountChanged: (_) {},
            onMoveFirstToPrevious: (_) {},
            onMoveLastToNext: (_) {},
            onSplit: (_) {},
            onMergeWithNext: (_) {},
            onRemove: (_) {},
            onRemoveImage: (groupIndex, imageIndex) {
              removed = (groupIndex, imageIndex);
            },
          ),
        ),
      ),
    );
    await tester.pump();

    final removeButton = find.byKey(const Key('remove-photo-0-1'));
    expect(removeButton, findsOneWidget);
    expect(
      find.descendant(of: removeButton, matching: find.byIcon(Icons.close)),
      findsOneWidget,
    );
    final buttonBox = tester.widget<SizedBox>(removeButton);
    expect(buttonBox.width, 22);
    expect(buttonBox.height, 22);

    await tester.tap(removeButton);
    expect(removed, (0, 1));

    await tester.pumpWidget(const SizedBox.shrink());
    PaintingBinding.instance.imageCache.clear();
  });

  testWidgets('번장 모드는 판매 전략 선택 없이 단일 가격 정책만 표시한다', (tester) async {
    tester.view.physicalSize = const Size(1400, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final images = List.generate(4, (index) => XFile('bunjang-$index.png'));

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: UploadPage(
            selectedImages: images,
            imageGroups: [images],
            busy: false,
            workingDirectory: null,
            batchStatus: null,
            shopMode: ShopMode.bunjang,
            onPickFolder: () {},
            onPickFiles: () {},
            onAnalyze: () {},
            onClearAll: () {},
            analysisPaused: false,
            analysisCancelled: false,
            onTogglePause: () {},
            onCancelAnalysis: () {},
            onProductCountChanged: (_) {},
            onMoveFirstToPrevious: (_) {},
            onMoveLastToNext: (_) {},
            onSplit: (_) {},
            onMergeWithNext: (_) {},
            onRemove: (_) {},
            onRemoveImage: (_, _) {},
          ),
        ),
      ),
    );

    expect(find.text('번장 단일 가격'), findsOneWidget);
    expect(find.textContaining('하드앵커 가격 하나'), findsOneWidget);
    expect(find.byType(SegmentedButton), findsNothing);

    await tester.pumpWidget(const SizedBox.shrink());
    PaintingBinding.instance.imageCache.clear();
  });
}
