import SwiftUI

struct SignatureRecord: Codable {
  let mark, summary: String
  var date = Date()
}

extension Pulse {
  func monitor(_ model: Dashboard) async {
    var lastFlow = Date.distantPast
    while !Task.isCancelled {
      try? await Task.sleep(for: .seconds(12))
      let sentinel = model.sentinel
      guard !sentinel.state.paused, !sentinel.stale else { continue }
      if Date().timeIntervalSince(lastFlow) > 25 {
        lastFlow = Date()
        do {
          let response = try await Engine.request(["operation": "diagnostics", "task": "flows"])
          guard let rows = response.rows, !sentinel.state.paused else { continue }
          let previous = Set(
            (book.flows ?? []).map { String($0.prefix(upTo: $0.lastIndex(of: "·") ?? $0.endIndex)) }
          )
          let current = Set(
            rows.map { String($0.prefix(upTo: $0.lastIndex(of: "·") ?? $0.endIndex)) })
          let added = current.subtracting(previous).sorted()
          let removed = previous.subtracting(current).sorted()
          book.flows = rows
          book.flowDate = Date()
          if !added.isEmpty { log("Network", "Peer activity · " + added.joined(separator: ", ")) }
          if !removed.isEmpty {
            log("Network", "No longer seen · " + removed.joined(separator: ", "))
          }
        } catch {}
      }
      let marks = sentinel.state.marks.filter { $0.key.hasSuffix(".app") }
      let ordered = marks.keys.sorted { a, b in
        let seenA = book.signatures?[a] != nil
        let seenB = book.signatures?[b] != nil
        return seenA == seenB ? a < b : seenA
      }
      if let app = ordered.first(where: { book.signatures?[$0]?.mark != marks[$0] }),
        let mark = marks[app]
      {
        let result = try? await Engine.request([
          "operation": "diagnostics", "task": "signature", "app": app,
        ])
        guard !sentinel.state.paused, sentinel.state.marks[app] == mark else { continue }
        let summary = result?.rows?.first ?? "unavailable"
        let old = book.signatures?[app]
        if book.signatures == nil { book.signatures = [:] }
        book.signatures?[app] = SignatureRecord(mark: mark, summary: summary)
        if !summary.hasPrefix("verified") || (old != nil && old?.summary != summary) {
          log("Trust", app + " · " + summary, true)
        }
        event?("trust")
        save()
      }
    }
  }
}

extension RecordBook {
  func investigation(_ point: Moment, events: [Moment]) -> [String] {
    let nearby = events.filter { abs($0.date.timeIntervalSince(point.date)) < 600 }
    let names = Set(nearby.map(\.group))
    var output = [String]()
    if names.contains("WhatsApp") && names.contains("Network") {
      output.append(
        "Bridge activity coincided with network changes. Compare watchdog interruption times with the endpoint history before reconnecting."
      )
    }
    if names.contains("Jobs") && (names.contains("Trust") || names.contains("Sentinel")) {
      output.append(
        "A job transition overlaps a security observation. Compare the job’s executable and signature before retrying."
      )
    }
    if let before = history.last(where: {
      $0.date <= point.date && point.date.timeIntervalSince($0.date) < 900
    }),
      let after = history.first(where: {
        $0.date > point.date && $0.date.timeIntervalSince(point.date) < 900
      })
    {
      if let a = before.free, let b = after.free, a - b > 500e6 {
        output.append("Free storage fell by " + capacity(a - b) + ". Check the largest new files.")
      }
      if let a = before.cpu, let b = after.cpu, abs(a - b) > 20 {
        output.append("CPU changed from " + pct(a) + " to " + pct(b) + ". Check overlapping tasks.")
      }
    }
    let repeated = events.filter {
      $0.text == point.text && $0.group == point.group && $0.date < point.date
        && point.date.timeIntervalSince($0.date) < 604800
    }
    if !repeated.isEmpty {
      output.append("Same observation appeared \(repeated.count) more times in the preceding week.")
    }
    if output.isEmpty {
      output.append(
        "No repeated pattern or cross-service signal found in the available observations.")
    }
    return output
  }
  func pace(slot: Int, usage: DailyUsage, now: Date = Date()) -> String {
    guard let tz = TimeZone(identifier: usage.zone), usage.current(at: now) else {
      return "Waiting for a fresh quota"
    }
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = tz
    guard let interval = cal.dateInterval(of: .day, for: now) else { return usage.forecast(now) }
    let elapsed = now.timeIntervalSince(interval.start)
    let samples = (quotaHistory ?? []).filter {
      $0.slot == slot && $0.zone == usage.zone && $0.date < interval.start
    }
    let grouped = Dictionary(grouping: samples, by: { cal.startOfDay(for: $0.date) })
    var additional = [Int]()
    for (start, day) in grouped {
      guard let late = day.last, cal.component(.hour, from: late.date) == 23,
        let near = day.min(by: {
          abs($0.date.timeIntervalSince(start) - elapsed)
            < abs($1.date.timeIntervalSince(start) - elapsed)
        }),
        abs(near.date.timeIntervalSince(start) - elapsed) < 1800
      else { continue }
      additional.append(max(0, late.used - near.used))
    }
    guard additional.count >= 3 else { return usage.forecast(now) }
    additional.sort()
    let left = additional.map { max(usage.remaining - $0, 0) }
    return
      "Projected left at midnight · \(left[left.count/2]) median (\(left.last ?? 0)–\(left.first ?? 0) across \(left.count) comparable days)"
  }
}
struct QuotaPoint: Codable {
  var date = Date()
  let slot, used: Int
  let zone: String
}

