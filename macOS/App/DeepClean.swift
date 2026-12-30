import AppKit
import SwiftUI

struct DiskCandidate: Codable, Identifiable, Equatable {
  let path: String
  let group: String
  let inode: UInt64
  let device: Int32
  let size, allocated: Int64
  let seconds, nanos, change, revision: Int
  var id: String { path }
  var url: URL { URL(fileURLWithPath: path) }
  var disposable: Bool { group != "Review only" }
  var label: String { ByteCountFormatter.string(fromByteCount: allocated, countStyle: .file) }
}
struct BinReceipt: Codable, Identifiable {
  var id = UUID()
  let original: DiskCandidate
  let moved: DiskCandidate
}
struct StorageSurvey {
  var items = [DiskCandidate]()
  var groupTotals = [String:Int64]()
  var examined = 0, skipped = 0
  var partial = false
  var notes = [String]()
}
enum DeepClean {
  static let roots = [
    ("Library/Caches/Homebrew/downloads", "Homebrew"),
    ("Library/Caches/pip/http-v2", "pip"),
    ("Library/Caches/pip/wheels", "Python wheels"),
    ("Library/Caches/uv/archive-v0", "Review only"),
    ("Library/Developer/Xcode/DerivedData", "Xcode"),
    ("Library/Caches/Google/Chrome/Default/Cache/Cache_Data", "Chrome"),
    ("Downloads", "Review only"),
  ]
  static func allowed(_ url: URL, group: String, home: URL) -> Bool {
    let path = url.path
    guard group != "Review only", let root = roots.first(where: { $0.1 == group }),
      path.hasPrefix(home.appendingPathComponent(root.0).path + "/"),
      !path.contains("/."), !path.contains("//")
    else { return false }
    let ext = url.pathExtension.lowercased()
    switch group {
    case "Homebrew":
      return url.lastPathComponent.contains("--")
        && ["gz", "xz", "zip", "zst", "bz2", "dmg", "pkg"].contains(ext)
    case "pip": return ext == "body"
    case "Python wheels": return ext == "whl"
    case "Xcode":
      return path.contains("/Build/Intermediates.noindex/")
        && ["o", "pcm", "swiftmodule", "bc"].contains(ext)
    case "Chrome":
      return url.lastPathComponent.range(of: "^[0-9a-f]{16}_[01]$", options: .regularExpression)
        != nil
    default: return false
    }
  }
  static func stamp(_ url: URL, group: String) -> DiskCandidate? {
    var s = stat()
    guard lstat(url.path, &s) == 0, s.st_mode & S_IFMT == S_IFREG,
      s.st_uid == getuid(), s.st_nlink == 1, s.st_flags & UInt32(UF_IMMUTABLE | UF_APPEND) == 0,
      s.st_size > 0, s.st_blocks > 0
    else { return nil }
    return DiskCandidate(
      path: url.path, group: group, inode: s.st_ino, device: s.st_dev,
      size: s.st_size, allocated: s.st_blocks * 512, seconds: s.st_mtimespec.tv_sec,
      nanos: s.st_mtimespec.tv_nsec, change: s.st_ctimespec.tv_sec, revision: s.st_ctimespec.tv_nsec
    )
  }
  static func direct(_ url: URL) -> Bool {
    url.path == url.standardizedFileURL.path && url.path == url.resolvingSymlinksInPath().path
  }
  static func scan(home: URL, now: Date = Date()) -> StorageSurvey {
    let fm = FileManager.default
    var out = StorageSurvey()
    let stop = ProcessInfo.processInfo.systemUptime + 30
    for (part, group) in roots {
      let root = home.appendingPathComponent(part)
      guard direct(root), fm.fileExists(atPath: root.path) else { continue }
      var count = 0
      var failures = 0
      guard
        let list = fm.enumerator(
          at: root, includingPropertiesForKeys: [.isSymbolicLinkKey, .isDirectoryKey],
          options: [.skipsHiddenFiles, .skipsPackageDescendants],
          errorHandler: { _, _ in
            failures += 1
            return failures < 50
          })
      else {
        out.partial = true
        continue
      }
      for case let item as URL in list {
        // Foundation enumerates /var via /private/var on macOS.
        let url =
          home.path.hasPrefix("/var/") && item.path.hasPrefix("/private/var/")
          ? URL(fileURLWithPath: String(item.path.dropFirst(8))) : item
        if Task.isCancelled || ProcessInfo.processInfo.systemUptime > stop {
          out.partial = true
          break
        }
        count += 1
        if count > 40000 {
          out.partial = true
          break
        }
        guard let keys = try? url.resourceValues(forKeys: [.isSymbolicLinkKey, .isDirectoryKey]),
          keys.isSymbolicLink != true
        else {
          list.skipDescendants()
          out.skipped += 1
          continue
        }
        if keys.isDirectory == true { continue }
        out.examined += 1
        guard let row = stamp(url, group: group) else {
          out.skipped += 1
          continue
        }
        out.groupTotals[part, default:0] += row.allocated
        if row.disposable {
          guard allowed(url, group: group, home: home),
            now.timeIntervalSince1970 - Double(row.seconds) >= 30 * 86400,
            row.allocated >= 256 * 1024
          else { continue }
        } else if row.allocated < 100 * 1024 * 1024 {
          continue
        }
        out.items.append(row)
      }
      out.skipped += failures
      if failures > 0 { out.partial = true }
      out.notes.append("\(part) · \(min(count,40000)) entries")
    }
    out.items.sort { $0.allocated > $1.allocated }
    if out.items.count > 3000 {
      out.partial = true
      out.items = Array(out.items.prefix(3000))
    }
    return out
  }
  static func verified(_ row: DiskCandidate, home: URL, now: Date = Date()) -> Bool {
    row.disposable && allowed(row.url, group: row.group, home: home) && direct(row.url)
      && now.timeIntervalSince1970 - Double(row.seconds) >= 30 * 86400
      && stamp(row.url, group: row.group) == row
  }
  static func trash(_ row: DiskCandidate, home: URL) throws -> BinReceipt {
    guard row.allocated >= 256 * 1024, verified(row, home: home) else {
      throw CocoaError(.fileReadUnknown)
    }
    var result: NSURL?
    try FileManager.default.trashItem(at: row.url, resultingItemURL: &result)
    guard let dest = result as URL?, let moved = stamp(dest, group: row.group),
      moved.inode == row.inode, moved.device == row.device
    else { throw CocoaError(.fileWriteUnknown) }
    return BinReceipt(original: row, moved: moved)
  }
  static func restore(_ receipt: BinReceipt, home: URL) throws {
    let row = receipt.original
    let source = receipt.moved
    guard allowed(row.url, group: row.group, home: home),
      direct(row.url.deletingLastPathComponent()),
      direct(source.url),
      source.url.deletingLastPathComponent().path == home.appendingPathComponent(".Trash").path,
      source.inode == row.inode, source.device == row.device,
      stamp(source.url, group: row.group) == source,
      renamex_np(source.path, row.path, UInt32(RENAME_EXCL)) == 0
    else { throw CocoaError(.fileWriteUnknown) }
  }
}

