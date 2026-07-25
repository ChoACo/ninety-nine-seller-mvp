import '../config/shop_mode.dart';
import '../catalog/bunjang_category_metadata.dart';
import '../models/product_draft.dart';
import '../models/recognition/photo_quality.dart';
import '../models/recognition/recognition_contracts.dart';
import 'gateway_recognition_result.dart';
import 'brand_normalizer.dart';

/// Converts evidence into an editable local draft without inventing values.
///
/// Category mapping and price research intentionally happen after this step.
/// Until both are completed, every produced draft remains review-only.
class GatewayProductDraftBuilder {
  const GatewayProductDraftBuilder();

  ProductDraft build({
    required String productId,
    required List<String> managedImagePaths,
    required ShopMode shopMode,
    required GatewayRecognitionResult recognition,
    required PhotoQualityReport photoQuality,
  }) {
    if (productId.trim().isEmpty) {
      throw ArgumentError.value(productId, 'productId', '비어 있을 수 없습니다.');
    }
    if (managedImagePaths.isEmpty) {
      throw ArgumentError.value(
        managedImagePaths,
        'managedImagePaths',
        '사진이 한 장 이상 필요합니다.',
      );
    }
    final evidence = recognition.evidence;
    final brand = const BrandNormalizer().normalize(
      _usableValue(evidence.brand),
    );
    final itemType = _usableValue(evidence.itemType);
    final categoryLabel = _usableValue(evidence.categoryLabel);
    final categoryId = _confirmedCategoryId(evidence.categoryId);
    final categoryMetadata = categoryId == null
        ? null
        : BunjangCategoryMetadataCatalog.byId[categoryId];
    final generalCategory = categoryLabel ?? itemType ?? '';
    final labelSize = _usableValue(evidence.labelSize);
    final recommendedSize = _usableValue(evidence.recommendedSize);
    final target = _usableValue(evidence.target);
    final color = _usableValue(evidence.color);
    final material = _usableValue(evidence.material);
    final defects = _usableValue(evidence.defects);
    final modelNumber = _usableValue(evidence.modelNumber);
    final madeIn = _usableValue(evidence.madeIn);
    final estimatedYear = _usableValue(evidence.estimatedYear);
    final itemName = itemType ?? categoryLabel ?? '';
    final issues = _reviewReasons(
      evidence: evidence,
      photoQuality: photoQuality,
      shopMode: shopMode,
    );
    final title = _buildTitle([
      if (recommendedSize != null) '[$recommendedSize]',
      brand,
      itemName,
      color,
    ]);

    return ProductDraft(
      id: productId.trim(),
      imagePaths: List<String>.unmodifiable(managedImagePaths),
      brand: brand ?? '',
      itemName: itemName,
      categoryLarge:
          categoryMetadata?.displayPath ??
          (shopMode == ShopMode.bunjang ? '' : generalCategory),
      categorySmall:
          categoryMetadata?.categoryId ??
          (shopMode == ShopMode.bunjang ? '' : generalCategory),
      target: target ?? '',
      color: color ?? '',
      labelSize: labelSize ?? '',
      recommendedSize: recommendedSize ?? '',
      material: material ?? '',
      conditionScore: _conditionScore(_usableValue(evidence.condition)),
      defects: defects ?? '',
      innerTagInfo: _visibleLabelText(evidence),
      modelNo: modelNumber ?? '',
      madeIn: madeIn ?? '',
      estimatedYear: estimatedYear ?? '',
      price: 0,
      title: title,
      description: _buildDescription(
        brand: brand,
        itemName: itemName,
        color: color,
        labelSize: labelSize,
        material: material,
        defects: defects,
        modelNumber: modelNumber,
      ),
      tags: _uniqueNonEmpty([brand, itemName, color]),
      reviewRequired: issues.isNotEmpty,
      reviewReason: issues.join('\n'),
      authenticityConfidence: 0,
      shopMode: shopMode,
      pricingSource: PricingSource.unknown,
      manualApproved: false,
      reanalysisPending: false,
    );
  }
}

int _conditionScore(String? value) {
  final normalized = value?.toLowerCase().trim() ?? '';
  if (normalized.isEmpty) return 0;
  if (RegExp(r'새상품|미사용|택.?채').hasMatch(normalized)) return 10;
  if (RegExp(r'매우.?좋|거의.?없|최상').hasMatch(normalized)) return 9;
  if (RegExp(r'좋음|양호|적음').hasMatch(normalized)) return 8;
  if (RegExp(r'사용감|보통').hasMatch(normalized)) return 6;
  if (RegExp(r'하자|오염|손상|많음').hasMatch(normalized)) return 4;
  return 5;
}

