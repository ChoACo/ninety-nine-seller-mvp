import 'dart:io';

import 'package:excel/excel.dart';
import 'package:path/path.dart' as p;

import '../models/product_draft.dart';
import 'app_update_service.dart';

/// Human-readable analysis workbook kept separate from the marketplace upload
/// template. It always separates automatically resolved and deferred products.
final class AnalysisExcelExporter {
  const AnalysisExcelExporter();

  Future<File> export({
    required List<ProductDraft> products,
    required Directory outputDirectory,
    Map<String, Map<String, String>> photoRolesByProductId = const {},
    Map<String, List<String>> marketUrlsByProductId = const {},
    String outputFileName = 'product_analysis.xlsx',
  }) async {
    final excel = Excel.createExcel();
    excel.rename('Sheet1', '정상 상품');
    final readySheet = excel['정상 상품'];
    final deferredSheet = excel['보류 상품'];
    _writeHeader(readySheet);
    _writeHeader(deferredSheet);

    var readyRow = 1;
    var deferredRow = 1;
    for (final product in products) {
      final ready = product.isExportReady;
      _writeProduct(
        ready ? readySheet : deferredSheet,
        ready ? readyRow++ : deferredRow++,
        product,
        photoRolesByProductId[product.id] ?? const {},
        marketUrlsByProductId[product.id] ?? const [],
      );
    }

    await outputDirectory.create(recursive: true);
    final output = File(p.join(outputDirectory.path, outputFileName));
    final bytes = excel.save();
    if (bytes == null || bytes.isEmpty) {
      throw StateError('상품 분석 엑셀 생성에 실패했습니다.');
    }
    await output.writeAsBytes(bytes, flush: true);
    return output;
  }

  void _writeHeader(Sheet sheet) {
    const headers = <String>[
      '처리 상태',
      '보류 사유',
      '상품 ID',
      '사진 묶음',
      '사진 역할',
      '브랜드',
      '상품 종류',
      '카테고리 전체 경로',
      '카테고리 ID',
      '대상',
      '색상',
      '표기 사이즈',
      '등록 사이즈',
      '소재',
      '상태 점수',
      '하자',
      '품번',
      '권장 가격',
      '시세 하한',
      '시세 대표',
      '시세 상한',
      '시세 신뢰도',
      '시세 근거',
      '비교 URL',
      '프로그램 버전',
      '분석 시각',
    ];
    for (var column = 0; column < headers.length; column++) {
      _set(sheet, column, 0, headers[column]);
    }
  }

  void _writeProduct(
    Sheet sheet,
    int row,
    ProductDraft product,
    Map<String, String> roles,
    List<String> marketUrls,
  ) {
    final values = <Object?>[
      product.isExportReady ? 'AUTO_RESOLVED' : 'AUTO_DEFERRED',
      product.reviewReason,
      product.id,
      product.imagePaths.map(p.basename).join(', '),
      product.imagePaths
          .map(
            (path) =>
                '${p.basename(path)}=${roles[path] ?? roles[p.basename(path)] ?? 'unknown'}',
          )
          .join(' | '),
      product.brand,
      product.itemName,
      product.categoryLarge,
      product.categorySmall,
      product.target,
      product.color,
      product.labelSize,
      product.recommendedSize,
      product.material,
      product.conditionScore,
      product.defects,
      product.modelNo,
      product.price,
      product.marketLow,
      product.marketTypical,
      product.marketHigh,
      product.marketConfidence,
      product.marketEvidence,
      marketUrls.join('\n'),
      const AppUpdateService().currentVersion.displayName,
      DateTime.now().toUtc().toIso8601String(),
    ];
    for (var column = 0; column < values.length; column++) {
      final value = values[column];
      if (value is int) {
        sheet
            .cell(
              CellIndex.indexByColumnRow(columnIndex: column, rowIndex: row),
            )
            .value = IntCellValue(
          value,
        );
      } else {
        _set(sheet, column, row, value?.toString() ?? '');
      }
    }
  }

  void _set(Sheet sheet, int column, int row, String value) {
    sheet
        .cell(CellIndex.indexByColumnRow(columnIndex: column, rowIndex: row))
        .value = TextCellValue(
      value,
    );
  }
}
