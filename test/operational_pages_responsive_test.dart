import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ninety_nine_seller_mvp/models/workflow_models.dart';
import 'package:ninety_nine_seller_mvp/screens/export_page.dart';

void main() {
  Future<void> configure(WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(1280, 720));
    addTearDown(() => tester.binding.setSurfaceSize(null));
  }

  testWidgets('export history avoids overflow at 1280x720 and 200% text', (
    tester,
  ) async {
    await configure(tester);
    final now = DateTime.utc(2026, 7, 22, 9);
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: const TextScaler.linear(2)),
          child: child!,
        ),
        home: Scaffold(
          body: ExportPage(
            products: const [],
            runs: [
              ExportRun(
                id: 'export_12345678',
                batchId: 'bunjang-test',
                status: WorkItemStatus.exported,
                outputPath: r'C:\Exports\Bunjang_test',
                itemCount: 100,
                snapshotJson: '{"schema_version":1}',
                createdAt: now,
                updatedAt: now,
                completedAt: now,
              ),
            ],
            busy: false,
            lastPath: r'C:\Exports\Bunjang_test',
            onExport: () {},
            onOpen: (_) {},
            onRecreate: (_) {},
            onClear: () {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('내보내기 기록'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
