import '../models/recognition/recognition_contracts.dart';
import 'gateway_recognition_result.dart';

const recognitionEvaluationFields = <String>[
  'brand',
  'model_number',
  'item_type',
  'category_label',
  'category_id',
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
    this.autoResolved,
    this.priceRecommended,
    this.marketEvidenceSufficient,
    this.totalTokens,
    this.latencyMs,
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
  final bool? autoResolved;
  final bool? priceRecommended;
  final bool? marketEvidenceSufficient;
  final int? totalTokens;
  final int? latencyMs;
}

final class RecognitionEvaluationReport {
  const RecognitionEvaluationReport({
    required this.caseCount,
    required this.fieldCount,
    required this.correctCount,
    required this.fieldScores,
    required this.failures,
    required this.macroF1,
    required this.brandPrecision,
    required this.unsupportedNonNullRate,
    required this.autoCompletionRate,
    required this.pricingSuccessRate,
    required this.averageTokens,
    required this.averageLatencyMs,
    required this.confusionPairs,
  });

  final int caseCount;
  final int fieldCount;
  final int correctCount;
  final Map<String, RecognitionFieldScore> fieldScores;
  final List<RecognitionEvaluationFailure> failures;
  final double macroF1;
  final double brandPrecision;
  final double unsupportedNonNullRate;
  final double autoCompletionRate;
  final double pricingSuccessRate;
  final double averageTokens;
  final double averageLatencyMs;
  final Map<String, int> confusionPairs;

  double get accuracy => fieldCount == 0 ? 0 : correctCount / fieldCount;

  Map<String, Object?> toJson() => <String, Object?>{
    'schema_version': 2,
    'case_count': caseCount,
    'field_count': fieldCount,
    'correct_count': correctCount,
    'accuracy': accuracy,
    'macro_f1': macroF1,
    'brand_precision': brandPrecision,
    'unsupported_non_null_rate': unsupportedNonNullRate,
    'auto_completion_rate': autoCompletionRate,
    'pricing_success_rate': pricingSuccessRate,
    'average_tokens': averageTokens,
    'average_latency_ms': averageLatencyMs,
    'confusion_pairs': confusionPairs,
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
  var brandPredicted = 0;
  var brandCorrect = 0;
  var expectedNull = 0;
  var unsupportedNonNull = 0;
  var autoTotal = 0;
  var autoCompleted = 0;
  var pricingTotal = 0;
  var pricingSucceeded = 0;
  var tokenTotal = 0;
  var tokenCases = 0;
  var latencyTotal = 0;
  var latencyCases = 0;
  final confusion = <String, int>{};
  final labelsByField = <String, Map<String, _LabelScore>>{};

  for (final evaluationCase in cases) {
    caseCount++;
    if (evaluationCase.autoResolved != null) {
      autoTotal++;
      if (evaluationCase.autoResolved!) autoCompleted++;
    }
    if (evaluationCase.priceRecommended != null ||
        evaluationCase.marketEvidenceSufficient != null) {
      pricingTotal++;
      if (evaluationCase.priceRecommended == true &&
          evaluationCase.marketEvidenceSufficient == true) {
        pricingSucceeded++;
      }
    }
    if (evaluationCase.totalTokens != null) {
      tokenTotal += evaluationCase.totalTokens!;
      tokenCases++;
    }
    if (evaluationCase.latencyMs != null) {
      latencyTotal += evaluationCase.latencyMs!;
      latencyCases++;
    }
    for (final entry in evaluationCase.expected.entries) {
      fieldCount++;
      final predicted = _field(evaluationCase.result, entry.key);
      final correct = _matches(expected: entry.value, actual: predicted);
      final score = scores.putIfAbsent(entry.key, _MutableScore.new);
      final expectedLabel = _normalize(entry.value).isEmpty
          ? '<null>'
          : _normalize(entry.value);
      final actualLabel = _normalize(predicted.value).isEmpty
          ? '<null>'
          : _normalize(predicted.value);
      final labelScores = labelsByField.putIfAbsent(entry.key, () => {});
      labelScores.putIfAbsent(expectedLabel, _LabelScore.new).actual++;
      labelScores.putIfAbsent(actualLabel, _LabelScore.new).predicted++;
      if (expectedLabel == actualLabel &&
          predicted.status == ObservationStatus.observed) {
        labelScores[expectedLabel]!.correct++;
      }
      if (entry.value == null) {
        expectedNull++;
        if (predicted.value != null) unsupportedNonNull++;
      }
      if (entry.key == 'brand' && predicted.value != null) {
        brandPredicted++;
        if (correct) brandCorrect++;
      }
      score.total++;
      if (correct) {
        correctCount++;
        score.correct++;
      } else {
        final pair = '${entry.key}:$expectedLabel->$actualLabel';
        confusion[pair] = (confusion[pair] ?? 0) + 1;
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

  final labelF1 = <double>[];
  for (final field in labelsByField.values) {
    for (final score in field.values) {
      final precision = score.predicted == 0
          ? 0.0
          : score.correct / score.predicted;
      final recall = score.actual == 0 ? 0.0 : score.correct / score.actual;
      labelF1.add(
        precision + recall == 0
            ? 0
            : 2 * precision * recall / (precision + recall),
      );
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
    macroF1: labelF1.isEmpty
        ? 0
        : labelF1.reduce((left, right) => left + right) / labelF1.length,
    brandPrecision: brandPredicted == 0 ? 0 : brandCorrect / brandPredicted,
    unsupportedNonNullRate: expectedNull == 0
        ? 0
        : unsupportedNonNull / expectedNull,
    autoCompletionRate: autoTotal == 0 ? 0 : autoCompleted / autoTotal,
    pricingSuccessRate: pricingTotal == 0 ? 0 : pricingSucceeded / pricingTotal,
    averageTokens: tokenCases == 0 ? 0 : tokenTotal / tokenCases,
    averageLatencyMs: latencyCases == 0 ? 0 : latencyTotal / latencyCases,
    confusionPairs: Map<String, int>.unmodifiable(confusion),
  );
}

FieldObservation<String> _field(GatewayRecognitionResult result, String name) {
  final fields = result.evidence;
  return switch (name) {
    'brand' => fields.brand,
    'model_number' => fields.modelNumber,
    'item_type' => fields.itemType,
    'category_label' => fields.categoryLabel,
    'category_id' => fields.categoryId,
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

final class _LabelScore {
  var actual = 0;
  var predicted = 0;
  var correct = 0;
}
