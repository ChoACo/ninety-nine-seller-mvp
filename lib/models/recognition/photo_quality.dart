import 'recognition_contracts.dart';

/// Measurements produced by an image decoder. The policy in [PhotoQualityGate]
/// remains deterministic and independent from the decoder implementation.
final class PhotoQualitySample {
  PhotoQualitySample.decoded({
    required String photoId,
    required this.role,
    required String contentFingerprint,
    required this.width,
    required this.height,
    required this.sharpness,
    required this.meanLuminance,
    required this.glareFraction,
  }) : photoId = _requiredText(photoId, 'photoId'),
       decoded = true,
       contentFingerprint = _requiredText(
         contentFingerprint,
         'contentFingerprint',
       ).toLowerCase() {
    if (width < 1 || height < 1) {
      throw ArgumentError('Decoded photos require positive dimensions.');
    }
    _validateUnitMetric(sharpness, 'sharpness');
    _validateUnitMetric(meanLuminance, 'meanLuminance');
    _validateUnitMetric(glareFraction, 'glareFraction');
  }

  PhotoQualitySample.corrupt({required String photoId, required this.role})
    : photoId = _requiredText(photoId, 'photoId'),
      decoded = false,
      contentFingerprint = null,
      width = 0,
      height = 0,
      sharpness = 0,
      meanLuminance = 0,
      glareFraction = 0;

  final String photoId;
  final PhotoRole role;
  final bool decoded;
  final String? contentFingerprint;
  final int width;
  final int height;

  /// Normalized focus score produced by the image measurement adapter.
  final double sharpness;

  /// Normalized mean luminance in the inclusive range 0..1.
  final double meanLuminance;

  /// Fraction of pixels classified as clipped specular highlights.
  final double glareFraction;
}

final class PhotoQualityThresholds {
  PhotoQualityThresholds({
    this.minimumShortEdge = 640,
    this.minimumSharpness = 0.25,
    this.minimumLuminance = 0.15,
    this.maximumLuminance = 0.92,
    this.maximumGlareFraction = 0.18,
  }) {
    if (minimumShortEdge < 1) {
      throw RangeError.range(minimumShortEdge, 1, null, 'minimumShortEdge');
    }
    _validateUnitMetric(minimumSharpness, 'minimumSharpness');
    _validateUnitMetric(minimumLuminance, 'minimumLuminance');
    _validateUnitMetric(maximumLuminance, 'maximumLuminance');
    if (maximumLuminance <= minimumLuminance) {
      throw ArgumentError('maximumLuminance must exceed minimumLuminance.');
    }
    _validateUnitMetric(maximumGlareFraction, 'maximumGlareFraction');
  }

  final int minimumShortEdge;
  final double minimumSharpness;
  final double minimumLuminance;
  final double maximumLuminance;
  final double maximumGlareFraction;
}

final class PhotoQualityFinding {
  const PhotoQualityFinding({
    required this.issue,
    this.measuredValue,
    this.threshold,
    this.duplicateOfPhotoId,
  });

  final PhotoQualityIssue issue;
  final double? measuredValue;
  final double? threshold;
  final String? duplicateOfPhotoId;
}

final class PhotoQualityResult {
  PhotoQualityResult({
    required this.photoId,
    required this.role,
    required Iterable<PhotoQualityFinding> findings,
  }) : findings = List<PhotoQualityFinding>.unmodifiable(findings);

  final String photoId;
  final PhotoRole role;
  final List<PhotoQualityFinding> findings;

  bool get isUsableForRecognition => findings.isEmpty;

  bool hasIssue(PhotoQualityIssue issue) =>
      findings.any((finding) => finding.issue == issue);

  PhotoQualityAssessment toAssessment() {
    return PhotoQualityAssessment(
      usable: isUsableForRecognition,
      confidence: 1,
      issues: findings.map((finding) => finding.issue),
    );
  }
}

