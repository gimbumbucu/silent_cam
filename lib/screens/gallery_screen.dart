import 'dart:io';

import 'package:gal/gal.dart';
import 'package:material_ui/material_ui.dart';

import '../models/captured_media.dart';
import '../services/media_storage_service.dart';
import 'media_viewer_screen.dart';

class GalleryScreen extends StatefulWidget {
  const GalleryScreen({
    super.key,
    required this.storageService,
  });

  final MediaStorageService storageService;

  @override
  State<GalleryScreen> createState() => _GalleryScreenState();
}

class _GalleryScreenState extends State<GalleryScreen> {
  List<CapturedMedia> _items = const <CapturedMedia>[];
  bool _isLoading = true;

  @override
  void initState() {
    super.initState();
    _loadMedia();
  }

  Future<void> _loadMedia() async {
    final List<CapturedMedia> loaded = await widget.storageService.loadAll();
    if (!mounted) {
      return;
    }
    setState(() {
      _items = loaded;
      _isLoading = false;
    });
  }

  Future<void> _openPhotosApp() async {
    try {
      await Gal.open();
    } catch (_) {
      if (!mounted) {
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('사진 앱을 열 수 없습니다.'),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  Future<void> _openViewer(int index) async {
    final bool? changed = await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        builder: (BuildContext context) => MediaViewerScreen(
          items: _items,
          initialIndex: index,
          storageService: widget.storageService,
        ),
      ),
    );
    if (changed == true) {
      await _loadMedia();
    }
  }

  Widget _buildGridTile(CapturedMedia media, int index) {
    final String? previewPath = media.previewImagePath;

    return GestureDetector(
      onTap: () => _openViewer(index),
      child: Stack(
        fit: StackFit.expand,
        children: <Widget>[
          if (previewPath != null)
            Image.file(
              File(previewPath),
              fit: BoxFit.cover,
              cacheWidth: 360,
              errorBuilder:
                  (
                    BuildContext context,
                    Object error,
                    StackTrace? stackTrace,
                  ) {
                    return const ColoredBox(
                      color: Color(0xFF1C1C1E),
                      child: Icon(
                        Icons.broken_image_outlined,
                        color: Colors.white38,
                      ),
                    );
                  },
            )
          else
            const ColoredBox(
              color: Color(0xFF1C1C1E),
              child: Icon(
                Icons.videocam_rounded,
                color: Colors.white54,
                size: 32,
              ),
            ),
          if (media.isVideo)
            Positioned(
              right: 6,
              bottom: 6,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                decoration: BoxDecoration(
                  color: Colors.black54,
                  borderRadius: BorderRadius.circular(6),
                ),
                child: const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Icon(
                      Icons.play_arrow_rounded,
                      color: Colors.white,
                      size: 14,
                    ),
                    SizedBox(width: 2),
                    Text(
                      '동영상',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 10,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: Text(
          _items.isEmpty ? '촬영한 항목' : '촬영한 항목 (${_items.length})',
          style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
        ),
        actions: <Widget>[
          TextButton.icon(
            onPressed: _openPhotosApp,
            style: TextButton.styleFrom(foregroundColor: Colors.white),
            icon: const Icon(Icons.photo_library_outlined, size: 18),
            label: const Text('사진 앱'),
          ),
        ],
      ),
      body: _isLoading
          ? const Center(
              child: CircularProgressIndicator(color: Colors.white),
            )
          : _items.isEmpty
          ? const Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Icon(
                    Icons.photo_library_outlined,
                    color: Colors.white38,
                    size: 56,
                  ),
                  SizedBox(height: 14),
                  Text(
                    '아직 촬영한 사진이나 동영상이 없습니다.',
                    style: TextStyle(color: Colors.white60, fontSize: 15),
                  ),
                ],
              ),
            )
          : GridView.builder(
              padding: const EdgeInsets.all(2),
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 3,
                crossAxisSpacing: 2,
                mainAxisSpacing: 2,
              ),
              itemCount: _items.length,
              itemBuilder: (BuildContext context, int index) {
                return _buildGridTile(_items[index], index);
              },
            ),
    );
  }
}
