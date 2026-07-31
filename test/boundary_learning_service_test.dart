import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ninety_nine_seller_mvp/config/hybrid_boundary_config.dart';
import 'package:ninety_nine_seller_mvp/models/boundary_learning.dart';
import 'package:ninety_nine_seller_mvp/models/hybrid_boundary.dart';
import 'package:ninety_nine_seller_mvp/models/local_photo_grouping.dart';
import 'package:ninety_nine_seller_mvp/models/photo_asset.dart';
import 'package:ninety_nine_seller_mvp/models/product_photo_group.dart';
import 'package:ninety_nine_seller_mvp/services/boundary_learning_service.dart';

void main() {
  late Directory directory;
  late LocalBoundaryLearningService service;
  late List<PhotoAsset> photos;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('boundary-learning-');
    service = LocalBoundaryLearningService(dataDirectory: directory.path);
    photos = _photos(10);
  });

  tearDown(() async {
    if (await directory.exists()) await directory.delete(recursive: true);
  });

  test(
    'unchanged automatic classification creates no learning files',
    () async {
      final groups = _groups(photos, const [5, 5]);
      final result = await service.commitPendingBoundaryLearning(
        PendingBoundaryLearning(
          sessionId: 'unchanged',
          sortedPhotos: photos,
          localGroups: groups,
          aiGroups: groups,
          currentGroups: groups,
          aiChanges: const [],
        ),
      );

      expect(result.saved, isFalse);
      expect(Directory(service.rootPath).existsSync(), isFalse);
    },
  );

  test('AI confirmation without a boundary change is not learned', () async {
    final groups = _groups(photos, const [5, 5]);
    final result = await service.commitPendingBoundaryLearning(
      PendingBoundaryLearning(
        sessionId: 'ai-confirmation',
        sortedPhotos: photos,
        localGroups: groups,
        aiGroups: groups,
        currentGroups: groups,
        aiChanges: const [],
      ),
    );

    expect(result.saved, isFalse);
  });

  test(
    'AI boundary change creates a capped low-weight virtual label',
    () async {
      final local = _groups(photos, const [10]);
      final ai = _groups(photos, const [5, 5]);
      final change = _aiChange(photos, splitBefore: 5);
      final result = await service.commitPendingBoundaryLearning(
        PendingBoundaryLearning(
          sessionId: 'ai-change',
          sortedPhotos: photos,
          localGroups: local,
          aiGroups: ai,
          currentGroups: ai,
          aiChanges: [change],
        ),
      );

      expect(result.aiRecordCount, 1);
      expect(result.humanRecordCount, 0);
      final record = await _singleBoundaryRecord(result.sessionPath!);
      expect(record['source'], 'ai');
      expect(record['weight'], HybridBoundaryConfig.aiLearningWeight);
      expect(
        (record['weight'] as num).toDouble(),
        lessThanOrEqualTo(HybridBoundaryConfig.maximumAiLearningWeight),
      );
    },
  );

  test('human override replaces the AI label for the same boundary', () async {
    final local = _groups(photos, const [10]);
    final ai = _groups(photos, const [5, 5]);
    final change = _aiChange(photos, splitBefore: 5);
    await service.commitPendingBoundaryLearning(
      PendingBoundaryLearning(
        sessionId: 'override',
        sortedPhotos: photos,
        localGroups: local,
        aiGroups: ai,
        currentGroups: ai,
        aiChanges: [change],
      ),
    );
    final overridden = await service.commitPendingBoundaryLearning(
      PendingBoundaryLearning(
        sessionId: 'override',
        sortedPhotos: photos,
        localGroups: local,
        aiGroups: ai,
        currentGroups: local,
        aiChanges: [change],
      ),
    );

    final record = await _singleBoundaryRecord(overridden.sessionPath!);
    expect(record['source'], 'human');
    expect(record['weight'], 1);
    expect(record['userOverrodeAi'], isTrue);
    final aiLog =
        jsonDecode(
              (await File(
                '${overridden.sessionPath}${Platform.pathSeparator}'
                'ai-modifications.jsonl',
              ).readAsLines()).single,
            )
            as Map<String, dynamic>;
    expect(aiLog['userOverrodeAi'], isTrue);
    expect(aiLog['finalUserDecision'], 'same_product');
  });

  test('only changed boundaries are saved for human split', () async {
    final local = _groups(photos, const [10]);
    final current = _groups(photos, const [5, 5]);
    final result = await service.commitPendingBoundaryLearning(
      PendingBoundaryLearning(
        sessionId: 'human-split',
        sortedPhotos: photos,
        localGroups: local,
        aiGroups: local,
        currentGroups: current,
        aiChanges: const [],
      ),
    );

    expect(result.humanRecordCount, 1);
    expect(result.recordCount, 1);
  });

  test('moving a photo across groups learns only changed boundaries', () async {
    final local = _groups(photos, const [5, 5]);
    final current = _groups(photos, const [4, 6]);
    final result = await service.commitPendingBoundaryLearning(
      PendingBoundaryLearning(
        sessionId: 'human-move',
        sortedPhotos: photos,
        localGroups: local,
        aiGroups: local,
        currentGroups: current,
        aiChanges: const [],
      ),
    );

    expect(result.humanRecordCount, 2);
    final lines = await File(
      '${result.sessionPath}${Platform.pathSeparator}boundaries.jsonl',
    ).readAsLines();
    expect(lines, hasLength(2));
  });

  test(
    'within-group reorder and list-only deletion create no boundary truth',
    () async {
      final local = _groups(photos, const [10]);
      final reordered = _groups(photos.reversed.toList(), const [10]);
      final reorderResult = await service.commitPendingBoundaryLearning(
        PendingBoundaryLearning(
          sessionId: 'reorder',
          sortedPhotos: photos,
          localGroups: local,
          aiGroups: local,
          currentGroups: reordered,
          aiChanges: const [],
        ),
      );
      final deleted = _groups(photos.sublist(0, 9), const [9]);
      final deleteResult = await service.commitPendingBoundaryLearning(
        PendingBoundaryLearning(
          sessionId: 'delete',
          sortedPhotos: photos,
          localGroups: local,
          aiGroups: local,
          currentGroups: deleted,
          aiChanges: const [],
        ),
      );

      expect(reorderResult.saved, isFalse);
      expect(deleteResult.saved, isFalse);
    },
  );

  test(
    'retention removes oldest completed sessions and protects current',
    () async {
      final backend = _MemoryStorageBackend([
        _entry('oldest', 1, 400),
        _entry('older', 2, 400),
        _entry('current', 3, 500),
        _entry('incomplete', 0, 900, completed: false),
      ]);
      await LearningStorageManager(
        backend: backend,
        policy: const LearningRetentionPolicy(maximumBytes: 1500),
      ).enforce(currentSessionId: 'current');

      expect(backend.deleted, ['oldest', 'older']);
      expect(
        backend.entries.map((entry) => entry.sessionId),
        contains('current'),
      );
      expect(
        backend.entries.map((entry) => entry.sessionId),
        contains('incomplete'),
      );
      expect(backend.indexWrites, 1);
    },
  );
}

