import CryptoKit
import Darwin
import Foundation

struct CleanOptions: Equatable {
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
  let fraction: Double
}

extension DeepClean {
  // Read only matching-size local Downloads on explicit request. Never follow
  // a replaced leaf. Refuse changed objects before and after the streaming read.
  static func fingerprint(_ row: DiskCandidate, until deadline: Double = .infinity) -> SHA256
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
      guard !Task.isCancelled, ProcessInfo.processInfo.systemUptime < deadline,
        let data = try? file.read(upToCount: Int(min(MiB, left))), !data.isEmpty
      else { return nil }
      hash.update(data: data)
      left -= Int64(data.count)
    }
    guard stamp(row.url, group: row.group) == row else { return nil }
    return hash.finalize()
  }

  static func scan(
    home: URL, now: Date = Date(), options: CleanOptions = CleanOptions(),
    progress: @Sendable (StorageProgress) -> Void = { _ in }
  ) -> StorageSurvey {
    var out = StorageSurvey()
    out.options = options
    let fm = FileManager.default
    let deadline = ProcessInfo.processInfo.systemUptime + 90
    var base = stat()
    guard direct(home), lstat(home.path, &base) == 0, base.st_mode & S_IFMT == S_IFDIR else {
      out.partial = true
      out.notes.append("Home folder unavailable")
      return out
    }
    var roots: [(part: String, group: String)] =
      [
        ("Downloads", "Downloads"), ("Library/Logs", logs),
        ("Library/Caches/uv/archive-v0", "Package archives"),
      ] + cacheRoots
    if options.personal {
      roots += ["Desktop", "Documents", "Movies"].map { ($0, "Personal") }
    }
    if options.appCaches { roots.append(("Library/Caches", "App footprints")) }
    if options.developer {
      roots += [
        ("Library/Developer/Xcode/Archives", "Project archives"),
        ("Library/Developer/Xcode/iOS DeviceSupport", "Device support"),
        ("Library/Developer/CoreSimulator/Devices", "Simulators"),
        ("Library/Application Support/MobileSync/Backup", "Device backups"),
      ]
    }
    var rows = [String: DiskCandidate]()
    var downloads = [Int64: [DiskCandidate]]()
    let keys: [URLResourceKey] = [
      .isDirectoryKey, .isSymbolicLinkKey, .isPackageKey, .isAliasFileKey, .isUbiquitousItemKey,
    ]
    let keySet = Set(keys)
    let steps = Double(roots.count + (options.duplicates ? 1 : 0))
    for (index, entry) in roots.enumerated() {
      let (part, group) = entry
      let root = home.appendingPathComponent(part)
      if Task.isCancelled || ProcessInfo.processInfo.systemUptime >= deadline {
        out.partial = true
        out.notes.append("Stopped before finishing all folders")
        break
      }
      progress(
        StorageProgress(phase: part, inspected: out.examined, fraction: Double(index) / steps))
      var rootInfo = stat()
      if lstat(root.path, &rootInfo) != 0 {
        if errno != ENOENT {
          out.partial = true
          out.notes.append(part + " · inaccessible")
        }
        continue
      }
      guard direct(root), rootInfo.st_mode & S_IFMT == S_IFDIR, rootInfo.st_dev == base.st_dev
      else {
        out.partial = true
        out.notes.append(part + " · redirected or on another volume")
        continue
      }
      var count = 0
      var failures = 0
      var truncated = false
      let footprint = group == "App footprints"
      let summaryOnly =
        footprint
        || ["Project archives", "Device support", "Simulators", "Device backups"].contains(group)
      let excluded = Set(
        roots.map(\.part).filter { $0.hasPrefix("Library/Caches/") }.map {
          home.appendingPathComponent($0).path
        })
      guard
        let list = fm.enumerator(
          at: root, includingPropertiesForKeys: keys,
          options: summaryOnly
            ? [.skipsHiddenFiles] : [.skipsHiddenFiles, .skipsPackageDescendants],
          errorHandler: { _, _ in
            failures += 1
            return failures < 50
          })
      else {
        out.notes.append(part + " · access denied")
        out.partial = true
        continue
      }
      out.places[part] = root
      if !footprint { out.groupTotals[part] = 0 }
      for case let item as URL in list {
        // Foundation enumerates /var under /private/var on macOS.
        let url =
          home.path.hasPrefix("/var/") && item.path.hasPrefix("/private/var/")
          ? URL(fileURLWithPath: String(item.path.dropFirst(8))) : item
        if Task.isCancelled || count >= 60000 || ProcessInfo.processInfo.systemUptime >= deadline {
          truncated = true
          break
        }
        count += 1
        if count % 2000 == 0 {
          progress(
            StorageProgress(
              phase: part, inspected: out.examined,
              fraction: (Double(index) + Double(count) / 60000) / steps))
        }
        guard let flags = try? url.resourceValues(forKeys: keySet),
          flags.isSymbolicLink == false, flags.isAliasFile != true, flags.isUbiquitousItem != true,
          summaryOnly || flags.isPackage != true
        else {
          list.skipDescendants()
          out.skipped += 1
          continue
        }
        if flags.isDirectory == true {
          if footprint && excluded.contains(url.path) {
            list.skipDescendants()
            continue
          }
          var dir = stat()
          if lstat(url.path, &dir) != 0 || dir.st_dev != base.st_dev
            || dir.st_mode & S_IFMT != S_IFDIR
            || dir.st_flags & UInt32(SF_DATALESS) != 0
          {
            list.skipDescendants()
            out.skipped += 1
          }
          continue
        }
        out.examined += 1
        guard let row = stamp(url, group: group), row.device == base.st_dev else {
          out.skipped += 1
          continue
        }
        let relative = row.path.dropFirst(root.path.count + 1)
        if footprint, relative.contains("/"), let name = relative.split(separator: "/").first {
          let key = "Other caches / " + name
          out.places[key] = root.appendingPathComponent(String(name))
          out.groupTotals[key, default: 0] += row.allocated
          continue
        }
        out.groupTotals[part, default: 0] += row.allocated
        if summaryOnly { continue }
        if row.disposable {
          if qualifies(row, home: home, now: now) { rows[row.path] = row }
          continue
        }
        if group == "Downloads" {
          if options.duplicates && row.allocated >= MiB
            && allowed(row.url, group: copies, home: home)
          {
            downloads[row.size, default: []].append(row)
          }
          let installer = row.classified(installers)
          if qualifies(installer, home: home, now: now) {
            rows[row.path] = installer
            continue
          }
        }
        if row.allocated >= Int64(options.largeMiB) * MiB {
          rows[row.path] = row.classified("Large files")
        } else if row.allocated >= 10 * MiB
          && now.timeIntervalSince(row.modified) >= Double(options.oldDays) * 86400
        {
          rows[row.path] = row.classified("Old files")
        }
      }
      out.skipped += failures
      if failures > 0 || truncated { out.partial = true }
      out.notes.append(
        "\(part) · \(count) entries" + (truncated || failures > 0 ? " · incomplete" : ""))
    }
    if options.duplicates && !Task.isCancelled {
      progress(
        StorageProgress(
          phase: "Comparing matching downloads", inspected: out.examined,
          fraction: Double(roots.count) / steps))
      let budget = 8192 * MiB
      var omitted = 0
      for size in downloads.keys.sorted(by: >) {
        guard let candidates = downloads[size], candidates.count > 1 else { continue }
        if Task.isCancelled || ProcessInfo.processInfo.systemUptime >= deadline {
          out.partial = true
          out.notes.append("Duplicate check stopped before completion")
          break
        }
        var first = [SHA256.Digest: DiskCandidate]()
        for row in candidates.sorted(by: {
          $0.seconds == $1.seconds ? $0.path < $1.path : $0.seconds < $1.seconds
        }) {
          if Task.isCancelled { break }
          guard size <= budget - out.compared else {
            omitted += 1
            continue
          }
          out.compared += size
          guard let digest = fingerprint(row, until: deadline) else {
            omitted += 1
            continue
          }
          if let keeper = first[digest] {
            // The kept copy must never also be selected as an old installer.
            rows[keeper.path] = nil
            out.keepers[row.path] = keeper
            rows[row.path] = row.classified(copies)
          } else {
            first[digest] = row
          }
        }
      }
      if omitted > 0 { out.partial = true }
      out.notes.append("Duplicate check · \(omitted) skipped due to read limits or file changes")
    }
    out.items = rows.values.sorted {
      $0.allocated == $1.allocated ? $0.path < $1.path : $0.allocated > $1.allocated
    }
    if out.items.count > 5000 {
      out.partial = true
      out.notes.append("Showing the largest 5,000 results")
      out.items = Array(out.items.prefix(5000))
    }
    out.scanned = true
    return out
  }
}
