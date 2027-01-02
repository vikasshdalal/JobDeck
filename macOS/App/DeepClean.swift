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
  var manual: Bool { group == DeepClean.personalFile }
  var selectable: Bool { disposable || manual }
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
  var recommended = Set<String>()
  var compared: Int64 = 0
  var scanned = false
  var options = CleanOptions()
  var eligible: Int64 { items.filter(\.disposable).reduce(0) { $0 + $1.allocated } }
  var reviewBytes: Int64 { items.filter { !$0.selectable }.reduce(0) { $0 + $1.allocated } }
  var places = [String: URL]()
  var groupTotals = [String: Int64]()
  var examined = 0, skipped = 0
  var partial = false
  var blocked = 0, errors = 0, changed = 0, unreadCopies = 0
  var examples = [String]()
  var notes = [String]()
  var status: String {
    if partial { return "Scan interrupted" }
    if blocked + errors > 0 {
      return "Finished with gaps · \(blocked) denied, \(errors) read errors"
    }
    return options.fullMac ? "Accessible startup disk scanned" : "Selected folders scanned"
  }
  mutating func failure(_ path: String, _ code: Int32) {
    if code == ENOENT {
      changed += 1
      return
    }
    if code == EPERM || code == EACCES { blocked += 1 } else { errors += 1 }
    if examples.count < 16 { examples.append(path + " · " + String(cString: strerror(code))) }
  }
  mutating func removeMoved(_ receipts: [BinReceipt]) {
    removeCompleted(Set(receipts.map { $0.original.id }))
  }
  mutating func removeCompleted(_ removed: Set<String>) {
    recommended.subtract(removed)
    items.removeAll { removed.contains($0.id) }
    for key in removed { keepers[key] = nil }
  }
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
    ("Library/Caches/Firefox/Profiles", "Firefox"),
    ("Library/Application Support/Code/Cache/Cache_Data", "VS Code"),
    ("Library/Application Support/Slack/Cache/Cache_Data", "Slack"),
    ("Library/Application Support/discord/Cache/Cache_Data", "Discord"),
  ]
  static let browsers = [
    "VS Code": "com.microsoft.VSCode", "Slack": "com.tinyspeck.slackmacgap",
    "Discord": "com.hnc.Discord", "Firefox": "org.mozilla.firefox", "Chrome": "com.google.Chrome",
    "Edge": "com.microsoft.edgemac",
    "Brave": "com.brave.Browser", "Xcode": "com.apple.dt.Xcode",
  ]
  static let installers = "Old installers", logs = "Archived logs", copies = "Duplicate downloads"
  static let personalFile = "Personal file · check first"
  static let personalRoots = ["Downloads", "Desktop", "Documents", "Movies"]
  static let reviewed = [installers, logs, copies]
  static let MiB: Int64 = 1 << 20
  static func allowed(_ url: URL, group: String, home: URL) -> Bool {
    let path = url.path
    let root: String
    switch group {
    case personalFile:
      // Only loose files. Never offer files inside project trees or libraries.
      let parent = url.deletingLastPathComponent()
      guard personalRoots.contains(parent.lastPathComponent),
        parent.deletingLastPathComponent().path == home.path
      else { return false }
      root = parent.lastPathComponent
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
    case personalFile:
      return [
        "dmg", "pkg", "iso", "xip", "zip", "rar", "7z", "gz", "tar", "mov", "mp4", "m4v", "mkv",
        "avi", "webm", "wav", "mp3", "m4a", "pdf", "png", "jpg", "jpeg", "heic", "tiff",
      ].contains(ext)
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
    case "Firefox":
      return path.contains("/cache2/entries/")
        && url.lastPathComponent.range(of: "^[0-9A-Fa-f]{40}$", options: .regularExpression) != nil
    case "Xcode":
      if path.contains("/ModuleCache.noindex/") && ext == "pcm" { return true }
      return path.contains("/Build/Intermediates.noindex/")
        && ["o", "pcm", "swiftmodule", "bc"].contains(ext)
    case "Chrome", "Edge", "Brave", "VS Code", "Slack", "Discord":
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
    if row.manual { return row.allocated >= 10 * MiB }
    if row.group == copies { return row.allocated >= MiB }
    return row.allocated >= 256 * 1024 && now.timeIntervalSince(row.modified) >= 30 * 86400
  }

  static func unchanged(_ row: DiskCandidate, home: URL) -> Bool {
    guard direct(row.url), stamp(row.url, group: row.group) == row else { return false }
    var base = stat()
    return lstat(home.path, &base) == 0 && base.st_dev == row.device
  }

  static func localFile(_ url: URL, home: URL) -> Bool {
    var part = url
    let keys: Set<URLResourceKey> = [
      .isUbiquitousItemKey, .isAliasFileKey, .isPackageKey, .isSymbolicLinkKey,
    ]
    while part.path != home.path {
      guard part.path.hasPrefix(home.path + "/"),
        let flags = try? part.resourceValues(forKeys: keys),
        flags.isAliasFile != true, flags.isSymbolicLink == false, flags.isUbiquitousItem != true,
        flags.isPackage != true
      else { return false }
      part.deleteLastPathComponent()
    }
    return true
  }
  static func verified(
    _ row: DiskCandidate, home: URL, now: Date = Date(),
    keeper: DiskCandidate? = nil
  ) -> Bool {
    guard row.selectable, qualifies(row, home: home, now: now), unchanged(row, home: home) else {
      return false
    }
    guard localFile(row.url, home: home) else { return false }
    if row.group == copies {
      guard let keeper, localFile(keeper.url, home: home), keeper.inode != row.inode,
        keeper.size == row.size,
        allowed(keeper.url, group: copies, home: home), unchanged(keeper, home: home),
        let hash = fingerprint(row), fingerprint(keeper) == hash
      else { return false }
      return unchanged(keeper, home: home) && unchanged(row, home: home)
    }
    return true
  }
  // Verified cache patterns are deliberately narrower than Trash eligibility.
  static func rebuildable(_ row: DiskCandidate, home: URL) -> Bool {
    guard row.cache, allowed(row.url, group: row.group, home: home) else { return false }
    let name = row.url.lastPathComponent
    switch row.group {
    case "Homebrew":
      return name.range(of: #"^[a-f0-9]{64}--.+"#, options: .regularExpression) != nil
    case "pip":
      return name.range(of: #"^[a-f0-9]{56}\.body$"#, options: .regularExpression) != nil
    case "Python wheels":
      return name.range(of: #"^.+-[\w.]+-[\w.]+-[\w.]+\.whl$"#, options: .regularExpression) != nil
    case "Xcode", "Chrome", "Brave", "Edge", "Firefox", "VS Code", "Slack", "Discord":
      return true
    default: return false
    }
  }

  enum CleanFailure: Error {
    case changed, inUse, unconfirmed, denied
    var message: String {
      switch self {
      case .changed: return "Changed, missing or no longer eligible. Rescan."
      case .inUse: return "In use. Close the app or finish the build and retry."
      case .unconfirmed: return "Check Finder Trash. The move could not be verified."
      case .denied: return "Check folder permissions and rescan."
      }
    }
  }

  // This entry point accepts only rebuildable cache files. No recursion, wildcards,
  // general-purpose deletion or emptying the user's Trash.
  static func eraseCache(_ row: DiskCandidate, home: URL) throws {
    guard rebuildable(row, home: home), verified(row, home: home) else {
      throw CleanFailure.changed
    }
    let parent = row.url.deletingLastPathComponent().path
    let leaf = row.url.lastPathComponent
    // Foundation may spell the macOS temporary root as /var even after resolving
    // symlinks. Keep O_NOFOLLOW_ANY for all components of the physical path.
    let physical = parent.hasPrefix("/var/") ? "/private" + parent : parent
    let dir = open(physical, O_RDONLY | O_DIRECTORY | O_NOFOLLOW_ANY | O_CLOEXEC)
    guard dir >= 0 else { throw CleanFailure.denied }
    defer { close(dir) }
    let fd = openat(dir, leaf, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
    guard fd >= 0 else { throw CleanFailure.changed }
    defer { close(fd) }
    guard flock(fd, LOCK_EX | LOCK_NB) == 0 else { throw CleanFailure.inUse }
    var info = stat()
    var named = stat()
    guard !Task.isCancelled, fstat(fd, &info) == 0, info.st_ino == row.inode,
      info.st_dev == row.device,
      fstatat(dir, leaf, &named, AT_SYMLINK_NOFOLLOW) == 0,
      named.st_ino == row.inode, named.st_dev == row.device, named.st_nlink == 1,
      named.st_mode & S_IFMT == S_IFREG, named.st_uid == getuid(), named.st_size == row.size,
      named.st_ctimespec.tv_sec == row.change, named.st_ctimespec.tv_nsec == row.revision,
      named.st_mtimespec.tv_sec == row.seconds, named.st_mtimespec.tv_nsec == row.nanos
    else { throw CleanFailure.changed }
    guard unlinkat(dir, leaf, 0) == 0 else { throw CleanFailure.denied }
  }

  static func trash(_ row: DiskCandidate, home: URL, keeper: DiskCandidate? = nil) throws
    -> BinReceipt
  {
    guard verified(row, home: home, keeper: keeper) else {
      throw CleanFailure.changed
    }
    guard !Task.isCancelled else { throw CancellationError() }
    var result: NSURL?
    try FileManager.default.trashItem(at: row.url, resultingItemURL: &result)
    guard let dest = result as URL?, let moved = stamp(dest, group: row.group),
      moved.inode == row.inode, moved.device == row.device
    else { throw CleanFailure.unconfirmed }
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

enum CleanOutcome {
  case completed(BinReceipt?)
  case skipped(String)
}
struct CleanupReport {
  let permanent: Bool
  var count = 0
  var bytes: Int64 = 0
  var delta: Int64?
  var skipped = [String: Int]()
  var summary: String {
    let amount = ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    let action = permanent ? "cache files deleted" : "files moved to Trash"
    return "\(count) \(action) · \(amount) · \(skipped.values.reduce(0,+)) skipped"
  }
}
extension DeepClean {
  static func perform(_ row: DiskCandidate, home: URL, permanent: Bool, keeper: DiskCandidate?)
    -> CleanOutcome
  {
    guard !Task.isCancelled else { return .skipped("Stopped") }
    do {
      if permanent {
        try eraseCache(row, home: home)
        return .completed(nil)
      }
      return .completed(try trash(row, home: home, keeper: keeper))
    } catch let problem as CleanFailure {
      return .skipped(problem.message)
    } catch {
      return .skipped(
        "Finder could not move the file. Check permissions (error \((error as NSError).code)).")
    }
  }
}
