import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:ninety_nine_seller_mvp/services/bunjang_rpa/bunjang_automation_models.dart';
import 'package:ninety_nine_seller_mvp/services/bunjang_rpa/bunjang_registration_guard.dart';

void main() {
  test(
    'guard records submitted batch and rejects an identical replay',
    () async {
      final directory = await Directory.systemTemp.createTemp('bunjang-guard-');
      try {
        final workbook = File('${directory.path}\\products.xlsx')
          ..writeAsBytesSync(<int>[1, 2, 3]);
        final image = File('${directory.path}\\photo.jpg')
          ..writeAsBytesSync(<int>[4, 5, 6]);
        final guard = BunjangRegistrationGuard(
          ledgerPath: '${directory.path}\\ledger.json',
          random: math.Random(1),
          policy: const BunjangRegistrationPolicy(
            maxItemsPerRun: 10,
            maxItemsPerDay: 10,
            minimumPhaseDelay: Duration(milliseconds: 10),
            maximumPhaseDelay: Duration(milliseconds: 20),
          ),
        );
        final request = BunjangMassUploadRequest(
          xlsxPath: workbook.path,
          imagePaths: <String>[image.path],
          productCount: 1,
          confirmFinalRegistration: true,
        );

        final permit = await guard.prepare(request);
        expect(permit.phaseDelayMilliseconds, inInclusiveRange(10, 20));
        await guard.markSubmitted(permit);

        await expectLater(
          guard.prepare(request),
          throwsA(
            isA<BunjangAutomationException>().having(
              (error) => error.code,
              'code',
              'duplicate_batch',
            ),
          ),
        );
      } finally {
        await directory.delete(recursive: true);
      }
    },
  );

  test('guard requires explicit final registration confirmation', () async {
    final guard = BunjangRegistrationGuard(
      ledgerPath: '${Directory.systemTemp.path}\\unused-ledger.json',
    );
    await expectLater(
      guard.prepare(
        const BunjangMassUploadRequest(
          xlsxPath: 'missing.xlsx',
          imagePaths: <String>[],
          productCount: 1,
          confirmFinalRegistration: false,
        ),
      ),
      throwsA(isA<BunjangAutomationException>()),
    );
  });
}
