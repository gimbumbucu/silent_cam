import 'dart:async';
import 'dart:io';

import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:gal/gal.dart';
import 'package:material_ui/material_ui.dart';

import '../models/captured_media.dart';
import '../services/frame_processor.dart';
import '../services/media_storage_service.dart';
import 'gallery_screen.dart';

enum _CaptureMode {
  photo,
  video,
}

enum _CameraFlashOption {
  off,
  on,
  torch,
}

class CameraScreen extends StatefulWidget {
  const CameraScreen({super.key});

  @override
  State<CameraScreen> createState() => _CameraScreenState();
}

class _CameraScreenState extends State<CameraScreen>
    with WidgetsBindingObserver {
  static const List<int> _timerOptions = <int>[0, 3, 5, 10];

  final MediaStorageService _storageService = MediaStorageService();

  List<CameraDescription> _cameras = const <CameraDescription>[];
  CameraController? _controller;
  int _selectedCameraIndex = 0;
  _CaptureMode _captureMode = _CaptureMode.photo;
  _CameraFlashOption _flashOption = _CameraFlashOption.off;
  int _timerSeconds = 0;
  int _countdownRemaining = 0;
  CapturedMedia? _latestMedia;

  bool _isInitializing = true;
  bool _isSwitching = false;
  bool _isCapturing = false;
  bool _isRecordingVideo = false;
  bool _isVideoBusy = false;
  bool _isGalleryOpen = false;
  bool _captureRequested = false;
  bool _showFlash = false;
  bool _showFrontLight = false;
  int _recordingSeconds = 0;
  String? _errorMessage;

  Timer? _flashTimer;
  Timer? _recordingTimer;
  Timer? _countdownTimer;
  Completer<FrameCaptureData?>? _frameCompleter;
  FrameCaptureData? _pendingVideoThumbnailFrame;

  bool get _isCountingDown => _countdownRemaining > 0;

  bool get _isFrontCamera {
    final CameraController? controller = _controller;
    if (controller == null) {
      return false;
    }
    return controller.description.lensDirection == CameraLensDirection.front;
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _refreshLatestMedia();
    _initializeCameras();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _flashTimer?.cancel();
    _recordingTimer?.cancel();
    _countdownTimer?.cancel();
    _completePendingFrame(null);
    _disposeController();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused) {
      _handleAppPaused();
    } else if (state == AppLifecycleState.resumed) {
      if (_isGalleryOpen) {
        return;
      }
      if (_cameras.isNotEmpty) {
        _setupCameraController(_cameras[_selectedCameraIndex]);
      } else {
        _initializeCameras();
      }
    }
  }

  Future<void> _handleAppPaused() async {
    _cancelCountdown();
    if (_isRecordingVideo) {
      await _stopVideoRecording(restartStream: false);
    }
    await _disposeController();
  }

  Future<void> _refreshLatestMedia() async {
    try {
      final List<CapturedMedia> items = await _storageService.loadAll();
      if (!mounted) {
        return;
      }
      setState(() {
        _latestMedia = items.isNotEmpty ? items.first : null;
      });
    } catch (_) {}
  }

  Future<void> _initializeCameras() async {
    if (mounted) {
      setState(() {
        _isInitializing = true;
        _errorMessage = null;
      });
    }

    try {
      final List<CameraDescription> available = await availableCameras();
      final List<CameraDescription> filtered = _pickPrimaryCameras(available);
      if (filtered.isEmpty) {
        if (mounted) {
          setState(() {
            _isInitializing = false;
            _errorMessage = '사용 가능한 카메라를 찾을 수 없습니다.';
          });
        }
        return;
      }

      _cameras = filtered;
      final int backIndex = _cameras.indexWhere(
        (CameraDescription camera) =>
            camera.lensDirection == CameraLensDirection.back,
      );
      _selectedCameraIndex = backIndex >= 0 ? backIndex : 0;

      await _setupCameraController(_cameras[_selectedCameraIndex]);
    } on CameraException catch (e) {
      if (mounted) {
        setState(() {
          _isInitializing = false;
          _errorMessage = e.description ?? '카메라를 초기화할 수 없습니다.';
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _isInitializing = false;
          _errorMessage = '카메라를 시작하는 중 오류가 발생했습니다.';
        });
      }
    }
  }

  List<CameraDescription> _pickPrimaryCameras(
    List<CameraDescription> cameras,
  ) {
    final List<CameraDescription> result = <CameraDescription>[];
    CameraDescription? backCamera;
    CameraDescription? frontCamera;

    for (final CameraDescription camera in cameras) {
      if (camera.lensDirection == CameraLensDirection.back &&
          backCamera == null) {
        backCamera = camera;
      } else if (camera.lensDirection == CameraLensDirection.front &&
          frontCamera == null) {
        frontCamera = camera;
      }
    }

    if (backCamera != null) {
      result.add(backCamera);
    }
    if (frontCamera != null) {
      result.add(frontCamera);
    }
    if (result.isEmpty) {
      return cameras;
    }
    return result;
  }

  Future<void> _setHardwareFlashMode(
    CameraController controller,
    FlashMode mode,
  ) async {
    if (controller.description.lensDirection == CameraLensDirection.front) {
      return;
    }
    try {
      await controller.setFlashMode(mode);
    } catch (_) {}
  }

  Future<void> _applyPersistentFlashState(CameraController controller) async {
    if (controller.description.lensDirection == CameraLensDirection.front) {
      if (mounted) {
        setState(() {
          _showFrontLight = _flashOption == _CameraFlashOption.torch;
        });
      }
      return;
    }

    if (mounted && _showFrontLight) {
      setState(() {
        _showFrontLight = false;
      });
    }

    if (_flashOption == _CameraFlashOption.torch) {
      await _setHardwareFlashMode(controller, FlashMode.torch);
    } else {
      await _setHardwareFlashMode(controller, FlashMode.off);
    }
  }

  Future<void> _disposeController() async {
    final CameraController? controller = _controller;
    _controller = null;
    _captureRequested = false;
    _completePendingFrame(null);

    if (controller == null) {
      return;
    }

    await _setHardwareFlashMode(controller, FlashMode.off);

    try {
      if (controller.value.isStreamingImages) {
        await controller.stopImageStream();
      }
    } catch (_) {}

    try {
      await controller.dispose();
    } catch (_) {}
  }

  Future<void> _setupCameraController(CameraDescription description) async {
    await _disposeController();

    final CameraController controller = CameraController(
      description,
      ResolutionPreset.veryHigh,
      enableAudio: false,
      imageFormatGroup: ImageFormatGroup.bgra8888,
    );

    try {
      await controller.initialize();
      await controller.startImageStream(_onCameraImage);
      await _applyPersistentFlashState(controller);

      if (!mounted) {
        await _setHardwareFlashMode(controller, FlashMode.off);
        await controller.stopImageStream();
        await controller.dispose();
        return;
      }

      setState(() {
        _controller = controller;
        _isInitializing = false;
        _isSwitching = false;
        _errorMessage = null;
      });
    } on CameraException catch (e) {
      await controller.dispose();
      if (mounted) {
        setState(() {
          _isInitializing = false;
          _isSwitching = false;
          _errorMessage = e.description ?? '카메라 권한 또는 초기화에 실패했습니다.';
        });
      }
    } catch (_) {
      await controller.dispose();
      if (mounted) {
        setState(() {
          _isInitializing = false;
          _isSwitching = false;
          _errorMessage = '카메라 스트림을 시작할 수 없습니다.';
        });
      }
    }
  }

  void _completePendingFrame(FrameCaptureData? data) {
    final Completer<FrameCaptureData?>? completer = _frameCompleter;
    _frameCompleter = null;
    if (completer != null && !completer.isCompleted) {
      completer.complete(data);
    }
  }

  FrameCaptureData? _extractFrameData(CameraImage image) {
    final CameraController? controller = _controller;
    if (controller == null || image.planes.isEmpty) {
      return null;
    }

    final Plane plane = image.planes.first;
    return FrameCaptureData(
      bytes: Uint8List.fromList(plane.bytes),
      width: image.width,
      height: image.height,
      bytesPerRow: plane.bytesPerRow,
      lensDirection: controller.description.lensDirection,
      sensorOrientation: controller.description.sensorOrientation,
      deviceOrientation: controller.value.deviceOrientation,
    );
  }

  void _onCameraImage(CameraImage image) {
    if (_frameCompleter != null && !_frameCompleter!.isCompleted) {
      _completePendingFrame(_extractFrameData(image));
    }

    if (!_captureRequested) {
      return;
    }
    _captureRequested = false;

    final FrameCaptureData? captureData = _extractFrameData(image);
    if (captureData == null) {
      if (mounted) {
        setState(() {
          _isCapturing = false;
        });
      }
      return;
    }

    unawaited(_saveCapturedFrame(captureData));
  }

  Future<FrameCaptureData?> _grabSingleStreamFrame() async {
    final CameraController? controller = _controller;
    if (controller == null || !controller.value.isStreamingImages) {
      return null;
    }

    final Completer<FrameCaptureData?> completer =
        Completer<FrameCaptureData?>();
    _frameCompleter = completer;

    try {
      return await completer.future.timeout(
        const Duration(milliseconds: 350),
        onTimeout: () {
          _completePendingFrame(null);
          return null;
        },
      );
    } catch (_) {
      _completePendingFrame(null);
      return null;
    }
  }

  Future<void> _saveCapturedFrame(FrameCaptureData captureData) async {
    try {
      final Uint8List jpegBytes = await compute(
        processCapturedFrame,
        captureData,
      );
      final CapturedMedia savedMedia = await _storageService.savePhoto(
        jpegBytes,
      );
      final String fileName =
          'silent_cam_${DateTime.now().millisecondsSinceEpoch}';
      await Gal.putImageBytes(jpegBytes, name: fileName);
      if (mounted) {
        setState(() {
          _latestMedia = savedMedia;
        });
        _triggerFlashEffect();
      }
    } on GalException catch (e) {
      _showStatusSnackBar(e.type.message);
      await _refreshLatestMedia();
    } catch (_) {
      _showStatusSnackBar('사진을 저장하는 중 오류가 발생했습니다.');
    } finally {
      if (mounted) {
        setState(() {
          _isCapturing = false;
        });
      }
    }
  }

  void _onCycleFlashPressed() {
    if (_isSwitching || _isCapturing || _isVideoBusy || _isCountingDown) {
      return;
    }

    final List<_CameraFlashOption> values = _CameraFlashOption.values;
    final int nextIndex = (values.indexOf(_flashOption) + 1) % values.length;
    final _CameraFlashOption nextOption = values[nextIndex];

    setState(() {
      _flashOption = nextOption;
    });

    final CameraController? controller = _controller;
    if (controller != null && controller.value.isInitialized) {
      if (_isRecordingVideo && nextOption == _CameraFlashOption.on) {
        unawaited(_setHardwareFlashMode(controller, FlashMode.torch));
      } else {
        unawaited(_applyPersistentFlashState(controller));
      }
    }
  }

  void _onCycleTimerPressed() {
    if (_isRecordingVideo ||
        _isVideoBusy ||
        _isSwitching ||
        _isCapturing ||
        _isCountingDown) {
      return;
    }

    final int currentIndex = _timerOptions.indexOf(_timerSeconds);
    final int nextIndex = (currentIndex + 1) % _timerOptions.length;
    setState(() {
      _timerSeconds = _timerOptions[nextIndex];
    });
  }

  void _cancelCountdown() {
    _countdownTimer?.cancel();
    _countdownTimer = null;
    if (mounted && _countdownRemaining > 0) {
      setState(() {
        _countdownRemaining = 0;
      });
    }
  }

  void _startCountdown() {
    _countdownTimer?.cancel();
    setState(() {
      _countdownRemaining = _timerSeconds;
    });

    _countdownTimer = Timer.periodic(const Duration(seconds: 1), (Timer timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      if (_countdownRemaining <= 1) {
        timer.cancel();
        _countdownTimer = null;
        setState(() {
          _countdownRemaining = 0;
        });
        if (_captureMode == _CaptureMode.photo) {
          unawaited(_executePhotoCapture());
        } else {
          unawaited(_startVideoRecording());
        }
      } else {
        setState(() {
          _countdownRemaining -= 1;
        });
      }
    });
  }

  void _onShutterPressed() {
    if (_isCountingDown) {
      _cancelCountdown();
      return;
    }

    if (_captureMode == _CaptureMode.photo) {
      if (_timerSeconds > 0) {
        _startCountdown();
      } else {
        unawaited(_executePhotoCapture());
      }
    } else {
      if (_isRecordingVideo) {
        unawaited(_stopVideoRecording(restartStream: true));
      } else if (_timerSeconds > 0) {
        _startCountdown();
      } else {
        unawaited(_startVideoRecording());
      }
    }
  }

  Future<void> _executePhotoCapture() async {
    final CameraController? controller = _controller;
    if (_isCapturing ||
        _isSwitching ||
        _isRecordingVideo ||
        _isVideoBusy ||
        controller == null ||
        !controller.value.isInitialized ||
        !controller.value.isStreamingImages) {
      return;
    }

    setState(() {
      _isCapturing = true;
    });

    final bool needsPulseFlash = _flashOption == _CameraFlashOption.on;
    final bool isFront = _isFrontCamera;

    if (needsPulseFlash) {
      if (isFront) {
        if (mounted) {
          setState(() {
            _showFrontLight = true;
          });
        }
        await Future<void>.delayed(const Duration(milliseconds: 280));
      } else {
        await _setHardwareFlashMode(controller, FlashMode.torch);
        await Future<void>.delayed(const Duration(milliseconds: 280));
      }

      final FrameCaptureData? frame = await _grabSingleStreamFrame();

      if (isFront) {
        if (mounted) {
          setState(() {
            _showFrontLight = false;
          });
        }
      } else {
        await _setHardwareFlashMode(controller, FlashMode.off);
      }

      if (frame != null) {
        await _saveCapturedFrame(frame);
      } else if (mounted) {
        setState(() {
          _isCapturing = false;
        });
      }
      return;
    }

    _captureRequested = true;
  }

  Future<void> _startVideoRecording() async {
    final CameraController? controller = _controller;
    if (controller == null || !controller.value.isInitialized || _isVideoBusy) {
      return;
    }

    setState(() {
      _isVideoBusy = true;
    });

    try {
      if (_flashOption == _CameraFlashOption.on && !_isFrontCamera) {
        await _setHardwareFlashMode(controller, FlashMode.torch);
        await Future<void>.delayed(const Duration(milliseconds: 120));
      } else if (_flashOption == _CameraFlashOption.on && _isFrontCamera) {
        if (mounted) {
          setState(() {
            _showFrontLight = true;
          });
        }
      }

      _pendingVideoThumbnailFrame = await _grabSingleStreamFrame();
      if (controller.value.isStreamingImages) {
        await controller.stopImageStream();
      }
      await controller.startVideoRecording();

      if (!mounted) {
        return;
      }

      _recordingTimer?.cancel();
      setState(() {
        _isRecordingVideo = true;
        _isVideoBusy = false;
        _recordingSeconds = 0;
      });
      _recordingTimer = Timer.periodic(const Duration(seconds: 1), (_) {
        if (mounted && _isRecordingVideo) {
          setState(() {
            _recordingSeconds += 1;
          });
        }
      });
    } on CameraException catch (e) {
      _pendingVideoThumbnailFrame = null;
      await _applyPersistentFlashState(controller);
      await _ensureImageStreamRunning(controller);
      if (mounted) {
        setState(() {
          _isRecordingVideo = false;
          _isVideoBusy = false;
        });
        _showStatusSnackBar(e.description ?? '동영상 녹화를 시작할 수 없습니다.');
      }
    } catch (_) {
      _pendingVideoThumbnailFrame = null;
      await _applyPersistentFlashState(controller);
      await _ensureImageStreamRunning(controller);
      if (mounted) {
        setState(() {
          _isRecordingVideo = false;
          _isVideoBusy = false;
        });
        _showStatusSnackBar('동영상 녹화를 시작하는 중 오류가 발생했습니다.');
      }
    }
  }

  Future<void> _stopVideoRecording({required bool restartStream}) async {
    final CameraController? controller = _controller;
    _recordingTimer?.cancel();
    _recordingTimer = null;

    if (controller == null || !controller.value.isRecordingVideo) {
      if (mounted) {
        setState(() {
          _isRecordingVideo = false;
          _isVideoBusy = false;
          _recordingSeconds = 0;
        });
      }
      return;
    }

    if (mounted) {
      setState(() {
        _isVideoBusy = true;
      });
    }

    final FrameCaptureData? thumbFrame = _pendingVideoThumbnailFrame;
    _pendingVideoThumbnailFrame = null;

    try {
      final XFile recordedFile = await controller.stopVideoRecording();

      if (_flashOption == _CameraFlashOption.on) {
        await _applyPersistentFlashState(controller);
      }

      Uint8List? thumbnailBytes;
      if (thumbFrame != null) {
        try {
          thumbnailBytes = await compute(processCapturedFrame, thumbFrame);
        } catch (_) {}
      }

      final CapturedMedia savedMedia = await _storageService.saveVideo(
        recordedFile.path,
        thumbnailBytes: thumbnailBytes,
      );

      try {
        await Gal.putVideo(savedMedia.filePath);
      } on GalException catch (e) {
        _showStatusSnackBar(e.type.message);
      }

      try {
        final File tempFile = File(recordedFile.path);
        if (await tempFile.exists()) {
          await tempFile.delete();
        }
      } catch (_) {}

      if (mounted) {
        setState(() {
          _latestMedia = savedMedia;
          _isRecordingVideo = false;
          _recordingSeconds = 0;
        });
        _triggerFlashEffect();
      }
    } on CameraException catch (e) {
      if (mounted) {
        setState(() {
          _isRecordingVideo = false;
          _recordingSeconds = 0;
        });
        _showStatusSnackBar(e.description ?? '동영상 저장에 실패했습니다.');
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _isRecordingVideo = false;
          _recordingSeconds = 0;
        });
        _showStatusSnackBar('동영상을 저장하는 중 오류가 발생했습니다.');
      }
    } finally {
      if (restartStream && mounted && _controller == controller) {
        await _ensureImageStreamRunning(controller);
      }
      if (mounted) {
        setState(() {
          _isVideoBusy = false;
        });
      }
    }
  }

  Future<void> _ensureImageStreamRunning(CameraController controller) async {
    try {
      if (controller.value.isInitialized &&
          !controller.value.isStreamingImages &&
          !controller.value.isRecordingVideo) {
        await controller.startImageStream(_onCameraImage);
      }
    } catch (_) {}
  }

  Future<void> _onSwitchCameraPressed() async {
    if (_cameras.length < 2 ||
        _isSwitching ||
        _isCapturing ||
        _isRecordingVideo ||
        _isVideoBusy ||
        _isCountingDown) {
      return;
    }

    setState(() {
      _isSwitching = true;
    });

    _selectedCameraIndex = (_selectedCameraIndex + 1) % _cameras.length;
    await _setupCameraController(_cameras[_selectedCameraIndex]);
  }

  Future<void> _onGalleryPressed() async {
    if (_isRecordingVideo ||
        _isVideoBusy ||
        _isSwitching ||
        _isCapturing ||
        _isCountingDown) {
      return;
    }

    _isGalleryOpen = true;
    final CameraController? controller = _controller;
    if (controller != null) {
      await _setHardwareFlashMode(controller, FlashMode.off);
      if (controller.value.isStreamingImages) {
        try {
          await controller.stopImageStream();
        } catch (_) {}
      }
    }

    if (!mounted) {
      _isGalleryOpen = false;
      return;
    }

    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (BuildContext context) => GalleryScreen(
          storageService: _storageService,
        ),
      ),
    );

    _isGalleryOpen = false;
    await _refreshLatestMedia();

    if (!mounted) {
      return;
    }
    if (_controller != null && _controller!.value.isInitialized) {
      await _applyPersistentFlashState(_controller!);
      await _ensureImageStreamRunning(_controller!);
    } else if (_cameras.isNotEmpty) {
      await _setupCameraController(_cameras[_selectedCameraIndex]);
    }
  }

  void _triggerFlashEffect() {
    _flashTimer?.cancel();
    setState(() {
      _showFlash = true;
    });
    _flashTimer = Timer(const Duration(milliseconds: 120), () {
      if (mounted) {
        setState(() {
          _showFlash = false;
        });
      }
    });
  }

  void _showStatusSnackBar(String message) {
    if (!mounted) {
      return;
    }
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(message),
          behavior: SnackBarBehavior.floating,
          backgroundColor: Colors.black87,
        ),
      );
  }

  String _formatRecordingDuration(int totalSeconds) {
    final int minutes = totalSeconds ~/ 60;
    final int seconds = totalSeconds % 60;
    return '${minutes.toString().padLeft(2, '0')}:${seconds.toString().padLeft(2, '0')}';
  }

  IconData _flashIcon() {
    switch (_flashOption) {
      case _CameraFlashOption.off:
        return Icons.flash_off_rounded;
      case _CameraFlashOption.on:
        return Icons.flash_on_rounded;
      case _CameraFlashOption.torch:
        return Icons.flashlight_on_rounded;
    }
  }

  String _flashLabel() {
    switch (_flashOption) {
      case _CameraFlashOption.off:
        return '끔';
      case _CameraFlashOption.on:
        return '플래시';
      case _CameraFlashOption.torch:
        return '조명';
    }
  }

  Widget _buildCameraPreview() {
    final CameraController? controller = _controller;
    if (controller == null || !controller.value.isInitialized) {
      return const SizedBox.expand(
        child: ColoredBox(color: Colors.black),
      );
    }

    final Size? previewSize = controller.value.previewSize;
    if (previewSize == null) {
      return const SizedBox.expand(
        child: ColoredBox(color: Colors.black),
      );
    }

    final Size screenSize = MediaQuery.sizeOf(context);
    final bool isPortraitScreen = screenSize.height >= screenSize.width;
    final double previewWidth =
        isPortraitScreen ? previewSize.height : previewSize.width;
    final double previewHeight =
        isPortraitScreen ? previewSize.width : previewSize.height;

    return SizedBox.expand(
      child: FittedBox(
        fit: BoxFit.cover,
        clipBehavior: Clip.hardEdge,
        child: SizedBox(
          width: previewWidth,
          height: previewHeight,
          child: CameraPreview(controller),
        ),
      ),
    );
  }

  Widget _buildTopControls() {
    final bool flashActive = _flashOption != _CameraFlashOption.off;
    final bool timerActive = _timerSeconds > 0;
    final bool canToggleFlash =
        !_isSwitching && !_isCapturing && !_isVideoBusy && !_isCountingDown;
    final bool canToggleTimer =
        !_isRecordingVideo &&
        !_isVideoBusy &&
        !_isSwitching &&
        !_isCapturing &&
        !_isCountingDown;

    return SafeArea(
      bottom: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: <Widget>[
            _buildTopPillButton(
              icon: _flashIcon(),
              label: _flashLabel(),
              active: flashActive,
              enabled: canToggleFlash,
              onTap: _onCycleFlashPressed,
            ),
            if (_isRecordingVideo)
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 6,
                ),
                decoration: BoxDecoration(
                  color: Colors.black54,
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Container(
                      width: 8,
                      height: 8,
                      decoration: const BoxDecoration(
                        color: Colors.redAccent,
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      _formatRecordingDuration(_recordingSeconds),
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        fontFeatures: <FontFeature>[
                          FontFeature.tabularFigures(),
                        ],
                      ),
                    ),
                  ],
                ),
              )
            else
              const SizedBox.shrink(),
            _buildTopPillButton(
              icon: timerActive
                  ? Icons.timer_rounded
                  : Icons.timer_off_outlined,
              label: timerActive ? '$_timerSeconds초' : '타이머',
              active: timerActive,
              enabled: canToggleTimer,
              onTap: _onCycleTimerPressed,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTopPillButton({
    required IconData icon,
    required String label,
    required bool active,
    required bool enabled,
    required VoidCallback onTap,
  }) {
    final Color foreground = active
        ? const Color(0xFFFFD60A)
        : (enabled ? Colors.white : Colors.white38);

    return GestureDetector(
      onTap: enabled ? onTap : null,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: Colors.black45,
          borderRadius: BorderRadius.circular(20),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Icon(icon, color: foreground, size: 18),
            const SizedBox(width: 5),
            Text(
              label,
              style: TextStyle(
                color: foreground,
                fontSize: 13,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildCountdownOverlay() {
    if (!_isCountingDown) {
      return const SizedBox.shrink();
    }

    return IgnorePointer(
      child: Center(
        child: Container(
          width: 120,
          height: 120,
          decoration: const BoxDecoration(
            color: Colors.black45,
            shape: BoxShape.circle,
          ),
          alignment: Alignment.center,
          child: Text(
            '$_countdownRemaining',
            style: const TextStyle(
              color: Colors.white,
              fontSize: 64,
              fontWeight: FontWeight.bold,
              fontFeatures: <FontFeature>[
                FontFeature.tabularFigures(),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildErrorView() {
    return ColoredBox(
      color: Colors.black,
      child: Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              const Icon(
                Icons.camera_alt_outlined,
                color: Colors.white70,
                size: 56,
              ),
              const SizedBox(height: 16),
              Text(
                _errorMessage ?? '카메라를 사용할 수 없습니다.',
                textAlign: TextAlign.center,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 16,
                ),
              ),
              const SizedBox(height: 24),
              FilledButton(
                onPressed: _initializeCameras,
                style: FilledButton.styleFrom(
                  backgroundColor: Colors.white,
                  foregroundColor: Colors.black,
                ),
                child: const Text('다시 시도'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildModeSelector() {
    final bool canChangeMode =
        !_isRecordingVideo &&
        !_isVideoBusy &&
        !_isCapturing &&
        !_isSwitching &&
        !_isCountingDown;

    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: Colors.black45,
        borderRadius: BorderRadius.circular(24),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          _buildModeChip(
            label: '사진',
            selected: _captureMode == _CaptureMode.photo,
            enabled: canChangeMode,
            onTap: () {
              setState(() {
                _captureMode = _CaptureMode.photo;
              });
            },
          ),
          _buildModeChip(
            label: '동영상',
            selected: _captureMode == _CaptureMode.video,
            enabled: canChangeMode,
            onTap: () {
              setState(() {
                _captureMode = _CaptureMode.video;
              });
            },
          ),
        ],
      ),
    );
  }

  Widget _buildModeChip({
    required String label,
    required bool selected,
    required bool enabled,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      onTap: enabled ? onTap : null,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 7),
        decoration: BoxDecoration(
          color: selected ? Colors.white : Colors.transparent,
          borderRadius: BorderRadius.circular(20),
        ),
        child: Text(
          label,
          style: TextStyle(
            color: selected ? Colors.black : Colors.white70,
            fontSize: 13,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    );
  }

  Widget _buildGalleryThumbnailButton() {
    final bool canOpen =
        !_isRecordingVideo &&
        !_isVideoBusy &&
        !_isSwitching &&
        !_isCapturing &&
        !_isCountingDown;
    final CapturedMedia? latest = _latestMedia;
    final String? previewPath = latest?.previewImagePath;

    return GestureDetector(
      onTap: canOpen ? _onGalleryPressed : null,
      child: Opacity(
        opacity: canOpen ? 1.0 : 0.45,
        child: Container(
          width: 52,
          height: 52,
          decoration: BoxDecoration(
            color: Colors.black45,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: Colors.white54,
              width: 1.5,
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: latest == null
              ? const Icon(
                  Icons.photo_library_outlined,
                  color: Colors.white,
                  size: 24,
                )
              : Stack(
                  fit: StackFit.expand,
                  children: <Widget>[
                    if (previewPath != null)
                      Image.file(
                        File(previewPath),
                        fit: BoxFit.cover,
                        cacheWidth: 160,
                        errorBuilder:
                            (
                              BuildContext context,
                              Object error,
                              StackTrace? stackTrace,
                            ) {
                              return const Icon(
                                Icons.photo_library_outlined,
                                color: Colors.white,
                                size: 24,
                              );
                            },
                      )
                    else
                      const Icon(
                        Icons.videocam_rounded,
                        color: Colors.white,
                        size: 24,
                      ),
                    if (latest.isVideo)
                      const Align(
                        alignment: Alignment.bottomRight,
                        child: Padding(
                          padding: EdgeInsets.all(3),
                          child: Icon(
                            Icons.play_circle_fill_rounded,
                            color: Colors.white,
                            size: 16,
                          ),
                        ),
                      ),
                  ],
                ),
        ),
      ),
    );
  }

  Widget _buildShutterButton() {
    final bool isVideoMode = _captureMode == _CaptureMode.video;
    final bool canInteract =
        _isCountingDown ||
        (_controller != null &&
            _controller!.value.isInitialized &&
            !_isSwitching &&
            !_isCapturing &&
            !_isVideoBusy);

    final double innerSize = _isCountingDown
        ? 62
        : isVideoMode
        ? (_isRecordingVideo ? 32 : 62)
        : (_isCapturing ? 52 : 62);
    final BorderRadius innerRadius = BorderRadius.circular(
      !_isCountingDown && isVideoMode && _isRecordingVideo ? 8 : 31,
    );
    final Color innerColor = _isCountingDown
        ? Colors.black54
        : isVideoMode
        ? Colors.redAccent
        : (_isCapturing ? Colors.white70 : Colors.white);

    return GestureDetector(
      onTap: canInteract ? _onShutterPressed : null,
      child: Container(
        width: 78,
        height: 78,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          border: Border.all(
            color: Colors.white,
            width: 4,
          ),
        ),
        alignment: Alignment.center,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          width: innerSize,
          height: innerSize,
          decoration: BoxDecoration(
            color: innerColor,
            borderRadius: innerRadius,
          ),
          alignment: Alignment.center,
          child: _isCountingDown
              ? const Icon(
                  Icons.close_rounded,
                  color: Colors.white,
                  size: 32,
                )
              : null,
        ),
      ),
    );
  }

  Widget _buildBottomControls() {
    final bool canSwitch =
        _cameras.length > 1 &&
        !_isSwitching &&
        !_isCapturing &&
        !_isRecordingVideo &&
        !_isVideoBusy &&
        !_isCountingDown;

    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(32, 0, 32, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            _buildModeSelector(),
            const SizedBox(height: 18),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              crossAxisAlignment: CrossAxisAlignment.center,
              children: <Widget>[
                _buildGalleryThumbnailButton(),
                _buildShutterButton(),
                SizedBox(
                  width: 52,
                  height: 52,
                  child: Material(
                    color: Colors.black45,
                    shape: const CircleBorder(),
                    clipBehavior: Clip.antiAlias,
                    child: IconButton(
                      onPressed: canSwitch ? _onSwitchCameraPressed : null,
                      icon: Icon(
                        Icons.flip_camera_ios_rounded,
                        color: canSwitch ? Colors.white : Colors.white38,
                        size: 26,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: Scaffold(
        backgroundColor: Colors.black,
        body: Stack(
          fit: StackFit.expand,
          children: <Widget>[
            if (_errorMessage != null)
              _buildErrorView()
            else if (_isInitializing)
              const Center(
                child: CircularProgressIndicator(color: Colors.white),
              )
            else
              _buildCameraPreview(),
            if (_showFrontLight)
              const IgnorePointer(
                child: ColoredBox(color: Color(0xCCFFFFFF)),
              ),
            if (_errorMessage == null && !_isInitializing)
              Align(
                alignment: Alignment.topCenter,
                child: _buildTopControls(),
              ),
            if (_errorMessage == null && !_isInitializing)
              _buildCountdownOverlay(),
            if (_errorMessage == null && !_isInitializing)
              Align(
                alignment: Alignment.bottomCenter,
                child: _buildBottomControls(),
              ),
            IgnorePointer(
              child: AnimatedOpacity(
                opacity: _showFlash ? 0.75 : 0.0,
                duration: const Duration(milliseconds: 140),
                curve: Curves.easeOut,
                child: const ColoredBox(color: Colors.white),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
