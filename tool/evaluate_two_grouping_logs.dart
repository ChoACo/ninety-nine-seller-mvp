import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:ninety_nine_seller_mvp/models/photo_asset.dart';
import 'package:ninety_nine_seller_mvp/models/photo_grouping_correction.dart';
import 'package:ninety_nine_seller_mvp/services/fast_local_photo_grouping_service.dart';

void main() {
  final localAppData = Platform.environment['LOCALAPPDATA'];
  if (localAppData == null || localAppData.isEmpty) {
    stderr.writeln('LOCALAPPDATA is unavailable.');
    exitCode = 1;
    return;
  }
  final separator = Platform.pathSeparator;
  final dataDirectory =
      '$localAppData${separator}NinetyNineSeller${separator}data';
  final logFile = File(
    '$dataDirectory${separator}photo-grouping-corrections.jsonl',
  );
  final profileFile = File(
    '$dataDirectory${separator}photo-grouping-learning-profile.json',
  );
  if (!logFile.existsSync() || !profileFile.existsSync()) {
    stderr.writeln('Grouping log or profile is missing.');
    exitCode = 1;
    return;
  }

  final records = <Map<String, dynamic>>[
    for (final line in logFile.readAsLinesSync())
      if (line.trim().isNotEmpty)
        Map<String, dynamic>.from(jsonDecode(line) as Map),
  ];
  final sourceProfile = GroupingLearningProfile.fromJson(
    jsonDecode(profileFile.readAsStringSync()),
  );
  const service = FastLocalPhotoGroupingService();
  _report('기존 기본값', records, service, const GroupingLearningProfile());
  _report(
    '기존 기본값 1번',
    <Map<String, dynamic>>[records[0]],
    service,
    const GroupingLearningProfile(),
  );
  _report(
    '기존 기본값 2번',
    <Map<String, dynamic>>[records[1]],
    service,
    const GroupingLearningProfile(),
  );
  for (final weight in <double>[0.35, 0.50, 0.60, 0.75]) {
    _report(
      '두 로그 학습 가중치 ${weight.toStringAsFixed(2)}',
      records,
      service,
      _withWeight(sourceProfile, weight),
    );
  }
  for (final weight in <double>[0.35, 0.50, 0.60]) {
    _report(
      '교차검증 1번→2번 ${weight.toStringAsFixed(2)}',
      <Map<String, dynamic>>[records[1]],
      service,
      _profileFrom(<Map<String, dynamic>>[records[0]], weight),
    );
    _report(
      '교차검증 2번→1번 ${weight.toStringAsFixed(2)}',
      <Map<String, dynamic>>[records[0]],
      service,
      _profileFrom(<Map<String, dynamic>>[records[1]], weight),
    );
  }
}

void _report(
  String label,
  List<Map<String, dynamic>> records,
  FastLocalPhotoGroupingService service,
  GroupingLearningProfile profile,
) {
  var truePositive = 0;
  var falsePositive = 0;
  var falseNegative = 0;
  var predictedGroups = 0;
  var correctedGroups = 0;
  for (var recordIndex = 0; recordIndex < records.length; recordIndex++) {
    final record = records[recordIndex];
    final rawPhotos = record['photos'] as List<dynamic>;
    final photos = <PhotoAsset>[
      for (var index = 0; index < rawPhotos.length; index++)
        PhotoAsset(
          path: 'dataset-$recordIndex/photo-$index',
          fileName: (rawPhotos[index] as Map)['fileName'].toString(),
          modifiedAt: DateTime.tryParse(
            (rawPhotos[index] as Map)['modifiedAt']?.toString() ?? '',
          ),
        ),
    ];
    final result = service.group(photos, learningProfile: profile);
    final predicted = <int>{};
    var offset = 0;
    for (var index = 0; index < result.groups.length - 1; index++) {
      offset += result.groups[index].photos.length;
      predicted.add(offset);
    }
    final truth = <int>{
      for (final rawSignal in record['boundarySignals'] as List<dynamic>)
        if ((rawSignal as Map)['correctedBoundary'] == true)
          (rawSignal['splitBeforeIndex'] as num).toInt(),
    };
    truePositive += predicted.intersection(truth).length;
    falsePositive += predicted.difference(truth).length;
    falseNegative += truth.difference(predicted).length;
    predictedGroups += result.groups.length;
    correctedGroups += (record['correctedGroupCount'] as num).toInt();
  }
  final precision = truePositive + falsePositive == 0
      ? 0.0
      : truePositive / (truePositive + falsePositive);
  final recall = truePositive + falseNegative == 0
      ? 0.0
      : truePositive / (truePositive + falseNegative);
  final f1 = precision + recall == 0
      ? 0.0
      : 2 * precision * recall / (precision + recall);
  stdout.writeln(
    '$label: groups=$predictedGroups/$correctedGroups '
    'TP=$truePositive FP=$falsePositive FN=$falseNegative '
    'precision=${precision.toStringAsFixed(3)} '
    'recall=${recall.toStringAsFixed(3)} F1=${f1.toStringAsFixed(3)}',
  );
}

