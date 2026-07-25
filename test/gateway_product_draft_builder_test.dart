import 'package:flutter_test/flutter_test.dart';
import 'package:ninety_nine_seller_mvp/catalog/bunjang_category_metadata.dart';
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
    expect(draft.reviewReason, isNot(contains('세부 카테고리')));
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
    expect(draft.categoryLarge, '후드티');
    expect(draft.categorySmall, '후드티');
  });

  test('번장은 진위 우려만 차단하고 일반 모드는 기존 고위험 정책을 유지한다', () {
    final bunjangBrandRisk = builder.build(
      productId: 'product-bunjang-brand-risk',
      managedImagePaths: const [r'C:\managed\front.png'],
      shopMode: ShopMode.bunjang,
      recognition: _recognition(highRiskBrand: true),
      photoQuality: _quality(),
    );
    final bunjangAuthenticityConcern = builder.build(
      productId: 'product-bunjang-authenticity-concern',
      managedImagePaths: const [r'C:\managed\front.png'],
      shopMode: ShopMode.bunjang,
      recognition: _recognition(authenticityConcern: true),
      photoQuality: _quality(),
    );
    final generalBrandRisk = builder.build(
      productId: 'product-general-brand-risk',
      managedImagePaths: const [r'C:\managed\front.png'],
      shopMode: ShopMode.myShop,
      recognition: _recognition(highRiskBrand: true),
      photoQuality: _quality(),
    );

    expect(bunjangBrandRisk.reviewReason, isNot(contains('고위험')));
    expect(bunjangBrandRisk.reviewReason, isNot(contains('정품 우려')));
    expect(bunjangAuthenticityConcern.reviewReason, contains('정품 우려'));
    expect(generalBrandRisk.reviewReason, contains('고위험'));
    expect(bunjangBrandRisk.manualApproved, isFalse);
  });

  test('번장 모드만 확정된 세부 카테고리 ID를 필수로 요구한다', () {
    final general = builder.build(
      productId: 'product-general',
      managedImagePaths: const [r'C:\managed\front.png'],
      shopMode: ShopMode.myShop,
      recognition: _recognition(),
      photoQuality: _quality(),
    );
    final bunjang = builder.build(
      productId: 'product-bunjang',
      managedImagePaths: const [r'C:\managed\front.png'],
      shopMode: ShopMode.bunjang,
      recognition: _recognition(),
      photoQuality: _quality(),
    );

    expect(general.reviewReason, isNot(contains('세부 카테고리')));
    expect(bunjang.reviewReason, contains('세부 카테고리'));
  });

  test('확정 목록 category_id는 설정된 임계값부터 채택한다', () {
    const threshold = BunjangCategoryMetadataCatalog.minimumAutomaticConfidence;
    final accepted = builder.build(
      productId: 'product-category-accepted',
      managedImagePaths: const [r'C:\managed\front.png'],
      shopMode: ShopMode.bunjang,
      recognition: _recognition(
        categoryId: '320210600',
        categoryConfidence: threshold,
      ),
      photoQuality: _quality(),
    );
    final deferred = builder.build(
      productId: 'product-category-deferred',
      managedImagePaths: const [r'C:\managed\front.png'],
      shopMode: ShopMode.bunjang,
      recognition: _recognition(
        categoryId: '320210600',
        categoryConfidence: threshold - 0.01,
      ),
      photoQuality: _quality(),
    );

    expect(accepted.categorySmall, '320210600');
    expect(accepted.categoryLarge, contains('남성의류 > 상의'));
    expect(accepted.reviewReason, isNot(contains('세부 카테고리')));
    expect(deferred.categorySmall, isEmpty);
    expect(deferred.reviewReason, contains('세부 카테고리'));
  });

  test('확정 카테고리 성별과 판독 라벨로 번장 대상·사이즈를 로컬 확정한다', () {
    final maleTop = builder.build(
      productId: 'product-male-top-size',
      managedImagePaths: const [r'C:\managed\front.png'],
      shopMode: ShopMode.bunjang,
      recognition: _recognition(
        categoryId: '320210600',
        target: '여성',
        labelSize: 'XXL',
        recommendedSize: null,
      ),
      photoQuality: _quality(),
    );
    final femaleBottom = builder.build(
      productId: 'product-female-bottom-size',
      managedImagePaths: const [r'C:\managed\front.png'],
      shopMode: ShopMode.bunjang,
      recognition: _recognition(
        categoryId: '310150080',
        itemType: '청바지',
        target: '남성',
        labelSize: '허리 86cm',
        recommendedSize: null,
      ),
      photoQuality: _quality(),
    );
    final unsupported = builder.build(
      productId: 'product-unsupported-size',
      managedImagePaths: const [r'C:\managed\front.png'],
      shopMode: ShopMode.bunjang,
      recognition: _recognition(
        categoryId: '320210600',
        labelSize: 'W33',
        recommendedSize: 'M',
      ),
      photoQuality: _quality(),
    );

    expect(maleTop.target, '남성');
    expect(maleTop.recommendedSize, '2XL');
    expect(maleTop.title, startsWith('[2XL]'));
    expect(maleTop.reviewReason, isNot(contains('사이즈')));
    expect(femaleBottom.target, '여성');
    expect(femaleBottom.recommendedSize, '34');
    expect(femaleBottom.reviewReason, isNot(contains('사이즈')));
    expect(unsupported.recommendedSize, isEmpty);
    expect(unsupported.reviewReason, contains('사이즈'));
  });

  test('휴리스틱 경고는 판독 근거를 막지 않고 전부 손상된 경우만 보류한다', () {
    final oneUsable = builder.build(
      productId: 'product-one-usable',
      managedImagePaths: const [
        r'C:\managed\front.png',
        r'C:\managed\detail.png',
      ],
      shopMode: ShopMode.myShop,
      recognition: _recognition(includeDetailPhoto: true),
      photoQuality: PhotoQualityReport(<PhotoQualityResult>[
        PhotoQualityResult(
          photoId: 'photo-0',
          role: PhotoRole.front,
          findings: const <PhotoQualityFinding>[],
        ),
        PhotoQualityResult(
          photoId: 'photo-1',
          role: PhotoRole.detail,
          findings: const <PhotoQualityFinding>[
            PhotoQualityFinding(issue: PhotoQualityIssue.corrupt),
          ],
        ),
      ]),
    );
    final allHeuristicWarnings = builder.build(
      productId: 'product-all-heuristic-warnings',
      managedImagePaths: const [
        r'C:\managed\front.png',
        r'C:\managed\detail.png',
      ],
      shopMode: ShopMode.myShop,
      recognition: _recognition(includeDetailPhoto: true),
      photoQuality: PhotoQualityReport(<PhotoQualityResult>[
        PhotoQualityResult(
          photoId: 'photo-0',
          role: PhotoRole.front,
          findings: const <PhotoQualityFinding>[
            PhotoQualityFinding(issue: PhotoQualityIssue.blurred),
          ],
        ),
        PhotoQualityResult(
          photoId: 'photo-1',
          role: PhotoRole.detail,
          findings: const <PhotoQualityFinding>[
            PhotoQualityFinding(issue: PhotoQualityIssue.lowResolution),
          ],
        ),
      ]),
    );
    final allCorrupt = builder.build(
      productId: 'product-all-corrupt',
      managedImagePaths: const [
        r'C:\managed\front.png',
        r'C:\managed\detail.png',
      ],
      shopMode: ShopMode.myShop,
      recognition: _recognition(includeDetailPhoto: true),
      photoQuality: PhotoQualityReport(<PhotoQualityResult>[
        PhotoQualityResult(
          photoId: 'photo-0',
          role: PhotoRole.front,
          findings: const <PhotoQualityFinding>[
            PhotoQualityFinding(issue: PhotoQualityIssue.corrupt),
          ],
        ),
        PhotoQualityResult(
          photoId: 'photo-1',
          role: PhotoRole.detail,
          findings: const <PhotoQualityFinding>[
            PhotoQualityFinding(issue: PhotoQualityIssue.corrupt),
          ],
        ),
      ]),
    );

    expect(oneUsable.reviewReason, isNot(contains('모든 사진을 판독')));
    expect(allHeuristicWarnings.reviewReason, isNot(contains('모든 사진을 판독')));
    expect(allCorrupt.reviewReason, contains('모든 사진을 판독'));
  });
}

