import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:excel/excel.dart';

import 'bunjang_catalog_asset_reader.dart';

/// The result of resolving a category without inventing a leaf-category name.
enum BunjangCategoryResolutionStatus { resolved, ambiguous, unknown }

class BunjangCategoryCatalogException implements Exception {
  const BunjangCategoryCatalogException(this.code, this.message);

  final String code;
  final String message;

  @override
  String toString() => 'BunjangCategoryCatalogException($code): $message';
}

/// One size-option column that the template associates with a category ID.
///
/// [templateLabel] is copied verbatim from the workbook header. It is not a
/// leaf-category label and must never be presented as one.
class BunjangCategoryOptionBinding {
  BunjangCategoryOptionBinding({
    required this.columnIndex,
    required String templateLabel,
    required Iterable<String> allowedSizes,
  }) : templateLabel = _requireText(templateLabel, 'templateLabel'),
       allowedSizes = _uniqueText(allowedSizes, 'allowedSizes') {
    if (columnIndex < 0) {
      throw ArgumentError.value(columnIndex, 'columnIndex', 'must be >= 0');
    }
    if (this.allowedSizes.isEmpty) {
      throw ArgumentError.value(
        allowedSizes,
        'allowedSizes',
        'must not be empty',
      );
    }
  }

  final int columnIndex;
  final String templateLabel;
  final List<String> allowedSizes;

  /// Excel-style one-based column name, such as D, E, or F.
  String get columnName => _excelColumnName(columnIndex);

  Map<String, Object> toJson() => <String, Object>{
    'column_index': columnIndex,
    'column_name': columnName,
    'template_label': templateLabel,
    'allowed_sizes': allowedSizes,
  };
}

class BunjangTemplateCategory {
  BunjangTemplateCategory({
    required String categoryId,
    required Iterable<BunjangCategoryOptionBinding> optionBindings,
  }) : categoryId = _requireCategoryId(categoryId),
       optionBindings = _normalizeBindings(optionBindings) {
    if (this.optionBindings.isEmpty) {
      throw ArgumentError.value(
        optionBindings,
        'optionBindings',
        'must not be empty',
      );
    }
  }

  final String categoryId;
  final List<BunjangCategoryOptionBinding> optionBindings;

  /// Labels copied from the actual template headers.
  ///
  /// They describe option columns, not leaf-category paths. The source file
  /// contains no leaf name or full path, so this model intentionally has no
  /// fallback leaf label.
  List<String> get templateLabels => List<String>.unmodifiable(
    optionBindings.map((binding) => binding.templateLabel),
  );

  /// True when the template associates this ID with more than one option
  /// column. Callers must not silently choose one of those columns.
  bool get requiresOptionBindingReview => optionBindings.length > 1;

  List<BunjangCategoryOptionBinding> optionBindingsForSize(String value) {
    final normalized = value.trim();
    return List<BunjangCategoryOptionBinding>.unmodifiable(
      optionBindings.where(
        (binding) => binding.allowedSizes.contains(normalized),
      ),
    );
  }

  bool allowsSize(String value) {
    return optionBindingsForSize(value).isNotEmpty;
  }

  Map<String, Object> toJson() => <String, Object>{
    'category_id': categoryId,
    'option_bindings': optionBindings
        .map((binding) => binding.toJson())
        .toList(growable: false),
  };
}

class BunjangCategoryResolution {
  const BunjangCategoryResolution({
    required this.query,
    required this.status,
    required this.candidates,
  });

  final String query;
  final BunjangCategoryResolutionStatus status;
  final List<BunjangTemplateCategory> candidates;

  BunjangTemplateCategory? get selected =>
      status == BunjangCategoryResolutionStatus.resolved &&
          candidates.length == 1
      ? candidates.single
      : null;

  bool get requiresManualReview =>
      status != BunjangCategoryResolutionStatus.resolved;
}

class BunjangCategoryCatalogDiff {
  const BunjangCategoryCatalogDiff({
    required this.addedCategoryIds,
    required this.removedCategoryIds,
    required this.changedCategoryIds,
  });

  final List<String> addedCategoryIds;
  final List<String> removedCategoryIds;
  final List<String> changedCategoryIds;

