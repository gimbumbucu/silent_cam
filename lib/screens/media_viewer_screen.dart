import 'dart:io';

import 'package:gal/gal.dart';
import 'package:material_ui/material_ui.dart';
import 'package:video_player/video_player.dart';

import '../models/captured_media.dart';
import '../services/media_storage_service.dart';

class MediaViewerScreen extends StatefulWidget {
  const MediaViewerScreen({
    super.key,
    required this.items,
    required this.initialIndex,
    required this.storageService,
  });

  final List<CapturedMedia> items;
  final int initialIndex;
  final MediaStorageService storageService;

  @override
  State<MediaViewerScreen> createState() => _MediaViewerScreenState();
}

class _MediaViewerScreenState extends State<MediaViewerScreen> {
  late final PageController _pageController;
  late List<CapturedMedia> _items;
  late int _currentIndex;
  bool _hasChanges = false;

  @override
  void initState() {
    super.initState();
    _items = List<CapturedMedia>.from(widget.items);
    _currentIndex = widget.initialIndex.clamp(0, _items.length - 1);
    _pageController = PageController(initialPage: _currentIndex);
  }

  @override
  void dispose() {
    _pageController.dispose();
    super.dispose();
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

  Future<void> _deleteCurrent() async {
    if (_items.isEmpty) {
      return;
    }

    final CapturedMedia target = _items[_currentIndex];
    final bool? confirmed = await showDialog<bool>(
      context: context,
      builder: (BuildContext dialogContext) {
        return AlertDialog(
          backgroundColor: const Color(0xFF1C1C1E),
          title: const Text('항목 삭제'),
          content: Text(
            target.isVideo
                ? '앱 내 보관함에서 이 동영상을 삭제할까요?\n(아이폰 사진 앱에 저장된 복사본은 유지됩니다.)'
                : '앱 내 보관함에서 이 사진을 삭제할까요?\n(아이폰 사진 앱에 저장된 복사본은 유지됩니다.)',
          ),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('취소'),
            ),
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              style: TextButton.styleFrom(foregroundColor: Colors.redAccent),
              child: const Text('삭제'),
            ),
          ],
        );
      },
    );

    if (confirmed != true) {
      return;
    }

    await widget.storageService.deleteMedia(target);
    _hasChanges = true;

    if (!mounted) {
      return;
    }

    setState(() {
      _items.removeAt(_currentIndex);
      if (_items.isEmpty) {
        Navigator.of(context).pop(true);
        return;
      }
      if (_currentIndex >= _items.length) {
        _currentIndex = _items.length - 1;
      }
    });
  }

  String _formatDate(DateTime dt) {
    final String month = dt.month.toString().padLeft(2, '0');
    final String day = dt.day.toString().padLeft(2, '0');
    final String hour = dt.hour.toString().padLeft(2, '0');
    final String minute = dt.minute.toString().padLeft(2, '0');
    return '$month/$day $hour:$minute';
  }

  @override
  Widget build(BuildContext context) {
    final CapturedMedia? current =
        _items.isNotEmpty ? _items[_currentIndex] : null;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (bool didPop, Object? result) {
        if (!didPop) {
          Navigator.of(context).pop(_hasChanges);
        }
      },
      child: Scaffold(
        backgroundColor: Colors.black,
        appBar: AppBar(
          backgroundColor: Colors.black,
          foregroundColor: Colors.white,
          leading: IconButton(
            onPressed: () => Navigator.of(context).pop(_hasChanges),
            icon: const Icon(Icons.arrow_back_ios_new_rounded),
          ),
          title: current == null
              ? const Text('미리보기')
              : Column(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Text(
                      '${_currentIndex + 1} / ${_items.length}',
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    Text(
                      _formatDate(current.createdAt),
                      style: const TextStyle(
                        fontSize: 12,
                        color: Colors.white60,
                      ),
                    ),
                  ],
                ),
          centerTitle: true,
          actions: <Widget>[
            IconButton(
              onPressed: _openPhotosApp,
              tooltip: '사진 앱 열기',
              icon: const Icon(Icons.photo_library_outlined),
            ),
            IconButton(
              onPressed: _deleteCurrent,
              tooltip: '삭제',
              icon: const Icon(Icons.delete_outline_rounded),
            ),
          ],
        ),
        body: _items.isEmpty
            ? const SizedBox.shrink()
            : PageView.builder(
                controller: _pageController,
                itemCount: _items.length,
                onPageChanged: (int index) {
                  setState(() {
                    _currentIndex = index;
                  });
                },
                itemBuilder: (BuildContext context, int index) {
                  final CapturedMedia media = _items[index];
                  if (media.isVideo) {
                    return _VideoPreviewPage(
                      key: ValueKey<String>(media.filePath),
                      media: media,
                      isActive: index == _currentIndex,
                    );
                  }
                  return Center(
                    child: InteractiveViewer(
                      minScale: 1.0,
                      maxScale: 4.0,
                      child: Image.file(
                        File(media.filePath),
                        fit: BoxFit.contain,
                        errorBuilder:
                            (
                              BuildContext context,
                              Object error,
                              StackTrace? stackTrace,
                            ) {
                              return const Icon(
                                Icons.broken_image_outlined,
                                color: Colors.white54,
                                size: 48,
                              );
                            },
                      ),
                    ),
                  );
                },
              ),
      ),
    );
  }
}

