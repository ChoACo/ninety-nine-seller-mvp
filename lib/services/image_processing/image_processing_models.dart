import 'dart:isolate';
import 'dart:typed_data';

enum ImageProcessingPurpose {
  uiThumbnail,
  boundaryAnalysis,
  aiAnalysis,
  recovery,
  localFeature,
  contactSheet,
}

enum ImageCropPolicy { none, smartSubject }

final class ImageProcessingPolicy {
  const ImageProcessingPolicy({
    required this.maximumDimension,
    required this.jpegQuality,
    this.allowUpscale = false,
    this.cropPolicy = ImageCropPolicy.none,
  }) : assert(maximumDimension > 0),
       assert(jpegQuality >= 1 && jpegQuality <= 100);

  final int maximumDimension;
  final int jpegQuality;
  final bool allowUpscale;
  final ImageCropPolicy cropPolicy;

  static ImageProcessingPolicy forPurpose(ImageProcessingPurpose purpose) =>
      switch (purpose) {
        ImageProcessingPurpose.uiThumbnail => const ImageProcessingPolicy(
          maximumDimension: 180,
          jpegQuality: 75,
        ),
        ImageProcessingPurpose.boundaryAnalysis => const ImageProcessingPolicy(
          maximumDimension: 512,
          jpegQuality: 70,
        ),
        ImageProcessingPurpose.aiAnalysis => const ImageProcessingPolicy(
          maximumDimension: 384,
          jpegQuality: 72,
          cropPolicy: ImageCropPolicy.smartSubject,
        ),
        ImageProcessingPurpose.recovery => const ImageProcessingPolicy(
          maximumDimension: 1600,
          jpegQuality: 84,
        ),
        ImageProcessingPurpose.localFeature => const ImageProcessingPolicy(
          maximumDimension: 64,
          jpegQuality: 70,
        ),
        ImageProcessingPurpose.contactSheet => const ImageProcessingPolicy(
          maximumDimension: 900,
          jpegQuality: 78,
        ),
      };

  Map<String, Object?> toMessage() => <String, Object?>{
    'maximumDimension': maximumDimension,
    'jpegQuality': jpegQuality,
    'allowUpscale': allowUpscale,
    'cropPolicy': cropPolicy.name,
  };

  factory ImageProcessingPolicy.fromMessage(Map<Object?, Object?> message) {
    final maximumDimension = message['maximumDimension'];
    final jpegQuality = message['jpegQuality'];
    final allowUpscale = message['allowUpscale'];
    final cropPolicyName = message['cropPolicy'];
    if (maximumDimension is! int ||
        maximumDimension <= 0 ||
        jpegQuality is! int ||
        jpegQuality < 1 ||
        jpegQuality > 100 ||
        allowUpscale is! bool ||
        cropPolicyName is! String) {
      throw const FormatException('invalid image processing policy');
    }
    final cropPolicy = ImageCropPolicy.values.where(
      (value) => value.name == cropPolicyName,
    );
    if (cropPolicy.isEmpty) {
      throw const FormatException('invalid crop policy');
    }
    return ImageProcessingPolicy(
      maximumDimension: maximumDimension,
      jpegQuality: jpegQuality,
      allowUpscale: allowUpscale,
      cropPolicy: cropPolicy.single,
    );
  }
}

final class ImageProcessingTask {
  ImageProcessingTask({
    required String filePath,
    required this.purpose,
    ImageProcessingPolicy? policy,
    this.additionalFilePaths = const <String>[],
  }) : filePath = _requiredPath(filePath),
       policy = policy ?? ImageProcessingPolicy.forPurpose(purpose) {
    if (additionalFilePaths.length > 11 ||
        additionalFilePaths.any((path) => path.trim().isEmpty)) {
      throw ArgumentError.value(additionalFilePaths, 'additionalFilePaths');
    }
  }

  final String filePath;
  final ImageProcessingPurpose purpose;
  final ImageProcessingPolicy policy;
  final List<String> additionalFilePaths;

  static String _requiredPath(String value) {
    final normalized = value.trim();
    if (normalized.isEmpty) throw ArgumentError.value(value, 'filePath');
    return normalized;
  }

  Map<String, Object?> toMessage() => <String, Object?>{
    'filePath': filePath,
    'purpose': purpose.name,
    'policy': policy.toMessage(),
    'additionalFilePaths': additionalFilePaths,
  };

  factory ImageProcessingTask.fromMessage(Map<Object?, Object?> message) {
    final filePath = message['filePath'];
    final purposeName = message['purpose'];
    final policyMessage = message['policy'];
    final additionalPaths = message['additionalFilePaths'];
    if (filePath is! String ||
        purposeName is! String ||
        policyMessage is! Map ||
        additionalPaths is! List ||
        additionalPaths.any((path) => path is! String)) {
      throw const FormatException('invalid image processing task');
    }
    final purposes = ImageProcessingPurpose.values.where(
      (value) => value.name == purposeName,
    );
    if (purposes.isEmpty) {
      throw const FormatException('invalid image processing purpose');
    }
    return ImageProcessingTask(
      filePath: filePath,
      purpose: purposes.single,
      policy: ImageProcessingPolicy.fromMessage(policyMessage),
      additionalFilePaths: List<String>.unmodifiable(
        additionalPaths.cast<String>(),
      ),
    );
  }
}