GatewayRecognitionResult _recognition({
  bool unknownBrandAndSize = false,
  bool highRiskBrand = false,
  bool authenticityConcern = false,
  String? categoryId,
  double categoryConfidence = 0.95,
  String itemType = '후드티',
  String target = '남성',
  String? labelSize = 'M',
  String? recommendedSize = 'M',
  bool includeDetailPhoto = false,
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
        'item_type': _observed(itemType),
        'target': _observed(target),
        'color': _observed('검정'),
        'pattern': _unknown(),
        'material': _observed('면'),
        'label_size': unknownBrandAndSize || labelSize == null
            ? _unknown()
            : _observed(labelSize),
        'recommended_size': unknownBrandAndSize || recommendedSize == null
            ? _unknown()
            : _observed(recommendedSize),
        'condition': _observed('사용감 있음'),
        'defects': _unknown(),
        'made_in': _unknown(),
        'estimated_year': _unknown(),
        'category_label': _observed('후드티'),
        if (categoryId != null)
          'category_id': _inferred(categoryId, categoryConfidence),
        'high_risk_brand': highRiskBrand ? _observed(true) : _unknown(),
        'authenticity_concern': authenticityConcern
            ? _observed(true)
            : _unknown(),
      },
      'photo_roles': <Object?>[
        <String, Object?>{
          'photo_id': 'photo-0',
          'role': 'front',
          'confidence': 0.95,
        },
        if (includeDetailPhoto)
          <String, Object?>{
            'photo_id': 'photo-1',
            'role': 'detail',
            'confidence': 0.90,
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

Map<String, Object?> _inferred(String value, double confidence) =>
    <String, Object?>{
      'value': value,
      'confidence': confidence,
      'status': 'inferred',
      'evidence_photo_ids': <Object?>['photo-0'],
      'raw_text': value,
      'candidates': <Object?>[],
    };