final class PhotoQualityReport {
  PhotoQualityReport(Iterable<PhotoQualityResult> results)
    : results = List<PhotoQualityResult>.unmodifiable(results);

  final List<PhotoQualityResult> results;

  bool get passed => results.every((result) => result.isUsableForRecognition);

  PhotoQualityResult resultFor(String photoId) =>
      results.singleWhere((result) => result.photoId == photoId);
}

/// Pure threshold gate over already measured image properties.
final class PhotoQualityGate {
  PhotoQualityGate({PhotoQualityThresholds? thresholds})
    : thresholds = thresholds ?? PhotoQualityThresholds();

  final PhotoQualityThresholds thresholds;

  PhotoQualityReport evaluate(Iterable<PhotoQualitySample> samples) {
    final materialized = List<PhotoQualitySample>.unmodifiable(samples);
    final ids = <String>{};
    for (final sample in materialized) {
      if (!ids.add(sample.photoId)) {
        throw ArgumentError.value(
          sample.photoId,
          'samples',
          'Contains a duplicate photoId.',
        );
      }
    }

    final canonicalByFingerprint = <String, String>{};
    final results = <PhotoQualityResult>[];
    for (final sample in materialized) {
      final findings = <PhotoQualityFinding>[];
      if (!sample.decoded) {
        findings.add(
          const PhotoQualityFinding(issue: PhotoQualityIssue.corrupt),
        );
      } else {
        final fingerprint = sample.contentFingerprint!;
        final canonicalId = canonicalByFingerprint[fingerprint];
        if (canonicalId == null) {
          canonicalByFingerprint[fingerprint] = sample.photoId;
        } else {
          findings.add(
            PhotoQualityFinding(
              issue: PhotoQualityIssue.duplicate,
              duplicateOfPhotoId: canonicalId,
            ),
          );
        }

        final shortEdge = sample.width < sample.height
            ? sample.width
            : sample.height;
        if (shortEdge < thresholds.minimumShortEdge) {
          findings.add(
            PhotoQualityFinding(
              issue: PhotoQualityIssue.lowResolution,
              measuredValue: shortEdge.toDouble(),
              threshold: thresholds.minimumShortEdge.toDouble(),
            ),
          );
        }
        if (sample.sharpness < thresholds.minimumSharpness) {
          findings.add(
            PhotoQualityFinding(
              issue: PhotoQualityIssue.blurred,
              measuredValue: sample.sharpness,
              threshold: thresholds.minimumSharpness,
            ),
          );
        }
        if (sample.meanLuminance < thresholds.minimumLuminance) {
          findings.add(
            PhotoQualityFinding(
              issue: PhotoQualityIssue.tooDark,
              measuredValue: sample.meanLuminance,
              threshold: thresholds.minimumLuminance,
            ),
          );
        }
        if (sample.meanLuminance > thresholds.maximumLuminance) {
          findings.add(
            PhotoQualityFinding(
              issue: PhotoQualityIssue.tooBright,
              measuredValue: sample.meanLuminance,
              threshold: thresholds.maximumLuminance,
            ),
          );
        }
        if (sample.glareFraction > thresholds.maximumGlareFraction) {
          findings.add(
            PhotoQualityFinding(
              issue: PhotoQualityIssue.glare,
              measuredValue: sample.glareFraction,
              threshold: thresholds.maximumGlareFraction,
            ),
          );
        }
      }
      results.add(
        PhotoQualityResult(
          photoId: sample.photoId,
          role: sample.role,
          findings: findings,
        ),
      );
    }
    return PhotoQualityReport(results);
  }
}

String _requiredText(String value, String name) {
  final normalized = value.trim();
  if (normalized.isEmpty) {
    throw ArgumentError.value(value, name, 'Must not be blank.');
  }
  return normalized;
}

void _validateUnitMetric(double value, String name) {
  if (!value.isFinite || value < 0 || value > 1) {
    throw RangeError.range(value, 0, 1, name);
  }
}
