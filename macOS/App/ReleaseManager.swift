import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct ReleaseStamp: Codable, Equatable {
  let path, version, digest: String
  let build: Int
  // A reverse exchange needs to stage one more copy of the previous app.
  static func rollbackBytes(_ app:URL) throws -> Int64 {
    let fm = FileManager.default
    let keys: Set<URLResourceKey> = [.isRegularFileKey, .fileSizeKey, .fileAllocatedSizeKey]
    var failed = false
    guard let entries = fm.enumerator(at:app,includingPropertiesForKeys:Array(keys),
      errorHandler:{ _,_ in failed = true; return false }) else { throw CocoaError(.fileReadUnknown) }
    var bytes:Int64 = 0
    for case let url as URL in entries {
      let values = try url.resourceValues(forKeys:keys)
      if values.isRegularFile == true {
        bytes += Int64(max(values.fileSize ?? 0,values.fileAllocatedSize ?? 0))
      }
    }
    guard !failed, bytes > 0 else {throw CocoaError(.fileReadUnknown)}
    return bytes
  }
  static func validPin(_ value: String) -> Bool {
    value.utf8.count == 64
      && value.utf8.allSatisfy {
        (48...57).contains($0) || (65...70).contains($0) || (97...102).contains($0)
      }
  }
  static func inspect(_ url: URL) throws -> Self {
    guard DeepClean.direct(url), url.pathExtension == "app",
      let info = NSDictionary(contentsOf: url.appendingPathComponent("Contents/Info.plist")),
      info["CFBundleIdentifier"] as? String == Bundle.main.bundleIdentifier,
      info["CFBundleExecutable"] as? String == "Jobdeck",
      let version = info["CFBundleShortVersionString"] as? String,
      let label = info["CFBundleVersion"] as? String, let build = Int(label),
      version.range(of: "^[0-9.]{1,20}$", options: .regularExpression) != nil
    else { throw CocoaError(.fileReadCorruptFile) }
    func check(_ args: [String]) throws -> String {
      let proc = Process()
      let pipe = Pipe()
      proc.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
      proc.arguments = args + [url.path]
      proc.standardError = pipe
      proc.standardOutput = pipe
      try proc.run()
      let output = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
      proc.waitUntilExit()
      guard proc.terminationStatus == 0 else { throw CocoaError(.fileReadCorruptFile) }
      return output
    }
    _ = try check(["--verify", "--deep", "--strict"])
    let output = try check(["-d", "--verbose=4"])
    let prefix = "CandidateCDHashFull sha256="
    guard let line = output.split(separator: "\n").first(where: { $0.hasPrefix(prefix) }),
      validPin(String(line.dropFirst(prefix.count)))
    else { throw CocoaError(.fileReadCorruptFile) }
    return Self(
      path: url.path, version: version, digest: String(line.dropFirst(prefix.count)), build: build)
  }
}
extension ControlRoom {
  func offer(_ path: URL, pin: String) {
    invalidateRelease()
    let token = releaseToken
    guard allowed(.upgrades), !busy, ReleaseStamp.validPin(pin) else { return }
    busy = true
    releaseStatus = "Verifying signature and release fingerprint…"
    Task {
      defer { busy = false }
      let candidate = await Task.detached(priority: .utility) { try? ReleaseStamp.inspect(path) }
        .value
      guard releaseToken == token else { return }
      guard allowed(.upgrades), let candidate, candidate.digest == pin.lowercased(),
        candidate.build
          > (Int(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "0") ?? 0)
      else {
        releaseStatus =
          "Verification failed. Check the trusted full code fingerprint, build number and bundle."
        return
      }
      offered = candidate
      releaseStatus = "Verified Jobdeck \(candidate.version) · build \(candidate.build)"
    }
  }
  var readyForExchange: Bool {
    guard let model else { return false }
    return allowed(.upgrades) && !CareMonitor.isHidden && !containing && !moving && !scanning
      && !comparing && !model.busy && model.editor == nil && model.selection == nil
      && !model.care.executing && !model.care.testing && !model.communications.pausing
      && !model.pulse.voice.active
  }
  func exchange(_ candidate: ReleaseStamp) {
    let token = releaseToken
    guard !busy, readyForExchange,
      Bundle.main.bundlePath == "/Applications/Jobdeck.app",
      candidate == state.rollback || candidate == offered
    else {
      releaseStatus = "Finish open edits and actions first. Install Jobdeck in Applications."
      return
    }
    busy = true
    releaseStatus = "Preparing verified copy…"
    let parent = file.deletingLastPathComponent().appendingPathComponent("Releases")
    Task {
      defer { busy = false }
      do {
        let (stage, backup) = try await Task.detached(priority: .utility) {
          () -> (URL, ReleaseStamp) in
          let fm = FileManager.default
          try fm.createDirectory(
            at: parent, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
          guard DeepClean.direct(parent) else { throw CocoaError(.fileWriteNoPermission) }
          let reserve = try ReleaseStamp.rollbackBytes(Bundle.main.bundleURL)
          let incoming = try ReleaseStamp.rollbackBytes(URL(fileURLWithPath:candidate.path))
          let available = try fm.attributesOfFileSystem(forPath:parent.path)[.systemFreeSize] as? NSNumber
          guard let available, available.int64Value >= reserve + incoming else {
            throw CocoaError(.fileWriteOutOfSpace)
          }
          let next = parent.appendingPathComponent(UUID().uuidString + ".app")
          try fm.copyItem(at: URL(fileURLWithPath: candidate.path), to: next)
          let check = try ReleaseStamp.inspect(next)
          guard check.digest == candidate.digest else { throw CocoaError(.fileReadCorruptFile) }
          let old = try ReleaseStamp.inspect(Bundle.main.bundleURL)
          return (
            next,
            ReleaseStamp(
              path: next.path, version: old.version, digest: old.digest, build: old.build)
          )
        }.value
        guard token == releaseToken, readyForExchange,
          candidate == offered || candidate == state.rollback
        else {
          throw CancellationError()
        }
        let previous = state.rollback
        state.rollback = backup
        note("Requested release swap · \(backup.version) → \(candidate.version)")
        guard issue.isEmpty else { return }
        let helper = Process()
        helper.executableURL = Bundle.main.bundleURL.appendingPathComponent(
          "Contents/MacOS/JobdeckExchange")
        helper.arguments = [String(getpid()), stage.path, candidate.digest, backup.digest]
        let ready = Pipe()
        helper.standardOutput = ready
        do {
          try helper.run()
          let ack = await Task.detached { ready.fileHandleForReading.availableData }.value
          guard ack == Data([1]) else { throw CocoaError(.executableLoad) }
        } catch {
          state.rollback = previous
          save()
          throw error
        }
        NSApp.terminate(nil)
      } catch CocoaError.fileWriteOutOfSpace {
        releaseStatus = "Insufficient free space to stage this app and preserve room for rollback."
      } catch { releaseStatus = "Could not stage the update. The installed app was left in place." }
    }
  }
}
struct ReleasePanel: View {
  @ObservedObject var center: ControlRoom
  @State private var digest = ""
  @State private var pending: ReleaseStamp?
  var body: some View {
    Panel("Local update  /  Rollback") {
      Text(
        "Choose a trusted newer Jobdeck.app with matching bundle ID. Paste its independent 64-character SHA-256 code fingerprint (CandidateCDHashFull). An ad-hoc signature alone cannot establish authorship. Verify your private integration paths before upgrading."
      )
      HStack {
        TextField("Trusted code fingerprint", text: $digest).onChange(of: digest) {
          center.invalidateRelease()
        }
        Button("Verify app…") {
          let panel = NSOpenPanel()
          panel.allowedContentTypes = [.applicationBundle]
          if panel.runModal() == .OK, let url = panel.url { center.offer(url, pin: digest) }
        }.disabled(!ReleaseStamp.validPin(digest))
      }
      if !digest.isEmpty && !ReleaseStamp.validPin(digest) {
        Text("Enter exactly 64 hexadecimal characters.").foregroundStyle(gold)
      }
      Text("Before staging, Jobdeck checks free space for the new copy and one rollback copy.").foregroundStyle(steel)
      Text(center.releaseStatus).foregroundStyle(ice)
      if let offer = center.offered {
        Button("Install \(offer.version) and reopen") { pending = offer }
      }
      if let old = center.state.rollback { Button("Return to \(old.version)") { pending = old } }
      Text(
        "The previous bundle is retained locally. A rollback restores the application only. Settings and data remain in place."
      ).foregroundStyle(steel)
    }.disabled(!center.allowed(.upgrades) || center.busy)
      .confirmationDialog(
        "Quit Jobdeck, exchange bundles and reopen? Finish ongoing actions first.",
        isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }),
        presenting: pending
      ) { stamp in
        Button("Switch to \(stamp.version)") { center.exchange(stamp) }
      }
  }
}
