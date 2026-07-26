import '../config/smart_grouping_config.dart';
import '../models/photo_asset.dart';
import '../models/smart_grouping.dart';
import 'grouping_image_preprocessor.dart';

final class PlannedBoundary {
  const PlannedBoundary({
    required this.boundary,
    required this.input,
    required this.images,
  });

  final PhotoBoundary boundary;
  final SmartBoundaryInput input;
  final List<PreparedSmartImage> images;
}

final class SmartGroupingRequestPlanner {
  const SmartGroupingRequestPlanner({
    this.preprocessor = const GroupingImagePreprocessor(),
  });

  final SmartImagePreprocessor preprocessor;

  Future<List<PlannedBoundary>> prepare(
    List<PhotoAsset> sortedPhotos,
    Iterable<PhotoBoundary> boundaries,
  ) async {
    final preparedByPath = <String, PreparedSmartImage>{};
    final preparedByHash = <String, PreparedSmartImage>{};
    final result = <PlannedBoundary>[];
    for (final boundary in boundaries) {
      final positions = <int>{
        boundary.index,
        boundary.index + 1,
        if (_needsContext(boundary)) ...[
          if (boundary.previousOverview != null)
            sortedPhotos.indexOf(boundary.previousOverview!),
          if (boundary.nextOverview != null)
            sortedPhotos.indexOf(boundary.nextOverview!),
        ],
      }.where((position) => position >= 0).toList();
      final images = <PreparedSmartImage>[];
      for (final position in positions.take(
        SmartGroupingConfig.maxImagesPerBoundary,
      )) {
        final photo = sortedPhotos[position];
        var prepared = preparedByPath[photo.path];
        if (prepared == null) {
          final candidate = await preprocessor.prepare(
            photo,
            id: 'image-${preparedByHash.length + 1}',
          );
          prepared = preparedByHash[candidate.hash] ?? candidate;
          preparedByHash[candidate.hash] = prepared;
          preparedByPath[photo.path] = prepared;
        }
        images.add(prepared);
      }
      result.add(
        PlannedBoundary(
          boundary: boundary,
          input: SmartBoundaryInput(
            boundaryId: boundary.id,
            beforeImageIds: [
              if (boundary.previousOverview != null)
                preparedByPath[boundary.previousOverview!.path]?.id,
              preparedByPath[boundary.previous.path]!.id,
            ].whereType<String>().toSet().toList(growable: false),
            afterImageIds: [
              preparedByPath[boundary.current.path]!.id,
              if (boundary.nextOverview != null)
                preparedByPath[boundary.nextOverview!.path]?.id,
            ].whereType<String>().toSet().toList(growable: false),
            localProbability: boundary.newProductProbability,
            beforeIndex: boundary.index,
            afterIndex: boundary.index + 1,
            secondsGap: boundary.secondsGap,
            beforeRole: boundary.beforeRole,
            afterRole: boundary.afterRole,
          ),
          images: List.unmodifiable(images),
        ),
      );
    }
    return List.unmodifiable(result);
  }

  static bool _needsContext(PhotoBoundary boundary) {
    const difficult = {
      LocalPhotoRole.detail,
      LocalPhotoRole.neckTag,
      LocalPhotoRole.careLabel,
      LocalPhotoRole.defect,
      LocalPhotoRole.unknown,
    };
    return difficult.contains(boundary.beforeRole) ||
        difficult.contains(boundary.afterRole);
  }

  List<SmartGroupingRequest> batch({
    required List<PlannedBoundary> boundaries,
    required int maxBoundariesPerRequest,
    required int maxRequests,
    required String model,
  }) {
    final requests = <SmartGroupingRequest>[];
    var cursor = 0;
    while (cursor < boundaries.length && requests.length < maxRequests) {
      final inputs = <SmartBoundaryInput>[];
      final images = <String, PreparedSmartImage>{};
      while (cursor < boundaries.length &&
          inputs.length < maxBoundariesPerRequest) {
        final candidate = boundaries[cursor];
        final nextIds = candidate.images.map((image) => image.id).toSet();
        final uniqueCount = {...images.keys, ...nextIds}.length;
        if (uniqueCount > SmartGroupingConfig.maxUniqueImagesPerRequest) {
          break;
        }
        inputs.add(candidate.input);
        for (final image in candidate.images) {
          images[image.id] = image;
        }
        cursor++;
      }
      if (inputs.isEmpty) break;
      requests.add(
        SmartGroupingRequest(
          boundaries: List.unmodifiable(inputs),
          images: List.unmodifiable(images.values),
          model: model,
        ),
      );
    }
    return List.unmodifiable(requests);
  }
}
