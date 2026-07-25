import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';

import '../catalog/bunjang_category_catalog.dart';
import '../models/photo_workflow_rules.dart';
import '../models/product_draft.dart';
import 'bunjang_excel_exporter.dart';
import 'analysis_excel_exporter.dart';

enum ExportValidationSeverity { warning, error }

class ExportValidationIssue {
  const ExportValidationIssue({
    required this.code,
    required this.message,
    this.productId,
    this.severity = ExportValidationSeverity.error,
  });

  final String code;
  final String message;
  final String? productId;
  final ExportValidationSeverity severity;

  Map<String, Object?> toJson() => {
    'code': code,
    'message': message,
    'productId': productId,
    'severity': severity.name,
  };
}

class BunjangExportValidationException implements Exception {
  const BunjangExportValidationException(this.issues);

  final List<ExportValidationIssue> issues;

  @override
  String toString() {
    final messages = issues
        .where((issue) => issue.severity == ExportValidationSeverity.error)
        .map((issue) => issue.message)
        .join(' / ');
    return '번개장터 내보내기 사전검사 실패: $messages';
  }
}

class BunjangExportPackage {
  const BunjangExportPackage({
    required this.directory,
    required this.workbook,
    required this.manifest,
    required this.validationReport,
    required this.analysisWorkbook,
    required this.productCount,
    required this.imageCount,
  });

  final Directory directory;
  final File workbook;
  final File manifest;
  final File validationReport;
  final File analysisWorkbook;
  final int productCount;
  final int imageCount;
}

typedef ExportClock = DateTime Function();
typedef ExportIdFactory = String Function();

/// Builds a self-contained, verified upload package without mutating products.
///
/// All output is first written under a sibling `.partial-*` directory. The
/// directory is renamed to its final name only after the workbook, copied
/// photos, manifest, and validation report are flushed successfully.
class BunjangExportPackageService {
  BunjangExportPackageService({
    BunjangExcelExporter? excelExporter,
    ExportClock? clock,
    ExportIdFactory? idFactory,
  }) : _excelExporter = excelExporter ?? BunjangExcelExporter(),
       _clock = clock ?? DateTime.now,
       _idFactory = idFactory ?? const Uuid().v4;

  static const templateAsset = 'assets/bgzt_template_202604.xlsx';
  static const manifestSchemaVersion = 1;
  static const supportedImageExtensions = {'.jpg', '.jpeg', '.png', '.webp'};

  final BunjangExcelExporter _excelExporter;
  final ExportClock _clock;
  final ExportIdFactory _idFactory;

  Future<List<ExportValidationIssue>> validate(
    List<ProductDraft> products,
  ) async {
    final issues = <ExportValidationIssue>[];
    if (products.isEmpty) {
      return const [
        ExportValidationIssue(code: 'no_products', message: '내보낼 상품이 없습니다.'),
      ];
    }

    final catalog = await const BunjangCategoryCatalogLoader()
        .loadVersionedCatalogFromAsset();

    final ids = <String>{};
    final imageOwners = <String, String>{};
    for (final product in products) {
      if (!ids.add(product.id)) {
        issues.add(
          ExportValidationIssue(
            code: 'duplicate_product_id',
            message: '같은 상품 ID가 두 번 포함되어 있습니다: ${product.id}',
            productId: product.id,
          ),
        );
      }
      if (!product.isExportReady) {
        issues.add(
          ExportValidationIssue(
            code: 'product_not_ready',
            message: '${product.title}: 등록 준비 상태가 아닙니다.',
            productId: product.id,
          ),
        );
      }
      for (final missing in product.missingRegistrationFields) {
        issues.add(
          ExportValidationIssue(
            code: 'missing_registration_field',
            message: '${product.title}: 필수값 `$missing`이(가) 없습니다.',
            productId: product.id,
          ),
        );
      }

      final category = catalog.categoryById(product.categorySmall);
      final optionBindings = category?.optionBindingsForSize(
        product.recommendedSize.trim(),
      );
      if (category == null || optionBindings?.length != 1) {
        issues.add(
          ExportValidationIssue(
            code: 'invalid_category_size_mapping',
            message:
                '${product.title}: 템플릿의 정확한 카테고리 ID와 '
                '사이즈 옵션 열을 하나로 결정할 수 없습니다.',
            productId: product.id,
          ),
        );
      }

      if (product.imagePaths.length > 12) {
        issues.add(
          ExportValidationIssue(
            code: 'image_limit_exceeded',
            message: '${product.title}: 사진 12장을 초과해 앞의 12장만 포함됩니다.',
            productId: product.id,
            severity: ExportValidationSeverity.warning,
          ),
        );
      }
      for (final imagePath in ImageChronology.sortPaths(
        product.imagePaths,
      ).take(12)) {
        final file = File(imagePath);
        if (!await file.exists()) {
          issues.add(
            ExportValidationIssue(
              code: 'image_missing',
              message: '${product.title}: 사진 파일을 찾을 수 없습니다.',
              productId: product.id,
            ),
          );
          continue;
        }
        final extension = p.extension(file.path).toLowerCase();
        if (!supportedImageExtensions.contains(extension)) {
          issues.add(
            ExportValidationIssue(
              code: 'unsupported_image_format',
              message:
                  '${product.title}: 지원하지 않는 사진 형식입니다 '
                  '(${extension.isEmpty ? '확장자 없음' : extension}). '
                  'JPG, JPEG, PNG, WEBP 파일만 사용할 수 있습니다.',
              productId: product.id,
            ),
          );
          continue;
        }
        final normalizedPath = p.normalize(file.absolute.path).toLowerCase();
        final previousOwner = imageOwners[normalizedPath];
        if (previousOwner != null && previousOwner != product.id) {
          issues.add(
            ExportValidationIssue(
              code: 'image_shared_between_products',
              message: '서로 다른 상품이 같은 사진 파일을 사용하고 있습니다.',
              productId: product.id,
            ),
          );
        } else {
          imageOwners[normalizedPath] = product.id;
        }
      }
    }
    return List.unmodifiable(issues);
  }

