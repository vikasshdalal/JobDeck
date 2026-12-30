import SwiftUI

struct Moment: Codable, Identifiable {
  var id = UUID(), date = Date()
  var group: String, text: String
  var warning = false
}
struct Sample: Codable, Identifiable {
  var date = Date()
  var cpu, memory, free: Double?
  var high, review, unknown: Int?
  var id: Date { date }
}
struct LinkPoint: Codable {
  var date = Date()
  var slot: Int, connected: Bool, latency: Int?
}
struct RecordBook: Codable {
  var history = [Sample](), events = [Moment](), links = [LinkPoint]()
  var jobState = [String: String]()
  var activity: [Int: String]?
  var connectionNames = [String]()
  var networkDate: Date?
  var flows: [String]?
  var flowDate: Date?
  var signatures: [String: SignatureRecord]?
  var quotaHistory: [QuotaPoint]?
  var identity = [String: Int]()
  var freePrediction: String {
    let recent = history.suffix(2016).filter {
      $0.free != nil && Date().timeIntervalSince($0.date) < 604800
    }
    guard let a = recent.first, let b = recent.last, b.date.timeIntervalSince(a.date) >= 86400,
      recent.count >= 12
    else { return "Learning disk trend · needs 24 hours and 12 samples" }
    let loss = a.free! - b.free!
    guard loss > 100e6 else { return "No sustained decline between samples" }
    let days = max(0, (b.free! - 10e9) / loss * b.date.timeIntervalSince(a.date) / 86400)
    return days > 365
      ? "More than a year to 10 GB at this pace"
      : "\(Int(days.rounded(.up))) days to 10 GB at the observed rate"
  }
  func anomalies(_ reading: Readout) -> [String] {
    var flags = [String]()
    for (title, value, key) in [
      ("CPU", reading.cpu, \Sample.cpu), ("Memory", reading.memory, \Sample.memory),
    ] {
      let nums = history.suffix(288).compactMap { $0[keyPath: key] }
      guard nums.count >= 12, let value else { continue }
      let mean = nums.reduce(0, +) / Double(nums.count)
      let sd = sqrt(nums.map { ($0 - mean) * ($0 - mean) }.reduce(0, +) / Double(nums.count))
      if value > mean + max(15, sd * 3) {
        flags.append("\(title) \(Int(value))% · above recent average of \(Int(mean))%")
      }
    }
    return flags
  }
  var failureForecast: [String] {
    let entries = events.filter {
      $0.group == "Jobs" && $0.warning && Date().timeIntervalSince($0.date) < 604800
    }
    return Dictionary(grouping: entries, by: { $0.text }).compactMap { title, group in
      group.count >= 2
        ? "Repeat failure risk · \(title) · \(group.count) observations in 7 days" : nil
    }.sorted()
  }
}

// One scheduler owns automatic refreshes. The menu, an active Pocket link
// and a Dashboard window can all be present at once.
enum RefreshPolicy {
  static func jobs(active: Bool, jobsVisible: Bool) -> Int {
    active ? (jobsVisible ? 6 : 15) : 30
  }
  static func accounts(active: Bool, workspace: Bool, linked: Bool) -> Int {
    if workspace { return active ? 15 : (linked ? 30 : 45) }
    return active || linked ? 30 : 90
  }
}

// Only the history book is buffered. Mutations, access grants and approvals
// continue to be persisted synchronously by their respective owners.
final class HistoryWriter {
  private let queue = DispatchQueue(label: "local.jobdeck.history", qos: .utility)
  private let url: URL
  init(url: URL) { self.url = url }

  func submit(_ snapshot: RecordBook, failure: @escaping @MainActor () -> Void) {
    queue.async { [url] in
      do {
        let fm = FileManager.default
        let attrs = try fm.attributesOfItem(atPath: url.deletingLastPathComponent().path)
        guard attrs[.type] as? FileAttributeType == .typeDirectory,
          (attrs[.ownerAccountID] as? NSNumber)?.uint32Value == getuid(),
          (attrs[.posixPermissions] as? NSNumber)?.intValue == 0o700 else {
          throw CocoaError(.fileWriteNoPermission)
        }
        try JSONEncoder().encode(snapshot).write(to: url, options: .atomic)
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
      } catch { DispatchQueue.main.async { failure() } }
    }
  }
  func finish() { queue.sync {} }
}

