import 'dart:io';
import 'dart:typed_data';

import 'package:path_provider/path_provider.dart';

import '../models/captured_media.dart';

class MediaStorageService {
  static const String _capturesFolderName = 'silent_cam_captures';
  static const String _thumbnailSuffix = '.thumb.jpg';

  Future<Directory> _getCapturesDirectory() async {
    final Directory appDir = await getApplicationDocumentsDirectory();
    final Directory capturesDir = Directory(
      '${appDir.path}${Platform.pathSeparator}$_capturesFolderName',
    );
    if (!await capturesDir.exists()) {
      await capturesDir.create(recursive: true);
    }
    return capturesDir;
  }

  Future<CapturedMedia> savePhoto(Uint8List jpegBytes) async {
    final Directory dir = await _getCapturesDirectory();
    final DateTime now = DateTime.now();
    final String filePath =
        '${dir.path}${Platform.pathSeparator}photo_${now.millisecondsSinceEpoch}.jpg';
    final File file = File(filePath);
    await file.writeAsBytes(jpegBytes, flush: true);
    return CapturedMedia(
      filePath: filePath,
      type: CapturedMediaType.photo,
      createdAt: now,
    );
  }

  Future<CapturedMedia> saveVideo(
    String sourcePath, {
    Uint8List? thumbnailBytes,
  }) async {
    final Directory dir = await _getCapturesDirectory();
    final DateTime now = DateTime.now();
    final String baseName = 'video_${now.millisecondsSinceEpoch}';
    final String destPath =
        '${dir.path}${Platform.pathSeparator}$baseName.mp4';
    await File(sourcePath).copy(destPath);

    String? thumbPath;
    if (thumbnailBytes != null) {
      thumbPath =
          '${dir.path}${Platform.pathSeparator}$baseName$_thumbnailSuffix';
      await File(thumbPath).writeAsBytes(thumbnailBytes, flush: true);
    }

    return CapturedMedia(
      filePath: destPath,
      type: CapturedMediaType.video,
      createdAt: now,
      thumbnailPath: thumbPath,
    );
  }

  Future<List<CapturedMedia>> loadAll() async {
    final Directory dir = await _getCapturesDirectory();
    final List<FileSystemEntity> entities = await dir.list().toList();
    final List<CapturedMedia> items = <CapturedMedia>[];

    for (final FileSystemEntity entity in entities) {
      if (entity is! File) {
        continue;
      }
      final String path = entity.path;
      final String lower = path.toLowerCase();
      if (lower.endsWith(_thumbnailSuffix)) {
        continue;
      }

      if (lower.endsWith('.jpg') || lower.endsWith('.jpeg')) {
        final DateTime createdAt = await _resolveTimestamp(entity);
        items.add(
          CapturedMedia(
            filePath: path,
            type: CapturedMediaType.photo,
            createdAt: createdAt,
          ),
        );
      } else if (lower.endsWith('.mp4') || lower.endsWith('.mov')) {
        final DateTime createdAt = await _resolveTimestamp(entity);
        final String candidateThumb =
            '${path.substring(0, path.lastIndexOf('.'))}$_thumbnailSuffix';
        final bool hasThumb = await File(candidateThumb).exists();
        items.add(
          CapturedMedia(
            filePath: path,
            type: CapturedMediaType.video,
            createdAt: createdAt,
            thumbnailPath: hasThumb ? candidateThumb : null,
          ),
        );
      }
    }

    items.sort(
      (CapturedMedia a, CapturedMedia b) =>
          b.createdAt.compareTo(a.createdAt),
    );
    return items;
  }

  Future<void> deleteMedia(CapturedMedia media) async {
    final File mainFile = File(media.filePath);
    if (await mainFile.exists()) {
      await mainFile.delete();
    }
    if (media.thumbnailPath != null) {
      final File thumbFile = File(media.thumbnailPath!);
      if (await thumbFile.exists()) {
        await thumbFile.delete();
      }
    }
  }

  Future<DateTime> _resolveTimestamp(File file) async {
    final String name = file.uri.pathSegments.isNotEmpty
        ? file.uri.pathSegments.last
        : '';
    final RegExpMatch? match = RegExp(r'_(\d{13})\.').firstMatch(name);
    if (match != null) {
      final int? millis = int.tryParse(match.group(1)!);
      if (millis != null) {
        return DateTime.fromMillisecondsSinceEpoch(millis);
      }
    }
    final FileStat stat = await file.stat();
    return stat.modified;
  }
}