  bool get isEmpty =>
      addedCategoryIds.isEmpty &&
      removedCategoryIds.isEmpty &&
      changedCategoryIds.isEmpty;
}

/// Versioned, integrity-checked facts extracted from the Bunjang workbook.
class BunjangCategoryCatalog {
  BunjangCategoryCatalog._({
    required this.schemaVersion,
    required this.catalogVersion,
    required this.sourceTemplateAsset,
    required this.templateSha256,
    required this.categories,
  });

  static const currentSchemaVersion = 1;

  final int schemaVersion;
  final String catalogVersion;
  final String sourceTemplateAsset;
  final String templateSha256;
  final List<BunjangTemplateCategory> categories;

  late final Map<String, BunjangTemplateCategory> _byId =
      <String, BunjangTemplateCategory>{
        for (final category in categories) category.categoryId: category,
      };

  late final String catalogSha256 = sha256
      .convert(utf8.encode(jsonEncode(_canonicalPayload())))
      .toString();

  BunjangTemplateCategory? categoryById(String categoryId) =>
      _byId[categoryId.trim()];

  bool validatesCategoryAndSize(String categoryId, String size) =>
      categoryById(categoryId)?.allowsSize(size) ?? false;

  /// Resolves only an exact template category ID or an exact template header.
  ///
  /// No fuzzy matching or fallback category is used. A header normally maps to
  /// many IDs, in which case all candidates are returned for manual review.
  BunjangCategoryResolution resolve(String query) {
    final normalized = query.trim();
    final exactId = _byId[normalized];
    if (exactId != null) {
      return BunjangCategoryResolution(
        query: normalized,
        status: BunjangCategoryResolutionStatus.resolved,
        candidates: List<BunjangTemplateCategory>.unmodifiable(
          <BunjangTemplateCategory>[exactId],
        ),
      );
    }

    final normalizedLabel = _normalizeLabel(normalized);
    final candidates = normalizedLabel.isEmpty
        ? <BunjangTemplateCategory>[]
        : categories
              .where(
                (category) => category.templateLabels.any(
                  (label) => _normalizeLabel(label) == normalizedLabel,
                ),
              )
              .toList(growable: false);
    if (candidates.length == 1) {
      return BunjangCategoryResolution(
        query: normalized,
        status: BunjangCategoryResolutionStatus.resolved,
        candidates: List<BunjangTemplateCategory>.unmodifiable(candidates),
      );
    }
    return BunjangCategoryResolution(
      query: normalized,
      status: candidates.isEmpty
          ? BunjangCategoryResolutionStatus.unknown
          : BunjangCategoryResolutionStatus.ambiguous,
      candidates: List<BunjangTemplateCategory>.unmodifiable(candidates),
    );
  }

  BunjangCategoryCatalogDiff diff(BunjangCategoryCatalog previous) {
    final currentIds = _byId.keys.toSet();
    final previousById = previous._byId;
    final previousIds = previousById.keys.toSet();
    final added = currentIds.difference(previousIds).toList()
      ..sort(_compareIds);
    final removed = previousIds.difference(currentIds).toList()
      ..sort(_compareIds);
    final changed =
        currentIds
            .intersection(previousIds)
            .where(
              (id) =>
                  jsonEncode(_byId[id]!.toJson()) !=
                  jsonEncode(previousById[id]!.toJson()),
            )
            .toList()
          ..sort(_compareIds);
    return BunjangCategoryCatalogDiff(
      addedCategoryIds: List<String>.unmodifiable(added),
      removedCategoryIds: List<String>.unmodifiable(removed),
      changedCategoryIds: List<String>.unmodifiable(changed),
    );
  }

  Map<String, Object> toJson() => <String, Object>{
    ..._canonicalPayload(),
    'catalog_sha256': catalogSha256,
  };

  String encodeJson({bool pretty = false}) =>
      (pretty ? const JsonEncoder.withIndent('  ') : const JsonEncoder())
          .convert(toJson());

  Map<String, Object> _canonicalPayload() => <String, Object>{
    'schema_version': schemaVersion,
    'catalog_version': catalogVersion,
    'source_template_asset': sourceTemplateAsset,
    'template_sha256': templateSha256,
    'categories': categories
        .map((category) => category.toJson())
        .toList(growable: false),
  };
}

