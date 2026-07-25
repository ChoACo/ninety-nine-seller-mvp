import 'dart:convert';
import 'dart:io';

import 'package:ninety_nine_seller_mvp/services/gateway_recognition_result.dart';
import 'package:ninety_nine_seller_mvp/services/recognition_evaluation.dart';

void main(List<String> arguments) {
  if (arguments.length == 1 &&
      (arguments.single == '--help' || arguments.single == '-h')) {
    stdout.writeln(
      'Usage: dart run tool/evaluate_recognition.dart --input cases.json --output report.json',
    );
    return;
  }
  final options = _parse(arguments);
  final inputPath = options['input'];
  final outputPath = options['output'];
  if (inputPath == null || outputPath == null) {
    stderr.writeln(
      'Usage: dart run tool/evaluate_recognition.dart --input cases.json --output report.json',
    );
    exitCode = 64;
    return;
  }
  final decoded = jsonDecode(File(inputPath).readAsStringSync());
  if (decoded is! Map) throw const FormatException('평가 입력은 JSON 객체여야 합니다.');
  final root = Map<String, Object?>.from(decoded);
  if (root['schema_version'] != 1 || root['cases'] is! List) {
    throw const FormatException('지원하지 않는 평가 입력 형식입니다.');
  }
  final cases = (root['cases'] as List).map(_caseFromJson).toList();
  final report = evaluateRecognitionCases(cases);
  File(outputPath).writeAsStringSync(
    const JsonEncoder.withIndent('  ').convert(report.toJson()),
    encoding: utf8,
  );
  stdout.writeln(
    '평가 완료: ${report.correctCount}/${report.fieldCount} '
    '(${(report.accuracy * 100).toStringAsFixed(1)}%) · 실패 ${report.failures.length}건',
  );
}

RecognitionEvaluationCase _caseFromJson(Object? value) {
  if (value is! Map) throw const FormatException('각 평가 사례는 JSON 객체여야 합니다.');
  final map = Map<String, Object?>.from(value);
  final id = map['id'];
  final expectedValue = map['expected'];
  final resultValue = map['result'];
  if (id is! String || expectedValue is! Map || resultValue is! Map) {
    throw const FormatException('평가 사례에 id, expected, result가 필요합니다.');
  }
  final expected = <String, String?>{};
  for (final entry in expectedValue.entries) {
    if (entry.key is! String ||
        (entry.value != null && entry.value is! String)) {
      throw const FormatException('expected는 문자열 또는 null만 허용합니다.');
    }
    expected[entry.key as String] = entry.value as String?;
  }
  return RecognitionEvaluationCase(
    id: id,
    expected: expected,
    result: GatewayRecognitionResult.fromGatewayResponse(
      Map<String, Object?>.from(resultValue),
    ),
    autoResolved: map['auto_resolved'] as bool?,
    priceRecommended: map['price_recommended'] as bool?,
    marketEvidenceSufficient: map['market_evidence_sufficient'] as bool?,
    totalTokens: (map['total_tokens'] as num?)?.toInt(),
    latencyMs: (map['latency_ms'] as num?)?.toInt(),
  );
}

Map<String, String> _parse(List<String> arguments) {
  final result = <String, String>{};
  for (var index = 0; index < arguments.length; index += 2) {
    if (index + 1 >= arguments.length || !arguments[index].startsWith('--')) {
      throw const FormatException('인수는 --input <파일> --output <파일> 형식이어야 합니다.');
    }
    result[arguments[index].substring(2)] = arguments[index + 1];
  }
  return result;
}
