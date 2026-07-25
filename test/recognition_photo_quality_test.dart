import 'package:flutter_test/flutter_test.dart';
import 'package:ninety_nine_seller_mvp/models/recognition/recognition.dart';

void main() {
  final gate = PhotoQualityGate();

  test('accepts a decoded photo at every default threshold', () {
    final report = gate.evaluate([
      _photo(
        id: 'front',
        fingerprint: 'hash-a',
        width: 640,
        height: 800,
        sharpness: 0.25,
        luminance: 0.15,
        glare: 0.18,
      ),
    ]);

    expect(report.passed, isTrue);
    expect(report.resultFor('front').findings, isEmpty);
    expect(report.resultFor('front').toAssessment().usable, isTrue);
  });

  test('reports corrupt input without deriving misleading metrics', () {
    final result = gate
        .evaluate([
          PhotoQualitySample.corrupt(photoId: 'broken', role: PhotoRole.detail),
        ])
        .resultFor('broken');

    expect(result.isUsableForRecognition, isFalse);
    expect(result.findings, hasLength(1));
    expect(result.hasIssue(PhotoQualityIssue.corrupt), isTrue);
    expect(result.toAssessment().usable, isFalse);
  });

  test('marks later matching content as duplicate of the first photo', () {
    final report = gate.evaluate([
      _photo(id: 'front', fingerprint: 'same'),
      _photo(id: 'back', fingerprint: 'SAME', role: PhotoRole.back),
    ]);

    expect(report.resultFor('front').isUsableForRecognition, isTrue);
    final duplicate = report.resultFor('back');
    expect(duplicate.hasIssue(PhotoQualityIssue.duplicate), isTrue);
    expect(duplicate.findings.single.duplicateOfPhotoId, 'front');
  });

  test('reports resolution, blur, darkness, and glare independently', () {
    final result = gate
        .evaluate([
          _photo(
            id: 'bad',
            fingerprint: 'hash-b',
            width: 639,
            height: 1200,
            sharpness: 0.24,
            luminance: 0.14,
            glare: 0.19,
          ),
        ])
        .resultFor('bad');

    expect(
      result.findings.map((finding) => finding.issue),
      containsAll([
        PhotoQualityIssue.lowResolution,
        PhotoQualityIssue.blurred,
        PhotoQualityIssue.tooDark,
        PhotoQualityIssue.glare,
      ]),
    );
  });

  test('reports excessive average brightness independently', () {
    final report = PhotoQualityGate().evaluate(<PhotoQualitySample>[
      PhotoQualitySample.decoded(
        photoId: 'bright',
        role: PhotoRole.detail,
        contentFingerprint: 'bright-hash',
        width: 1000,
        height: 1000,
        sharpness: 0.5,
        meanLuminance: 0.95,
        glareFraction: 0.01,
      ),
    ]);
    expect(
      report.resultFor('bright').hasIssue(PhotoQualityIssue.tooBright),
      isTrue,
    );
  });

  test('uses configurable thresholds through the same pure evaluation', () {
    final permissive = PhotoQualityGate(
      thresholds: PhotoQualityThresholds(
        minimumShortEdge: 320,
        minimumSharpness: 0.1,
        minimumLuminance: 0.05,
        maximumGlareFraction: 0.5,
      ),
    );

    expect(
      permissive.evaluate([
        _photo(
          id: 'usable',
          fingerprint: 'hash-c',
          width: 320,
          height: 480,
          sharpness: 0.1,
          luminance: 0.05,
          glare: 0.5,
        ),
      ]).passed,
      isTrue,
    );
  });

  test('rejects duplicate photo IDs and invalid normalized metrics', () {
    expect(
      () => gate.evaluate([
        _photo(id: 'same-id', fingerprint: 'hash-a'),
        _photo(id: 'same-id', fingerprint: 'hash-b'),
      ]),
      throwsArgumentError,
    );
    expect(
      () => _photo(id: 'invalid', fingerprint: 'hash-c', glare: 1.1),
      throwsRangeError,
    );
  });
}

PhotoQualitySample _photo({
  required String id,
  required String fingerprint,
  PhotoRole role = PhotoRole.front,
  int width = 800,
  int height = 1000,
  double sharpness = 0.5,
  double luminance = 0.5,
  double glare = 0.05,
}) {
  return PhotoQualitySample.decoded(
    photoId: id,
    role: role,
    contentFingerprint: fingerprint,
    width: width,
    height: height,
    sharpness: sharpness,
    meanLuminance: luminance,
    glareFraction: glare,
  );
}
