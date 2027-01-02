import CryptoKit
import Darwin
import Foundation

struct CleanOptions: Equatable {
  var fullMac = false
  var personal = false
  var developer = false
  var appCaches = false
  var duplicates = false
  var largeMiB = 100
  var oldDays = 90
}

struct StorageProgress {
  let phase: String
  let inspected: Int
  let fraction: Double?
}

extension DeepClean {
  // Read only matching-size local Downloads on explicit request. Never follow
  // a replaced leaf. Refuse changed objects before and after the streaming read.
  static func fingerprint(_ row: DiskCandidate) -> SHA256
    .Digest?
  {
    guard direct(row.url), stamp(row.url, group: row.group) == row else { return nil }
    let fd = open(row.path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK)
    guard fd >= 0 else { return nil }
    let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
    defer { try? file.close() }
    var info = stat()
    guard fstat(fd, &info) == 0, info.st_dev == row.device, info.st_ino == row.inode,
      info.st_size == row.size, info.st_nlink == 1, info.st_mode & S_IFMT == S_IFREG,
      info.st_flags & UInt32(SF_DATALESS) == 0
    else { return nil }
    var hash = SHA256()
    var left = row.size
    while left > 0 {
      guard !Task.isCancelled,
        let data = try? file.read(upToCount: Int(min(MiB, left))), !data.isEmpty
      else { return nil }
      hash.update(data: data)
      left -= Int64(data.count)
    }
    guard stamp(row.url, group: row.group) == row else { return nil }
    return hash.finalize()
  }

  static func scan(
    home: URL, now: Date = Date(), options: CleanOptions = CleanOptions(), volume: URL? = nil,
    progress: @escaping @Sendable (StorageProgress) -> Void = { _ in }
  ) -> StorageSurvey {
    Inventory(home: home, now: now, options: options, progress: progress).run(volume ?? home)
  }

  // A single descriptor-relative pass. Each subtree contributes to exactly one
  // map bucket. Mapping a folder never grants permission to move its contents.
  private final class Inventory {
    let home: URL, now: Date, options: CleanOptions
    let progress: @Sendable (StorageProgress) -> Void
    var out = StorageSurvey()
    var rows = [String: DiskCandidate]()
    var downloads = [Int64: [DiskCandidate]]()
    var roots = [String: String]()
    var links = Set<UInt64>()
    var device: dev_t = 0
    var entries = 0
    var lastUpdate: Double = 0
    var rootFraction: Double?
    var volume = ""
    init(
      home: URL, now: Date, options: CleanOptions,
      progress: @escaping @Sendable (StorageProgress) -> Void
    ) {
      self.home = home
      self.now = now
      self.options = options
      self.progress = progress
      out.options = options
      roots = [
        "Downloads": "Downloads", "Library/Logs": logs,
        "Library/Caches/uv/archive-v0": "Package archives",
      ]
      for (part, group) in cacheRoots { roots[part] = group }
      if options.personal || options.fullMac {
        for part in personalRoots.dropFirst() { roots[part] = "Personal" }
      }
      if options.appCaches || options.fullMac { roots["Library/Caches"] = "App footprints" }
      if options.developer || options.fullMac {
        for part in [
          "Library/Developer/Xcode/Archives", "Library/Developer/Xcode/iOS DeviceSupport",
          "Library/Developer/CoreSimulator/Devices",
          "Library/Application Support/MobileSync/Backup",
        ] {
          roots[part] = "Protected"
        }
      }
    }
    func run(_ root: URL) -> StorageSurvey {
      out.scanned = true
      var base = stat()
      guard direct(home), lstat(home.path, &base) == 0, base.st_mode & S_IFMT == S_IFDIR else {
        out.partial = true
        out.notes.append("Home folder unavailable")
        return out
      }
      device = base.st_dev
      volume = root.path
      if options.fullMac {
        start(volume, "Startup disk", volume == home.path ? "" : "Protected")
      } else {
        let selected = roots.keys.sorted().filter { part in
          !roots.keys.contains(where: { part.hasPrefix($0 + "/") })
        }
        for (index, part) in selected.enumerated() {
          rootFraction = Double(index) / Double(selected.count)
          if Task.isCancelled { break }
          start(home.appendingPathComponent(part).path, part, roots[part]!)
        }
      }
      if options.duplicates && !Task.isCancelled { compare() }
      out.items = rows.values.sorted {
        $0.allocated == $1.allocated ? $0.path < $1.path : $0.allocated > $1.allocated
      }
      out.partial = out.partial || Task.isCancelled
      out.notes.append(
        "\(entries.formatted()) entries visited · \(out.changed) disappeared during scan")
      out.notes.append(
        "Skipped links, other volumes, offline items and excluded locations · \(out.skipped.formatted())"
      )
      if out.blocked + out.errors > 0 {
        out.notes.append("Examples of inaccessible paths (up to 16)")
        out.notes += out.examples
      }
      return out
    }
    func start(_ path: String, _ bucket: String, _ group: String) {
      var info = stat()
      guard lstat(path, &info) == 0 else {
        if errno != ENOENT || options.fullMac { out.failure(path, errno) }
        if options.fullMac { out.partial = true }
        return
      }
      guard direct(URL(fileURLWithPath: path, isDirectory: true)), info.st_mode & S_IFMT == S_IFDIR,
        info.st_dev == device
      else {
        out.notes.append(bucket + " · redirected or on another volume")
        out.skipped += 1
        if options.fullMac { out.partial = true }
        return
      }
      let before = entries
      progress(StorageProgress(phase: bucket, inspected: out.examined, fraction: rootFraction))
      out.places[bucket] = URL(fileURLWithPath: path, isDirectory: true)
      descend(AT_FDCWD, path, path, bucket, group)
      out.notes.append("\(bucket) · \((entries-before).formatted()) entries")
    }

