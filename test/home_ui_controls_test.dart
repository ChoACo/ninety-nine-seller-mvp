import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart';
import 'package:ninety_nine_seller_mvp/screens/home_screen.dart';
import 'package:ninety_nine_seller_mvp/screens/upload_page.dart';

void main() {
  testWidgets('admin shortcuts do not steal ordinary text input focus', (
    tester,
  ) async {
    var openCount = 0;
    final controller = TextEditingController(text: '입력 중');
    final focusNode = FocusNode();
    addTearDown(controller.dispose);
    addTearDown(focusNode.dispose);

    await tester.pumpWidget(
      MaterialApp(
        home: AdminShortcutScope(
          onOpenAdmin: () => openCount++,
          child: Scaffold(
            body: TextField(controller: controller, focusNode: focusNode),
          ),
        ),
      ),
    );
    await tester.tap(find.byType(TextField));
    await tester.pump();

    await tester.sendKeyEvent(LogicalKeyboardKey.keyA);
    expect(openCount, 0);

    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyA);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    expect(openCount, 0);

    await tester.sendKeyEvent(LogicalKeyboardKey.f12);
    expect(openCount, 1);
    expect(focusNode.hasFocus, isTrue);
    expect(controller.text, '입력 중');

    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyA);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    expect(openCount, 2);
    expect(focusNode.hasFocus, isTrue);
    expect(controller.text, '입력 중');
  });

  testWidgets('season controls are visible only on the upload tab', (
    tester,
  ) async {
    Widget buildApp(int tabIndex) {
      return MaterialApp(
        home: IndexedStack(
          index: tabIndex,
          children: [
            UploadPage(
              selectedImages: const [],
              imageGroups: const [],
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
            ),
            const Center(child: Text('상품 목록')),
          ],
        ),
      );
    }

    await tester.pumpWidget(buildApp(0));
    expect(find.text('시즌 확인하기'), findsOneWidget);
    expect(find.text('초기화'), findsOneWidget);
    expect(
      find.ancestor(
        of: find.text('시즌 확인하기'),
        matching: find.byKey(const Key('upload-controls-row')),
      ),
      findsOneWidget,
    );

    await tester.pumpWidget(buildApp(1));
    expect(find.text('상품 목록'), findsOneWidget);
    expect(find.text('시즌 확인하기'), findsNothing);
    expect(find.text('초기화'), findsNothing);
    expect(find.text('시즌 확인하기', skipOffstage: false), findsOneWidget);
  });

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
}
