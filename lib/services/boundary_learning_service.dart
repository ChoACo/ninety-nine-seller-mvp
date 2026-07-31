import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:path/path.dart' as p;

import '../config/hybrid_boundary_config.dart';
import '../models/boundary_learning.dart';
import '../models/hybrid_boundary.dart';
import '../models/local_photo_grouping.dart';
import '../models/photo_grouping_correction.dart';
import '../models/product_photo_group.dart';
import 'fast_local_photo_grouping_service.dart';

abstract interface class BoundaryLearningRepository {
  Future<GroupingLearningProfile> loadProfile();

  Future<BoundaryLearningCommitResult> commitPendingBoundaryLearning(
    PendingBoundaryLearning pending,
  );
}

abstract interface class LearningStorageBackend {
  Future<List<LearningSessionStorageEntry>> listSessions();

  Future<int> protectedSizeBytes();

  Future<void> deleteSession(String sessionId);

  Future<void> writeIndex(List<LearningSessionStorageEntry> sessions);
}

final class LearningRetentionPolicy {
  const LearningRetentionPolicy({this.maximumBytes = 1073741824});

  final int maximumBytes;

  List<String> sessionsToDelete(
    List<LearningSessionStorageEntry> entries, {
    required String currentSessionId,
    int protectedBytes = 0,
  }) {
    var total = entries.fold<int>(
      math.max(0, protectedBytes),
      (sum, entry) => sum + math.max(0, entry.sizeBytes),
    );
    if (total <= maximumBytes) return const <String>[];
    final candidates =
        entries
            .where(
              (entry) => entry.completed && entry.sessionId != currentSessionId,
            )
            .toList()
          ..sort((left, right) => left.createdAt.compareTo(right.createdAt));
    final deleted = <String>[];
    for (final entry in candidates) {
      if (total <= maximumBytes) break;
      deleted.add(entry.sessionId);
      total -= math.max(0, entry.sizeBytes);
    }
    return List<String>.unmodifiable(deleted);
  }
}

final class LearningStorageManager {
  const LearningStorageManager({
    required this.backend,
    this.policy = const LearningRetentionPolicy(),
  });

  final LearningStorageBackend backend;
  final LearningRetentionPolicy policy;

  Future<void> enforce({required String currentSessionId}) async {
    final entries = await backend.listSessions();
    final protectedBytes = await backend.protectedSizeBytes();
    final deleteIds = policy.sessionsToDelete(
      entries,
      currentSessionId: currentSessionId,
      protectedBytes: protectedBytes,
    );
    for (final sessionId in deleteIds) {
      try {
        await backend.deleteSession(sessionId);
      } on Object {
        // Keep processing; the aggregate profile is outside session storage.
      }
    }
    final remaining = await backend.listSessions();
    await backend.writeIndex(remaining);
  }
}

final class FileLearningStorageBackend implements LearningStorageBackend {
  FileLearningStorageBackend(this.rootDirectory);

  final String rootDirectory;

  String get sessionsPath => p.join(rootDirectory, 'sessions');
  String get indexPath => p.join(rootDirectory, 'session-index.json');

  @override
  Future<int> protectedSizeBytes() async {
    final root = Directory(rootDirectory);
    if (!await root.exists()) return 0;
    var total = 0;
    await for (final entity in root.list(followLinks: false)) {
      if (entity is File) total += await entity.length();
    }
    return total;
  }

  @override
  Future<List<LearningSessionStorageEntry>> listSessions() async {
    final root = Directory(sessionsPath);
    if (!await root.exists()) return const <LearningSessionStorageEntry>[];
    final entries = <LearningSessionStorageEntry>[];
    await for (final entity in root.list(followLinks: false)) {
      if (entity is! Directory) continue;
      final manifest = File(p.join(entity.path, 'session.json'));
      try {
        final decoded = jsonDecode(await manifest.readAsString());
        if (decoded is! Map) continue;
        final createdAt = DateTime.tryParse(
          decoded['createdAt']?.toString() ?? '',
        );
        if (createdAt == null) continue;
        entries.add(
          LearningSessionStorageEntry(
            sessionId:
                decoded['sessionId']?.toString() ?? p.basename(entity.path),
            createdAt: createdAt,
            sizeBytes: await _directorySize(entity),
            completed: decoded['completed'] == true,
          ),
        );
      } on Object {
        // Incomplete/corrupt sessions are not eligible for automatic deletion.
      }
    }
    return List<LearningSessionStorageEntry>.unmodifiable(entries);
  }