Future<Map<String, dynamic>> _singleBoundaryRecord(String sessionPath) async {
  final lines = await File(
    '$sessionPath${Platform.pathSeparator}boundaries.jsonl',
  ).readAsLines();
  expect(lines, hasLength(1));
  return jsonDecode(lines.single) as Map<String, dynamic>;
}

AiBoundaryChange _aiChange(
  List<PhotoAsset> photos, {
  required int splitBefore,
}) {
  return AiBoundaryChange(
    boundaryId: LocalBoundaryCandidate.stableId(
      photos[splitBefore - 1],
      photos[splitBefore],
    ),
    splitBeforeIndex: splitBefore,
    localDecision: ProductBoundaryDecision.sameProduct,
    aiDecision: ProductBoundaryDecision.newProduct,
    confidence: 0.91,
    reasonCode: BoundaryReasonCode.newFrontView,
    model: HybridBoundaryConfig.defaultModel,
    promptVersion: HybridBoundaryConfig.promptVersion,
    inputTokens: 40,
    outputTokens: 12,
  );
}

List<PhotoAsset> _photos(int count) => [
  for (var index = 0; index < count; index++)
    PhotoAsset(
      path: 'C:/photos/$index.jpg',
      fileName: '20260714_1610${(index * 2).toString().padLeft(2, '0')}.jpg',
      modifiedAt: null,
    ),
];

List<ProductPhotoGroup> _groups(List<PhotoAsset> photos, List<int> sizes) {
  var offset = 0;
  return [
    for (var index = 0; index < sizes.length; index++)
      ProductPhotoGroup(
        groupId: 'group-$index',
        displayOrder: index + 1,
        photos: List<PhotoAsset>.unmodifiable(
          photos.sublist(offset, offset += sizes[index]),
        ),
        confidence: PhotoGroupConfidence.likely,
        separationReason: 'test',
        userModified: false,
      ),
  ];
}

LearningSessionStorageEntry _entry(
  String id,
  int day,
  int size, {
  bool completed = true,
}) {
  return LearningSessionStorageEntry(
    sessionId: id,
    createdAt: DateTime.utc(2026, 1, day + 1),
    sizeBytes: size,
    completed: completed,
  );
}

final class _MemoryStorageBackend implements LearningStorageBackend {
  _MemoryStorageBackend(List<LearningSessionStorageEntry> seed)
    : entries = List.of(seed);

  List<LearningSessionStorageEntry> entries;
  final List<String> deleted = [];
  int indexWrites = 0;

  @override
  Future<int> protectedSizeBytes() async => 300;

  @override
  Future<void> deleteSession(String sessionId) async {
    deleted.add(sessionId);
    entries = entries.where((entry) => entry.sessionId != sessionId).toList();
  }

  @override
  Future<List<LearningSessionStorageEntry>> listSessions() async =>
      List.of(entries);

  @override
  Future<void> writeIndex(List<LearningSessionStorageEntry> sessions) async {
    indexWrites++;
  }
}
