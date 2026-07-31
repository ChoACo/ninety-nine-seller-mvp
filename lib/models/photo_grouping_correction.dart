enum ManualGroupingAction {
  splitBefore,
  mergeWithPrevious,
  mergeWithNext,
  moveToPrevious,
  moveToNext,
  reorderWithinGroup,
  moveByDrag,
  removeFromList,
}

extension ManualGroupingActionLabel on ManualGroupingAction {
  String get storageName => name;

  String get displayName => switch (this) {
    ManualGroupingAction.splitBefore => '그룹 나누기',
    ManualGroupingAction.mergeWithPrevious => '이전 그룹과 합치기',
    ManualGroupingAction.mergeWithNext => '다음 그룹과 합치기',
    ManualGroupingAction.moveToPrevious => '사진을 이전 그룹으로 이동',
    ManualGroupingAction.moveToNext => '사진을 다음 그룹으로 이동',
    ManualGroupingAction.reorderWithinGroup => '그룹 안에서 사진 순서 변경',
    ManualGroupingAction.moveByDrag => '사진을 다른 그룹으로 드래그 이동',
    ManualGroupingAction.removeFromList => '현재 목록에서 사진 제외',
  };
}

final class ManualGroupingEdit {
  ManualGroupingEdit({
    required this.occurredAt,
    required this.action,
    required this.groupIndex,
    required this.beforeGroupSizes,
    required this.afterGroupSizes,
    this.photoIndex,
    this.photoFileName,
  });

  final DateTime occurredAt;
  final ManualGroupingAction action;
  final int groupIndex;
  final int? photoIndex;
  final String? photoFileName;
  final List<int> beforeGroupSizes;
  final List<int> afterGroupSizes;

  Map<String, Object?> toJson() => <String, Object?>{
    'occurredAt': occurredAt.toUtc().toIso8601String(),
    'action': action.storageName,
    'actionLabel': action.displayName,
    'groupIndex': groupIndex,
    'photoIndex': photoIndex,
    'photoFileName': photoFileName,
    'beforeGroupSizes': beforeGroupSizes,
    'afterGroupSizes': afterGroupSizes,
  };
}

final class GroupingLearningProfile {
  const GroupingLearningProfile({
    this.schemaVersion = 1,
    this.sampleSessionCount = 0,
    this.samplePhotoCount = 0,
    this.sampleBoundaryCount = 0,
    this.preferredGroupSize = 5,
    this.groupSizeCounts = const <int, int>{},
    this.sameProductGapMedianRatio = 1,
    this.newProductGapMedianRatio = 2.5,
    this.learnedGapThresholdRatio = 1.75,
    this.gapSeparation = 0,
    this.learningWeight = 0,
    this.boundaryOpeningCost = 0.6,
    this.falsePositiveBoundaryCount = 0,
    this.falseNegativeBoundaryCount = 0,
    this.updatedAt,
  });

  final int schemaVersion;
  final int sampleSessionCount;
  final int samplePhotoCount;
  final int sampleBoundaryCount;
  final double preferredGroupSize;
  final Map<int, int> groupSizeCounts;
  final double sameProductGapMedianRatio;
  final double newProductGapMedianRatio;
  final double learnedGapThresholdRatio;
  final double gapSeparation;
  final double learningWeight;
  final double boundaryOpeningCost;
  final int falsePositiveBoundaryCount;
  final int falseNegativeBoundaryCount;
  final DateTime? updatedAt;

  bool get hasTrainingData =>
      samplePhotoCount > 0 && groupSizeCounts.isNotEmpty && learningWeight > 0;

  bool get hasGapTraining =>
      hasTrainingData && sampleBoundaryCount > 0 && gapSeparation > 0;

  int frequencyForGroupSize(int size) => groupSizeCounts[size] ?? 0;

  GroupingLearningProfile withLearningWeight(double value) {
    return GroupingLearningProfile(
      schemaVersion: schemaVersion,
      sampleSessionCount: sampleSessionCount,
      samplePhotoCount: samplePhotoCount,
      sampleBoundaryCount: sampleBoundaryCount,
      preferredGroupSize: preferredGroupSize,
      groupSizeCounts: groupSizeCounts,
      sameProductGapMedianRatio: sameProductGapMedianRatio,
      newProductGapMedianRatio: newProductGapMedianRatio,
      learnedGapThresholdRatio: learnedGapThresholdRatio,
      gapSeparation: gapSeparation,
      learningWeight: value,
      boundaryOpeningCost: boundaryOpeningCost,
      falsePositiveBoundaryCount: falsePositiveBoundaryCount,
      falseNegativeBoundaryCount: falseNegativeBoundaryCount,
      updatedAt: updatedAt,
    );
  }