  @override
  Future<void> deleteSession(String sessionId) async {
    final target = Directory(p.join(sessionsPath, _safeSessionId(sessionId)));
    if (await target.exists()) await target.delete(recursive: true);
  }

  @override
  Future<void> writeIndex(List<LearningSessionStorageEntry> sessions) async {
    await Directory(rootDirectory).create(recursive: true);
    await _atomicWrite(
      File(indexPath),
      jsonEncode({
        'sessions': [
          for (final session in sessions)
            {
              'sessionId': session.sessionId,
              'createdAt': session.createdAt.toUtc().toIso8601String(),
              'sizeBytes': session.sizeBytes,
              'completed': session.completed,
            },
        ],
      }),
    );
  }

  static Future<int> _directorySize(Directory directory) async {
    var total = 0;
    await for (final entity in directory.list(
      recursive: true,
      followLinks: false,
    )) {
      if (entity is File) total += await entity.length();
    }
    return total;
  }
}

final class LocalBoundaryLearningService implements BoundaryLearningRepository {
  LocalBoundaryLearningService({
    String? dataDirectory,
    FastLocalPhotoGroupingService? signalService,
    this.storageManager,
  }) : dataDirectory = dataDirectory ?? _defaultDataDirectory(),
       signalService = signalService ?? const FastLocalPhotoGroupingService();

  final String dataDirectory;
  final FastLocalPhotoGroupingService signalService;
  final LearningStorageManager? storageManager;

  String get rootPath => p.join(dataDirectory, 'boundary-learning-v2');
  String get profilePath => p.join(rootPath, 'aggregate-profile.json');

  @override
  Future<GroupingLearningProfile> loadProfile() async {
    try {
      final file = File(profilePath);
      if (!await file.exists()) return builtInPhotoGroupingProfile;
      final profile = GroupingLearningProfile.fromJson(
        jsonDecode(await file.readAsString()),
      );
      return profile.hasTrainingData ? profile : builtInPhotoGroupingProfile;
    } on Object {
      return builtInPhotoGroupingProfile;
    }
  }

