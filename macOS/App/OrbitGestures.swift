import AVFoundation
import SwiftUI
import Vision

struct SwipeGate {
  private var start: (Double, TimeInterval)?
  private var cooldown = 0.0
  mutating func feed(_ x: Double?, at now: TimeInterval) -> Int? {
    guard let x, now >= cooldown else {
      start = nil
      return nil
    }
    guard let (origin, time) = start, now - time < 1.2 else {
      start = (x, now)
      return nil
    }
    guard now - time >= 0.18, abs(x - origin) > 0.27 else { return nil }
    start = nil
    cooldown = now + 1.2
    return x > origin ? 1 : -1
  }
}

// Session configuration, frames, and Vision all live on one serial queue.
// Only a direction crosses to SwiftUI.
private final class HandCamera: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate,
  @unchecked Sendable
{
  private let queue = DispatchQueue(label: "local.jobdeck.hands", qos: .utility)
  private let session = AVCaptureSession()
  private var gate = SwipeGate()
  private var last = 0.0
  private let event: @Sendable (Int) -> Void
  init(event: @escaping @Sendable (Int) -> Void) { self.event = event }
  func start() {
    queue.async { [self] in
      guard let device = AVCaptureDevice.default(for: .video),
        let input = try? AVCaptureDeviceInput(device: device), session.canAddInput(input)
      else {
        event(0)
        return
      }
      if session.canSetSessionPreset(.low) { session.sessionPreset = .low }
      session.addInput(input)
      let video = AVCaptureVideoDataOutput()
      video.alwaysDiscardsLateVideoFrames = true
      guard session.canAddOutput(video) else {
        event(0)
        return
      }
      session.addOutput(video)
      video.setSampleBufferDelegate(self, queue: queue)
      if let c = video.connection(with: .video), c.isVideoMirroringSupported {
        c.automaticallyAdjustsVideoMirroring = false
        c.isVideoMirrored = true
      }
      session.startRunning()
      if !session.isRunning { event(0) }
    }
  }
  func stop() { queue.async { [self] in session.stopRunning() } }
  func captureOutput(
    _ output: AVCaptureOutput, didOutput buffer: CMSampleBuffer,
    from connection: AVCaptureConnection
  ) {
    let now = ProcessInfo.processInfo.systemUptime
    guard now - last >= 0.115 else { return }
    last = now
    let request = VNDetectHumanHandPoseRequest()
    request.maximumHandCount = 1
    let handler = VNImageRequestHandler(cmSampleBuffer: buffer, orientation: .up)
    try? handler.perform([request])
    let wrist = try? request.results?.first?.recognizedPoint(.wrist)
    let x = wrist.flatMap { $0.confidence > 0.65 ? Double($0.location.x) : nil }
    if let direction = gate.feed(x, at: now) { event(direction) }
  }
}

@MainActor final class OrbitGestures: ObservableObject {
  @Published private(set) var active = false
  @Published var problem = ""
  @Published var movement = 0
  private var camera: HandCamera?
  private var token = UUID()
  func stop() {
    token = UUID()
    active = false
    camera?.stop()
    camera = nil
  }
  func start() {
    guard !active, !CareMonitor.isHidden, NSApp.isActive else { return }
    active = true
    problem = ""
    let id = token
    Task { [self] in
      let allowed = await AVCaptureDevice.requestAccess(for: .video)
      guard id == token else { return }
      guard allowed, NSApp.isActive, !CareMonitor.isHidden else {
        stop()
        problem = "Camera inactive. Check Camera permission and try again."
        return
      }
      camera = HandCamera { [weak self] direction in
        Task { @MainActor [weak self] in
          guard let self, self.token == id else { return }
          guard direction != 0, NSApp.isActive, !CareMonitor.isHidden else {
            self.stop()
            self.problem = "Camera unavailable."
            return
          }
          self.movement += direction
        }
      }
      camera?.start()
    }
  }
}