class _VideoPreviewPage extends StatefulWidget {
  const _VideoPreviewPage({
    super.key,
    required this.media,
    required this.isActive,
  });

  final CapturedMedia media;
  final bool isActive;

  @override
  State<_VideoPreviewPage> createState() => _VideoPreviewPageState();
}

class _VideoPreviewPageState extends State<_VideoPreviewPage> {
  VideoPlayerController? _controller;
  bool _hasError = false;

  @override
  void initState() {
    super.initState();
    _initPlayer();
  }

  @override
  void didUpdateWidget(covariant _VideoPreviewPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.isActive &&
        _controller != null &&
        _controller!.value.isPlaying) {
      _controller!.pause();
    }
  }

  Future<void> _initPlayer() async {
    final VideoPlayerController controller = VideoPlayerController.file(
      File(widget.media.filePath),
    );
    try {
      await controller.initialize();
      await controller.setLooping(true);
      if (!mounted) {
        await controller.dispose();
        return;
      }
      controller.addListener(_onPlayerUpdated);
      setState(() {
        _controller = controller;
      });
    } catch (_) {
      await controller.dispose();
      if (mounted) {
        setState(() {
          _hasError = true;
        });
      }
    }
  }

  void _onPlayerUpdated() {
    if (mounted) {
      setState(() {});
    }
  }

  @override
  void dispose() {
    _controller?.removeListener(_onPlayerUpdated);
    _controller?.dispose();
    super.dispose();
  }

  void _togglePlayPause() {
    final VideoPlayerController? controller = _controller;
    if (controller == null || !controller.value.isInitialized) {
      return;
    }
    if (controller.value.isPlaying) {
      controller.pause();
    } else {
      controller.play();
    }
  }

  String _formatDuration(Duration duration) {
    final int minutes = duration.inMinutes;
    final int seconds = duration.inSeconds.remainder(60);
    return '${minutes.toString().padLeft(2, '0')}:${seconds.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    if (_hasError) {
      return const Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Icon(Icons.error_outline, color: Colors.white54, size: 48),
            SizedBox(height: 12),
            Text(
              '동영상을 재생할 수 없습니다.',
              style: TextStyle(color: Colors.white70),
            ),
          ],
        ),
      );
    }

    final VideoPlayerController? controller = _controller;
    if (controller == null || !controller.value.isInitialized) {
      return Center(
        child: Stack(
          alignment: Alignment.center,
          children: <Widget>[
            if (widget.media.thumbnailPath != null)
              Image.file(
                File(widget.media.thumbnailPath!),
                fit: BoxFit.contain,
              ),
            const CircularProgressIndicator(color: Colors.white),
          ],
        ),
      );
    }

    final VideoPlayerValue value = controller.value;
    final bool isPlaying = value.isPlaying;

    return Stack(
      alignment: Alignment.center,
      children: <Widget>[
        GestureDetector(
          onTap: _togglePlayPause,
          behavior: HitTestBehavior.opaque,
          child: Center(
            child: AspectRatio(
              aspectRatio: value.aspectRatio > 0 ? value.aspectRatio : 9 / 16,
              child: VideoPlayer(controller),
            ),
          ),
        ),
        if (!isPlaying)
          IgnorePointer(
            child: Container(
              width: 68,
              height: 68,
              decoration: const BoxDecoration(
                color: Colors.black54,
                shape: BoxShape.circle,
              ),
              child: const Icon(
                Icons.play_arrow_rounded,
                color: Colors.white,
                size: 44,
              ),
            ),
          ),
        Positioned(
          left: 16,
          right: 16,
          bottom: 24,
          child: SafeArea(
            top: false,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(
                color: Colors.black54,
                borderRadius: BorderRadius.circular(14),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  VideoProgressIndicator(
                    controller,
                    allowScrubbing: true,
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    colors: const VideoProgressColors(
                      playedColor: Colors.white,
                      bufferedColor: Colors.white38,
                      backgroundColor: Colors.white24,
                    ),
                  ),
                  Row(
                    children: <Widget>[
                      IconButton(
                        onPressed: _togglePlayPause,
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints(),
                        icon: Icon(
                          isPlaying
                              ? Icons.pause_rounded
                              : Icons.play_arrow_rounded,
                          color: Colors.white,
                          size: 28,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Text(
                        '${_formatDuration(value.position)} / ${_formatDuration(value.duration)}',
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 13,
                          fontFeatures: <FontFeature>[
                            FontFeature.tabularFigures(),
                          ],
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}
