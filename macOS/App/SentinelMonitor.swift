import SwiftUI
import UniformTypeIdentifiers
import UserNotifications

struct SentinelFinding: Codable, Identifiable {
  let id, category, title, status, evidence, advice, target: String
  let details: [String]
  var priority: Int { ["high", "review", "unknown", "info", "ok"].firstIndex(of: status) ?? 2 }
  var label: String { ["Priority", "Review", "Unknown", "Observed", "Passed"][priority] }
  var color: Color { [danger, gold, steel, ice, mintLight][priority] }
}

struct SentinelScan: Decodable {
  let findings: [SentinelFinding]
  let marks: [String: String]
  let full: Bool
}

struct SentinelEvent: Codable, Identifiable {
  var id = UUID()
  var date = Date()
  let title, detail: String
  var important = false
}
struct ReviewRecord: Codable {
  var date = Date()
  var followUp: Bool
}
struct DeviceSummary: Codable, Identifiable {
  var id = UUID()
  var name: String
  var date: Date
  var notes: [String]
  var flags: Int
  var unknown: Int
  var manual: Bool
}

struct SentinelHistory: Codable {
  var current = [SentinelFinding]()
  var marks = [String: String]()
  var events = [SentinelEvent]()
  var reviews = [String: ReviewRecord]()
  var devices = [DeviceSummary]()
  var last, full, month, reminder: Date?
  var alerts = false
  var paused = false

  func due(_ topic: ReviewTopic) -> Bool {
    guard let record = reviews[topic.id] else { return true }
    return record.followUp || Date().timeIntervalSince(record.date) >= Double(topic.days) * 86400
  }
  mutating func log(_ title: String, _ detail: String, _ priority: Bool = false) {
    events.insert(SentinelEvent(title: title, detail: detail, important: priority), at: 0)
    if events.count > 250 { events.removeLast(events.count - 250) }
  }
  mutating func apply(_ scan: SentinelScan) -> Bool {
    var alert = false
    let initial = last == nil
    if initial {
      log(
        "Local baseline recorded",
        "\(scan.findings.count) checks. The first observation does not establish trust.")
    } else {
      let changed = scan.marks.keys.filter { marks[$0] != scan.marks[$0] }.sorted()
      let apps = changed.filter { $0.lowercased().hasSuffix(".app") }
      let jobs = changed.filter { !$0.lowercased().hasSuffix(".app") }
      let gone = marks.keys.filter { scan.marks[$0] == nil }.sorted()
      if !apps.isEmpty {
        log("Applications added or modified", apps.prefix(10).joined(separator: "\n"), true)
        alert = true
      }
      if !jobs.isEmpty {
        log("Background jobs added or modified", jobs.prefix(10).joined(separator: "\n"), true)
        alert = true
      }
      if !gone.isEmpty { log("Items no longer observed", gone.prefix(10).joined(separator: "\n")) }
    }
    marks = scan.marks
    for row in scan.findings {
      if let old = current.first(where: { $0.id == row.id }) {
        if old.status != row.status {
          let urgent = row.status == "high" || (old.status == "ok" && row.status == "review")
          log(row.title, old.label + " → " + row.label + " · " + row.evidence, urgent)
          if urgent { alert = true }
        }
        if row.id == "listeners" && row.status != "unknown" && old.status != "unknown" {
          let added = Set(row.details).subtracting(old.details).sorted()
          if !added.isEmpty {
            log("New network listeners", added.prefix(10).joined(separator: "\n"), true)
            alert = true
          }
        }
      } else if row.status == "high" {
        log(row.title, row.evidence, true)
        alert = true
      }
    }
    if scan.full {
      current = []
      full = Date()
    }
    current.removeAll { item in scan.findings.contains(where: { $0.id == item.id }) }
    current += scan.findings
    current.sort { ($0.priority, $0.title) < ($1.priority, $1.title) }
    last = Date()
    if initial { reminder = last }
    if Date().timeIntervalSince(reminder ?? .distantPast) >= 7 * 86400 {
      reminder = last
      let count = ReviewTopic.all.filter { due($0) }.count
      if count > 0 {
        log("Weekly reminder", "\(count) account and privacy reviews are due.")
        alert = true
      }
    }
    if scan.full
      && (month == nil || !Calendar.current.isDate(month!, equalTo: Date(), toGranularity: .month))
    {
      month = Date()
      log(
        "Monthly assessment",
        "\(current.filter{$0.priority<2}.count) to address · \(current.filter{$0.status=="unknown"}.count) unknown · \(ReviewTopic.all.filter {due($0)}.count) reviews due"
      )
    }
    return alert
  }
}