  Future<BunjangExportPackage> create({
    required String batchId,
    required List<ProductDraft> products,
    required Directory outputRoot,
    List<ProductDraft>? analysisProducts,
    Map<String, Map<String, String>> photoRolesByProductId = const {},
    Map<String, List<String>> marketUrlsByProductId = const {},
  }) async {
    final validationIssues = await validate(products);
    final errors = validationIssues
        .where((issue) => issue.severity == ExportValidationSeverity.error)
        .toList(growable: false);
    if (errors.isNotEmpty) {
      throw BunjangExportValidationException(validationIssues);
    }

    await outputRoot.create(recursive: true);
    final createdAt = _clock().toUtc();
    final stamp = DateFormat('yyyyMMdd_HHmmss').format(createdAt.toLocal());
    final safeBatchId = _safeSegment(batchId);
    final baseName = 'Bunjang_${stamp}_$safeBatchId';
    final finalDirectory = await _availableDirectory(outputRoot, baseName);
    final partialDirectory = Directory(
      p.join(
        outputRoot.path,
        '.$baseName.partial-${_safeSegment(_idFactory())}',
      ),
    );
    await partialDirectory.create(recursive: false);

    try {
      final imageNamesByProduct = <String, List<String>>{};
      final imageEntries = <Map<String, Object?>>[];
      var imageCount = 0;

      for (
        var productIndex = 0;
        productIndex < products.length;
        productIndex++
      ) {
        final product = products[productIndex];
        final names = <String>[];
        final sortedPaths = ImageChronology.sortPaths(
          product.imagePaths,
        ).take(12);
        var photoIndex = 0;
        for (final imagePath in sortedPaths) {
          photoIndex++;
          final source = File(imagePath);
          final digest = await sha256.bind(source.openRead()).first;
          final hash = digest.toString();
          final extension = _safeImageExtension(p.extension(imagePath));
          final fileName =
              '${safeBatchId}_'
              '${(productIndex + 1).toString().padLeft(3, '0')}_'
              '${photoIndex.toString().padLeft(2, '0')}_'
              '${hash.substring(0, 8)}$extension';
          final destination = File(p.join(partialDirectory.path, fileName));
          await source.copy(destination.path);
          names.add(fileName);
          imageCount++;
          imageEntries.add({
            'productId': product.id,
            'fileName': fileName,
            'sha256': hash,
            'bytes': await destination.length(),
          });
        }
        imageNamesByProduct[product.id] = List.unmodifiable(names);
      }

      const workbookName = 'bunjang_upload.xlsx';
      final workbook = await _excelExporter.export(
        products,
        outputDirectory: partialDirectory,
        imageFileNamesByProductId: imageNamesByProduct,
        outputFileName: workbookName,
      );
      final workbookBytes = await workbook.readAsBytes();
      if (workbookBytes.isEmpty) {
        throw StateError('생성된 엑셀 파일이 비어 있습니다.');
      }
      const analysisWorkbookName = 'product_analysis.xlsx';
      final analysisWorkbook = await const AnalysisExcelExporter().export(
        products: analysisProducts ?? products,
        outputDirectory: partialDirectory,
        photoRolesByProductId: photoRolesByProductId,
        marketUrlsByProductId: marketUrlsByProductId,
        outputFileName: analysisWorkbookName,
      );
      final analysisWorkbookBytes = await analysisWorkbook.readAsBytes();

      final templateData = await rootBundle.load(templateAsset);
      final templateHash = sha256
          .convert(
            templateData.buffer.asUint8List(
              templateData.offsetInBytes,
              templateData.lengthInBytes,
            ),
          )
          .toString();
      final manifest = File(p.join(partialDirectory.path, 'manifest.json'));
      final manifestPayload = <String, Object?>{
        'schemaVersion': manifestSchemaVersion,
        'batchId': batchId,
        'createdAtUtc': createdAt.toIso8601String(),
        'templateAsset': templateAsset,
        'templateSha256': templateHash,
        'workbook': {
          'fileName': workbookName,
          'sha256': sha256.convert(workbookBytes).toString(),
          'bytes': workbookBytes.length,
          'rowCount': products.length,
        },
        'analysisWorkbook': {
          'fileName': analysisWorkbookName,
          'sha256': sha256.convert(analysisWorkbookBytes).toString(),
          'bytes': analysisWorkbookBytes.length,
          'rowCount': (analysisProducts ?? products).length,
        },
        'products': [
          for (final product in products)
            {
              'id': product.id,
              'title': product.title,
              'images': imageNamesByProduct[product.id],
            },
        ],
        'images': imageEntries,
        'validationWarnings': [
          for (final issue in validationIssues) issue.toJson(),
        ],
      };
      await manifest.writeAsString(
        const JsonEncoder.withIndent('  ').convert(manifestPayload),
        encoding: utf8,
        flush: true,
      );

      final validationReport = File(
        p.join(partialDirectory.path, 'validation-report.txt'),
      );
      await validationReport.writeAsString(
        _validationReport(
          productCount: products.length,
          imageCount: imageCount,
          issues: validationIssues,
        ),
        encoding: utf8,
        flush: true,
      );

      final renamed = await partialDirectory.rename(finalDirectory.path);
      return BunjangExportPackage(
        directory: renamed,
        workbook: File(p.join(renamed.path, workbookName)),
        manifest: File(p.join(renamed.path, p.basename(manifest.path))),
        validationReport: File(
          p.join(renamed.path, p.basename(validationReport.path)),
        ),
        analysisWorkbook: File(p.join(renamed.path, analysisWorkbookName)),
        productCount: products.length,
        imageCount: imageCount,
      );
    } catch (_) {
      if (await partialDirectory.exists()) {
        await partialDirectory.delete(recursive: true);
      }
      rethrow;
    }
  }