String _visibleLabelText(GatewayRecognitionEvidence evidence) {
  final labelRoles = <PhotoRole>{
    PhotoRole.brandLabel,
    PhotoRole.careLabel,
    PhotoRole.sizeLabel,
    PhotoRole.modelNumber,
  };
  return evidence.photoRoles
      .where((photo) => photo.roles.any(labelRoles.contains))
      .map((photo) => photo.visibleText?.trim())
      .whereType<String>()
      .where((value) => value.isNotEmpty)
      .toSet()
      .join(' | ');
}

String? _usableValue(FieldObservation<String> observation) {
  if (observation.status == ObservationStatus.unknown ||
      observation.status == ObservationStatus.conflict) {
    return null;
  }
  final value = observation.value?.trim();
  return value == null || value.isEmpty ? null : value;
}

List<String> _reviewReasons({
  required GatewayRecognitionEvidence evidence,
  required PhotoQualityReport photoQuality,
  required ShopMode shopMode,
}) {
  final reasons = <String>[];
  if (shopMode == ShopMode.bunjang &&
      _confirmedCategoryId(evidence.categoryId) == null) {
    reasons.add('AUTO_DEFERRED: 확정 목록에서 세부 카테고리를 결정하지 못했습니다.');
  } else if (shopMode != ShopMode.bunjang &&
      !_isUsableAt(evidence.categoryLabel, 0.70)) {
    reasons.add('AUTO_DEFERRED: 상품 종류를 안정적으로 분류하지 못했습니다.');
  }
  if (!_isObservedAt(evidence.brand, 0.85)) {
    reasons.add('AUTO_DEFERRED: 브랜드 사진 근거가 부족합니다.');
  }
  if (!_isObservedAt(evidence.labelSize, 0.85) ||
      !_hasText(_usableValue(evidence.recommendedSize))) {
    reasons.add('AUTO_DEFERRED: 표기 사이즈와 등록 사이즈 근거가 부족합니다.');
  }
  if (evidence.highRisk) {
    reasons.add('AUTO_DEFERRED: 고위험 브랜드 또는 정품 우려가 있습니다.');
  }
  final unusablePhotos = photoQuality.results
      .where((result) => !result.isUsableForRecognition)
      .map(
        (result) =>
            '${result.photoId}: ${result.findings.map((finding) => finding.issue.name).join(', ')}',
      )
      .toList(growable: false);
  if (unusablePhotos.isNotEmpty &&
      unusablePhotos.length == photoQuality.results.length) {
    reasons.add('AUTO_DEFERRED: 모든 사진의 품질 확인 ${unusablePhotos.join(' / ')}');
  }
  reasons.add('시세 검색 결과가 아직 없어 자동 가격을 결정하지 못했습니다.');
  return List<String>.unmodifiable(reasons.toSet());
}

String? _confirmedCategoryId(FieldObservation<String> observation) {
  if (!const <ObservationStatus>{
        ObservationStatus.observed,
        ObservationStatus.inferred,
      }.contains(observation.status) ||
      observation.confidence < 0.90) {
    return null;
  }
  final value = observation.value?.trim();
  return value != null && BunjangCategoryMetadataCatalog.byId.containsKey(value)
      ? value
      : null;
}

bool _isObservedAt(FieldObservation<String> observation, double confidence) =>
    observation.status == ObservationStatus.observed &&
    observation.confidence >= confidence &&
    _hasText(observation.value);

bool _isUsableAt(FieldObservation<String> observation, double confidence) =>
    const <ObservationStatus>{
      ObservationStatus.observed,
      ObservationStatus.inferred,
    }.contains(observation.status) &&
    observation.confidence >= confidence &&
    _hasText(observation.value);

bool _hasText(String? value) => value != null && value.trim().isNotEmpty;

String _buildTitle(Iterable<String?> parts) {
  final title = _uniqueNonEmpty(parts).join(' ');
  return title.length <= 100 ? title : title.substring(0, 100).trimRight();
}

String _buildDescription({
  required String? brand,
  required String itemName,
  required String? color,
  required String? labelSize,
  required String? material,
  required String? defects,
  required String? modelNumber,
}) {
  final lines = <String>[
    if (_hasText(brand)) '브랜드: $brand',
    if (_hasText(itemName)) '상품 종류: $itemName',
    if (_hasText(modelNumber)) '품번: $modelNumber',
    if (_hasText(color)) '색상: $color',
    if (_hasText(labelSize)) '표기 사이즈: $labelSize',
    if (_hasText(material)) '소재: $material',
    if (_hasText(defects)) '확인된 하자: $defects',
  ];
  return lines.join('\n');
}

List<String> _uniqueNonEmpty(Iterable<String?> values) {
  final seen = <String>{};
  return values
      .whereType<String>()
      .map((value) => value.trim())
      .where((value) => value.isNotEmpty && seen.add(value))
      .toList(growable: false);
}