struct CleanupItem: Identifiable {
  let url: URL
  let inode: UInt64
  let date: Date
  var id: URL { url }
  static let base = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(
    "Library/Developer/Xcode/DerivedData")
  static func inspect(_ url: URL, root: URL = base) -> CleanupItem? {
    let fm = FileManager.default
    guard url.deletingLastPathComponent().standardizedFileURL.path == root.standardizedFileURL.path,
      url.resolvingSymlinksInPath().path == url.standardizedFileURL.path,
      url.lastPathComponent.range(of: "^.+-[a-z]{28}$", options: .regularExpression) != nil,
      let attrs = try? fm.attributesOfItem(atPath: url.path),
      attrs[.type] as? FileAttributeType == .typeDirectory,
      (attrs[.ownerAccountID] as? NSNumber)?.uint32Value == getuid(),
      let inode = (attrs[.systemFileNumber] as? NSNumber)?.uint64Value,
      let date = attrs[.modificationDate] as? Date, Date().timeIntervalSince(date) > 30 * 86400,
      fm.fileExists(atPath: url.appendingPathComponent("info.plist").path)
    else { return nil }
    return CleanupItem(url: url, inode: inode, date: date)
  }
}
struct Cleanup: View {
  @State var items = [CleanupItem]()
  @State var selection: CleanupItem?
  @State var note = ""
  let agent: LocalAgent
  func scan() {
    items =
      ((try? FileManager.default.contentsOfDirectory(
        at: CleanupItem.base, includingPropertiesForKeys: nil)) ?? []).compactMap {
        CleanupItem.inspect($0)
      }.sorted { $0.date < $1.date }
  }
  var body: some View {
    Panel("Cleanup · Xcode build data") {
      Text(
        "Only project build folders with a directory date older than 30 days are listed. Close Xcode and stop builds first. Projects may need to rebuild. Restore from Trash if needed."
      ).foregroundStyle(steel)
      if !note.isEmpty { Text(note).foregroundStyle(gold) }
      DisclosureGroup("\(items.count) candidates") {
        ForEach(items) { item in
          HStack {
            Text(item.url.lastPathComponent).lineLimit(1).truncationMode(.middle)
            Spacer()
            Text(item.date.formatted(date: .abbreviated, time: .omitted))
            Button("Inspect") { NSWorkspace.shared.activateFileViewerSelecting([item.url]) }
            Button("Move to Trash…") { selection = item }
          }
        }
      }
    }.task { scan() }.alert(
      "Move this build directory to Trash?",
      isPresented: Binding(get: { selection != nil }, set: { if !$0 { selection = nil } }),
      presenting: selection
    ) { item in
      Button("Move to Trash", role: .destructive) {
        guard let fresh = CleanupItem.inspect(item.url), fresh.date == item.date,
          fresh.inode == item.inode,
          NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dt.Xcode")
            .isEmpty
        else {
          note = "Close Xcode and check whether the folder changed."
          scan()
          return
        }
        do {
          try FileManager.default.trashItem(at: item.url, resultingItemURL: nil)
          note = "Moved to Trash."
          agent.record("storage")
        } catch { note = "Could not move this folder." }
        scan()
      }
      Button("Cancel", role: .cancel) {}
    } message: { item in
      Text(item.url.path)
    }
  }
}