class BunjangCategoryCatalogLoader {
  const BunjangCategoryCatalogLoader();

  static const defaultTemplateAsset = 'assets/bgzt_template_202604.xlsx';
  static const defaultCatalogAsset = 'assets/bgzt_catalog_202604.json';
  static const defaultCatalogVersion = 'bgzt-template-202604/v1';
  static const defaultTemplateSha256 =
      '7d903d32e8bb55516392562d092727d1758beae6c30450d8e9016a38fae19031';
  static const defaultCatalogSha256 =
      '6bdf29efb1e1af495647bf2cc8463614959d95e19d9da304f628335b6ebbc5fb';

  /// Loads the generated catalog and verifies that both it and its source
  /// workbook are the exact pinned release assets.
  Future<BunjangCategoryCatalog> loadVersionedCatalogFromAsset({
    String catalogAsset = defaultCatalogAsset,
    String templateAsset = defaultTemplateAsset,
    String expectedCatalogVersion = defaultCatalogVersion,
    String expectedTemplateSha256 = defaultTemplateSha256,
    String expectedCatalogSha256 = defaultCatalogSha256,
  }) async {
    final catalogBytes = await readBunjangAssetBytes(catalogAsset);
    final String catalogSource;
    try {
      catalogSource = utf8.decode(catalogBytes);
    } on FormatException catch (error) {
      throw BunjangCategoryCatalogException(
        'invalid_catalog_encoding',
        'The category catalog is not valid UTF-8: $error',
      );
    }
    final catalog = decodeJson(
      catalogSource,
      expectedCatalogVersion: expectedCatalogVersion,
      expectedTemplateSha256: expectedTemplateSha256,
      expectedCatalogSha256: expectedCatalogSha256,
    );
    if (catalog.sourceTemplateAsset != templateAsset) {
      throw const BunjangCategoryCatalogException(
        'catalog_template_asset_mismatch',
        'The catalog source template does not match the requested asset.',
      );
    }
    final templateBytes = await readBunjangAssetBytes(templateAsset);
    _validateExpectedHash(
      actual: sha256.convert(templateBytes).toString(),
      expected: catalog.templateSha256,
      code: 'template_hash_mismatch',
      label: 'template',
    );
    return catalog;
  }

  Future<BunjangCategoryCatalog> loadFromAsset({
    String templateAsset = defaultTemplateAsset,
    String catalogVersion = defaultCatalogVersion,
    String? expectedTemplateSha256,
  }) async {
    final data = await readBunjangAssetBytes(templateAsset);
    return extractFromTemplateBytes(
      data,
      templateAsset: templateAsset,
      catalogVersion: catalogVersion,
      expectedTemplateSha256: expectedTemplateSha256,
    );
  }

