import 'dart:convert';

import 'package:archive/archive.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/services.dart';

import '../models/product_listing.dart';

class ProductExcelExportException implements Exception {
  const ProductExcelExportException(this.message);

  final String message;

  @override
  String toString() => message;
}

abstract interface class ProductWorkbookTemplateLoader {
  Future<Uint8List> load();
}

class AssetProductWorkbookTemplateLoader
    implements ProductWorkbookTemplateLoader {
  const AssetProductWorkbookTemplateLoader({
    this.assetPath = 'reference_data/bgzt_template_202604.xlsx',
  });

  final String assetPath;

  @override
  Future<Uint8List> load() async {
    final data = await rootBundle.load(assetPath);
    return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
  }
}

abstract interface class ProductWorkbookSavePicker {
  Future<String?> save(Uint8List bytes, {required String suggestedName});
}

class FileSelectorProductWorkbookSavePicker
    implements ProductWorkbookSavePicker {
  const FileSelectorProductWorkbookSavePicker();

  @override
  Future<String?> save(Uint8List bytes, {required String suggestedName}) async {
    final location = await getSaveLocation(
      suggestedName: suggestedName,
      acceptedTypeGroups: const <XTypeGroup>[
        XTypeGroup(label: 'Excel 통합 문서', extensions: <String>['xlsx']),
      ],
    );
    if (location == null) return null;
    final outputPath = location.path.toLowerCase().endsWith('.xlsx')
        ? location.path
        : '${location.path}.xlsx';
    final file = XFile.fromData(
      bytes,
      mimeType:
          'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
      name: suggestedName,
    );
    await file.saveTo(outputPath);
    return outputPath;
  }
}

class BunjangExcelExportService {
  const BunjangExcelExportService({
    this.templateLoader = const AssetProductWorkbookTemplateLoader(),
    this.savePicker = const FileSelectorProductWorkbookSavePicker(),
  });

  static const int firstProductRow = 6;
  static const int maximumProductRow = 1000;
  static const String worksheetPath = 'xl/worksheets/sheet1.xml';

  final ProductWorkbookTemplateLoader templateLoader;
  final ProductWorkbookSavePicker savePicker;

  Future<String?> export(List<ProductListing> items) async {
    final bytes = await buildWorkbookBytes(items);
    final now = DateTime.now();
    final stamp =
        '${now.year.toString().padLeft(4, '0')}'
        '${now.month.toString().padLeft(2, '0')}'
        '${now.day.toString().padLeft(2, '0')}_'
        '${now.hour.toString().padLeft(2, '0')}'
        '${now.minute.toString().padLeft(2, '0')}';
    return savePicker.save(bytes, suggestedName: '밴드용_판매상품_$stamp.xlsx');
  }

  Future<Uint8List> buildWorkbookBytes(List<ProductListing> items) async {
    _validate(items);
    final source = await templateLoader.load();
    final archive = ZipDecoder().decodeBytes(source);
    final worksheet = archive.findFile(worksheetPath);
    if (worksheet == null) {
      throw const ProductExcelExportException('엑셀 양식에서 첫 번째 시트를 찾지 못했습니다.');
    }

    var xml = utf8.decode(worksheet.content);
    for (var index = 0; index < items.length; index++) {
      xml = _writeItem(xml, firstProductRow + index, items[index]);
    }
    archive.add(ArchiveFile.string(worksheetPath, xml));
    return ZipEncoder().encodeBytes(archive);
  }

  static void _validate(List<ProductListing> items) {
    if (items.isEmpty) {
      throw const ProductExcelExportException('내보낼 상품이 없습니다.');
    }
    if (items.length > maximumProductRow - firstProductRow + 1) {
      throw const ProductExcelExportException('한 파일에는 최대 995개 상품을 내보낼 수 있습니다.');
    }
    for (final item in items) {
      if (!item.isExportReady) {
        throw ProductExcelExportException(
          '상품 ${item.displayOrder}: ${item.validationMessages.first}',
        );
      }
    }
  }

  static String _writeItem(String xml, int row, ProductListing item) {
    var updated = xml;
    updated = _writeText(updated, 'A$row', item.productName.trim());
    updated = _writeNumber(updated, 'B$row', item.categoryId!);

    final metadata = item.categoryMetadata!;
    final sizeColumn = metadata.usesSportsSize
        ? 'F'
        : metadata.usesBottomSize
        ? 'E'
        : 'D';
    updated = _writeText(updated, '$sizeColumn$row', item.size.trim());
    updated = _writeNumber(updated, 'W$row', item.condition.toString());
    updated = _writeText(updated, 'X$row', item.description.trim());
    updated = _writeNumber(updated, 'Y$row', item.priceKrw.toString());
    updated = _writeText(updated, 'Z$row', '포함');
    updated = _writeText(updated, 'AD$row', '불가능');
    if (item.tags.trim().isNotEmpty) {
      updated = _writeText(updated, 'AG$row', _formatTags(item.tags));
    }
    updated = _writeText(
      updated,
      'AH$row',
      item.photos.map((photo) => photo.fileName).join(', '),
    );
    updated = _writeNumber(updated, 'AI$row', '1');
    return updated;
  }

  /// The marketplace template treats each search keyword as a hashtag. Keep
  /// manual and AI-generated input compatible while ensuring exported values
  /// consistently use "#태그 #태그" notation.
  static String _formatTags(String source) {
    return source
        .split(RegExp(r'[#\s,/\\|]+'))
        .map((value) => value.trim())
        .where((value) => value.isNotEmpty)
        .map((value) => '#$value')
        .join(' ');
  }

  static String _writeText(String xml, String cell, String value) {
    return _replaceBlankCell(
      xml,
      cell,
      (attributes) =>
          '<c $attributes t="inlineStr"><is><t xml:space="preserve">'
          '${_escapeXml(value)}</t></is></c>',
    );
  }

  static String _writeNumber(String xml, String cell, String value) {
    return _replaceBlankCell(
      xml,
      cell,
      (attributes) => '<c $attributes><v>${_escapeXml(value)}</v></c>',
    );
  }

  static String _replaceBlankCell(
    String xml,
    String cell,
    String Function(String attributes) replacement,
  ) {
    final expression = RegExp(
      '<c\\s+([^>]*\\br="${RegExp.escape(cell)}"[^>]*)\\s*/>',
    );
    final match = expression.firstMatch(xml);
    if (match == null) {
      throw ProductExcelExportException('엑셀 양식의 $cell 셀을 찾지 못했습니다.');
    }
    final attributes = match
        .group(1)!
        .replaceAll(RegExp(r'\s+t="[^"]*"'), '')
        .trim();
    return xml.replaceRange(match.start, match.end, replacement(attributes));
  }

  static String _escapeXml(String value) {
    return value
        .replaceAll('&', '&amp;')
        .replaceAll('<', '&lt;')
        .replaceAll('>', '&gt;')
        .replaceAll('"', '&quot;')
        .replaceAll("'", '&apos;');
  }
}
