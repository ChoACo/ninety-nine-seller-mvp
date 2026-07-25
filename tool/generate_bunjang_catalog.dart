import 'dart:convert';
import 'dart:io';

import 'package:ninety_nine_seller_mvp/catalog/bunjang_category_catalog.dart';

Future<void> main(List<String> arguments) async {
  final template = File(
    arguments.isEmpty
        ? BunjangCategoryCatalogLoader.defaultTemplateAsset
        : arguments.first,
  );
  final output = File(
    arguments.length < 2
        ? BunjangCategoryCatalogLoader.defaultCatalogAsset
        : arguments[1],
  );
  if (!await template.exists()) {
    throw StateError('템플릿을 찾을 수 없습니다: ${template.path}');
  }

  const loader = BunjangCategoryCatalogLoader();
  BunjangCategoryCatalog? previous;
  if (await output.exists()) {
    previous = loader.decodeJson(await output.readAsString());
  }
  final catalog = loader.extractFromTemplateBytes(
    await template.readAsBytes(),
    expectedTemplateSha256: BunjangCategoryCatalogLoader.defaultTemplateSha256,
  );
  final diff = previous == null
      ? BunjangCategoryCatalogDiff(
          addedCategoryIds: catalog.categories
              .map((category) => category.categoryId)
              .toList(growable: false),
          removedCategoryIds: const [],
          changedCategoryIds: const [],
        )
      : catalog.diff(previous);
  await output.writeAsString(
    '${catalog.encodeJson(pretty: true)}\n',
    flush: true,
  );
  final diffFile = File(
    output.path.endsWith('.json')
        ? '${output.path.substring(0, output.path.length - 5)}.diff.json'
        : '${output.path}.diff.json',
  );
  await diffFile.writeAsString(
    '${const JsonEncoder.withIndent('  ').convert(<String, Object?>{'catalog_version': catalog.catalogVersion, 'template_sha256': catalog.templateSha256, 'catalog_sha256': catalog.catalogSha256, 'added_category_ids': diff.addedCategoryIds, 'removed_category_ids': diff.removedCategoryIds, 'changed_category_ids': diff.changedCategoryIds})}\n',
    flush: true,
  );
  stdout.writeln('catalog=${output.path}');
  stdout.writeln('diff=${diffFile.path}');
  stdout.writeln('categories=${catalog.categories.length}');
  stdout.writeln('template_sha256=${catalog.templateSha256}');
  stdout.writeln('catalog_sha256=${catalog.catalogSha256}');
}