@MainActor
final class Pulse: ObservableObject {
  @Published var reading = Readout()
  private(set) var trace = [Readout]()
  @Published var book = RecordBook()
  @Published var problem: String?
  @Published var internet = "Off"
  @Published var probe = UserDefaults.standard.bool(forKey: "nexus.probe")
  @Published var voice = VoiceInput()
  let phone = PhoneHost()
  let widget = WidgetController()
  private(set) var online: Bool?
  private var saveAllowed = true
  var event: ((String) -> Void)?
  private var started = false
  private var path: URL {
    FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(
      ".local/share/mac-job-dashboard/sentinel/pulse.json")
  }
  private lazy var historyWriter = HistoryWriter(url: path)
  private var pendingSave: Task<Void, Never>?
  private var termination: NSObjectProtocol?
  func save() {
    guard saveAllowed, pendingSave == nil else { return }
    // Coalesce bursts without extending the deadline on every new event.
    pendingSave = Task { [weak self] in
      do { try await Task.sleep(for: .milliseconds(200)) } catch { return }
      self?.flush()
    }
  }
  private func flush() {
    guard pendingSave != nil else { return }
    pendingSave = nil
    historyWriter.submit(book) { [weak self] in self?.problem = "History could not be saved." }
  }
  func log(_ group: String, _ text: String, _ warning: Bool = false) {
    let kind = [
      "System": "system", "Companion": "companion", "Network": "network", "Identity": "identity",
      "WhatsApp": "bridge", "Jobs": warning ? "job failure" : "job",
    ]
    if let action = kind[group] { event?(action) }
    book.events.insert(Moment(group: group, text: text, warning: warning), at: 0)
    if book.events.count > 1200 { book.events.removeLast(book.events.count - 1200) }
    save()
  }
  func mark(_ key: String, _ value: Int?) {
    book.identity[key] = value
    log(
      "Identity",
      key.capitalized + " · " + (value.map { "\($0) user-reported alerts" } ?? "record cleared"),
      (value ?? 0) > 0)
  }
  func start(_ model: Dashboard) {
    guard !started else { return }
    started = true
    let fm = FileManager.default
    do {
      let a = try fm.attributesOfItem(atPath: path.deletingLastPathComponent().path)
      guard a[.type] as? FileAttributeType == .typeDirectory,
        (a[.ownerAccountID] as? NSNumber)?.uint32Value == getuid(),
        (a[.posixPermissions] as? NSNumber)?.intValue == 0o700
      else { throw CocoaError(.fileReadNoPermission) }
      if fm.fileExists(atPath: path.path) {
        guard
          try fm.attributesOfItem(atPath: path.path)[.type] as? FileAttributeType == .typeRegular
        else { throw CocoaError(.fileReadNoPermission) }
        book = try JSONDecoder().decode(RecordBook.self, from: Data(contentsOf: path))
      }
    } catch {
      saveAllowed = false
      problem = "Local history unavailable · session only"
    }
    termination = NotificationCenter.default.addObserver(
      forName: NSApplication.willTerminateNotification, object: nil, queue: .main
    ) { [weak self] _ in
      MainActor.assumeIsolated {
        self?.pendingSave?.cancel()
        self?.flush()
        self?.historyWriter.finish()
      }
    }
    model.communications.updated = { [weak self] hub in self?.links(hub) }
    phone.model = model
    Task { await monitor(model) }
    log("System", "Jobdeck opened")
    Task {
      var lastProbe = Date.distantPast
      while !Task.isCancelled {
        let previous = reading
        let next = await Task.detached(priority: .utility) {
          var sample = previous
          sample.sample()
          return sample
        }.value
        trace = Array(trace.suffix(59)) + [next]
        reading = next
        widget.update(next)
        let state = model.sentinel.state
        if let date = state.last, !state.paused, date != book.networkDate,
          let list = state.current.first(where: { $0.id == "connections" && $0.status == "info" })
        {
          let added = Set(list.details).subtracting(book.connectionNames)
          let left = Set(book.connectionNames).subtracting(list.details)
          book.networkDate = date
          book.connectionNames = list.details
          if !added.isEmpty {
            log("Network", "Observed · " + added.sorted().joined(separator: ", "))
          }
          if !left.isEmpty {
            log("Network", "No longer observed · " + left.sorted().joined(separator: ", "))
          }
        }
        if reading.cpu != nil
          && Date().timeIntervalSince(book.history.last?.date ?? .distantPast) >= 300
        {
          let valid = !state.paused && !model.sentinel.stale
          let row = Sample(
            cpu: reading.cpu, memory: reading.memory, free: reading.free,
            high: valid ? model.sentinel.priorities : nil,
            review: valid ? state.current.filter { $0.status == "review" }.count : nil,
            unknown: valid ? state.current.filter { $0.status == "unknown" }.count : nil)
          for flag in book.anomalies(reading) { log("System", flag, true) }
          book.history.append(row)
          if book.history.count > 8640 { book.history.removeFirst(book.history.count - 8640) }
          save()
        }
        if probe && Date().timeIntervalSince(lastProbe) > 60 {
          lastProbe = Date()
          Task { await testInternet() }
        }
        try? await Task.sleep(
          for: .seconds(
            NSApp.isActive || !UserDefaults.standard.bool(forKey: "widget.hidden") ? 3 : 12))
      }
    }
    Task {
      while !Task.isCancelled {
        let interval = RefreshPolicy.jobs(active: NSApp.isActive, jobsVisible: model.area == .jobs)
        await model.refresh(minimumAge: TimeInterval(interval) - 0.5)
        try? await Task.sleep(for: .seconds(interval), tolerance: .milliseconds(300))
      }
    }
    Task {
      while !Task.isCancelled {
        let interval = RefreshPolicy.accounts(active: NSApp.isActive,
          workspace: model.area == .whatsapp, linked: phone.enabled)
        let age = Date().timeIntervalSince(model.communications.lastCheck)
        if age >= Double(interval) || age < 0 { await model.communications.check() }
        // Re-evaluate on workspace or device changes even during a long idle interval.
        try? await Task.sleep(for: .seconds(5), tolerance: .milliseconds(500))
      }
    }
  }
  func jobs(_ jobs: [Job]) {
    guard started else { return }
    var next = [String: String]()
    for j in jobs {
      let s = j.issue ? "Exit " + (j.lastExit ?? "?") : j.phase.rawValue
      next[j.id] = s
      if let old = book.jobState[j.id], old != s {
        log("Jobs", "\(j.name) · \(s)", j.issue)
      }
    }
    if book.jobState != next {
      book.jobState = next
      save()
    }
  }
  func links(_ hub: Communications) {
    for (k, a) in hub.account {
      let ok = a.connected && a.verified
      if book.links.last(where: { $0.slot == k })?.connected != ok {
        log("WhatsApp", "Bridge \(k) · " + (ok ? "verified link" : "link unavailable"), !ok)
      }
      if let usage = a.today {
        if book.quotaHistory == nil { book.quotaHistory = [] }
        if Date().timeIntervalSince(
          book.quotaHistory?.last(where: { $0.slot == k })?.date ?? .distantPast) > 900
        {
          book.quotaHistory?.append(QuotaPoint(slot: k, used: usage.used, zone: usage.zone))
          book.quotaHistory?.removeAll { Date().timeIntervalSince($0.date) > 30 * 86400 }
        }
        let brief =
          "\(usage.incoming+usage.outgoing) messages · \(usage.used) attempts · \(usage.sent) verified"
        let mark = usage.day + " " + brief
        if let last = book.activity?[k], last != mark {
          log("WhatsApp", "Account \(k) daily totals · " + brief)
        }
        if book.activity == nil { book.activity = [:] }
        book.activity?[k] = mark
      }
      book.links.append(LinkPoint(slot: k, connected: ok, latency: a.latency))
    }
    book.links.removeAll { Date().timeIntervalSince($0.date) > 86400 }
    if book.links.count > 12000 { book.links.removeFirst(book.links.count - 12000) }
    save()
  }
  func toggleProbe() {
    probe.toggle()
    UserDefaults.standard.set(probe, forKey: "nexus.probe")
    internet = probe ? "Waiting for next check" : "Off"
    online = nil
  }
  private func testInternet() async {
    var req = URLRequest(
      url: URL(string: "https://www.apple.com/")!, cachePolicy: .reloadIgnoringLocalCacheData,
      timeoutInterval: 8)
    req.httpMethod = "HEAD"
    let session = URLSession(configuration: .ephemeral)
    defer { session.invalidateAndCancel() }
    let start = ProcessInfo.processInfo.systemUptime
    let response = try? await session.data(for: req).1 as? HTTPURLResponse
    guard probe else { return }
    let ok = response.map { (200..<400).contains($0.statusCode) } ?? false
    internet =
      ok
      ? "\(Int((ProcessInfo.processInfo.systemUptime-start)*1000)) ms · Apple HTTPS"
      : "Apple HTTPS unreachable"
    if online != ok {
      log("Network", internet, !ok)
      online = ok
    }
  }
}
