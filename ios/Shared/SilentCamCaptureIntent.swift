import AppIntents
import LockedCameraCapture

@available(iOS 18.0, *)
struct SilentCamAppContext: Codable, Sendable {
  var isSilentMode: Bool = true
}

@available(iOS 18.0, *)
struct SilentCamCaptureIntent: CameraCaptureIntent {
  typealias AppContext = SilentCamAppContext

  static let title: LocalizedStringResource = "Silent Cam"
  static let description = IntentDescription("무음 카메라로 바로 촬영합니다.")

  @MainActor
  func perform() async throws -> some IntentResult {
    return .result()
  }
}
