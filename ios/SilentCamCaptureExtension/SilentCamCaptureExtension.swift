import AVFoundation
import AVKit
import CoreImage
import LockedCameraCapture
import Photos
import SwiftUI
import UIKit

@main
struct SilentCamCaptureExtension: LockedCameraCaptureExtension {
  var body: some LockedCameraCaptureExtensionScene {
    LockedCameraCaptureUIScene { session in
      LockedSilentCameraView(session: session)
    }
  }
}

final class SilentLockedCameraController: NSObject, ObservableObject,
  AVCaptureVideoDataOutputSampleBufferDelegate
{
  let captureSession = AVCaptureSession()

  @Published var showFlash = false
  @Published var isCapturing = false

  private let sessionQueue = DispatchQueue(label: "silent_cam.locked.session")
  private let outputQueue = DispatchQueue(label: "silent_cam.locked.output")
  private let ciContext = CIContext()
  private let videoOutput = AVCaptureVideoDataOutput()

  private var currentPosition: AVCaptureDevice.Position = .back
  private var captureNextFrame = false
  private var isConfigured = false

  func start() {
    sessionQueue.async { [weak self] in
      guard let self = self else { return }
      if !self.isConfigured {
        self.configureSession(position: self.currentPosition)
      }
      if !self.captureSession.isRunning {
        self.captureSession.startRunning()
      }
    }
  }

  func stop() {
    sessionQueue.async { [weak self] in
      guard let self = self else { return }
      if self.captureSession.isRunning {
        self.captureSession.stopRunning()
      }
    }
  }

  func switchCamera() {
    sessionQueue.async { [weak self] in
      guard let self = self else { return }
      let nextPosition: AVCaptureDevice.Position =
        self.currentPosition == .back ? .front : .back
      self.configureSession(position: nextPosition)
    }
  }

  func captureSilentPhoto() {
    outputQueue.async { [weak self] in
      guard let self = self else { return }
      guard !self.captureNextFrame else { return }
      self.captureNextFrame = true
      DispatchQueue.main.async {
        self.isCapturing = true
      }
    }
  }

  private func configureSession(position: AVCaptureDevice.Position) {
    captureSession.beginConfiguration()
    captureSession.sessionPreset = .high

    for input in captureSession.inputs {
      captureSession.removeInput(input)
    }

    guard
      let device = AVCaptureDevice.default(
        .builtInWideAngleCamera,
        for: .video,
        position: position
      ),
      let input = try? AVCaptureDeviceInput(device: device),
      captureSession.canAddInput(input)
    else {
      captureSession.commitConfiguration()
      return
    }

    captureSession.addInput(input)
    currentPosition = position

    if !captureSession.outputs.contains(videoOutput) {
      videoOutput.videoSettings = [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
      ]
      videoOutput.alwaysDiscardsLateVideoFrames = true
      videoOutput.setSampleBufferDelegate(self, queue: outputQueue)
      if captureSession.canAddOutput(videoOutput) {
        captureSession.addOutput(videoOutput)
      }
    }

    if let connection = videoOutput.connection(with: .video) {
      if connection.isVideoRotationAngleSupported(90) {
        connection.videoRotationAngle = 90
      }
      if connection.isVideoMirroringSupported {
        connection.isVideoMirrored = false
      }
    }

    isConfigured = true
    captureSession.commitConfiguration()
  }

  func captureOutput(
    _ output: AVCaptureOutput,
    didOutput sampleBuffer: CMSampleBuffer,
    from connection: AVCaptureConnection
  ) {
    guard captureNextFrame else { return }
    captureNextFrame = false

    guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else {
      DispatchQueue.main.async {
        self.isCapturing = false
      }
      return
    }

    let ciImage = CIImage(cvPixelBuffer: pixelBuffer)
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    guard
      let jpegData = ciContext.jpegRepresentation(
        of: ciImage,
        colorSpace: colorSpace,
        options: [kCGImageDestinationLossyCompressionQuality as CIImageRepresentationOption: 0.92]
      )
    else {
      DispatchQueue.main.async {
        self.isCapturing = false
      }
      return
    }

    saveToPhotoLibrary(jpegData: jpegData)
  }

  private func saveToPhotoLibrary(jpegData: Data) {
    let performSave = {
      PHPhotoLibrary.shared().performChanges {
        let request = PHAssetCreationRequest.forAsset()
        request.addResource(with: .photo, data: jpegData, options: nil)
      } completionHandler: { [weak self] success, _ in
        DispatchQueue.main.async {
          guard let self = self else { return }
          self.isCapturing = false
          if success {
            self.triggerFlash()
          }
        }
      }
    }

    let status = PHPhotoLibrary.authorizationStatus(for: .addOnly)
    if status == .authorized || status == .limited {
      performSave()
    } else if status == .notDetermined {
      PHPhotoLibrary.requestAuthorization(for: .addOnly) { newStatus in
        if newStatus == .authorized || newStatus == .limited {
          performSave()
        } else {
          DispatchQueue.main.async {
            self.isCapturing = false
          }
        }
      }
    } else {
      DispatchQueue.main.async {
        self.isCapturing = false
      }
    }
  }

  private func triggerFlash() {
    showFlash = true
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak self] in
      self?.showFlash = false
    }
  }
}

