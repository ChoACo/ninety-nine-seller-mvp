import 'package:flutter_test/flutter_test.dart';
import 'package:ninety_nine_seller_mvp/services/gateway_recognition_result.dart';
import 'package:ninety_nine_seller_mvp/services/recognition_evaluation.dart';

void main() {
  test('사람이 표기한 필드만 정확도에 포함하고 unknown 정답도 검증한다', () {
    final report = evaluateRecognitionCases(<RecognitionEvaluationCase>[
      RecognitionEvaluationCase(
        id: 'shirt-1',
        expected: const <String, String?>{
          'brand': null,
          'item_type': '셔츠',
          'label_size': 'M',
        },
        result: _result(itemType: '셔츠', labelSize: 'M'),
      ),
      RecognitionEvaluationCase(
        id: 'shirt-2',
        expected: const <String, String?>{'item_type': '재킷'},
        result: _result(itemType: '셔츠'),
      ),
    ]);

    expect(report.caseCount, 2);
    expect(report.fieldCount, 4);
    expect(report.correctCount, 3);
    expect(report.accuracy, 0.75);
    expect(report.fieldScores['item_type']!.accuracy, 0.5);
    expect(report.failures.single.caseId, 'shirt-2');
    expect(report.failures.single.actual, '셔츠');
  });
}

GatewayRecognitionResult _result({
  required String itemType,
  String? labelSize,
}) => GatewayRecognitionResult.fromGatewayResponse(<String, Object?>{
  'result': <String, Object?>{
    'kind': 'recognition',
    'model': 'test-model',
    'promptVersion': 'test-v1',
    'serverConfigVersion': 'test',
    'evidence': <String, Object?>{
      'schema_version': 1,
      'fields': <String, Object?>{
        for (final field in _textFields) field: _unknown(),
        'item_type': _observed(itemType),
        if (labelSize != null) 'label_size': _observed(labelSize),
        'high_risk_brand': _unknown(),
        'authenticity_concern': _unknown(),
      },
      'photo_roles': const <Object?>[
        <String, Object?>{
          'photo_id': 'photo-0',
          'role': 'front',
          'confidence': 1,
        },
      ],
    },
  },
});

const _textFields = <String>[
  'brand',
  'model_number',
  'item_type',
  'target',
  'color',
  'pattern',
  'material',
  'label_size',
  'recommended_size',
  'condition',
  'defects',
  'made_in',
  'estimated_year',
  'category_label',
];

Map<String, Object?> _unknown() => const <String, Object?>{
  'value': null,
  'confidence': 0,
  'status': 'unknown',
  'evidence_photo_ids': <String>[],
  'raw_text': null,
  'candidates': <Object?>[],
};

Map<String, Object?> _observed(String value) => <String, Object?>{
  'value': value,
  'confidence': 1,
  'status': 'observed',
  'evidence_photo_ids': const <String>['photo-0'],
  'raw_text': value,
  'candidates': const <Object?>[],
};
