import ImageIO
import SwiftUI

// Decode one bounded JPEG at a time. Ignore multipart headers and split markers across packets.
struct CameraPackets {
  var buffer = Data()
  var inside = false
  var ff = false
  mutating func push(_ chunk: Data) throws -> Data? {
    var latest: Data?
    for byte in chunk {
      if !inside {
        if ff && byte == 0xd8 {
          buffer = Data([0xff, 0xd8])
          inside = true
        }
      } else {
        buffer.append(byte)
        if ff && byte == 0xd9 {
          latest = buffer
          buffer = Data()
          inside = false
        }
      }
      ff = byte == 0xff
      if buffer.count > 8_000_000 { throw URLError(.dataLengthExceedsMaximum) }
    }
    return latest
  }
}
private final class CameraReader: NSObject, URLSessionDataDelegate, @unchecked Sendable {
  let still: Bool
  let deliver: @Sendable (CGImage?) -> Void
  private var packets = CameraPackets()
  private var multipart = false
  private var last = Date.distantPast
  init(still: Bool, deliver: @escaping @Sendable (CGImage?) -> Void) {
    self.still = still
    self.deliver = deliver
  }
  func urlSession(
    _ session: URLSession, task: URLSessionTask,
    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
    completionHandler: @escaping (URLRequest?) -> Void
  ) { completionHandler(nil) }
  func urlSession(
    _ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
  ) {
    // URLSession on macOS also delivers each JPEG as a separate response.
    let stream = response.mimeType == "multipart/x-mixed-replace"
    let part = multipart && response.mimeType == "image/jpeg"
    let valid =
      (response as? HTTPURLResponse)?.statusCode == 200
      && (still
        ? ["image/jpeg", "image/png"].contains(response.mimeType ?? "")
        : stream || part)
    if valid && stream { multipart = true }
    completionHandler(valid ? .allow : .cancel)
  }
  func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
    if still {
      guard packets.buffer.count + data.count <= 8_000_000 else {
        dataTask.cancel()
        return
      }
      packets.buffer.append(data)
    } else {
      do {
        if let jpeg = try packets.push(data), Date().timeIntervalSince(last) >= 0.1,
          let image = Self.image(jpeg)
        {
          last = Date()
          deliver(image)
        }
      } catch { dataTask.cancel() }
    }
  }
  static func image(_ data: Data) -> CGImage? {
    guard let src = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
    return CGImageSourceCreateThumbnailAtIndex(
      src, 0,
      [
        kCGImageSourceCreateThumbnailFromImageAlways: true,
        kCGImageSourceThumbnailMaxPixelSize: 1280, kCGImageSourceCreateThumbnailWithTransform: true,
      ] as CFDictionary)
  }
  func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
    deliver(still && error == nil ? Self.image(packets.buffer) : nil)
    session.finishTasksAndInvalidate()
  }
}

@MainActor final class RoomCamera: ObservableObject {
  @Published private(set) var entity: String?
  @Published private(set) var frame: CGImage?
  @Published private(set) var message = ""
  private var session: URLSession?
  private var run = UUID()
  private var timer: Task<Void, Never>?
  func begin(_ request: URLRequest, id: String, still: Bool) {
    stop()
    guard NSApp.isActive, !CareMonitor.isHidden else { return }
    entity = id
    message = "Waiting for Home Assistant…"
    let key = run
    let reader = CameraReader(still: still) { [weak self] image in
      Task { @MainActor [weak self] in
        guard let self, self.run == key else { return }
        guard !CareMonitor.isHidden, NSApp.isActive else {
          self.stop()
          return
        }
        self.frame = image
        self.message =
          image == nil
          ? "Feed ended or unavailable. Try a snapshot or check the camera in Home Assistant."
          : (still ? "Snapshot received" : "Stream frame received") + " · "
            + Date().formatted(date: .omitted, time: .standard)
      }
    }
    let cfg = URLSessionConfiguration.ephemeral
    cfg.urlCredentialStorage = nil
    cfg.httpCookieStorage = nil
    cfg.urlCache = nil
    cfg.timeoutIntervalForResource = 60
    let s = URLSession(configuration: cfg, delegate: reader, delegateQueue: nil)
    session = s
    s.dataTask(with: request).resume()
    timer = Task { [weak self] in
      try? await Task.sleep(for: .seconds(60))
      if self?.run == key { self?.stop() }
    }
  }
  func stop() {
    run = UUID()
    timer?.cancel()
    timer = nil
    session?.invalidateAndCancel()
    session = nil
    entity = nil
    frame = nil
    message = ""
  }
}
struct RoomFeed: View {
  @ObservedObject var viewer: RoomCamera
  let camera: HousePoint
  let station: HomeStation
  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack {
        Label(camera.label, systemImage: "video.fill")
        Spacer()
        Button("Watch 60s") { station.viewCamera(camera.id, still: false) }.disabled(camera.unknown)
        Button("Snapshot") { station.viewCamera(camera.id, still: true) }.disabled(camera.unknown)
      }
      if viewer.entity == camera.id {
        if let frame = viewer.frame {
          Image(decorative: frame, scale: 1).resizable().scaledToFit().frame(
            maxWidth: .infinity, maxHeight: 360)
        }
        HStack {
          Text(viewer.message).font(.caption)
          Spacer()
          Button("Close") { viewer.stop() }
        }
      }
    }.onDisappear { if viewer.entity == camera.id { viewer.stop() } }
      .onReceive(
        NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)
      ) { _ in if viewer.entity != nil { viewer.stop() } }
  }
}
