import 'dart:typed_data';

import 'photo_asset.dart';
import 'product_photo_group.dart';

enum LocalPhotoRole {
  frontOverview,
  backOverview,
  detail,
  neckTag,
  careLabel,
  defect,
  unknown,
}

enum BoundaryDecision { same, newProduct, uncertain }

enum BoundaryDecisionSource { local, api, cache, user }

final class LocalPhotoFeatures {
  const LocalPhotoFeatures({
    required this.histogram,
    required this.perceptualHash,
    required this.brightness,
    required this.saturation,
    required this.composition,
    required this.edgeDensity,
    required this.role,
  });

  final List<double> histogram;
  final int perceptualHash;
  final double brightness;
  final double saturation;
  final List<double> composition;
  final double edgeDensity;
  final LocalPhotoRole role;
}

final class PhotoBoundary {
  const PhotoBoundary({
    required this.index,
    required this.previous,
    required this.current,
    required this.newProductProbability,
    required this.decision,
    required this.source,
    required this.reason,
    this.confidence,
    this.userConfirmed = false,
    this.secondsGap,
    this.beforeRole = LocalPhotoRole.unknown,
    this.afterRole = LocalPhotoRole.unknown,
    this.previousOverview,
    this.nextOverview,
  });

  final int index;
  final PhotoAsset previous;
  final PhotoAsset current;
  final double newProductProbability;
  final BoundaryDecision decision;
  final BoundaryDecisionSource source;
  final String reason;
  final double? confidence;
  final bool userConfirmed;
  final int? secondsGap;
  final LocalPhotoRole beforeRole;
  final LocalPhotoRole afterRole;
  final PhotoAsset? previousOverview;
  final PhotoAsset? nextOverview;

  String get id => 'boundary-$index';

  PhotoBoundary copyWith({
    BoundaryDecision? decision,
    BoundaryDecisionSource? source,
    String? reason,
    double? confidence,
    bool? userConfirmed,
  }) {
    return PhotoBoundary(
      index: index,
      previous: previous,
      current: current,
      newProductProbability: newProductProbability,
      decision: decision ?? this.decision,
      source: source ?? this.source,
      reason: reason ?? this.reason,
      confidence: confidence ?? this.confidence,
      userConfirmed: userConfirmed ?? this.userConfirmed,
      secondsGap: secondsGap,
      beforeRole: beforeRole,
      afterRole: afterRole,
      previousOverview: previousOverview,
      nextOverview: nextOverview,
    );
  }
}

final class PreparedSmartImage {
  const PreparedSmartImage({
    required this.id,
    required this.hash,
    required this.jpegBytes,
  });

  final String id;
  final String hash;
  final Uint8List jpegBytes;
}

final class SmartBoundaryInput {
  const SmartBoundaryInput({
    required this.boundaryId,
    required this.beforeImageIds,
    required this.afterImageIds,
    required this.localProbability,
    required this.beforeIndex,
    required this.afterIndex,
    required this.secondsGap,
    required this.beforeRole,
    required this.afterRole,
  });

  final String boundaryId;
  final List<String> beforeImageIds;
  final List<String> afterImageIds;
  List<String> get imageIds =>
      List.unmodifiable({...beforeImageIds, ...afterImageIds});
  final double localProbability;
  final int beforeIndex;
  final int afterIndex;
  final int? secondsGap;
  final LocalPhotoRole beforeRole;
  final LocalPhotoRole afterRole;
}

final class SmartGroupingRequest {
  const SmartGroupingRequest({
    required this.boundaries,
    required this.images,
    required this.model,
  });

  final List<SmartBoundaryInput> boundaries;
  final List<PreparedSmartImage> images;
  final String model;
}

final class SmartBoundaryDecision {
  const SmartBoundaryDecision({
    required this.boundaryId,
    required this.decision,
    required this.confidence,
    required this.reason,
  });

  final String boundaryId;
  final BoundaryDecision decision;
  final double confidence;
  final String reason;
}

final class SmartApiResult {
  const SmartApiResult({
    required this.decisions,
    required this.inputTokens,
    required this.outputTokens,
  });

  final List<SmartBoundaryDecision> decisions;
  final int inputTokens;
  final int outputTokens;
}

final class SmartGroupingUsage {
  const SmartGroupingUsage({
    this.localBoundaries = 0,
    this.ambiguousBoundaries = 0,
    this.apiSelectedBoundaries = 0,
    this.apiRequests = 0,
    this.apiImages = 0,
    this.cacheHits = 0,
    this.cacheSavedRequests = 0,
    this.inputTokens = 0,
    this.outputTokens = 0,
    this.apiLimitedBoundaries = 0,
  });

  final int localBoundaries;
  final int ambiguousBoundaries;
  final int apiSelectedBoundaries;
  final int apiRequests;
  final int apiImages;
  final int cacheHits;
  final int cacheSavedRequests;
  final int inputTokens;
  final int outputTokens;
  final int apiLimitedBoundaries;

  double get localRatio {
    final total = localBoundaries + ambiguousBoundaries;
    return total == 0 ? 1 : localBoundaries / total;
  }
}

final class HybridGroupingResult {
  const HybridGroupingResult({
    required this.groups,
    required this.boundaries,
    required this.usage,
  });

  final List<ProductPhotoGroup> groups;
  final List<PhotoBoundary> boundaries;
  final SmartGroupingUsage usage;
}