struct SilentCameraPreviewView: UIViewRepresentable {
  let session: AVCaptureSession

  func makeUIView(context: Context) -> PreviewUIView {
    let view = PreviewUIView()
    view.previewLayer.session = session
    view.previewLayer.videoGravity = .resizeAspectFill
    return view
  }

  func updateUIView(_ uiView: PreviewUIView, context: Context) {}

  final class PreviewUIView: UIView {
    override class var layerClass: AnyClass {
      AVCaptureVideoPreviewLayer.self
    }

    var previewLayer: AVCaptureVideoPreviewLayer {
      layer as! AVCaptureVideoPreviewLayer
    }
  }
}

struct LockedSilentCameraView: View {
  let session: LockedCameraCaptureSession
  @StateObject private var controller = SilentLockedCameraController()

  var body: some View {
    ZStack {
      Color.black.ignoresSafeArea()

      SilentCameraPreviewView(session: controller.captureSession)
        .ignoresSafeArea()

      VStack {
        HStack {
          Spacer()
          Button {
            Task {
              let activity = NSUserActivity(
                activityType: NSUserActivityTypeLockedCameraCapture
              )
              try? await session.openApplication(for: activity)
            }
          } label: {
            Text("앱 열기")
              .font(.system(size: 14, weight: .semibold))
              .foregroundColor(.white)
              .padding(.horizontal, 14)
              .padding(.vertical, 8)
              .background(Color.black.opacity(0.5))
              .clipShape(Capsule())
          }
          .padding(.top, 12)
          .padding(.trailing, 18)
        }

        Spacer()

        HStack {
          Color.clear.frame(width: 52, height: 52)
          Spacer()
          Button {
            controller.captureSilentPhoto()
          } label: {
            ZStack {
              Circle()
                .stroke(Color.white, lineWidth: 4)
                .frame(width: 78, height: 78)
              Circle()
                .fill(controller.isCapturing ? Color.white.opacity(0.7) : Color.white)
                .frame(
                  width: controller.isCapturing ? 52 : 62,
                  height: controller.isCapturing ? 52 : 62
                )
            }
          }
          .disabled(controller.isCapturing)
          Spacer()
          Button {
            controller.switchCamera()
          } label: {
            Image(systemName: "arrow.triangle.2.circlepath.camera.fill")
              .font(.system(size: 22))
              .foregroundColor(.white)
              .frame(width: 52, height: 52)
              .background(Color.black.opacity(0.45))
              .clipShape(Circle())
          }
        }
        .padding(.horizontal, 32)
        .padding(.bottom, 28)
      }

      Color.white
        .ignoresSafeArea()
        .opacity(controller.showFlash ? 0.75 : 0.0)
        .animation(.easeOut(duration: 0.14), value: controller.showFlash)
        .allowsHitTesting(false)
    }
    .onAppear {
      controller.start()
    }
    .onDisappear {
      controller.stop()
    }
    .onCameraCaptureEvent { event in
      if event.phase == .ended {
        controller.captureSilentPhoto()
      }
    }
  }
}