  @override
  Future<BoundaryLearningCommitResult> commitPendingBoundaryLearning(
    PendingBoundaryLearning pending,
  ) async {
    final currentProfile = await loadProfile();
    final records = _changedBoundaryRecords(pending);
    if (records.isEmpty) {
      return BoundaryLearningCommitResult(
        saved: false,
        recordCount: 0,
        humanRecordCount: 0,
        aiRecordCount: 0,
        profile: currentProfile,
      );
    }

    final now = DateTime.now().toUtc();
    final safeSessionId = _safeSessionId(pending.sessionId);
    final sessionsRoot = Directory(p.join(rootPath, 'sessions'));
    await sessionsRoot.create(recursive: true);
    final finalSession = Directory(p.join(sessionsRoot.path, safeSessionId));
    final temporary = Directory(
      p.join(
        sessionsRoot.path,
        '.$safeSessionId-${now.microsecondsSinceEpoch}.tmp',
      ),
    );
    await temporary.create(recursive: true);
    final aiChangesById = {
      for (final change in pending.aiChanges) change.boundaryId: change,
    };
    await File(p.join(temporary.path, 'boundaries.jsonl')).writeAsString(
      '${records.map((record) => jsonEncode(record.toJson())).join('\n')}\n',
      flush: true,
    );
    final aiLogs = <Map<String, Object?>>[
      for (final change in pending.aiChanges)
        {
          'boundaryId': change.boundaryId,
          'sessionId': pending.sessionId,
          'localDecision': change.localDecision.storageName,
          'aiDecision': change.aiDecision.storageName,
          'aiConfidence': change.confidence,
          'finalUserDecision':
              _recordFor(records, change.boundaryId)?.answer.storageName ??
              change.aiDecision.storageName,
          'userOverrodeAi':
              _recordFor(records, change.boundaryId)?.userOverrodeAi ?? false,
          'model': change.model,
          'inputTokens': change.inputTokens,
          'outputTokens': change.outputTokens,
          'promptVersion': change.promptVersion,
          'createdAt': now.toIso8601String(),
        },
    ];
    if (aiLogs.isNotEmpty) {
      await File(
        p.join(temporary.path, 'ai-modifications.jsonl'),
      ).writeAsString('${aiLogs.map(jsonEncode).join('\n')}\n', flush: true);
    }
    await File(p.join(temporary.path, 'session.json')).writeAsString(
      jsonEncode({
        'sessionId': pending.sessionId,
        'createdAt': now.toIso8601String(),
        'completed': true,
        'recordCount': records.length,
        'aiChangeCount': aiChangesById.length,
      }),
      flush: true,
    );
    if (await finalSession.exists()) {
      await finalSession.delete(recursive: true);
    }
    await temporary.rename(finalSession.path);

    final allRecords = await _loadStoredRecords(sessionsRoot);
    final candidate = _updatedProfile(
      builtInPhotoGroupingProfile,
      allRecords,
      now,
      learnedSessionCount: allRecords
          .map((record) => record.sessionId)
          .toSet()
          .length,
    );
    final humanValidation = allRecords
        .where((record) => record.source == BoundaryLearningSource.human)
        .toList(growable: false);
    final oldAccuracy = _profileAccuracy(currentProfile, humanValidation);
    final newAccuracy = _profileAccuracy(candidate, humanValidation);
    final rollback =
        humanValidation.isNotEmpty && newAccuracy + 0.000001 < oldAccuracy;
    final appliedProfile = rollback ? currentProfile : candidate;
    await Directory(rootPath).create(recursive: true);
    await _atomicWrite(
      File(profilePath),
      const JsonEncoder.withIndent(' ').convert(appliedProfile.toJson()),
    );

    final manager =
        storageManager ??
        LearningStorageManager(backend: FileLearningStorageBackend(rootPath));
    await manager.enforce(currentSessionId: pending.sessionId);
    return BoundaryLearningCommitResult(
      saved: true,
      recordCount: records.length,
      humanRecordCount: records
          .where((record) => record.source == BoundaryLearningSource.human)
          .length,
      aiRecordCount: records
          .where((record) => record.source == BoundaryLearningSource.ai)
          .length,
      profile: appliedProfile,
      sessionPath: finalSession.path,
      profileRolledBack: rollback,
    );
  }

  List<BoundaryLearningRecord> _changedBoundaryRecords(
    PendingBoundaryLearning pending,
  ) {
    final gapValues = signalService.adjacentGapValuesForSorted(
      pending.sortedPhotos,
    );
    final finite = gapValues
        .where((value) => value.isFinite && value > 0)
        .toList();
    final median = _median(finite, fallback: 1);
    final localMembership = _membership(pending.localGroups);
    final aiMembership = _membership(pending.aiGroups);
    final currentMembership = _membership(pending.currentGroups);
    final aiById = {
      for (final change in pending.aiChanges) change.boundaryId: change,
    };
    final records = <BoundaryLearningRecord>[];
    final now = DateTime.now().toUtc();
    for (var index = 1; index < pending.sortedPhotos.length; index++) {
      final left = pending.sortedPhotos[index - 1];
      final right = pending.sortedPhotos[index];
      if (!currentMembership.containsKey(left.path) ||
          !currentMembership.containsKey(right.path)) {
        continue;
      }
      final boundaryId = LocalBoundaryCandidate.stableId(left, right);
      final local = _decision(localMembership, left.path, right.path);
      final ai = _decision(aiMembership, left.path, right.path);
      final current = _decision(currentMembership, left.path, right.path);
      final aiChange = aiById[boundaryId];
      final userChanged = current != ai;
      if (!userChanged && aiChange == null) continue;
      final source = userChanged
          ? BoundaryLearningSource.human
          : BoundaryLearningSource.ai;
      final gap = gapValues[index - 1];
      final leftGroup = currentMembership[left.path]!;
      final rightGroup = currentMembership[right.path]!;
      records.add(
        BoundaryLearningRecord(
          boundaryId: boundaryId,
          sessionId: pending.sessionId,
          source: source,
          beforeDecision: source == BoundaryLearningSource.human ? ai : local,
          afterDecision: current,
          answer: current,
          gapValue: gap.isFinite ? gap : null,
          gapRatio: gap.isFinite && gap > 0
              ? gap / math.max(0.001, median)
              : null,
          leftGroupSize: pending.currentGroups[leftGroup].photos.length,
          rightGroupSize: pending.currentGroups[rightGroup].photos.length,
          featureSimilarity: aiChange?.featureSimilarity,
          aiModel: aiChange?.model,
          promptVersion: aiChange?.promptVersion,
          aiConfidence: aiChange?.confidence,
          weight: source == BoundaryLearningSource.human
              ? 1
              : HybridBoundaryConfig.aiLearningWeight.clamp(
                  0,
                  HybridBoundaryConfig.maximumAiLearningWeight,
                ),
          userOverrodeAi: userChanged && aiChange != null,
          createdAt: now,
          algorithmVersion: HybridBoundaryConfig.algorithmVersion,
          profileVersion: HybridBoundaryConfig.learningProfileVersion,
        ),
      );
    }
    return List<BoundaryLearningRecord>.unmodifiable(records);
  }