  Map<String, Object?> toJson() => <String, Object?>{
    'schemaVersion': schemaVersion,
    'sampleSessionCount': sampleSessionCount,
    'samplePhotoCount': samplePhotoCount,
    'sampleBoundaryCount': sampleBoundaryCount,
    'preferredGroupSize': preferredGroupSize,
    'groupSizeCounts': <String, int>{
      for (final entry in groupSizeCounts.entries)
        entry.key.toString(): entry.value,
    },
    'sameProductGapMedianRatio': sameProductGapMedianRatio,
    'newProductGapMedianRatio': newProductGapMedianRatio,
    'learnedGapThresholdRatio': learnedGapThresholdRatio,
    'gapSeparation': gapSeparation,
    'learningWeight': learningWeight,
    'boundaryOpeningCost': boundaryOpeningCost,
    'falsePositiveBoundaryCount': falsePositiveBoundaryCount,
    'falseNegativeBoundaryCount': falseNegativeBoundaryCount,
    'updatedAt': updatedAt?.toUtc().toIso8601String(),
  };

  static GroupingLearningProfile fromJson(Object? value) {
    if (value is! Map<String, Object?>) {
      return const GroupingLearningProfile();
    }
    final rawCounts = value['groupSizeCounts'];
    final counts = <int, int>{};
    if (rawCounts is Map<String, Object?>) {
      for (final entry in rawCounts.entries) {
        final size = int.tryParse(entry.key);
        final count = entry.value;
        if (size != null && size > 0 && count is num && count.toInt() > 0) {
          counts[size] = count.toInt();
        }
      }
    }
    return GroupingLearningProfile(
      schemaVersion: _int(value['schemaVersion'], fallback: 1),
      sampleSessionCount: _int(value['sampleSessionCount']),
      samplePhotoCount: _int(value['samplePhotoCount']),
      sampleBoundaryCount: _int(value['sampleBoundaryCount']),
      preferredGroupSize: _double(value['preferredGroupSize'], fallback: 5),
      groupSizeCounts: Map<int, int>.unmodifiable(counts),
      sameProductGapMedianRatio: _double(
        value['sameProductGapMedianRatio'],
        fallback: 1,
      ),
      newProductGapMedianRatio: _double(
        value['newProductGapMedianRatio'],
        fallback: 2.5,
      ),
      learnedGapThresholdRatio: _double(
        value['learnedGapThresholdRatio'],
        fallback: 1.75,
      ),
      gapSeparation: _double(value['gapSeparation']),
      learningWeight: _double(value['learningWeight']),
      boundaryOpeningCost: _double(value['boundaryOpeningCost'], fallback: 0.6),
      falsePositiveBoundaryCount: _int(value['falsePositiveBoundaryCount']),
      falseNegativeBoundaryCount: _int(value['falseNegativeBoundaryCount']),
      updatedAt: DateTime.tryParse(value['updatedAt']?.toString() ?? ''),
    );
  }

  static int _int(Object? value, {int fallback = 0}) =>
      value is num ? value.toInt() : fallback;

  static double _double(Object? value, {double fallback = 0}) =>
      value is num && value.toDouble().isFinite ? value.toDouble() : fallback;
}

/// Aggregate-only baseline learned from two user-confirmed local datasets.
///
/// No folder paths, file names, or image data are embedded in the app.
/// The conservative weight comes from leave-one-dataset-out evaluation.
const GroupingLearningProfile builtInPhotoGroupingProfile =
    GroupingLearningProfile(
      sampleSessionCount: 2,
      samplePhotoCount: 494,
      sampleBoundaryCount: 492,
      preferredGroupSize: 6,
      groupSizeCounts: <int, int>{
        2: 1,
        4: 3,
        5: 17,
        6: 25,
        7: 19,
        8: 3,
        9: 4,
        10: 3,
        11: 2,
      },
      sameProductGapMedianRatio: 0.866666666666667,
      newProductGapMedianRatio: 4.22222222222222,
      learnedGapThresholdRatio: 2.54444444444444,
      gapSeparation: 0.794736842105263,
      learningWeight: 0.35,
      boundaryOpeningCost: 0.763333333333333,
      falsePositiveBoundaryCount: 22,
      falseNegativeBoundaryCount: 8,
    );

final class GroupingCorrectionSaveResult {
  const GroupingCorrectionSaveResult({
    required this.logPath,
    required this.profilePath,
    required this.photoCount,
    required this.groupCount,
    required this.editCount,
    required this.profile,
  });

  final String logPath;
  final String profilePath;
  final int photoCount;
  final int groupCount;
  final int editCount;
  final GroupingLearningProfile profile;
}
