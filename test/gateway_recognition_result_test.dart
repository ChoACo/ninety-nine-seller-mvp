import 'package:flutter_test/flutter_test.dart';
import 'package:ninety_nine_seller_mvp/models/recognition/recognition_contracts.dart';
import 'package:ninety_nine_seller_mvp/services/gateway_recognition_result.dart';

void main() {
  test('AI 인식 응답을 근거 보존형 계약으로 엄격하게 변환한다', () {
    final result = GatewayRecognitionResult.fromGatewayResponse(
      _recognitionResponse(),
    );

    expect(result.model, 'gpt-test-pinned');
    expect(result.promptVersion, 'recognition-v1');
    expect(result.evidence.brand.value, 'Nike');
    expect(result.evidence.brand.status, ObservationStatus.observed);
    expect(result.evidence.brand.evidencePhotoIds, ['photo-0']);
    expect(result.evidence.photoRoles.single.role, PhotoRole.brandLabel);
    expect(result.evidence.photoRoles.single.roles, <PhotoRole>[
      PhotoRole.brandLabel,
      PhotoRole.sizeLabel,
    ]);
    expect(result.evidence.photoRoles.single.qualityIssues, <PhotoQualityIssue>[
      PhotoQualityIssue.cropped,
    ]);
    expect(result.evidence.photoRoles.single.visibleText, 'NIKE M');
    expect(result.evidence.highRisk, isFalse);
    expect(result.review.performed, isTrue);
    expect(result.review.model, 'gpt-test-review-pinned');
    expect(result.review.fields, ['brand']);
  });

  test('업로드하지 않은 사진을 근거로 참조하면 응답을 거부한다', () {
    final response = _recognitionResponse();
    final result = Map<String, Object?>.from(response['result']! as Map);
    final evidence = Map<String, Object?>.from(result['evidence']! as Map);
    final fields = Map<String, Object?>.from(evidence['fields']! as Map);
    fields['brand'] = _observed('Nike', photoId: 'photo-99');
    evidence['fields'] = fields;
    result['evidence'] = evidence;
    response['result'] = result;

    expect(
      () => GatewayRecognitionResult.fromGatewayResponse(response),
      throwsA(isA<FormatException>()),
    );
  });

  test('사진에서 읽은 원문이 없는 Free 사이즈는 거부한다', () {
    final response = _recognitionResponse();
    final result = Map<String, Object?>.from(response['result']! as Map);
    final evidence = Map<String, Object?>.from(result['evidence']! as Map);
    final fields = Map<String, Object?>.from(evidence['fields']! as Map);
    fields['label_size'] = _observed('Free', rawText: '사이즈 판독 불가');
    evidence['fields'] = fields;
    result['evidence'] = evidence;
    response['result'] = result;

    expect(
      () => GatewayRecognitionResult.fromGatewayResponse(response),
      throwsA(isA<FormatException>()),
    );
  });
}

Map<String, Object?> _recognitionResponse() {
  return <String, Object?>{
    'jobId': 'job-server-1',
    'cached': false,
    'result': <String, Object?>{
      'kind': 'recognition',
      'model': 'gpt-test-pinned',
      'promptVersion': 'recognition-v1',
      'serverConfigVersion': 'config-v1',
      'evidence': <String, Object?>{
        'schema_version': 1,
        'fields': <String, Object?>{
          'brand': _observed('Nike'),
          'model_number': _unknown(),
          'item_type': _observed('후드티'),
          'target': _observed('남성'),
          'color': _observed('검정'),
          'pattern': _unknown(),
          'material': _unknown(),
          'label_size': _observed('M', rawText: 'M'),
          'recommended_size': _observed('M', rawText: 'M'),
          'condition': _observed('사용감 있음'),
          'defects': _unknown(),
          'made_in': _unknown(),
          'estimated_year': _unknown(),
          'category_label': _observed('후드티'),
          'high_risk_brand': _unknown(),
          'authenticity_concern': _unknown(),
        },
        'photo_roles': <Object?>[
          <String, Object?>{
            'photo_id': 'photo-0',
            'roles': <String>['brandLabel', 'sizeLabel'],
            'confidence': 0.95,
            'quality_issues': <String>['cropped'],
            'visible_text': 'NIKE M',
          },
        ],
      },
      'review': <String, Object?>{
        'performed': true,
        'model': 'gpt-test-review-pinned',
        'promptVersion': 'recognition-review-v1',
        'fields': <Object?>['brand'],
        'usage': <String, Object?>{'total_tokens': 40},
      },
      'usage': <String, Object?>{'input_tokens': 100},
    },
  };
}

Map<String, Object?> _observed(
  String value, {
  String photoId = 'photo-0',
  String? rawText,
}) {
  return <String, Object?>{
    'value': value,
    'confidence': 0.95,
    'status': 'observed',
    'evidence_photo_ids': <Object?>[photoId],
    'raw_text': rawText ?? value,
    'candidates': <Object?>[],
  };
}

Map<String, Object?> _unknown() {
  return <String, Object?>{
    'value': null,
    'confidence': 0.0,
    'status': 'unknown',
    'evidence_photo_ids': <Object?>[],
    'raw_text': null,
    'candidates': <Object?>[],
  };
}
