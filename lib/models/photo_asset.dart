class PhotoAsset {
  const PhotoAsset({
    required this.path,
    required this.fileName,
    required this.modifiedAt,
  });

  final String path;
  final String fileName;
  final DateTime? modifiedAt;

  String get stableId => _stableHash(
    '${path.toLowerCase()}|${modifiedAt?.toUtc().millisecondsSinceEpoch ?? 0}',
  );

  static String _stableHash(String value) {
    var hash = 0xcbf29ce484222325;
    for (final codeUnit in value.codeUnits) {
      hash ^= codeUnit;
      hash = (hash * 0x100000001b3) & 0x7fffffffffffffff;
    }
    return hash.toRadixString(16).padLeft(16, '0');
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is PhotoAsset &&
          path == other.path &&
          fileName == other.fileName &&
          modifiedAt == other.modifiedAt;

  @override
  int get hashCode => Object.hash(path, fileName, modifiedAt);
}
