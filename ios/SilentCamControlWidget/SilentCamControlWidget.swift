import AppIntents
import SwiftUI
import WidgetKit

@available(iOS 18.0, *)
struct SilentCamControlWidget: ControlWidget {
  static let kind: String = "com.example.silentCam.CameraControl"

  var body: some ControlWidgetConfiguration {
    StaticControlConfiguration(kind: Self.kind) {
      ControlWidgetButton(action: SilentCamCaptureIntent()) {
        Label("Silent Cam", systemImage: "camera.fill")
      }
    }
    .displayName("Silent Cam")
    .description("카메라 컨트롤로 무음 카메라를 실행합니다.")
  }
}

@main
struct SilentCamControlWidgetBundle: WidgetBundle {
  var body: some Widget {
    SilentCamControlWidget()
  }
}
