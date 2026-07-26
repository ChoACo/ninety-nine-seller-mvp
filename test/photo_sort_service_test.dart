import 'package:flutter_test/flutter_test.dart';
import 'package:ninety_nine_seller_mvp/models/photo_asset.dart';
import 'package:ninety_nine_seller_mvp/services/photo_sort_service.dart';

void main() {
  const service = PhotoSortService();

  test('sorts valid YYYYMMDD_HHMMSS names by capture sequence', () {
    final sorted = service.sort([
      _photo('20260714_161042.jpg', modifiedSecond: 1),
      _photo('20260714_161040.jpg', modifiedSecond: 3),
      _photo('20260714_161041.jpg', modifiedSecond: 2),
    ]);

    expect(sorted.map((photo) => photo.fileName), [
      '20260714_161040.jpg',
      '20260714_161041.jpg',
      '20260714_161042.jpg',
    ]);
    expect(service.validCaptureTime(sorted.first), isNotNull);
  });

  test('keeps seconds above 59 as a safe filename order key', () {
    final sorted = service.sort([
      _photo('20260714_161071.jpg', modifiedSecond: 1),
      _photo('20260714_161059.jpg', modifiedSecond: 3),
      _photo('20260714_161061.jpg', modifiedSecond: 2),
    ]);

    expect(sorted.map((photo) => photo.fileName), [
      '20260714_161059.jpg',
      '20260714_161061.jpg',
      '20260714_161071.jpg',
    ]);
    expect(service.validCaptureTime(sorted[1]), isNull);
    expect(service.validCaptureTime(sorted[2]), isNull);
  });

  test('sorts numeric filename bodies numerically before fallback files', () {
    final sorted = service.sort([
      _photo('20.jpg', modifiedSecond: 1),
      _photo('3.jpg', modifiedSecond: 2),
      _photo('alpha.jpg', modifiedSecond: 0),
    ]);

    expect(sorted.map((photo) => photo.fileName), [
      '3.jpg',
      '20.jpg',
      'alpha.jpg',
    ]);
  });

  test('uses modification time and then filename as stable fallbacks', () {
    final sorted = service.sort([
      _photo('zeta.jpg', modifiedSecond: 2),
      _photo('beta.jpg', modifiedSecond: 1),
      _photo('alpha.jpg', modifiedSecond: 1),
    ]);

    expect(sorted.map((photo) => photo.fileName), [
      'alpha.jpg',
      'beta.jpg',
      'zeta.jpg',
    ]);
  });
}

PhotoAsset _photo(String name, {required int modifiedSecond}) {
  return PhotoAsset(
    path: 'C:/photos/$name',
    fileName: name,
    modifiedAt: DateTime(2026, 7, 14, 16, 0, modifiedSecond),
  );
}
