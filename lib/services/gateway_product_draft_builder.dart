import '../config/shop_mode.dart';
import '../models/product_draft.dart';
import '../models/recognition/photo_quality.dart';
import '../models/recognition/recognition_contracts.dart';
import 'gateway_recognition_result.dart';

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
    final brand = _usableValue(evidence.brand);
    final itemType = _usableValue(evidence.itemType);
    final categoryLabel = _usableValue(evidence.categoryLabel);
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
      categoryLarge: '',
      categorySmall: categoryLabel ?? itemType ?? '',
      target: target ?? '',
      color: color ?? '',
      labelSize: labelSize ?? '',
      recommendedSize: recommendedSize ?? '',
      material: material ?? '',
      conditionScore: 0,
      defects: defects ?? '',
      innerTagInfo: '',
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
      reviewRequired: true,
      reviewReason: issues.join('\n'),
      authenticityConfidence: 0,
      shopMode: shopMode,
      pricingSource: PricingSource.unknown,
      manualApproved: false,
      reanalysisPending: false,
    );
  }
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
}) {
  final reasons = <String>['번개장터 세부 카테고리를 직접 선택해 주세요.'];
  if (!_isObservedAt(evidence.brand, 0.85)) {
    reasons.add('브랜드를 사진 근거와 함께 확인해 주세요.');
  }
  if (!_isObservedAt(evidence.labelSize, 0.85) ||
      !_hasText(_usableValue(evidence.recommendedSize))) {
    reasons.add('표기 사이즈와 등록 사이즈를 확인해 주세요.');
  }
  if (evidence.highRisk) {
    reasons.add('고위험 브랜드 또는 정품 우려가 있어 수동 검수가 필요합니다.');
  }
  final qualityIssues = photoQuality.results
      .where((result) => !result.isUsableForRecognition)
      .map(
        (result) =>
            '${result.photoId}: ${result.findings.map((finding) => finding.issue.name).join(', ')}',
      )
      .toList(growable: false);
  if (qualityIssues.isNotEmpty) {
    reasons.add('사진 품질 확인: ${qualityIssues.join(' / ')}');
  }
  reasons.add('검증된 시세 검색 또는 수동 가격 승인이 필요합니다.');
  return List<String>.unmodifiable(reasons.toSet());
}

bool _isObservedAt(FieldObservation<String> observation, double confidence) =>
    observation.status == ObservationStatus.observed &&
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
