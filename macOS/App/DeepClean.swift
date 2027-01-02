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
  var cache: Bool { DeepClean.cacheRoots.contains { $0.group == group } }
  var disposable: Bool { cache || DeepClean.reviewed.contains(group) }
  var modified: Date { Date(timeIntervalSince1970: Double(seconds)) }
  func classified(_ category: String) -> DiskCandidate {
    DiskCandidate(
      path: path, group: category, inode: inode, device: device, size: size,
      allocated: allocated, seconds: seconds, nanos: nanos, change: change, revision: revision)
  }
  var label: String { ByteCountFormatter.string(fromByteCount: allocated, countStyle: .file) }
}
struct BinReceipt: Codable, Identifiable {
  var id = UUID()
  let original: DiskCandidate
  let moved: DiskCandidate
}
struct StorageSurvey {
  let id = UUID()
  var items = [DiskCandidate]()
  var keepers = [String: DiskCandidate]()
  var compared: Int64 = 0
  var scanned = false
  var options = CleanOptions()
  var eligible: Int64 { items.filter(\.disposable).reduce(0) { $0 + $1.allocated } }
  var reviewBytes: Int64 { items.filter { !$0.disposable }.reduce(0) { $0 + $1.allocated } }
  var places = [String: URL]()
  var groupTotals = [String: Int64]()
  var examined = 0, skipped = 0
  var partial = false
  var notes = [String]()
}
enum DeepClean {
  static let cacheRoots: [(part: String, group: String)] = [
    ("Library/Caches/Homebrew/downloads", "Homebrew"),
    ("Library/Caches/pip/http-v2", "pip"),
    ("Library/Caches/pip/wheels", "Python wheels"),
    ("Library/Caches/Google/Chrome/Default/Cache/Cache_Data", "Chrome"),
    ("Library/Caches/Microsoft Edge/Default/Cache/Cache_Data", "Edge"),
    ("Library/Caches/BraveSoftware/Brave-Browser/Default/Cache/Cache_Data", "Brave"),
    ("Library/Developer/Xcode/DerivedData", "Xcode"),
  ]
  static let browsers = [
    "Chrome": "com.google.Chrome", "Edge": "com.microsoft.edgemac",
    "Brave": "com.brave.Browser", "Xcode": "com.apple.dt.Xcode",
  ]
  static let installers = "Old installers", logs = "Archived logs", copies = "Duplicate downloads"
  static let reviewed = [installers, logs, copies]
  static let MiB: Int64 = 1 << 20
  static func allowed(_ url: URL, group: String, home: URL) -> Bool {
    let path = url.path
    let root: String
    switch group {
    case installers, copies: root = "Downloads"
    case logs: root = "Library/Logs"
    default:
      guard let source = cacheRoots.first(where: { $0.group == group }) else { return false }
      root = source.part
    }
    let prefix = home.appendingPathComponent(root).path + "/"
    guard path.hasPrefix(prefix), url.standardizedFileURL.path == path,
      !path.dropFirst(prefix.count - 1).contains("/."), !path.contains("//")
    else { return false }
    let ext = url.pathExtension.lowercased()
    switch group {
    case copies:
      return !["download", "crdownload", "opdownload", "part", "partial", "tmp"].contains(ext)
    case installers: return ["dmg", "pkg", "xip", "iso"].contains(ext)
    case logs:
      return url.lastPathComponent.lowercased().range(
        of: #"\.log(?:\.\d+)?\.(?:gz|bz2|xz|zip)$|\.log\.\d+$"#, options: .regularExpression) != nil
    case "Homebrew":
      return url.lastPathComponent.contains("--")
        && ["gz", "xz", "zip", "zst", "bz2", "dmg", "pkg"].contains(ext)
    case "pip": return ext == "body"
    case "Python wheels": return ext == "whl"
    case "Xcode":
      return path.contains("/Build/Intermediates.noindex/")
        && ["o", "pcm", "swiftmodule", "bc"].contains(ext)
    case "Chrome", "Edge", "Brave":
      return url.lastPathComponent.range(of: "^[0-9a-f]{16}_[01]$", options: .regularExpression)
        != nil
    default: return false
    }
  }
  static func stamp(_ url: URL, group: String) -> DiskCandidate? {
    var s = stat()
    guard lstat(url.path, &s) == 0, s.st_mode & S_IFMT == S_IFREG,
      s.st_uid == getuid(), s.st_nlink == 1,
      s.st_flags & UInt32(UF_IMMUTABLE | UF_APPEND | SF_IMMUTABLE | SF_APPEND | SF_DATALESS) == 0,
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
  static func qualifies(_ row: DiskCandidate, home: URL, now: Date) -> Bool {
    guard allowed(row.url, group: row.group, home: home) else { return false }
    if row.group == copies { return row.allocated >= MiB }
    return row.allocated >= 256 * 1024 && now.timeIntervalSince(row.modified) >= 30 * 86400
  }

  static func unchanged(_ row: DiskCandidate, home: URL) -> Bool {
    guard direct(row.url), stamp(row.url, group: row.group) == row else { return false }
    var base = stat()
    return lstat(home.path, &base) == 0 && base.st_dev == row.device
  }

  static func verified(
    _ row: DiskCandidate, home: URL, now: Date = Date(),
    keeper: DiskCandidate? = nil
  ) -> Bool {
    guard row.disposable, qualifies(row, home: home, now: now), unchanged(row, home: home) else {
      return false
    }
    if row.group == copies {
      guard let keeper, keeper.inode != row.inode, keeper.size == row.size,
        allowed(keeper.url, group: copies, home: home), unchanged(keeper, home: home),
        let hash = fingerprint(row), fingerprint(keeper) == hash
      else { return false }
      return unchanged(keeper, home: home) && unchanged(row, home: home)
    }
    return true
  }
  static func trash(_ row: DiskCandidate, home: URL, keeper: DiskCandidate? = nil) throws
    -> BinReceipt
  {
    guard verified(row, home: home, keeper: keeper) else {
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