  BunjangCategoryCatalog extractFromTemplateBytes(
    Uint8List templateBytes, {
    String templateAsset = defaultTemplateAsset,
    String catalogVersion = defaultCatalogVersion,
    String? expectedTemplateSha256,
  }) {
    if (templateBytes.isEmpty) {
      throw const BunjangCategoryCatalogException(
        'empty_template',
        'The Bunjang template is empty.',
      );
    }
    final templateHash = sha256.convert(templateBytes).toString();
    _validateExpectedHash(
      actual: templateHash,
      expected: expectedTemplateSha256,
      code: 'template_hash_mismatch',
      label: 'template',
    );

    final Excel workbook;
    try {
      workbook = Excel.decodeBytes(templateBytes);
    } on Object catch (error) {
      throw BunjangCategoryCatalogException(
        'invalid_template',
        'The Bunjang template could not be decoded: $error',
      );
    }
    final sheet = workbook.tables['시트1'];
    if (sheet == null) {
      throw const BunjangCategoryCatalogException(
        'missing_template_sheet',
        'The required sheet "시트1" is missing.',
      );
    }

    const requiredLabels = <String>{
      '여성의류/남성의류 사이즈',
      '여성의류/남성의류 사이즈 (하의)',
      '스포츠의류/등산복 사이즈',
    };
    final bindingsByCategory = <String, List<BunjangCategoryOptionBinding>>{};
    for (final label in requiredLabels) {
      final matchingColumns = <int>[];
      for (var column = 0; column < sheet.maxColumns; column++) {
        if (_cellText(sheet, column, 0) == label) matchingColumns.add(column);
      }
      if (matchingColumns.length != 1) {
        throw BunjangCategoryCatalogException(
          'invalid_template_header',
          'Expected exactly one "$label" header, found '
              '${matchingColumns.length}.',
        );
      }
      final column = matchingColumns.single;
      final instructions = _cellText(sheet, column, 2);
      if (instructions == null) {
        throw BunjangCategoryCatalogException(
          'missing_category_instructions',
          'The "$label" instructions are missing.',
        );
      }
      final categoryIds = _extractCategoryIds(instructions, label);
      final sizes = _extractOptions(instructions, label);
      final binding = BunjangCategoryOptionBinding(
        columnIndex: column,
        templateLabel: label,
        allowedSizes: sizes,
      );
      for (final categoryId in categoryIds) {
        final target = bindingsByCategory.putIfAbsent(
          categoryId,
          () => <BunjangCategoryOptionBinding>[],
        );
        if (!target.any((value) => value.columnIndex == column)) {
          target.add(binding);
        }
      }
    }

    final categories =
        bindingsByCategory.entries
            .map(
              (entry) => BunjangTemplateCategory(
                categoryId: entry.key,
                optionBindings: entry.value,
              ),
            )
            .toList()
          ..sort(
            (left, right) => _compareIds(left.categoryId, right.categoryId),
          );
    if (categories.isEmpty) {
      throw const BunjangCategoryCatalogException(
        'empty_catalog',
        'No apparel category IDs were found in the template.',
      );
    }
    return BunjangCategoryCatalog._(
      schemaVersion: BunjangCategoryCatalog.currentSchemaVersion,
      catalogVersion: _requireText(catalogVersion, 'catalogVersion'),
      sourceTemplateAsset: _requireText(templateAsset, 'templateAsset'),
      templateSha256: templateHash,
      categories: List<BunjangTemplateCategory>.unmodifiable(categories),
    );
  }

