import '../models/recognition/recognition_contracts.dart';
import 'gateway_recognition_result.dart';

const recognitionEvaluationFields = <String>[
  'brand',
  'model_number',
  'item_type',
  'category_label',
  'label_size',
  'recommended_size',
];

/// A locally stored human-labelled recognition case for shadow and acceptance
/// testing. It deliberately accepts only explicit expectations; omitted fields
/// are excluded rather than counted as correct guesses.
final class RecognitionEvaluationCase {
  RecognitionEvaluationCase({
    required this.id,
    required Map<String, String?> expected,
    required this.result,
  }) : expected = Map<String, String?>.unmodifiable(expected) {
    if (id.trim().isEmpty) throw ArgumentError.value(id, 'id');
    for (final field in expected.keys) {
      if (!recognitionEvaluationFields.contains(field)) {
        throw ArgumentError.value(field, 'expected', '지원하지 않는 평가 필드');
      }
    }
  }

  final String id;
  final Map<String, String?> expected;
  final GatewayRecognitionResult result;
}

final class RecognitionEvaluationReport {
  const RecognitionEvaluationReport({
    required this.caseCount,
    required this.fieldCount,
    required this.correctCount,
    required this.fieldScores,
    required this.failures,
  });

  final int caseCount;
  final int fieldCount;
  final int correctCount;
  final Map<String, RecognitionFieldScore> fieldScores;
  final List<RecognitionEvaluationFailure> failures;

  double get accuracy => fieldCount == 0 ? 0 : correctCount / fieldCount;

  Map<String, Object?> toJson() => <String, Object?>{
    'schema_version': 1,
    'case_count': caseCount,
    'field_count': fieldCount,
    'correct_count': correctCount,
    'accuracy': accuracy,
    'field_scores': <String, Object?>{
      for (final entry in fieldScores.entries) entry.key: entry.value.toJson(),
    },
    'failures': failures.map((failure) => failure.toJson()).toList(),
  };
}

final class RecognitionFieldScore {
  const RecognitionFieldScore({required this.total, required this.correct});

  final int total;
  final int correct;

  double get accuracy => total == 0 ? 0 : correct / total;

  Map<String, Object?> toJson() => <String, Object?>{
    'total': total,
    'correct': correct,
    'accuracy': accuracy,
  };
}

final class RecognitionEvaluationFailure {
  const RecognitionEvaluationFailure({
    required this.caseId,
    required this.field,
    required this.expected,
    required this.actual,
    required this.status,
  });

  final String caseId;
  final String field;
  final String? expected;
  final String? actual;
  final ObservationStatus status;

  Map<String, Object?> toJson() => <String, Object?>{
    'case_id': caseId,
    'field': field,
    'expected': expected,
    'actual': actual,
    'status': status.name,
  };
}

RecognitionEvaluationReport evaluateRecognitionCases(
  Iterable<RecognitionEvaluationCase> cases,
) {
  final scores = <String, _MutableScore>{};
  final failures = <RecognitionEvaluationFailure>[];
  var caseCount = 0;
  var fieldCount = 0;
  var correctCount = 0;

  for (final evaluationCase in cases) {
    caseCount++;
    for (final entry in evaluationCase.expected.entries) {
      fieldCount++;
      final predicted = _field(evaluationCase.result, entry.key);
      final correct = _matches(expected: entry.value, actual: predicted);
      final score = scores.putIfAbsent(entry.key, _MutableScore.new);
      score.total++;
      if (correct) {
        correctCount++;
        score.correct++;
      } else {
        failures.add(
          RecognitionEvaluationFailure(
            caseId: evaluationCase.id,
            field: entry.key,
            expected: entry.value,
            actual: predicted.value,
            status: predicted.status,
          ),
        );
      }
    }
  }

  return RecognitionEvaluationReport(
    caseCount: caseCount,
    fieldCount: fieldCount,
    correctCount: correctCount,
    fieldScores: Map<String, RecognitionFieldScore>.unmodifiable(
      <String, RecognitionFieldScore>{
        for (final entry in scores.entries)
          entry.key: RecognitionFieldScore(
            total: entry.value.total,
            correct: entry.value.correct,
          ),
      },
    ),
    failures: List<RecognitionEvaluationFailure>.unmodifiable(failures),
  );
}

FieldObservation<String> _field(GatewayRecognitionResult result, String name) {
  final fields = result.evidence;
  return switch (name) {
    'brand' => fields.brand,
    'model_number' => fields.modelNumber,
    'item_type' => fields.itemType,
    'category_label' => fields.categoryLabel,
    'label_size' => fields.labelSize,
    'recommended_size' => fields.recommendedSize,
    _ => throw ArgumentError.value(name, 'name'),
  };
}

bool _matches({
  required String? expected,
  required FieldObservation<String> actual,
}) {
  if (expected == null) {
    return actual.value == null &&
        const <ObservationStatus>{
          ObservationStatus.unknown,
          ObservationStatus.conflict,
        }.contains(actual.status);
  }
  return actual.status == ObservationStatus.observed &&
      _normalize(actual.value) == _normalize(expected);
}

String _normalize(String? value) =>
    (value ?? '').trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');

final class _MutableScore {
  var total = 0;
  var correct = 0;
}
