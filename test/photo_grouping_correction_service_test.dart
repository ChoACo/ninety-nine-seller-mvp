import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ninety_nine_seller_mvp/models/photo_asset.dart';
import 'package:ninety_nine_seller_mvp/models/photo_grouping_correction.dart';
import 'package:ninety_nine_seller_mvp/models/product_photo_group.dart';
import 'package:ninety_nine_seller_mvp/services/photo_grouping_correction_service.dart';

void main() {
  test(
    'saves a complete 194-photo correction log and builds a learning profile',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'ninety_nine_grouping_corrections_',
      );
      addTearDown(() async {
        if (await directory.exists()) await directory.delete(recursive: true);
      });
      final photos = _trainingPhotos();
      final automaticSizes = <int>[...List<int>.filled(19, 10), 4];
      final correctedSizes = <int>[...List<int>.filled(38, 5), 4];
      final automaticGroups = _groups(photos, automaticSizes);
      final correctedGroups = _groups(photos, correctedSizes);
      final service = LocalPhotoGroupingCorrectionService(
        dataDirectory: directory.path,
      );
      final edit = ManualGroupingEdit(
        occurredAt: DateTime(2026, 7, 26, 12),
        action: ManualGroupingAction.splitBefore,
        groupIndex: 1,
        photoIndex: 6,
        photoFileName: photos[5].fileName,
        beforeGroupSizes: automaticSizes,
        afterGroupSizes: correctedSizes,
      );

      final result = await service.saveAndLearn(
        sessionId: 'session-194',
        folderPath: r'C:\photos\training',
        sortedPhotos: photos,
        automaticGroups: automaticGroups,
        correctedGroups: correctedGroups,
        edits: <ManualGroupingEdit>[edit],
      );

      expect(result.photoCount, 194);
      expect(result.groupCount, 39);
      expect(result.editCount, 1);
      expect(File(result.logPath).existsSync(), isTrue);
      expect(File(result.profilePath).existsSync(), isTrue);
      final lines = await File(result.logPath).readAsLines();
      expect(lines, hasLength(1));
      final record = jsonDecode(lines.single) as Map<String, dynamic>;
      expect(record['photoCount'], 194);
      expect(record['photos'], hasLength(194));
      expect(record['correctedGroups'], hasLength(39));
      expect(record['edits'], hasLength(1));
      expect(
        (record['edits'] as List).single['action'],
        ManualGroupingAction.splitBefore.name,
      );

      final profile = result.profile;
      expect(profile.sampleSessionCount, 1);
      expect(profile.samplePhotoCount, 194);
      expect(profile.preferredGroupSize, 5);
      expect(profile.frequencyForGroupSize(5), 38);
      expect(profile.falseNegativeBoundaryCount, greaterThan(0));
      expect(profile.boundaryOpeningCost, lessThan(0.6));
      expect(profile.learningWeight, closeTo(0.275, 0.001));
      expect(profile.hasTrainingData, isTrue);
      expect(profile.hasGapTraining, isTrue);

      await File(result.profilePath).delete();
      final restored = await service.loadProfile();
      expect(restored.samplePhotoCount, 194);
      expect(restored.frequencyForGroupSize(5), 38);
      expect(File(result.profilePath).existsSync(), isTrue);
    },
  );

  test(
    'the latest save for one dataset replaces its training contribution',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'ninety_nine_grouping_dedup_',
      );
      addTearDown(() async {
        if (await directory.exists()) await directory.delete(recursive: true);
      });
      final photos = _trainingPhotos();
      final automaticGroups = _groups(photos, <int>[
        ...List<int>.filled(19, 10),
        4,
      ]);
      final correctedGroups = _groups(photos, <int>[
        ...List<int>.filled(38, 5),
        4,
      ]);
      final service = LocalPhotoGroupingCorrectionService(
        dataDirectory: directory.path,
      );
      final edits = <ManualGroupingEdit>[
        ManualGroupingEdit(
          occurredAt: DateTime(2026, 7, 26),
          action: ManualGroupingAction.splitBefore,
          groupIndex: 1,
          beforeGroupSizes: const <int>[10],
          afterGroupSizes: const <int>[5, 5],
        ),
      ];

      await service.saveAndLearn(
        sessionId: 'same-session',
        folderPath: r'C:\photos',
        sortedPhotos: photos,
        automaticGroups: automaticGroups,
        correctedGroups: correctedGroups,
        edits: edits,
      );
      final second = await service.saveAndLearn(
        sessionId: 'new-session-for-same-dataset',
        folderPath: r'C:\photos',
        sortedPhotos: photos,
        automaticGroups: automaticGroups,
        correctedGroups: correctedGroups,
        edits: edits,
      );

      expect(await File(second.logPath).readAsLines(), hasLength(2));
      expect(second.profile.sampleSessionCount, 1);
      expect(second.profile.samplePhotoCount, 194);
    },
  );

  test(
    'an empty installation starts with the built-in two-log profile',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'ninety_nine_grouping_builtin_',
      );
      addTearDown(() async {
        if (await directory.exists()) await directory.delete(recursive: true);
      });

      final profile = await LocalPhotoGroupingCorrectionService(
        dataDirectory: directory.path,
      ).loadProfile();

      expect(profile.sampleSessionCount, 2);
      expect(profile.samplePhotoCount, 494);
      expect(profile.preferredGroupSize, 6);
      expect(profile.learningWeight, 0.35);
    },
  );

  test(
    'an older aggressive two-log profile is normalized to safe weight',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'ninety_nine_grouping_weight_',
      );
      addTearDown(() async {
        if (await directory.exists()) await directory.delete(recursive: true);
      });
      final service = LocalPhotoGroupingCorrectionService(
        dataDirectory: directory.path,
      );
      await File(service.profilePath).writeAsString(
        jsonEncode(
          builtInPhotoGroupingProfile.withLearningWeight(0.75).toJson(),
        ),
      );

      final profile = await service.loadProfile();
      final stored =
          jsonDecode(await File(service.profilePath).readAsString())
              as Map<String, dynamic>;

      expect(profile.learningWeight, 0.35);
      expect(stored['learningWeight'], 0.35);
    },
  );
}