  BunjangCategoryCatalog decodeJson(
    String source, {
    String? expectedCatalogVersion,
    String? expectedTemplateSha256,
    String? expectedCatalogSha256,
  }) {
    final Object? decoded;
    try {
      decoded = jsonDecode(source);
    } on FormatException catch (error) {
      throw BunjangCategoryCatalogException(
        'invalid_catalog_json',
        'The category catalog is not valid JSON: $error',
      );
    }
    if (decoded is! Map<String, dynamic>) {
      throw const BunjangCategoryCatalogException(
        'invalid_catalog_json',
        'The category catalog root must be an object.',
      );
    }
    final schemaVersion = _requiredInt(decoded, 'schema_version');
    if (schemaVersion != BunjangCategoryCatalog.currentSchemaVersion) {
      throw BunjangCategoryCatalogException(
        'unsupported_catalog_schema',
        'Unsupported category catalog schema: $schemaVersion.',
      );
    }
    final catalogVersion = _requiredJsonString(decoded, 'catalog_version');
    if (expectedCatalogVersion != null &&
        catalogVersion != expectedCatalogVersion) {
      throw BunjangCategoryCatalogException(
        'catalog_version_mismatch',
        'Expected catalog version "$expectedCatalogVersion", got '
            '"$catalogVersion".',
      );
    }
    final templateHash = _requiredJsonString(
      decoded,
      'template_sha256',
    ).toLowerCase();
    _validateSha256(templateHash, 'template_sha256');
    _validateExpectedHash(
      actual: templateHash,
      expected: expectedTemplateSha256,
      code: 'template_hash_mismatch',
      label: 'template',
    );

    final rawCategories = decoded['categories'];
    if (rawCategories is! List<Object?> || rawCategories.isEmpty) {
      throw const BunjangCategoryCatalogException(
        'invalid_catalog_categories',
        'The catalog categories must be a non-empty list.',
      );
    }
    final categories = <BunjangTemplateCategory>[];
    final seenIds = <String>{};
    for (final rawCategory in rawCategories) {
      final map = _requiredMap(rawCategory, 'category');
      final id = _requiredJsonString(map, 'category_id');
      if (!seenIds.add(id)) {
        throw BunjangCategoryCatalogException(
          'duplicate_category_id',
          'The category ID "$id" appears more than once.',
        );
      }
      final rawBindings = map['option_bindings'];
      if (rawBindings is! List<Object?> || rawBindings.isEmpty) {
        throw BunjangCategoryCatalogException(
          'invalid_option_bindings',
          'The category ID "$id" has no option bindings.',
        );
      }
      final bindings = <BunjangCategoryOptionBinding>[];
      final seenColumns = <int>{};
      for (final rawBinding in rawBindings) {
        final bindingMap = _requiredMap(rawBinding, 'option binding');
        final column = _requiredInt(bindingMap, 'column_index');
        if (!seenColumns.add(column)) {
          throw BunjangCategoryCatalogException(
            'duplicate_option_binding',
            'The category ID "$id" repeats column $column.',
          );
        }
        final columnName = _requiredJsonString(bindingMap, 'column_name');
        if (columnName != _excelColumnName(column)) {
          throw BunjangCategoryCatalogException(
            'invalid_column_name',
            'Column $column must be named ${_excelColumnName(column)}, not '
                '$columnName.',
          );
        }
        final rawSizes = bindingMap['allowed_sizes'];
        if (rawSizes is! List<Object?> || rawSizes.isEmpty) {
          throw BunjangCategoryCatalogException(
            'invalid_allowed_sizes',
            'Column $column for category "$id" has no allowed sizes.',
          );
        }
        bindings.add(
          BunjangCategoryOptionBinding(
            columnIndex: column,
            templateLabel: _requiredJsonString(bindingMap, 'template_label'),
            allowedSizes: rawSizes.map(
              (value) => value is String
                  ? value
                  : throw const BunjangCategoryCatalogException(
                      'invalid_allowed_sizes',
                      'Every allowed size must be a string.',
                    ),
            ),
          ),
        );
      }
      categories.add(
        BunjangTemplateCategory(categoryId: id, optionBindings: bindings),
      );
    }
    categories.sort(
      (left, right) => _compareIds(left.categoryId, right.categoryId),
    );
    final catalog = BunjangCategoryCatalog._(
      schemaVersion: schemaVersion,
      catalogVersion: catalogVersion,
      sourceTemplateAsset: _requiredJsonString(
        decoded,
        'source_template_asset',
      ),
      templateSha256: templateHash,
      categories: List<BunjangTemplateCategory>.unmodifiable(categories),
    );
    final embeddedHash = _requiredJsonString(
      decoded,
      'catalog_sha256',
    ).toLowerCase();
    _validateSha256(embeddedHash, 'catalog_sha256');
    _validateExpectedHash(
      actual: catalog.catalogSha256,
      expected: embeddedHash,
      code: 'catalog_hash_mismatch',
      label: 'embedded catalog',
    );
    _validateExpectedHash(
      actual: catalog.catalogSha256,
      expected: expectedCatalogSha256,
      code: 'catalog_hash_mismatch',
      label: 'catalog',
    );
    return catalog;
  }

  static List<String> _extractCategoryIds(String instructions, String label) {
    final section = RegExp(
      r'\[매칭 카테고리\]\s*([\s\S]*?)(?=\r?\n\s*\[옵션\])',
    ).firstMatch(instructions);
    if (section == null) {
      throw BunjangCategoryCatalogException(
        'invalid_category_instructions',
        'The "$label" category section is invalid.',
      );
    }
    final ids =
        RegExp(r'(?<!\d)\d{6,12}(?!\d)')
            .allMatches(section.group(1)!)
            .map((match) => match.group(0)!)
            .toSet()
            .toList()
          ..sort(_compareIds);
    if (ids.isEmpty) {
      throw BunjangCategoryCatalogException(
        'empty_category_section',
        'The "$label" category section contains no IDs.',
      );
    }
    return ids;
  }

