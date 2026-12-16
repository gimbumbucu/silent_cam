import 'package:camera/camera.dart';
import 'package:flutter/services.dart';
import 'package:image/image.dart' as img;

class FrameCaptureData {
  const FrameCaptureData({
    required this.bytes,
    required this.width,
    required this.height,
    required this.bytesPerRow,
    required this.lensDirection,
    required this.sensorOrientation,
    required this.deviceOrientation,
  });

  final Uint8List bytes;
  final int width;
  final int height;
  final int bytesPerRow;
  final CameraLensDirection lensDirection;
  final int sensorOrientation;
  final DeviceOrientation deviceOrientation;
}

Uint8List processCapturedFrame(FrameCaptureData data) {
  var image = img.Image.fromBytes(
    width: data.width,
    height: data.height,
    bytes: data.bytes.buffer,
    bytesOffset: data.bytes.offsetInBytes,
    rowStride: data.bytesPerRow,
    numChannels: 4,
    order: img.ChannelOrder.bgra,
  );

  final int rotationAngle = _computeRotationAngle(data);
  if (rotationAngle != 0) {
    image = img.copyRotate(image, angle: rotationAngle);
  }

  if (data.lensDirection == CameraLensDirection.front) {
    image = img.flipHorizontal(image);
  }

  return img.encodeJpg(image, quality: 92);
}

int _computeRotationAngle(FrameCaptureData data) {
  final bool isFront = data.lensDirection == CameraLensDirection.front;
  final bool isPortraitDevice =
      data.deviceOrientation == DeviceOrientation.portraitUp ||
      data.deviceOrientation == DeviceOrientation.portraitDown;

  if (isPortraitDevice && data.width > data.height) {
    final int baseAngle = isFront
        ? (360 - data.sensorOrientation) % 360
        : data.sensorOrientation % 360;
    if (data.deviceOrientation == DeviceOrientation.portraitDown) {
      return (baseAngle + 180) % 360;
    }
    return baseAngle;
  }

  if (!isPortraitDevice && data.height > data.width) {
    if (data.deviceOrientation == DeviceOrientation.landscapeLeft) {
      return isFront ? 90 : 270;
    }
    if (data.deviceOrientation == DeviceOrientation.landscapeRight) {
      return isFront ? 270 : 90;
    }
  }

  return 0;
}