  static Map<String, int> _membership(List<ProductPhotoGroup> groups) => {
    for (var index = 0; index < groups.length; index++)
      for (final photo in groups[index].photos) photo.path: index,
  };

  static ProductBoundaryDecision _decision(
    Map<String, int> membership,
    String left,
    String right,
  ) {
    return membership[left] == membership[right]
        ? ProductBoundaryDecision.sameProduct
        : ProductBoundaryDecision.newProduct;
  }

  static GroupingLearningProfile _updatedProfile(
    GroupingLearningProfile current,
    List<BoundaryLearningRecord> records,
    DateTime now, {
    required int learnedSessionCount,
  }) {
    final validRatios = records
        .where((record) => record.gapRatio != null)
        .toList();
    final same = validRatios
        .where((record) => record.answer == ProductBoundaryDecision.sameProduct)
        .map((record) => record.gapRatio!)
        .toList();
    final split = validRatios
        .where((record) => record.answer == ProductBoundaryDecision.newProduct)
        .map((record) => record.gapRatio!)
        .toList();
    final sameMedian = _median(
      same,
      fallback: current.sameProductGapMedianRatio,
    );
    final splitMedian = _median(
      split,
      fallback: current.newProductGapMedianRatio,
    );
    final threshold = splitMedian > sameMedian
        ? (sameMedian + splitMedian) / 2
        : current.learnedGapThresholdRatio;
    final humanCount = records
        .where((record) => record.source == BoundaryLearningSource.human)
        .length;
    final counts = Map<int, int>.of(current.groupSizeCounts);
    for (final record in records.where(
      (record) => record.source == BoundaryLearningSource.human,
    )) {
      counts[record.leftGroupSize] = (counts[record.leftGroupSize] ?? 0) + 1;
      if (record.rightGroupSize != record.leftGroupSize) {
        counts[record.rightGroupSize] =
            (counts[record.rightGroupSize] ?? 0) + 1;
      }
    }
    return GroupingLearningProfile(
      schemaVersion: 2,
      sampleSessionCount: current.sampleSessionCount + learnedSessionCount,
      samplePhotoCount: current.samplePhotoCount,
      sampleBoundaryCount: current.sampleBoundaryCount + records.length,
      preferredGroupSize: _weightedMedian(counts).toDouble(),
      groupSizeCounts: Map<int, int>.unmodifiable(counts),
      sameProductGapMedianRatio: sameMedian,
      newProductGapMedianRatio: splitMedian,
      learnedGapThresholdRatio: threshold,
      gapSeparation: splitMedian > sameMedian
          ? ((splitMedian - sameMedian) / math.max(1, splitMedian)).clamp(0, 1)
          : current.gapSeparation,
      learningWeight: humanCount > 0
          ? math.min(0.65, current.learningWeight + humanCount * 0.002)
          : current.learningWeight,
      boundaryOpeningCost: current.boundaryOpeningCost,
      falsePositiveBoundaryCount: current.falsePositiveBoundaryCount,
      falseNegativeBoundaryCount: current.falseNegativeBoundaryCount,
      updatedAt: now,
    );
  }

