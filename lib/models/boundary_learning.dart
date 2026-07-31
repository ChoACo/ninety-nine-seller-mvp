import 'hybrid_boundary.dart';
import 'photo_asset.dart';
import 'photo_grouping_correction.dart';
import 'product_photo_group.dart';

enum BoundaryLearningSource { human, ai }

extension BoundaryLearningSourceStorage on BoundaryLearningSource {
  String get storageName => name;
  double get weight => switch (this) {
    BoundaryLearningSource.human => 1,
    BoundaryLearningSource.ai => 0.2,
  };

  static BoundaryLearningSource parse(String value) =>
      value == BoundaryLearningSource.human.name
      ? BoundaryLearningSource.human
      : BoundaryLearningSource.ai;
}

final class BoundaryLearningRecord {
  const BoundaryLearningRecord({
    required this.boundaryId,
    required this.sessionId,
    required this.source,
    required this.beforeDecision,
    required this.afterDecision,
    required this.answer,
    required this.gapValue,
    required this.gapRatio,
    required this.leftGroupSize,
    required this.rightGroupSize,
    required this.weight,
    required this.userOverrodeAi,
    required this.createdAt,
    required this.algorithmVersion,
    required this.profileVersion,
    this.featureSimilarity,
    this.aiModel,
    this.promptVersion,
    this.aiConfidence,
  });

  final String boundaryId;
  final String sessionId;
  final BoundaryLearningSource source;
  final ProductBoundaryDecision beforeDecision;
  final ProductBoundaryDecision afterDecision;
  final ProductBoundaryDecision answer;
  final double? gapValue;
  final double? gapRatio;
  final int leftGroupSize;
  final int rightGroupSize;
  final double? featureSimilarity;
  final String? aiModel;
  final String? promptVersion;
  final double? aiConfidence;
  final double weight;
  final bool userOverrodeAi;
  final DateTime createdAt;
  final String algorithmVersion;
  final String profileVersion;

  factory BoundaryLearningRecord.fromJson(Map<dynamic, dynamic> json) {
    DateTime readDate(String key) =>
        DateTime.tryParse(json[key]?.toString() ?? '')?.toUtc() ??
        DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);
    double? readDouble(String key) => (json[key] as num?)?.toDouble();

    return BoundaryLearningRecord(
      boundaryId: json['boundaryId']?.toString() ?? '',
      sessionId: json['sessionId']?.toString() ?? '',
      source: BoundaryLearningSourceStorage.parse(
        json['source']?.toString() ?? '',
      ),
      beforeDecision: ProductBoundaryDecisionStorage.parse(
        json['beforeDecision']?.toString() ?? '',
      ),
      afterDecision: ProductBoundaryDecisionStorage.parse(
        json['afterDecision']?.toString() ?? '',
      ),
      answer: ProductBoundaryDecisionStorage.parse(
        json['answer']?.toString() ?? '',
      ),
      gapValue: readDouble('gapValue'),
      gapRatio: readDouble('gapRatio'),
      leftGroupSize: (json['leftGroupSize'] as num?)?.toInt() ?? 0,
      rightGroupSize: (json['rightGroupSize'] as num?)?.toInt() ?? 0,
      featureSimilarity: readDouble('featureSimilarity'),
      aiModel: json['aiModel']?.toString(),
      promptVersion: json['promptVersion']?.toString(),
      aiConfidence: readDouble('aiConfidence'),
      weight: readDouble('weight') ?? 0,
      userOverrodeAi: json['userOverrodeAi'] == true,
      createdAt: readDate('createdAt'),
      algorithmVersion: json['algorithmVersion']?.toString() ?? '',
      profileVersion: json['profileVersion']?.toString() ?? '',
    );
  }

  Map<String, Object?> toJson() => <String, Object?>{
    'boundaryId': boundaryId,
    'sessionId': sessionId,
    'source': source.storageName,
    'beforeDecision': beforeDecision.storageName,
    'afterDecision': afterDecision.storageName,
    'answer': answer.storageName,
    'gapValue': gapValue,
    'gapRatio': gapRatio,
    'leftGroupSize': leftGroupSize,
    'rightGroupSize': rightGroupSize,
    'featureSimilarity': featureSimilarity,
    'aiModel': aiModel,
    'promptVersion': promptVersion,
    'aiConfidence': aiConfidence,
    'weight': weight,
    'userOverrodeAi': userOverrodeAi,
    'createdAt': createdAt.toUtc().toIso8601String(),
    'algorithmVersion': algorithmVersion,
    'profileVersion': profileVersion,
  };
}

final class PendingBoundaryLearning {
  const PendingBoundaryLearning({
    required this.sessionId,
    required this.sortedPhotos,
    required this.localGroups,
    required this.aiGroups,
    required this.currentGroups,
    required this.aiChanges,
  });

  final String sessionId;
  final List<PhotoAsset> sortedPhotos;
  final List<ProductPhotoGroup> localGroups;
  final List<ProductPhotoGroup> aiGroups;
  final List<ProductPhotoGroup> currentGroups;
  final List<AiBoundaryChange> aiChanges;
}

final class BoundaryLearningCommitResult {
  const BoundaryLearningCommitResult({
    required this.saved,
    required this.recordCount,
    required this.humanRecordCount,
    required this.aiRecordCount,
    required this.profile,
    this.sessionPath,
    this.profileRolledBack = false,
  });

  final bool saved;
  final int recordCount;
  final int humanRecordCount;
  final int aiRecordCount;
  final GroupingLearningProfile profile;
  final String? sessionPath;
  final bool profileRolledBack;
}

final class LearningSessionStorageEntry {
  const LearningSessionStorageEntry({
    required this.sessionId,
    required this.createdAt,
    required this.sizeBytes,
    required this.completed,
  });

  final String sessionId;
  final DateTime createdAt;
  final int sizeBytes;
  final bool completed;
}