  Future<Directory> _availableDirectory(Directory root, String baseName) async {
    var candidate = Directory(p.join(root.path, baseName));
    var suffix = 2;
    while (await candidate.exists()) {
      candidate = Directory(p.join(root.path, '$baseName-$suffix'));
      suffix++;
    }
    return candidate;
  }

  String _safeSegment(String value) {
    final cleaned = value
        .trim()
        .replaceAll(RegExp(r'[^A-Za-z0-9_-]+'), '_')
        .replaceAll(RegExp(r'_+'), '_')
        .replaceAll(RegExp(r'^_+|_+$'), '');
    return cleaned.isEmpty ? 'batch' : cleaned;
  }

  String _safeImageExtension(String value) {
    final normalized = value.toLowerCase();
    if (!supportedImageExtensions.contains(normalized)) {
      throw StateError('지원하지 않는 사진 형식입니다: $value');
    }
    return normalized;
  }

  String _validationReport({
    required int productCount,
    required int imageCount,
    required List<ExportValidationIssue> issues,
  }) {
    final buffer = StringBuffer()
      ..writeln('Ninety Nine Seller - Bunjang export validation')
      ..writeln('status: PASS')
      ..writeln('products: $productCount')
      ..writeln('images: $imageCount')
      ..writeln('warnings: ${issues.length}');
    for (final issue in issues) {
      buffer.writeln(
        '- [${issue.severity.name}] ${issue.code}: ${issue.message}',
      );
    }
    return buffer.toString();
  }
}
