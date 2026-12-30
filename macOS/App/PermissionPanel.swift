import Darwin
import SwiftUI

// Keep approval bound to the directory that was inspected. Never recurse into jobs.
struct FolderMode: Equatable {
  let device: dev_t
  let inode: ino_t
  let mode: mode_t
  var restricted: Self { Self(device: device, inode: inode, mode: mode & 0o7700) }
  var label: String { String(mode, radix: 8) }
  static let directory = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(
    ".local/share/mac-job-dashboard")
  static func inspect(_ fd: Int32) throws -> Self {
    var info = stat()
    guard fstat(fd, &info) == 0, info.st_uid == getuid(), info.st_mode & S_IFMT == S_IFDIR else {
      throw CocoaError(.fileReadNoPermission)
    }
    return Self(device: info.st_dev, inode: info.st_ino, mode: info.st_mode & 0o7777)
  }
  static func access(_ url: URL = directory, change: Self? = nil, undo: Bool = false) throws -> Self
  {
    guard url.resolvingSymlinksInPath().standardizedFileURL.path == url.standardizedFileURL.path
    else { throw CocoaError(.fileReadNoPermission) }
    let fd = open(url.path, O_DIRECTORY | O_NOFOLLOW | O_RDONLY | O_CLOEXEC)
    guard fd >= 0 else { throw CocoaError(.fileReadNoPermission) }
    defer { close(fd) }
    let current = try inspect(fd)
    guard let change else { return current }
    let target = undo ? change : change.restricted
    guard current == (undo ? change.restricted : change), change.mode & 0o700 == 0o700,
      change.mode & 0o7000 == 0,
      fchmod(fd, target.mode) == 0, try inspect(fd) == target
    else { throw CocoaError(.fileWriteNoPermission) }
    return target
  }
}
struct PermissionPanel: View {
  @ObservedObject var monitor: SentinelMonitor
  let path: String
  var url: URL { FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(path) }
  @State private var observed: FolderMode?
  @State private var previous: FolderMode?
  @State private var confirm = false
  @State private var message = ""
  var body: some View {
    Panel("Private folder permissions") {
      if let current = observed {
        Text("~/\(path) · mode " + current.label)
        if previous != nil {
          Button("Undo permission change…") { confirm = true }
        } else if current == current.restricted {
          Label("No group or other access in Unix mode bits", systemImage: "lock").foregroundStyle(
            mintLight)
        } else if current.mode & 0o700 == 0o700 && current.mode & 0o7000 == 0 {
          Button("Restrict to owner…") { confirm = true }
        } else {
          Text("Review this nonstandard mode manually.")
        }
      } else {
        Text("Cannot verify the folder owner and path.")
      }
      Text(
        "Only the top-level folder mode changes. Files and access control lists stay as they are. Undo is available while this panel stays open."
      ).foregroundStyle(steel)
      if !message.isEmpty { Text(message).foregroundStyle(gold) }
    }.onAppear { observed = try? FolderMode.access(url) }.alert(
      previous == nil
        ? "Restrict this directory to the owner?" : "Restore previous group or other access?",
      isPresented: $confirm
    ) {
      Button("Approve") {
        guard let before = previous ?? observed else { return }
        do {
          observed = try FolderMode.access(url, change: before, undo: previous != nil)
          previous = previous == nil ? before : nil
          message = "Mode verified · " + (observed?.label ?? "")
          monitor.event?("permission")
          Task { await monitor.run() }
        } catch {
          message = "Could not confirm change. Check permissions in Finder."
          observed = try? FolderMode.access(url)
        }
      }
      Button("Cancel", role: .cancel) {}
    } message: {
      Text(
        "Change ~/\(path) from " + (observed?.label ?? "unknown") + " to "
          + (previous?.label ?? "700") + ". This can affect other local users.")
    }
  }
}