GroupingLearningProfile _withWeight(
  GroupingLearningProfile source,
  double weight,
) {
  return GroupingLearningProfile(
    sampleSessionCount: source.sampleSessionCount,
    samplePhotoCount: source.samplePhotoCount,
    sampleBoundaryCount: source.sampleBoundaryCount,
    preferredGroupSize: source.preferredGroupSize,
    groupSizeCounts: source.groupSizeCounts,
    sameProductGapMedianRatio: source.sameProductGapMedianRatio,
    newProductGapMedianRatio: source.newProductGapMedianRatio,
    learnedGapThresholdRatio: source.learnedGapThresholdRatio,
    gapSeparation: source.gapSeparation,
    learningWeight: weight,
    boundaryOpeningCost: source.boundaryOpeningCost,
    falsePositiveBoundaryCount: source.falsePositiveBoundaryCount,
    falseNegativeBoundaryCount: source.falseNegativeBoundaryCount,
  );
}

GroupingLearningProfile _profileFrom(
  List<Map<String, dynamic>> records,
  double weight,
) {
  final counts = <int, int>{};
  final sameRatios = <double>[];
  final newRatios = <double>[];
  var photos = 0;
  var boundaries = 0;
  var falsePositive = 0;
  var falseNegative = 0;
  for (final record in records) {
    photos += (record['photoCount'] as num).toInt();
    for (final value in record['finalGroupSizes'] as List<dynamic>) {
      final size = (value as num).toInt();
      counts[size] = (counts[size] ?? 0) + 1;
    }
    for (final rawSignal in record['boundarySignals'] as List<dynamic>) {
      final signal = rawSignal as Map;
      final automatic = signal['automaticBoundary'] == true;
      final corrected = signal['correctedBoundary'] == true;
      boundaries++;
      if (automatic && !corrected) falsePositive++;
      if (!automatic && corrected) falseNegative++;
      final rawRatio = signal['gapRatio'];
      if (rawRatio is! num) continue;
      (corrected ? newRatios : sameRatios).add(rawRatio.toDouble());
    }
  }
  final preferred = _weightedMedian(counts).toDouble();
  final sameMedian = _median(sameRatios, 1);
  final newMedian = _median(newRatios, 2.5);
  final separation = newMedian > sameMedian
      ? ((newMedian - sameMedian) / math.max(1, newMedian))
            .clamp(0.0, 1.0)
            .toDouble()
      : 0.0;
  final corrections = falsePositive + falseNegative;
  final bias = corrections == 0
      ? 0.0
      : (falsePositive - falseNegative) / corrections;
  return GroupingLearningProfile(
    sampleSessionCount: records.length,
    samplePhotoCount: photos,
    sampleBoundaryCount: boundaries,
    preferredGroupSize: preferred,
    groupSizeCounts: counts,
    sameProductGapMedianRatio: sameMedian,
    newProductGapMedianRatio: newMedian,
    learnedGapThresholdRatio: (sameMedian + newMedian) / 2,
    gapSeparation: separation,
    learningWeight: weight,
    boundaryOpeningCost: (0.6 + bias * 0.35).clamp(0.25, 1).toDouble(),
    falsePositiveBoundaryCount: falsePositive,
    falseNegativeBoundaryCount: falseNegative,
  );
}

double _median(List<double> values, double fallback) {
  if (values.isEmpty) return fallback;
  final sorted = List<double>.of(values)..sort();
  final middle = sorted.length ~/ 2;
  return sorted.length.isOdd
      ? sorted[middle]
      : (sorted[middle - 1] + sorted[middle]) / 2;
}

int _weightedMedian(Map<int, int> counts) {
  final entries = counts.entries.toList()
    ..sort((left, right) => left.key.compareTo(right.key));
  final total = entries.fold<int>(0, (sum, entry) => sum + entry.value);
  var cumulative = 0;
  for (final entry in entries) {
    cumulative += entry.value;
    if (cumulative * 2 >= total) return entry.key;
  }
  return entries.last.key;
}