List<PhotoAsset> _trainingPhotos() {
  final photos = <PhotoAsset>[];
  final start = DateTime(2026, 7, 26, 10);
  var cursor = 0;
  for (var product = 0; product < 39; product++) {
    final count = product == 38 ? 4 : 5;
    for (var photo = 0; photo < count; photo++) {
      final capturedAt = start.add(Duration(seconds: cursor));
      final fileName = _captureName(capturedAt);
      photos.add(
        PhotoAsset(
          path: 'C:/missing-source/$fileName',
          fileName: fileName,
          modifiedAt: null,
        ),
      );
      cursor += 2;
    }
    cursor += 24;
  }
  return photos;
}

List<ProductPhotoGroup> _groups(List<PhotoAsset> photos, List<int> sizes) {
  final groups = <ProductPhotoGroup>[];
  var offset = 0;
  for (var index = 0; index < sizes.length; index++) {
    final end = offset + sizes[index];
    groups.add(
      ProductPhotoGroup(
        groupId: 'test-group-${index + 1}',
        displayOrder: index + 1,
        photos: List<PhotoAsset>.unmodifiable(photos.sublist(offset, end)),
        confidence: PhotoGroupConfidence.userAdjusted,
        separationReason: '테스트 정답',
        userModified: true,
      ),
    );
    offset = end;
  }
  expect(offset, photos.length);
  return List<ProductPhotoGroup>.unmodifiable(groups);
}

String _captureName(DateTime value) {
  String two(int number) => number.toString().padLeft(2, '0');
  return '${value.year}${two(value.month)}${two(value.day)}_'
      '${two(value.hour)}${two(value.minute)}${two(value.second)}.jpg';
}
