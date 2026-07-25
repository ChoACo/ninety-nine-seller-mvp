import 'dart:io';

import 'package:excel/excel.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:path/path.dart' as p;

import '../catalog/bunjang_category_catalog.dart';
import '../models/photo_workflow_rules.dart';
import '../models/product_draft.dart';

String generateExcelBodyText(Map<String, dynamic> aiData) {
  final sizeRecommendation =
      aiData['size_recommend'] ?? aiData['size'] ?? '확인 필요';
  return '''(#Ninety_nine
Name : ${aiData['name']}
Size : $sizeRecommendation
Price : ${aiData['price']}

Comment :
${aiData['comment']}

Detail Tip :
${aiData['detail_tip']}

✔ 원단 : ${aiData['fabric']}
✔ 상태 : ${aiData['condition']}

▶ 5만원 이상 묶음 주문 시 무료배송
▶ 평일 오후 3시 이전 결제 시 당일 발송
▶ 실측은 약간의 오차가 있을 수 있습니다
▶ 모니터 환경에 따라 색상 차이가 있을 수 있습니다
▶ 빈티지 제품 특성상 미세오염이 있을 수 있습니다. 충분히 확인 후 구매 하시길 바랍니다.)''';
}

class BunjangExcelExporter {
  Future<File> export(
    List<ProductDraft> products, {
    required Directory outputDirectory,
    Map<String, List<String>> imageFileNamesByProductId = const {},
    String? outputFileName,
  }) async {
    final template = await rootBundle.load('assets/bgzt_template_202604.xlsx');
    final templateBytes = template.buffer.asUint8List(
      template.offsetInBytes,
      template.lengthInBytes,
    );
    final catalog = await const BunjangCategoryCatalogLoader()
        .loadVersionedCatalogFromAsset();
    final excel = Excel.decodeBytes(templateBytes);
    final sheet = excel['시트1'];

    for (var i = 0; i < products.length; i++) {
      final row = i + 5;
      final product = products[i];
      _set(sheet, 0, row, product.title);
      final mapping = _exactCategorySizeMapping(product, catalog);
      _setInt(sheet, 1, row, int.parse(mapping.category.categoryId));
      _set(sheet, mapping.binding.columnIndex, row, mapping.size);
      _setInt(sheet, 22, row, _conditionCode(product));
      _set(sheet, 23, row, product.description);
      _setInt(sheet, 24, row, product.price);
      _set(sheet, 25, row, '별도');
      _setInt(sheet, 26, row, 3000);
      _set(sheet, 29, row, '불가능');
      _set(sheet, 32, row, _bunjangTags(product.tags));
      final packagedImageNames = imageFileNamesByProductId[product.id];
      _set(
        sheet,
        33,
        row,
        packagedImageNames == null
            ? _imageFileNames(product.imagePaths)
            : packagedImageNames.join(','),
      );
      _setInt(sheet, 34, row, 1);
    }

    final dir = await AppOutputDirectory.get(
      selectedDirectory: outputDirectory,
    );
    final stamp = DateFormat('yyyyMMdd_HHmmss').format(DateTime.now());
    final file = File(
      p.join(dir.path, outputFileName ?? 'bunjang_upload_$stamp.xlsx'),
    );
    final outputBytes = excel.save();
    if (outputBytes == null) throw StateError('엑셀 파일 생성에 실패했습니다.');
    await file.writeAsBytes(outputBytes, flush: true);
    return file;
  }

  void _set(Sheet sheet, int column, int row, String value) {
    sheet
        .cell(CellIndex.indexByColumnRow(columnIndex: column, rowIndex: row))
        .value = TextCellValue(
      value,
    );
  }

  void _setInt(Sheet sheet, int column, int row, int value) {
    sheet
        .cell(CellIndex.indexByColumnRow(columnIndex: column, rowIndex: row))
        .value = IntCellValue(
      value,
    );
  }

  int _conditionCode(ProductDraft product) {
    if (product.conditionScore >= 9) return 2;
    if (product.conditionScore >= 7) return 3;
    if (product.conditionScore >= 5) return 4;
    return 5;
  }

  String _bunjangTags(List<String> tags) {
    return tags
        .take(5)
        .map((tag) {
          final cleaned = tag
              .replaceAll('#', '')
              .replaceAll(RegExp(r'\s+'), '')
              .trim();
          return '#${cleaned.length > 9 ? cleaned.substring(0, 9) : cleaned}';
        })
        .where((tag) => tag.length > 1)
        .join(' ');
  }

  String _imageFileNames(List<String> paths) {
    return ImageChronology.sortPaths(paths).take(12).map(p.basename).join(',');
  }
}

_ExactCategorySizeMapping _exactCategorySizeMapping(
  ProductDraft product,
  BunjangCategoryCatalog catalog,
) {
  final category = catalog.categoryById(product.categorySmall);
  if (category == null) {
    throw StateError('${product.id}: 템플릿에 없는 번개장터 카테고리 ID입니다.');
  }
  final size = product.recommendedSize.trim();
  final bindings = category.optionBindingsForSize(size);
  if (bindings.length != 1) {
    throw StateError(
      '${product.id}: 카테고리 ${category.categoryId}에서 사이즈 "$size"의 '
      '옵션 열을 하나로 결정할 수 없습니다.',
    );
  }
  return _ExactCategorySizeMapping(
    category: category,
    binding: bindings.single,
    size: size,
  );
}

final class _ExactCategorySizeMapping {
  const _ExactCategorySizeMapping({
    required this.category,
    required this.binding,
    required this.size,
  });

  final BunjangTemplateCategory category;
  final BunjangCategoryOptionBinding binding;
  final String size;
}
