import 'package:flutter_test/flutter_test.dart';
import 'package:ninety_nine_seller_mvp/config/shop_mode.dart';
import 'package:ninety_nine_seller_mvp/models/product_draft.dart';
import 'package:ninety_nine_seller_mvp/models/recognition/photo_quality.dart';
import 'package:ninety_nine_seller_mvp/models/recognition/recognition_contracts.dart';
import 'package:ninety_nine_seller_mvp/services/gateway_product_draft_builder.dart';
import 'package:ninety_nine_seller_mvp/services/gateway_recognition_result.dart';

void main() {
  const builder = GatewayProductDraftBuilder();

  test('확인되지 않은 브랜드·사이즈·가격을 만들지 않고 검수로 보낸다', () {
    final draft = builder.build(
      productId: 'product-1',
      managedImagePaths: const [r'C:\managed\front.png'],
      shopMode: ShopMode.myShop,
      recognition: _recognition(unknownBrandAndSize: true),
      photoQuality: _quality(),
    );

    expect(draft.brand, isEmpty);
    expect(draft.labelSize, isEmpty);
    expect(draft.recommendedSize, isEmpty);
    expect(draft.recommendedSize.toLowerCase(), isNot('free'));
    expect(draft.price, 0);
    expect(draft.pricingSource, PricingSource.unknown);
    expect(draft.reviewRequired, isTrue);
    expect(draft.isExportReady, isFalse);
    expect(draft.reviewReason, contains('브랜드'));
    expect(draft.reviewReason, contains('사이즈'));
    expect(draft.reviewReason, contains('세부 카테고리'));
    expect(draft.reviewReason, contains('시세 검색'));
  });

  test('사진 근거가 있는 값만 제목과 설명에 반영한다', () {
    final draft = builder.build(
      productId: 'product-2',
      managedImagePaths: const [r'C:\managed\front.png'],
      shopMode: ShopMode.damiShop,
      recognition: _recognition(),
      photoQuality: _quality(),
    );

    expect(draft.brand, 'Nike');
    expect(draft.itemName, '후드티');
    expect(draft.labelSize, 'M');
    expect(draft.title, '[M] Nike 후드티 검정');
    expect(draft.description, contains('브랜드: Nike'));
    expect(draft.description, contains('상품 종류: 후드티'));
    expect(draft.description, isNot(contains('확인 필요')));
    expect(draft.shopMode, ShopMode.damiShop);
  });

  test('고위험 판독을 항상 명시적 수동 검수 사유로 보존한다', () {
    final draft = builder.build(
      productId: 'product-risk',
      managedImagePaths: const [r'C:\managed\front.png'],
      shopMode: ShopMode.bunjang,
      recognition: _recognition(highRisk: true),
      photoQuality: _quality(),
    );

    expect(draft.reviewRequired, isTrue);
    expect(draft.reviewReason, contains('고위험'));
    expect(draft.manualApproved, isFalse);
  });
}

GatewayRecognitionResult _recognition({
  bool unknownBrandAndSize = false,
  bool highRisk = false,
}) {
  return GatewayRecognitionResult(
    model: 'gpt-test',
    promptVersion: 'recognition-v1',
    serverConfigVersion: 'config-v1',
    evidence: GatewayRecognitionEvidence.fromJson(<String, Object?>{
      'schema_version': 1,
      'fields': <String, Object?>{
        'brand': unknownBrandAndSize ? _unknown() : _observed('Nike'),
        'model_number': _unknown(),
        'item_type': _observed('후드티'),
        'target': _observed('남성'),
        'color': _observed('검정'),
        'pattern': _unknown(),
        'material': _observed('면'),
        'label_size': unknownBrandAndSize ? _unknown() : _observed('M'),
        'recommended_size': unknownBrandAndSize ? _unknown() : _observed('M'),
        'condition': _observed('사용감 있음'),
        'defects': _unknown(),
        'made_in': _unknown(),
        'estimated_year': _unknown(),
        'category_label': _observed('후드티'),
        'high_risk_brand': highRisk ? _observed(true) : _unknown(),
        'authenticity_concern': _unknown(),
      },
      'photo_roles': <Object?>[
        <String, Object?>{
          'photo_id': 'photo-0',
          'role': 'front',
          'confidence': 0.95,
        },
      ],
    }),
  );
}

PhotoQualityReport _quality() => PhotoQualityReport(<PhotoQualityResult>[
  PhotoQualityResult(
    photoId: 'photo-0',
    role: PhotoRole.front,
    findings: const <PhotoQualityFinding>[],
  ),
]);

Map<String, Object?> _observed(Object value) => <String, Object?>{
  'value': value,
  'confidence': 0.95,
  'status': 'observed',
  'evidence_photo_ids': <Object?>['photo-0'],
  'raw_text': value.toString(),
  'candidates': <Object?>[],
};

Map<String, Object?> _unknown() => <String, Object?>{
  'value': null,
  'confidence': 0.0,
  'status': 'unknown',
  'evidence_photo_ids': <Object?>[],
  'raw_text': null,
  'candidates': <Object?>[],
};