struct CleanRoom: View {
  @ObservedObject var center: ControlRoom
  @ObservedObject var pulse: Pulse
  @State private var selection = Set<String>()
  @State private var group = "All"
  @State private var limit = 30
  @State private var confirm = false
  var selected: [DiskCandidate] {
    center.survey.items.filter { selection.contains($0.path) && $0.disposable }
  }
  var visible: [DiskCandidate] {
    center.survey.items.filter { group == "All" || group == $0.group }
  }
  func bytes(_ rows: [DiskCandidate]) -> String {
    ByteCountFormatter.string(
      fromByteCount: rows.reduce(Int64(0)) { $0 + $1.allocated }, countStyle: .file)
  }
  var body: some View {
    StorageReview(controls:center,pulse:pulse)
    Panel("Deep Clean  /  Local storage") {
      Values(items: [
        ("Free now", pulse.reading.free.map(capacity) ?? "—"),
        ("Eligible", bytes(center.survey.items.filter(\.disposable))),
        ("Selected", bytes(selected)), ("Files inspected", "\(center.survey.examined)"),
      ])
      Text(
        "Only selected, regenerable cache files at least 30 days old and 256 KiB can move to Trash. Close the relevant apps and finish builds first. Rebuilding caches may cost time or downloads."
      )
      Text(
        "Downloads and large uv files are for review only. No system folders, archives of your projects, browser profiles, mail or photos are cleaned. Estimates use allocated blocks. Emptying Trash separately releases space and ends recovery."
      ).foregroundStyle(steel)
      HStack {
        Button(center.scanning ? "Scanning…" : "Scan storage") {
          selection = []
          group = "All"
          limit = 30
          center.scan()
        }.disabled(center.scanning || center.moving)
        if center.scanning { Button("Stop") { center.scanTask?.cancel() } }
        Button("Open Trash") {
          NSWorkspace.shared.open(
            FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".Trash"))
        }
        Spacer()
        Button("Review \(selected.count) files") { confirm = true }
          .disabled(selected.isEmpty || center.scanning || center.moving || !center.allowed(.trash))
      }
      if !center.allowed(.files) {
        Text("Enable folder inspections in Policies to start a scan.").foregroundStyle(gold)
      }
      if !center.allowed(.trash) {
        Text("Enable reviewed moves in Policies to use Trash.").foregroundStyle(gold)
      }
      Text(center.diskStatus).foregroundStyle(ice)
      if !center.survey.notes.isEmpty {
        DisclosureGroup(
          "Scan coverage · \(center.survey.partial ? "partial" : "bounded") · \(center.survey.skipped) skipped"
        ) { Lines(center.survey.notes) }
      }
    }
    if !center.survey.items.isEmpty {
      Panel("Candidates  /  Largest first") {
        Picker("Category", selection: $group) {
          ForEach(["All"] + Set(center.survey.items.map(\.group)).sorted(), id: \.self) { name in
            Text(
              name == "All"
                ? name : "\(name) · \(bytes(center.survey.items.filter{$0.group==name}))"
            ).tag(name)
          }
        }.onChange(of: group) { limit = 30 }
        HStack {
          Button("Select visible eligible files") {
            for row in visible.prefix(limit) where row.disposable && selection.count < 200 {
              selection.insert(row.id)
            }
          }
          Button("Clear selection") { selection = [] }
          Text("Up to 200 per batch").foregroundStyle(steel)
        }
        ForEach(visible.prefix(limit)) { row in
          HStack {
            Toggle(
              "",
              isOn: Binding(
                get: { selection.contains(row.id) },
                set: { on in
                  if on { selection.insert(row.id) } else { selection.remove(row.id) }
                })
            ).labelsHidden().toggleStyle(.checkbox).disabled(
              !row.disposable || (selection.count >= 200 && !selection.contains(row.id)))
            VStack(alignment: .leading) {
              Text(row.url.lastPathComponent).lineLimit(1).truncationMode(.middle)
              Text(
                "\(row.group) · \(Date(timeIntervalSince1970:Double(row.seconds)).formatted(date:.abbreviated,time:.omitted))"
              ).font(.caption).foregroundStyle(steel)
            }.help(row.path)
            Spacer()
            Text(row.label).monospacedDigit()
            Button("Reveal") { NSWorkspace.shared.activateFileViewerSelecting([row.url]) }
          }
        }
        if visible.count > limit { Button("Show 30 more") { limit += 30 } }
      }.disabled(center.moving || center.scanning)
    }
    if !center.state.bin.isEmpty {
      Panel("Recovery  /  Trash") {
        Text(
          "Restore checks each original location and refuses to overwrite newer files. If macOS blocks Trash access, use Finder → Trash → Put Back."
        )
        Button("Restore last batch") { center.restore() }.disabled(
          center.moving || center.scanning || !center.allowed(.trash))
        ForEach(center.state.bin.suffix(10).reversed()) { r in
          Text(r.original.url.lastPathComponent).font(.caption)
        }
      }
    }
    Color.clear.frame(height: 1).sheet(isPresented: $confirm) {
      VStack(alignment: .leading, spacing: 14) {
        Text("Move \(selected.count) files to Trash?").font(.title2)
        Text("\(bytes(selected)) selected · No permanent deletion")
        List(selected) { r in Text(r.path).textSelection(.enabled) }.frame(minHeight: 240)
        HStack {
          Button("Cancel") { confirm = false }
          Spacer()
          Button("Move reviewed files to Trash", role: .destructive) {
            center.move(selected)
            selection = []
            confirm = false
          }.disabled(!center.allowed(.trash) || center.moving || selected.isEmpty)
        }
      }.padding(24).frame(width: 640, height: 440)
    }
  }
}
