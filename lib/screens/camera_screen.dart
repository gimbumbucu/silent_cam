import 'dart:async';

import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:gal/gal.dart';
import 'package:material_ui/material_ui.dart';

import '../services/frame_processor.dart';

class CameraScreen extends StatefulWidget {
  const CameraScreen({super.key});

  @override
  State<CameraScreen> createState() => _CameraScreenState();
}

class _CameraScreenState extends State<CameraScreen>
    with WidgetsBindingObserver {
  List<CameraDescription> _cameras = const <CameraDescription>[];
  CameraController? _controller;
  int _selectedCameraIndex = 0;
  bool _isInitializing = true;
  bool _isSwitching = false;
  bool _isCapturing = false;
  bool _captureRequested = false;
  bool _showFlash = false;
  String? _errorMessage;
  Timer? _flashTimer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _initializeCameras();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _flashTimer?.cancel();
    _disposeController();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused) {
      _disposeController();
    } else if (state == AppLifecycleState.resumed) {
      if (_cameras.isNotEmpty) {
        _setupCameraController(_cameras[_selectedCameraIndex]);
      } else {
        _initializeCameras();
      }
    }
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

  Future<void> _disposeController() async {
    final CameraController? controller = _controller;
    _controller = null;
    _captureRequested = false;

    if (controller == null) {
      return;
    }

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

      if (!mounted) {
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

  void _onCameraImage(CameraImage image) {
    if (!_captureRequested) {
      return;
    }
    _captureRequested = false;

    final CameraController? controller = _controller;
    if (controller == null || image.planes.isEmpty) {
      if (mounted) {
        setState(() {
          _isCapturing = false;
        });
      }
      return;
    }

    final Plane plane = image.planes.first;
    final FrameCaptureData captureData = FrameCaptureData(
      bytes: Uint8List.fromList(plane.bytes),
      width: image.width,
      height: image.height,
      bytesPerRow: plane.bytesPerRow,
      lensDirection: controller.description.lensDirection,
      sensorOrientation: controller.description.sensorOrientation,
      deviceOrientation: controller.value.deviceOrientation,
    );

    unawaited(_saveCapturedFrame(captureData));
  }

  Future<void> _saveCapturedFrame(FrameCaptureData captureData) async {
    try {
      final Uint8List jpegBytes = await compute(
        processCapturedFrame,
        captureData,
      );
      final String fileName =
          'silent_cam_${DateTime.now().millisecondsSinceEpoch}';
      await Gal.putImageBytes(jpegBytes, name: fileName);
      if (mounted) {
        _triggerFlashEffect();
      }
    } on GalException catch (e) {
      _showErrorSnackBar(e.type.message);
    } catch (_) {
      _showErrorSnackBar('사진을 저장하는 중 오류가 발생했습니다.');
    } finally {
      if (mounted) {
        setState(() {
          _isCapturing = false;
        });
      }
    }
  }

  void _onCapturePressed() {
    final CameraController? controller = _controller;
    if (_isCapturing ||
        _isSwitching ||
        controller == null ||
        !controller.value.isInitialized ||
        !controller.value.isStreamingImages) {
      return;
    }

    setState(() {
      _isCapturing = true;
    });
    _captureRequested = true;
  }

  Future<void> _onSwitchCameraPressed() async {
    if (_cameras.length < 2 || _isSwitching || _isCapturing) {
      return;
    }

    setState(() {
      _isSwitching = true;
    });

    _selectedCameraIndex = (_selectedCameraIndex + 1) % _cameras.length;
    await _setupCameraController(_cameras[_selectedCameraIndex]);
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

  void _showErrorSnackBar(String message) {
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

  Widget _buildBottomControls() {
    final bool canSwitch = _cameras.length > 1 && !_isSwitching && !_isCapturing;
    final bool canCapture =
        _controller != null &&
        _controller!.value.isInitialized &&
        !_isSwitching &&
        !_isCapturing;

    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(32, 0, 32, 28),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: <Widget>[
            const SizedBox(width: 52, height: 52),
            GestureDetector(
              onTap: canCapture ? _onCapturePressed : null,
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
                  duration: const Duration(milliseconds: 100),
                  width: _isCapturing ? 52 : 62,
                  height: _isCapturing ? 52 : 62,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: _isCapturing ? Colors.white70 : Colors.white,
                  ),
                ),
              ),
            ),
            SizedBox(
              width: 52,
              height: 52,
              child: Material(
                color: Colors.black45,
                shape: const CircleBorder(),
                clipBehavior: Clip.antiAlias,
                child: IconButton(
                  onPressed: canSwitch ? _onSwitchCameraPressed : null,
                  icon: const Icon(
                    Icons.flip_camera_ios_rounded,
                    color: Colors.white,
                    size: 26,
                  ),
                ),
              ),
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