@MainActor
final class SentinelMonitor: ObservableObject {
  @Published private(set) var state = SentinelHistory()
  @Published var busy = false
  @Published var issue: String?
  @Published var notice: String?
  @Published var lastFailure: String?
  private let directory = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(
    ".local/share/mac-job-dashboard/sentinel")
  private var file: URL { directory.appendingPathComponent("history.json") }
  var event: ((String) -> Void)?
  private var started = false
  private var monitors = [DispatchSourceFileSystemObject]()
  private var debounce: Task<Void, Never>?
  private var pending = false
  private var canSave = true
  var pendingReviews: Int { ReviewTopic.all.filter { state.due($0) }.count }
  var priorities: Int { state.current.filter { $0.status == "high" }.count }
  var stale: Bool {
    lastFailure != nil || Date().timeIntervalSince(state.last ?? .distantPast) > 1800
  }
  func start() {
    guard !started else { return }
    started = true
    let fm = FileManager.default
    do {
      try fm.createDirectory(
        at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
      let attrs = try fm.attributesOfItem(atPath: directory.path)
      guard attrs[.type] as? FileAttributeType == .typeDirectory,
        attrs[.ownerAccountID] as? NSNumber == NSNumber(value: getuid())
      else { throw CocoaError(.fileReadNoPermission) }
      try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
      if fm.fileExists(atPath: file.path) {
        let info = try fm.attributesOfItem(atPath: file.path)
        guard info[.type] as? FileAttributeType == .typeRegular else {
          throw CocoaError(.fileReadNoPermission)
        }
        state = try JSONDecoder().decode(SentinelHistory.self, from: Data(contentsOf: file))
      }
    } catch {
      canSave = false
      issue = "Local history unavailable. This session will run in memory only."
    }
    watch()
    Task {
      if !state.paused { await run() }
      while !Task.isCancelled {
        try? await Task.sleep(for: .seconds(60))
        if !state.paused && Date().timeIntervalSince(state.last ?? .distantPast) >= 900 {
          await run(full: Date().timeIntervalSince(state.full ?? .distantPast) >= 86400)
        }
      }
    }
  }
  private func watch() {
    for path in [
      NSHomeDirectory() + "/Library/LaunchAgents", "/Library/LaunchAgents",
      "/Library/LaunchDaemons", "/Applications", NSHomeDirectory() + "/Applications",
    ] {
      let fd = open(path, O_EVTONLY | O_CLOEXEC)
      guard fd >= 0 else { continue }
      let source = DispatchSource.makeFileSystemObjectSource(
        fileDescriptor: fd, eventMask: [.write, .rename, .delete], queue: .main)
      source.setEventHandler { [weak self] in
        guard let self, !self.state.paused else { return }
        self.debounce?.cancel()
        self.debounce = Task {
          try? await Task.sleep(for: .seconds(3))
          if !Task.isCancelled && !self.state.paused {
            await self.run(full: Date().timeIntervalSince(self.state.full ?? .distantPast) >= 86400)
          }
        }
      }
      source.setCancelHandler { close(fd) }
      monitors.append(source)
      source.resume()
    }
  }
  private func save() {
    guard canSave else { return }
    do {
      try JSONEncoder().encode(state).write(to: file, options: .atomic)
      try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    } catch { issue = "Could not save Sentinel history. Check local storage." }
  }
  func run(full: Bool = true) async {
    if busy {
      pending = true
      return
    }
    busy = true
    defer { busy = false }
    do {
      guard
        let scan = try await Engine.request(["operation": "sentinel", "quick": !full]).sentinel,
        scan.full == full, !scan.findings.isEmpty
      else { throw Engine.failure("Empty assessment.") }
      event?("assessment")
      let alert = state.apply(scan)
      lastFailure = nil
      save()
      if alert && state.alerts {
        let body = UNMutableNotificationContent()
        body.title = "Sentinel · Review activity"
        body.body = "Open Jobdeck to inspect the latest security activity."
        try? await UNUserNotificationCenter.current().add(
          UNNotificationRequest(identifier: "sentinel.change", content: body, trigger: nil))
      }
    } catch {
      lastFailure = "Assessment failed. Showing the previous observations. Run again to retry."
    }
    if pending {
      pending = false
      Task { await run() }
    }
  }
  func toggleMonitoring() {
    state.paused.toggle()
    state.log(
      state.paused ? "Monitoring paused" : "Monitoring resumed",
      "Automatic checks while Jobdeck is running.")
    save()
    if !state.paused { Task { await run() } }
  }
  func toggleAlerts() async {
    if state.alerts {
      state.alerts = false
    } else {
      state.alerts =
        (try? await UNUserNotificationCenter.current().requestAuthorization(options: [
          .alert, .sound,
        ])) == true
      if !state.alerts {
        notice = "Allow Jobdeck in System Settings → Notifications to enable change alerts."
      }
    }
    save()
  }
  func review(_ topic: ReviewTopic, followUp: Bool?) {
    event?("review")
    state.reviews[topic.id] = followUp.map { ReviewRecord(followUp: $0) }
    state.log(
      topic.title,
      followUp == nil
        ? "Review reset"
        : followUp == true ? "You marked this for follow-up." : "You marked this reviewed.")
    save()
  }
  func restoreReview(_ topic: ReviewTopic, _ record: ReviewRecord?) {
    state.reviews[topic.id] = record
    state.log(topic.title, "Review completion undone")
    save()
  }
  func addDevice(_ name: String) {
    let label = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(50))
    guard !label.isEmpty else { return }
    event?("device")
    state.devices.append(
      DeviceSummary(name: label, date: Date(), notes: [], flags: 0, unknown: 0, manual: true))
    save()
  }
  func markDevice(_ id: UUID) {
    guard let index = state.devices.firstIndex(where: { $0.id == id && $0.manual }) else { return }
    state.devices[index].date = Date()
    state.devices[index].notes = ["Manual review"]
    save()
  }
  func removeDevice(_ id: UUID) {
    state.devices.removeAll { $0.id == id }
    save()
  }
  func export() {
    guard let time = state.full else { return }
    let panel = NSSavePanel()
    panel.allowedContentTypes = [.json]
    panel.nameFieldStringValue = "Sentinel assessment.json"
    panel.message =
      "Local checks and timestamps only. Excludes identifiers, names, ports, paths and account reviews."
    guard panel.runModal() == .OK, let url = panel.url else { return }
    do {
      let rows = Dictionary(uniqueKeysWithValues: state.current.map { ($0.id, $0.status) })
      let report = Snapshot(version: 1, full: time, last: state.last ?? time, checks: rows)
      let encoder = JSONEncoder()
      encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
      encoder.dateEncodingStrategy = .iso8601
      try encoder.encode(report).write(to: url, options: .atomic)
      try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
      notice = "Saved a local assessment summary."
    } catch { notice = "Could not save that report." }
  }
  private struct Snapshot: Codable {
    let version: Int
    let full, last: Date
    let checks: [String: String]
  }
  func importDevice(_ name: String) {
    let panel = NSOpenPanel()
    panel.allowedContentTypes = [.json]
    panel.allowsMultipleSelection = false
    guard panel.runModal() == .OK, let url = panel.url else { return }
    do {
      let info = try url.resourceValues(forKeys: [
        .fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey,
      ])
      guard info.isRegularFile == true, info.isSymbolicLink != true,
        (info.fileSize ?? Int.max) <= 65536
      else { throw CocoaError(.fileReadCorruptFile) }
      let decoder = JSONDecoder()
      decoder.dateDecodingStrategy = .iso8601
      let input = try decoder.decode(Snapshot.self, from: Data(contentsOf: url))
      guard input.version == 1, input.full <= input.last,
        input.last <= Date().addingTimeInterval(300),
        Set(input.checks.keys) == Set(state.current.map(\.id)), !input.checks.isEmpty,
        input.checks.values.allSatisfy({ ["ok", "review", "unknown", "info", "high"].contains($0) })
      else { throw CocoaError(.fileReadCorruptFile) }
      let notes = state.current.map { row in row.title + " · " + input.checks[row.id]!.capitalized }
        .sorted()
      let label = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(50))
      let item = DeviceSummary(
        name: label.isEmpty ? "Imported Mac" : label, date: input.full, notes: notes,
        flags: input.checks.values.filter { ["high", "review"].contains($0) }.count,
        unknown: input.checks.values.filter { $0 == "unknown" }.count, manual: false)
      event?("device")
      state.devices.append(item)
      save()
    } catch { notice = "Choose a matching, complete Jobdeck Sentinel JSON report." }
  }
}

#if JOBDECK_SCREENSHOTS
  extension SentinelMonitor {
    func populateExample() {
      let rows = [
        ("Network", "Firewall", "ok"), ("Mac", "Disk encryption", "ok"),
        ("Mac", "Automatic updates", "ok"), ("Apps", "App permissions", "review"),
        ("Data", "Backup freshness", "ok"), ("Network", "Listening services", "info"),
        ("Apps", "Startup items", "ok"), ("Data", "Storage permissions", "ok"),
      ]
      state.current = rows.map { category, title, status in
        SentinelFinding(
          id: title, category: category, title: title, status: status,
          evidence: "Example assessment for the demo Mac",
          advice: "Review this item in System Settings.", target: "settings", details: [])
      }
      state.last = Date()
      state.full = Date()
    }
  }
#endif