    func descend(_ parent: Int32, _ name: String, _ path: String, _ bucket: String, _ group: String)
    {
      let fd = openat(parent, name, O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK)
      guard fd >= 0 else {
        out.failure(path, errno)
        return
      }
      var check = stat()
      guard fstat(fd, &check) == 0, check.st_dev == device,
        check.st_flags & UInt32(SF_DATALESS) == 0
      else {
        close(fd)
        out.skipped += 1
        return
      }
      guard let dir = fdopendir(fd) else {
        let code = errno
        close(fd)
        out.failure(path, code)
        return
      }
      defer { closedir(dir) }
      let prefix = path == "/" ? "/" : path + "/"
      while !Task.isCancelled {
        errno = 0
        guard let entry = readdir(dir) else {
          if errno != 0 { out.failure(path, errno) }
          break
        }
        let length = Int(entry.pointee.d_namlen)
        let item = withUnsafeBytes(of: &entry.pointee.d_name) {
          String(decoding: $0.prefix(length), as: UTF8.self)
        }
        if item == "." || item == ".." { continue }
        entries += 1
        if entries % 2048 == 0 {
          let tick = ProcessInfo.processInfo.systemUptime
          if tick - lastUpdate > 0.2 {
            lastUpdate = tick
            progress(
              StorageProgress(phase: bucket, inspected: out.examined, fraction: rootFraction))
          }
        }
        var meta = stat()
        guard fstatat(fd, item, &meta, AT_SYMLINK_NOFOLLOW) == 0 else {
          out.failure(prefix + item, errno)
          continue
        }
        guard meta.st_dev == device, meta.st_flags & UInt32(SF_DATALESS) == 0 else {
          out.skipped += 1
          continue
        }
        switch meta.st_mode & S_IFMT {
        case S_IFDIR:
          folder(fd, item, path, prefix + item, bucket, group)
        case S_IFREG:
          if meta.st_nlink > 1 && !links.insert(meta.st_ino).inserted {
            out.skipped += 1
            continue
          }
          out.examined += 1
          let allocated = meta.st_blocks * 512
          out.groupTotals[bucket, default: 0] += allocated
          if out.places[bucket] == nil {
            out.places[bucket] = URL(fileURLWithPath: path, isDirectory: true)
          }
          guard allocated >= 256 * 1024, meta.st_uid == getuid(), meta.st_nlink == 1,
            !item.hasPrefix("."), group != "Protected", group != "App footprints"
          else { continue }
          let old = now.timeIntervalSince1970 - Double(meta.st_mtimespec.tv_sec)
          let large = allocated >= Int64(options.largeMiB) * MiB
          let aged = allocated >= 10 * MiB && old >= Double(options.oldDays) * 86400
          let download = group == "Downloads"
          if !large && !aged && !(download && options.duplicates && allocated >= MiB)
            && (group.isEmpty || group == "Personal" || old < 30 * 86400)
          {
            continue
          }
          autoreleasepool {
            inspect(prefix + item, group, large, aged, meta.st_ino)
          }
        default: out.skipped += 1
        }
      }
    }
    private static let packages: Set<String> = [
      "app", "bundle", "photoslibrary", "framework", "pkg", "xcodeproj", "xcarchive", "fcpbundle",
      "plugin", "saver", "vmwarevm", "pvm",
    ]
    func folder(
      _ fd: Int32, _ item: String, _ parent: String, _ path: String, _ bucket: String,
      _ group: String
    ) {
      // /System/Volumes/Data mirrors the writable paths already visible via firmlinks.
      if ["/System/Volumes", "/Volumes", "/Network", "/dev", "/net", "/home"].contains(path)
        || (parent == "/Users" && path != home.path && item != "Shared")
      {
        out.skipped += 1
        return
      }
      var key = bucket
      var next = group
      if path == home.path {
        key = "Home"
        next = ""
      } else if parent == volume {
        key = path
        next = "Protected"
      }
      if parent == home.path || parent == home.path + "/Library" {
        key = String(path.dropFirst(home.path.count + 1))
        next = item.hasPrefix(".") || item == "Library" || parent != home.path ? "Protected" : ""
      }
      if parent == home.path + "/Library/Caches" { key = "Other caches / " + item }
      if path.hasPrefix(home.path + "/"),
        let type = roots[String(path.dropFirst(home.path.count + 1))]
      {
        key = String(path.dropFirst(home.path.count + 1))
        next = type
      }
      if item.hasPrefix(".")
        || (item.contains(".")
          && Self.packages.contains(String(item.split(separator: ".").last ?? "").lowercased()))
      {
        next = "Protected"
      }
      if key != bucket && out.places[key] == nil {
        out.places[key] = URL(fileURLWithPath: path, isDirectory: true)
      }
      descend(fd, item, path, key, next)
    }
    func inspect(_ path: String, _ group: String, _ large: Bool, _ aged: Bool, _ inode: UInt64) {
      let url = URL(fileURLWithPath: path, isDirectory: false)
      guard let row = stamp(url, group: group), row.inode == inode, row.device == device else {
        return
      }
      if row.disposable {
        if qualifies(row, home: home, now: now), localFile(url, home: home) {
          rows[path] = row
          if rebuildable(row, home: home) { out.recommended.insert(path) }
        }
        return
      }
      guard large || aged || group == "Downloads", localFile(url, home: home) else { return }
      if group == "Downloads" {
        if options.duplicates && row.allocated >= MiB && allowed(url, group: copies, home: home) {
          downloads[row.size, default: []].append(row)
        }
        let installer = row.classified(installers)
        if qualifies(installer, home: home, now: now) {
          rows[path] = installer
          return
        }
      }
      if large || aged {
        let personal = options.fullMac && allowed(url, group: personalFile, home: home)
        rows[path] = row.classified(personal ? personalFile : (large ? "Large files" : "Old files"))
      }
    }
    func compare() {
      var remaining = downloads.values.reduce(0) { $0 + ($1.count > 1 ? $1.count : 0) }
      let total = max(1, remaining)
      for size in downloads.keys.sorted(by: >) {
        guard let candidates = downloads[size], candidates.count > 1 else { continue }
        var first = [SHA256.Digest: DiskCandidate]()
        for row in candidates.sorted(by: {
          $0.seconds == $1.seconds ? $0.path < $1.path : $0.seconds < $1.seconds
        }) {
          if Task.isCancelled { return }
          let tick = ProcessInfo.processInfo.systemUptime
          if remaining == total || tick - lastUpdate > 0.2 {
            lastUpdate = tick
            progress(
              StorageProgress(
                phase: "Comparing downloads · \(remaining) left", inspected: out.examined,
                fraction: 1 - Double(remaining) / Double(total)))
          }
          remaining -= 1
          guard let digest = fingerprint(row) else {
            out.unreadCopies += 1
            continue
          }
          out.compared += size
          if let keeper = first[digest] {
            rows[keeper.path] = nil
            out.keepers[row.path] = keeper
            rows[row.path] = row.classified(copies)
          } else {
            first[digest] = row
          }
        }
      }
      out.notes.append("Duplicate check · \(out.unreadCopies) changed or unreadable files skipped")
    }
  }
}
