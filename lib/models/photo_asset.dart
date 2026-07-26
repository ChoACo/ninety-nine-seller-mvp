class PhotoAsset {
  const PhotoAsset({
    required this.path,
    required this.fileName,
    required this.modifiedAt,
  });

  final String path;
  final String fileName;
  final DateTime? modifiedAt;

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