final class PreparedImage {
  const PreparedImage({
    required this.jpegBytes,
    required this.sourceWidth,
    required this.sourceHeight,
    required this.width,
    required this.height,
    required this.sha256Hash,
    this.features,
    required this.crop,
  });

  final Uint8List jpegBytes;
  final int sourceWidth;
  final int sourceHeight;
  final int width;
  final int height;
  final String sha256Hash;
  final PreparedImageFeatures? features;
  final PreparedImageCrop crop;

  factory PreparedImage.fromWorkerMessage(Map<Object?, Object?> message) {
    final transfer = message['jpegBytes'];
    final sourceWidth = message['sourceWidth'];
    final sourceHeight = message['sourceHeight'];
    final width = message['width'];
    final height = message['height'];
    final hash = message['sha256Hash'];
    final featuresMessage = message['features'];
    final cropMessage = message['crop'];
    if (transfer is! TransferableTypedData ||
        sourceWidth is! int ||
        sourceHeight is! int ||
        width is! int ||
        height is! int ||
        hash is! String ||
        !RegExp(r'^[a-f0-9]{64}$').hasMatch(hash) ||
        cropMessage is! Map) {
      throw const FormatException('invalid prepared image message');
    }
    return PreparedImage(
      jpegBytes: transfer.materialize().asUint8List(),
      sourceWidth: sourceWidth,
      sourceHeight: sourceHeight,
      width: width,
      height: height,
      sha256Hash: hash,
      features: featuresMessage is Map
          ? PreparedImageFeatures.fromMessage(featuresMessage)
          : null,
      crop: PreparedImageCrop.fromMessage(cropMessage),
    );
  }
}

final class PreparedImageCrop {
  const PreparedImageCrop({
    required this.applied,
    required this.left,
    required this.top,
    required this.width,
    required this.height,
    required this.foregroundFraction,
    required this.sourceEstimatedTileCount,
    required this.croppedEstimatedTileCount,
    required this.outputEstimatedTileCount,
  });

  final bool applied;
  final int left;
  final int top;
  final int width;
  final int height;
  final double? foregroundFraction;
  final int sourceEstimatedTileCount;
  final int croppedEstimatedTileCount;
  final int outputEstimatedTileCount;

  factory PreparedImageCrop.fromMessage(Map<Object?, Object?> message) {
    final applied = message['applied'];
    final left = message['left'];
    final top = message['top'];
    final width = message['width'];
    final height = message['height'];
    final foregroundFraction = message['foregroundFraction'];
    final sourceTiles = message['sourceEstimatedTileCount'];
    final croppedTiles = message['croppedEstimatedTileCount'];
    final outputTiles = message['outputEstimatedTileCount'];
    if (applied is! bool ||
        left is! int ||
        top is! int ||
        width is! int ||
        height is! int ||
        foregroundFraction != null && foregroundFraction is! num ||
        sourceTiles is! int ||
        croppedTiles is! int ||
        outputTiles is! int) {
      throw const FormatException('invalid crop metadata');
    }
    return PreparedImageCrop(
      applied: applied,
      left: left,
      top: top,
      width: width,
      height: height,
      foregroundFraction: (foregroundFraction as num?)?.toDouble(),
      sourceEstimatedTileCount: sourceTiles,
      croppedEstimatedTileCount: croppedTiles,
      outputEstimatedTileCount: outputTiles,
    );
  }
}

final class PreparedImageFeatures {
  const PreparedImageFeatures({
    required this.histogram,
    required this.averageRed,
    required this.averageGreen,
    required this.averageBlue,
    required this.brightness,
    required this.averageHash,
    required this.subjectArea,
    required this.edgeDensity,
  });

  final List<double> histogram;
  final double averageRed;
  final double averageGreen;
  final double averageBlue;
  final double brightness;
  final int averageHash;
  final double subjectArea;
  final double edgeDensity;

  factory PreparedImageFeatures.fromMessage(Map<Object?, Object?> message) {
    double finiteNumber(String key) {
      final value = message[key];
      if (value is! num || !value.toDouble().isFinite) {
        throw const FormatException('invalid image feature');
      }
      return value.toDouble();
    }

    final histogramMessage = message['histogram'];
    final averageHash = message['averageHash'];
    if (histogramMessage is! List ||
        histogramMessage.length != 12 ||
        histogramMessage.any((value) => value is! num) ||
        averageHash is! int) {
      throw const FormatException('invalid image features');
    }
    return PreparedImageFeatures(
      histogram: List<double>.unmodifiable(
        histogramMessage.map((value) => (value as num).toDouble()),
      ),
      averageRed: finiteNumber('averageRed'),
      averageGreen: finiteNumber('averageGreen'),
      averageBlue: finiteNumber('averageBlue'),
      brightness: finiteNumber('brightness'),
      averageHash: averageHash,
      subjectArea: finiteNumber('subjectArea'),
      edgeDensity: finiteNumber('edgeDensity'),
    );
  }
}

final class ImageProcessingException implements Exception {
  const ImageProcessingException(this.message);

  final String message;

  @override
  String toString() => message;
}