  static double _profileAccuracy(
    GroupingLearningProfile profile,
    List<BoundaryLearningRecord> records,
  ) {
    var correctWeight = 0.0;
    var totalWeight = 0.0;
    for (final record in records) {
      final ratio = record.gapRatio;
      if (ratio == null) continue;
      final predicted = ratio >= profile.learnedGapThresholdRatio
          ? ProductBoundaryDecision.newProduct
          : ProductBoundaryDecision.sameProduct;
      totalWeight += record.weight;
      if (predicted == record.answer) correctWeight += record.weight;
    }
    return totalWeight == 0 ? 1 : correctWeight / totalWeight;
  }

  static BoundaryLearningRecord? _recordFor(
    List<BoundaryLearningRecord> records,
    String boundaryId,
  ) {
    for (final record in records) {
      if (record.boundaryId == boundaryId) return record;
    }
    return null;
  }

  static Future<List<BoundaryLearningRecord>> _loadStoredRecords(
    Directory sessionsRoot,
  ) async {
    final recordsByBoundary = <String, BoundaryLearningRecord>{};
    if (!await sessionsRoot.exists()) return const <BoundaryLearningRecord>[];
    await for (final entity in sessionsRoot.list(followLinks: false)) {
      if (entity is! Directory || p.basename(entity.path).startsWith('.')) {
        continue;
      }
      final manifest = File(p.join(entity.path, 'session.json'));
      final boundaries = File(p.join(entity.path, 'boundaries.jsonl'));
      try {
        final metadata = jsonDecode(await manifest.readAsString());
        if (metadata is! Map || metadata['completed'] != true) continue;
        for (final line in await boundaries.readAsLines()) {
          if (line.trim().isEmpty) continue;
          final decoded = jsonDecode(line);
          if (decoded is! Map) continue;
          final record = BoundaryLearningRecord.fromJson(decoded);
          if (record.boundaryId.isEmpty) continue;
          recordsByBoundary['${record.sessionId}:${record.boundaryId}'] =
              record;
        }
      } on Object {
        // Corrupt or incomplete sessions never participate in learning.
      }
    }
    return List<BoundaryLearningRecord>.unmodifiable(recordsByBoundary.values);
  }

  static double _median(List<double> values, {required double fallback}) {
    if (values.isEmpty) return fallback;
    final sorted = List<double>.of(values)..sort();
    final middle = sorted.length ~/ 2;
    return sorted.length.isOdd
        ? sorted[middle]
        : (sorted[middle - 1] + sorted[middle]) / 2;
  }

  static int _weightedMedian(Map<int, int> counts) {
    final entries = counts.entries.toList()
      ..sort((left, right) => left.key.compareTo(right.key));
    if (entries.isEmpty) return 5;
    final total = entries.fold<int>(0, (sum, entry) => sum + entry.value);
    var cumulative = 0;
    for (final entry in entries) {
      cumulative += entry.value;
      if (cumulative * 2 >= total) return entry.key;
    }
    return entries.last.key;
  }

  static String _defaultDataDirectory() {
    final localAppData = Platform.environment['LOCALAPPDATA']?.trim();
    final root = localAppData == null || localAppData.isEmpty
        ? Directory.systemTemp.path
        : localAppData;
    return p.join(root, 'NinetyNineSeller', 'data');
  }
}

Future<void> _atomicWrite(File target, String contents) async {
  await target.parent.create(recursive: true);
  final temporary = File(
    '${target.path}.${DateTime.now().microsecondsSinceEpoch}.tmp',
  );
  await temporary.writeAsString(contents, flush: true);
  if (await target.exists()) await target.delete();
  await temporary.rename(target.path);
}

String _safeSessionId(String value) {
  final safe = value.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
  return safe.isEmpty ? 'session' : safe;
}
