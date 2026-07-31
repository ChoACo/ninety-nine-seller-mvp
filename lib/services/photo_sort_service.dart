import 'package:path/path.dart' as p;

import '../models/photo_asset.dart';

class PhotoSortService {
  const PhotoSortService();

  static final RegExp _captureNamePattern = RegExp(
    r'^(\d{4})(\d{2})(\d{2})_(\d{2})(\d{2})(\d{2})',
  );
  static final RegExp _digitsPattern = RegExp(r'\d+');

  List<PhotoAsset> sort(Iterable<PhotoAsset> photos) {
    final sorted = List<PhotoAsset>.of(photos);
    sorted.sort(compare);
    return List<PhotoAsset>.unmodifiable(sorted);
  }

  int compare(PhotoAsset left, PhotoAsset right) {
    final leftKey = _sortKey(left);
    final rightKey = _sortKey(right);
    final kindComparison = leftKey.kind.index.compareTo(rightKey.kind.index);
    if (kindComparison != 0) return kindComparison;

    final keyComparison = switch (leftKey.kind) {
      _SortKeyKind.numericBody => _compareDigitStrings(
        leftKey.text,
        rightKey.text,
      ),
      _SortKeyKind.modifiedAt => leftKey.modifiedAt!.compareTo(
        rightKey.modifiedAt!,
      ),
      _SortKeyKind.fileName => 0,
    };
    if (keyComparison != 0) return keyComparison;

    final insensitiveNameComparison = left.fileName.toLowerCase().compareTo(
      right.fileName.toLowerCase(),
    );
    if (insensitiveNameComparison != 0) return insensitiveNameComparison;
    final exactNameComparison = left.fileName.compareTo(right.fileName);
    if (exactNameComparison != 0) return exactNameComparison;
    return left.path.compareTo(right.path);
  }

  DateTime? validCaptureTime(PhotoAsset photo) {
    final stem = p.basenameWithoutExtension(photo.fileName);
    final match = _captureNamePattern.firstMatch(stem);
    if (match == null) return null;
    final values = <int>[
      for (var index = 1; index <= 6; index++) int.parse(match.group(index)!),
    ];
    final year = values[0];
    final month = values[1];
    final day = values[2];
    final hour = values[3];
    final minute = values[4];
    final second = values[5];
    if (month < 1 ||
        month > 12 ||
        day < 1 ||
        day > 31 ||
        hour > 23 ||
        minute > 59 ||
        second > 59) {
      return null;
    }
    final value = DateTime(year, month, day, hour, minute, second);
    if (value.year != year ||
        value.month != month ||
        value.day != day ||
        value.hour != hour ||
        value.minute != minute ||
        value.second != second) {
      return null;
    }
    return value;
  }

  String? numericSequence(PhotoAsset photo) {
    final stem = p.basenameWithoutExtension(photo.fileName);
    final extractedDigits = _digitsPattern
        .allMatches(stem)
        .map((match) => match.group(0)!)
        .join();
    return extractedDigits.isEmpty ? null : _normalizeDigits(extractedDigits);
  }

  bool hasNumericSequenceName(String fileName) {
    final stem = p.basenameWithoutExtension(fileName);
    return _digitsPattern.hasMatch(stem);
  }

  _SortKey _sortKey(PhotoAsset photo) {
    final stem = p.basenameWithoutExtension(photo.fileName);
    final captureMatch = _captureNamePattern.firstMatch(stem);
    if (captureMatch != null && validCaptureTime(photo) != null) {
      return _SortKey(
        kind: _SortKeyKind.numericBody,
        text: [
          for (var index = 1; index <= 6; index++) captureMatch.group(index)!,
        ].join(),
      );
    }
    final numericSequenceValue = numericSequence(photo);
    if (numericSequenceValue != null) {
      return _SortKey(
        kind: _SortKeyKind.numericBody,
        text: numericSequenceValue,
      );
    }
    if (photo.modifiedAt != null) {
      return _SortKey(
        kind: _SortKeyKind.modifiedAt,
        modifiedAt: photo.modifiedAt,
      );
    }
    return _SortKey(kind: _SortKeyKind.fileName, text: photo.fileName);
  }

  static String _normalizeDigits(String value) {
    final normalized = value.replaceFirst(RegExp(r'^0+'), '');
    return normalized.isEmpty ? '0' : normalized;
  }

  static int _compareDigitStrings(String left, String right) {
    final lengthComparison = left.length.compareTo(right.length);
    if (lengthComparison != 0) return lengthComparison;
    return left.compareTo(right);
  }
}

enum _SortKeyKind { numericBody, modifiedAt, fileName }

class _SortKey {
  const _SortKey({required this.kind, this.text = '', this.modifiedAt});

  final _SortKeyKind kind;
  final String text;
  final DateTime? modifiedAt;
}
