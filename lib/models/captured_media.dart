enum CapturedMediaType {
  photo,
  video,
}

class CapturedMedia {
  const CapturedMedia({
    required this.filePath,
    required this.type,
    required this.createdAt,
    this.thumbnailPath,
  });

  final String filePath;
  final CapturedMediaType type;
  final DateTime createdAt;
  final String? thumbnailPath;

  bool get isVideo => type == CapturedMediaType.video;

  String? get previewImagePath => isVideo ? thumbnailPath : filePath;
}