  static List<String> _extractOptions(String instructions, String label) {
    final section = RegExp(
      r'\[옵션\][ \t]*\r?\n[ \t]*([^\r\n]+)',
    ).firstMatch(instructions);
    if (section == null) {
      throw BunjangCategoryCatalogException(
        'invalid_option_instructions',
        'The "$label" option section is invalid.',
      );
    }
    final options = section
        .group(1)!
        .split(',')
        .map((value) => value.trim())
        .where((value) => value.isNotEmpty)
        .toList(growable: false);
    return _uniqueText(options, '$label options');
  }
}

String? _cellText(Sheet sheet, int column, int row) {
  final value = sheet
      .cell(CellIndex.indexByColumnRow(columnIndex: column, rowIndex: row))
      .value
      ?.toString()
      .trim();
  return value == null || value.isEmpty ? null : value;
}

String _requiredJsonString(Map<String, dynamic> json, String key) {
  final value = json[key];
  if (value is! String) {
    throw BunjangCategoryCatalogException(
      'invalid_catalog_field',
      'The "$key" field must be a string.',
    );
  }
  return _requireText(value, key);
}

int _requiredInt(Map<String, dynamic> json, String key) {
  final value = json[key];
  if (value is! int) {
    throw BunjangCategoryCatalogException(
      'invalid_catalog_field',
      'The "$key" field must be an integer.',
    );
  }
  return value;
}

Map<String, dynamic> _requiredMap(Object? value, String name) {
  if (value is! Map<String, dynamic>) {
    throw BunjangCategoryCatalogException(
      'invalid_catalog_field',
      'The "$name" field must be an object.',
    );
  }
  return value;
}

String _requireText(String value, String name) {
  final normalized = value.trim();
  if (normalized.isEmpty) {
    throw ArgumentError.value(value, name, 'must not be blank');
  }
  return normalized;
}

String _requireCategoryId(String value) {
  final normalized = _requireText(value, 'categoryId');
  if (!RegExp(r'^\d{6,12}$').hasMatch(normalized)) {
    throw ArgumentError.value(
      value,
      'categoryId',
      'must contain only 6 to 12 digits',
    );
  }
  return normalized;
}

List<String> _uniqueText(Iterable<String> values, String name) {
  final result = <String>[];
  final seen = <String>{};
  for (final value in values) {
    final normalized = _requireText(value, name);
    if (!seen.add(normalized)) {
      throw ArgumentError.value(value, name, 'contains a duplicate');
    }
    result.add(normalized);
  }
  return List<String>.unmodifiable(result);
}

List<BunjangCategoryOptionBinding> _normalizeBindings(
  Iterable<BunjangCategoryOptionBinding> bindings,
) {
  final result = bindings.toList();
  final columns = <int>{};
  for (final binding in result) {
    if (!columns.add(binding.columnIndex)) {
      throw ArgumentError.value(
        binding.columnIndex,
        'optionBindings',
        'contains a duplicate column',
      );
    }
  }
  result.sort((left, right) => left.columnIndex.compareTo(right.columnIndex));
  return List<BunjangCategoryOptionBinding>.unmodifiable(result);
}

void _validateExpectedHash({
  required String actual,
  required String? expected,
  required String code,
  required String label,
}) {
  if (expected == null) return;
  final normalizedExpected = expected.trim().toLowerCase();
  _validateSha256(normalizedExpected, 'expected $label SHA-256');
  if (actual.toLowerCase() != normalizedExpected) {
    throw BunjangCategoryCatalogException(
      code,
      'The $label SHA-256 does not match the expected value.',
    );
  }
}

void _validateSha256(String value, String name) {
  if (!RegExp(r'^[0-9a-f]{64}$').hasMatch(value)) {
    throw BunjangCategoryCatalogException(
      'invalid_sha256',
      'The $name field is not a SHA-256 digest.',
    );
  }
}

String _normalizeLabel(String value) =>
    value.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');

int _compareIds(String left, String right) {
  final lengthComparison = left.length.compareTo(right.length);
  return lengthComparison != 0 ? lengthComparison : left.compareTo(right);
}

String _excelColumnName(int zeroBasedColumn) {
  var value = zeroBasedColumn + 1;
  final result = StringBuffer();
  while (value > 0) {
    value--;
    result.writeCharCode(65 + (value % 26));
    value ~/= 26;
  }
  return result.toString().split('').reversed.join();
}
