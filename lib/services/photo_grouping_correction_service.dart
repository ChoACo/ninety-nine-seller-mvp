import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:path/path.dart' as p;

import '../models/photo_asset.dart';
import '../models/photo_grouping_correction.dart';
import '../models/product_photo_group.dart';
import 'fast_local_photo_grouping_service.dart';
import 'photo_sort_service.dart';

abstract interface class PhotoGroupingCorrectionRepository {
  Future<GroupingLearningProfile> loadProfile();

  Future<GroupingCorrectionSaveResult> saveAndLearn({
    required String sessionId,
    required String folderPath,
    required List<PhotoAsset> sortedPhotos,
    required List<ProductPhotoGroup> automaticGroups,
    required List<ProductPhotoGroup> correctedGroups,
    required List<ManualGroupingEdit> edits,
  });
}

final class LocalPhotoGroupingCorrectionService
    implements PhotoGroupingCorrectionRepository {
  LocalPhotoGroupingCorrectionService({
    String? dataDirectory,
    this.sortService = const PhotoSortService(),
    this.signalService = const FastLocalPhotoGroupingService(),
  }) : dataDirectory = dataDirectory ?? _defaultDataDirectory();

  static const String logFileName = 'photo-grouping-corrections.jsonl';
  static const String profileFileName = 'photo-grouping-learning-profile.json';

  final String dataDirectory;
  final PhotoSortService sortService;
  final FastLocalPhotoGroupingService signalService;

  String get logPath => p.join(dataDirectory, logFileName);
  String get profilePath => p.join(dataDirectory, profileFileName);

  @override
  Future<GroupingLearningProfile> loadProfile() async {
    final profileFile = File(profilePath);
    try {
      if (await profileFile.exists()) {
        final decoded = jsonDecode(await profileFile.readAsString());
        final profile = GroupingLearningProfile.fromJson(decoded);
        if (!profile.hasTrainingData) return builtInPhotoGroupingProfile;
        final validated = _withValidatedLearningWeight(profile);
        if ((validated.learningWeight - profile.learningWeight).abs() >
            0.000001) {
          await profileFile.writeAsString(
            const JsonEncoder.withIndent('  ').convert(validated.toJson()),
            flush: true,
          );
        }
        return validated;
      }
    } on Object {
      // Rebuild from the append-only source log below.
    }
    final logFile = File(logPath);
    try {
      if (!await logFile.exists()) return builtInPhotoGroupingProfile;
      final profile = await _analyzeLogFile(
        logFile,
        updatedAt: DateTime.now().toUtc(),
      );
      await profileFile.writeAsString(
        const JsonEncoder.withIndent('  ').convert(profile.toJson()),
        flush: true,
      );
      return profile;
    } on Object {
      return builtInPhotoGroupingProfile;
    }
  }

  @override
  Future<GroupingCorrectionSaveResult> saveAndLearn({
    required String sessionId,
    required String folderPath,
    required List<PhotoAsset> sortedPhotos,
    required List<ProductPhotoGroup> automaticGroups,
    required List<ProductPhotoGroup> correctedGroups,
    required List<ManualGroupingEdit> edits,
  }) async {
    if (edits.isEmpty) {
      throw const FormatException('저장할 사용자 수정 이력이 없습니다.');
    }
    final canonicalPhotos = sortService.sort(sortedPhotos);
    _validatePartition(canonicalPhotos, automaticGroups, '자동 분류');
    _validatePartition(canonicalPhotos, correctedGroups, '사용자 수정 분류');

    final automaticBoundaries = _boundaryIndices(
      canonicalPhotos,
      automaticGroups,
    );
    final correctedBoundaries = _boundaryIndices(
      canonicalPhotos,
      correctedGroups,
    );
    final gapValues = signalService.adjacentGapValuesForSorted(canonicalPhotos);
    final finiteGaps = gapValues
        .where((value) => value.isFinite && value > 0)
        .toList(growable: false);
    final sessionMedianGap = _median(finiteGaps, fallback: 1);
    final boundarySignals = <Map<String, Object?>>[
      for (var index = 1; index < canonicalPhotos.length; index++)
        <String, Object?>{
          'splitBeforeIndex': index,
          'leftFileName': canonicalPhotos[index - 1].fileName,
          'rightFileName': canonicalPhotos[index].fileName,
          'gapValue': gapValues[index - 1].isFinite
              ? gapValues[index - 1]
              : null,
          'gapRatio': gapValues[index - 1].isFinite && gapValues[index - 1] > 0
              ? gapValues[index - 1] / math.max(0.001, sessionMedianGap)
              : null,
          'automaticBoundary': automaticBoundaries.contains(index),
          'correctedBoundary': correctedBoundaries.contains(index),
        },
    ];
    final now = DateTime.now().toUtc();
    final record = <String, Object?>{
      'schemaVersion': 1,
      'sessionId': sessionId,
      'datasetId': _datasetId(folderPath, canonicalPhotos),
      'savedAt': now.toIso8601String(),
      'folderPath': folderPath,
      'photoCount': canonicalPhotos.length,
      'automaticGroupCount': automaticGroups.length,
      'correctedGroupCount': correctedGroups.length,
      'automaticGroupSizes': [
        for (final group in automaticGroups) group.photos.length,
      ],
      'finalGroupSizes': [
        for (final group in correctedGroups) group.photos.length,
      ],
      'editCount': edits.length,
      'edits': [for (final edit in edits) edit.toJson()],
      'photos': [
        for (final photo in canonicalPhotos)
          <String, Object?>{
            'fileName': photo.fileName,
            'modifiedAt': photo.modifiedAt?.toUtc().toIso8601String(),
          },
      ],
      'automaticGroups': _groupsToJson(automaticGroups),
      'correctedGroups': _groupsToJson(correctedGroups),
      'boundarySignals': boundarySignals,
    };

    final directory = Directory(dataDirectory);
    await directory.create(recursive: true);
    final logFile = File(logPath);
    await logFile.writeAsString(
      '${jsonEncode(record)}\n',
      mode: FileMode.append,
      flush: true,
    );
    final profile = await _analyzeLogFile(logFile, updatedAt: now);
    await File(profilePath).writeAsString(
      const JsonEncoder.withIndent('  ').convert(profile.toJson()),
      flush: true,
    );
    return GroupingCorrectionSaveResult(
      logPath: logPath,
      profilePath: profilePath,
      photoCount: canonicalPhotos.length,
      groupCount: correctedGroups.length,
      editCount: edits.length,
      profile: profile,
    );
  }

  Future<GroupingLearningProfile> _analyzeLogFile(
    File logFile, {
    required DateTime updatedAt,
  }) async {
    final latestByDataset = <String, Map<String, Object?>>{};
    final lines = await logFile.readAsLines();
    for (final line in lines) {
      if (line.trim().isEmpty) continue;
      try {
        final record = _asStringMap(jsonDecode(line));
        final sessionId = record?['sessionId']?.toString();
        if (record == null || sessionId == null || sessionId.isEmpty) continue;
        final datasetId = record['datasetId']?.toString();
        latestByDataset[datasetId == null || datasetId.isEmpty
                ? sessionId
                : datasetId] =
            record;
      } on Object {
        // Append-only logs remain usable even if one interrupted line is bad.
      }
    }

    var samplePhotoCount = 0;
    var sampleBoundaryCount = 0;
    var falsePositives = 0;
    var falseNegatives = 0;
    final groupSizeCounts = <int, int>{};
    final sameProductRatios = <double>[];
    final newProductRatios = <double>[];
    for (final record in latestByDataset.values) {
      final photoCount = record['photoCount'];
      if (photoCount is num && photoCount.toInt() > 0) {
        samplePhotoCount += photoCount.toInt();
      }
      final rawSizes = record['finalGroupSizes'];
      if (rawSizes is List) {
        for (final rawSize in rawSizes) {
          if (rawSize is! num || rawSize.toInt() <= 0) continue;
          final size = rawSize.toInt();
          groupSizeCounts[size] = (groupSizeCounts[size] ?? 0) + 1;
        }
      }
      final rawSignals = record['boundarySignals'];
      if (rawSignals is! List) continue;
      for (final rawSignal in rawSignals) {
        final signal = _asStringMap(rawSignal);
        if (signal == null) continue;
        final automatic = signal['automaticBoundary'] == true;
        final corrected = signal['correctedBoundary'] == true;
        sampleBoundaryCount++;
        if (automatic && !corrected) falsePositives++;
        if (!automatic && corrected) falseNegatives++;
        final ratioValue = signal['gapRatio'];
        if (ratioValue is! num ||
            !ratioValue.toDouble().isFinite ||
            ratioValue.toDouble() <= 0) {
          continue;
        }
        if (corrected) {
          newProductRatios.add(ratioValue.toDouble());
        } else {
          sameProductRatios.add(ratioValue.toDouble());
        }
      }
    }

    if (samplePhotoCount == 0 || groupSizeCounts.isEmpty) {
      return builtInPhotoGroupingProfile;
    }
    final preferredGroupSize = _weightedMedian(groupSizeCounts).toDouble();
    final sameMedian = _median(sameProductRatios, fallback: 1);
    final newMedian = _median(newProductRatios, fallback: 2.5);
    final gapSeparation = newMedian > sameMedian
        ? ((newMedian - sameMedian) / math.max(1, newMedian))
              .clamp(0.0, 1.0)
              .toDouble()
        : 0.0;
    final threshold = gapSeparation > 0
        ? ((sameMedian + newMedian) / 2).clamp(0.75, 20).toDouble()
        : 1.75;
    final correctionCount = falsePositives + falseNegatives;
    final correctionBias = correctionCount == 0
        ? 0.0
        : (falsePositives - falseNegatives) / correctionCount;
    final openingCost = (0.6 + correctionBias * 0.35)
        .clamp(0.25, 1.0)
        .toDouble();
    final learningWeight = _learningWeightForDatasetCount(
      latestByDataset.length,
    );

    return GroupingLearningProfile(
      sampleSessionCount: latestByDataset.length,
      samplePhotoCount: samplePhotoCount,
      sampleBoundaryCount: sampleBoundaryCount,
      preferredGroupSize: preferredGroupSize,
      groupSizeCounts: Map<int, int>.unmodifiable(groupSizeCounts),
      sameProductGapMedianRatio: sameMedian,
      newProductGapMedianRatio: newMedian,
      learnedGapThresholdRatio: threshold,
      gapSeparation: gapSeparation,
      learningWeight: learningWeight,
      boundaryOpeningCost: openingCost,
      falsePositiveBoundaryCount: falsePositives,
      falseNegativeBoundaryCount: falseNegatives,
      updatedAt: updatedAt,
    );
  }

  static void _validatePartition(
    List<PhotoAsset> sortedPhotos,
    List<ProductPhotoGroup> groups,
    String label,
  ) {
    final flattened = [for (final group in groups) ...group.photos];
    if (flattened.length != sortedPhotos.length) {
      throw FormatException('$label 결과의 사진 수가 원본과 다릅니다.');
    }
    final expectedPaths = <String>{
      for (final photo in sortedPhotos) photo.path,
    };
    final actualPaths = <String>{for (final photo in flattened) photo.path};
    if (expectedPaths.length != sortedPhotos.length ||
        actualPaths.length != flattened.length ||
        expectedPaths.length != actualPaths.length ||
        !expectedPaths.containsAll(actualPaths)) {
      throw FormatException('$label 결과에 사진 누락 또는 중복이 있습니다.');
    }
  }

  static Set<int> _boundaryIndices(
    List<PhotoAsset> sortedPhotos,
    List<ProductPhotoGroup> groups,
  ) {
    final groupByPath = <String, int>{
      for (var groupIndex = 0; groupIndex < groups.length; groupIndex++)
        for (final photo in groups[groupIndex].photos) photo.path: groupIndex,
    };
    final boundaries = <int>{};
    for (var index = 1; index < sortedPhotos.length; index++) {
      if (groupByPath[sortedPhotos[index - 1].path] !=
          groupByPath[sortedPhotos[index].path]) {
        boundaries.add(index);
      }
    }
    return boundaries;
  }

  static List<Map<String, Object?>> _groupsToJson(
    List<ProductPhotoGroup> groups,
  ) {
    return <Map<String, Object?>>[
      for (final group in groups)
        <String, Object?>{
          'displayOrder': group.displayOrder,
          'photoCount': group.photos.length,
          'fileNames': [for (final photo in group.photos) photo.fileName],
        },
    ];
  }

  static Map<String, Object?>? _asStringMap(Object? value) {
    if (value is! Map) return null;
    return <String, Object?>{
      for (final entry in value.entries)
        if (entry.key is String) entry.key as String: entry.value,
    };
  }

  static double _median(List<double> values, {required double fallback}) {
    if (values.isEmpty) return fallback;
    final sorted = List<double>.of(values)..sort();
    final middle = sorted.length ~/ 2;
    if (sorted.length.isOdd) return sorted[middle];
    return (sorted[middle - 1] + sorted[middle]) / 2;
  }

  static int _weightedMedian(Map<int, int> counts) {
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

  static GroupingLearningProfile _withValidatedLearningWeight(
    GroupingLearningProfile profile,
  ) {
    return profile.withLearningWeight(
      _learningWeightForDatasetCount(math.max(1, profile.sampleSessionCount)),
    );
  }

  static double _learningWeightForDatasetCount(int datasetCount) {
    if (datasetCount <= 0) return 0;
    return (0.2 + datasetCount * 0.075).clamp(0.275, 0.65).toDouble();
  }

  static String _datasetId(String folderPath, List<PhotoAsset> sortedPhotos) {
    var hash = 0x811c9dc5;
    void add(String value) {
      for (final codeUnit in value.codeUnits) {
        hash ^= codeUnit;
        hash = (hash * 0x01000193) & 0xffffffff;
      }
      hash ^= 10;
      hash = (hash * 0x01000193) & 0xffffffff;
    }

    add(folderPath.toLowerCase());
    for (final photo in sortedPhotos) {
      add(photo.fileName.toLowerCase());
      add(photo.modifiedAt?.toUtc().toIso8601String() ?? '');
    }
    return hash.toRadixString(16).padLeft(8, '0');
  }

  static String _defaultDataDirectory() {
    final localAppData = Platform.environment['LOCALAPPDATA']?.trim();
    final root = localAppData == null || localAppData.isEmpty
        ? Directory.systemTemp.path
        : localAppData;
    return p.join(root, 'NinetyNineSeller', 'data');
  }
}
