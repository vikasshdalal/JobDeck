import AppKit
import ServiceManagement
import SwiftUI

struct Schedule: Codable, Equatable {
  var type: String
  var seconds: Int?
  var time: String?
  var weekday: Int?
  var expression: String?
}

struct Job: Decodable, Identifiable, Equatable {
  let id, name, kind, scope, command, cwd, status, schedule: String
  let scheduleData: Schedule
  let stdout, stderr: String
  let label, path, lastExit: String?
  let pid: Int?
  let archivedAt: Double?
  let managed, controllable, running: Bool
  let keepAlive, manualRun: Bool?
  var archived: Bool { status == "archived" }
  var enabled: Bool { ["loaded", "running", "scheduled"].contains(status) }
  var issue: Bool { !archived && !running && Int(lastExit ?? "0").map { $0 != 0 } == true }
  var phase: Phase {
    if archived { return .archived }
    if running { return .running }
    if status == "disabled" { return .paused }
    return enabled ? .scheduled : .stopped
  }
  var source: String {
    if kind == "cron" { return "User crontab" }
    if managed { return "Jobdeck agent" }
    switch scope {
    case "user": return "User agent"
    case "shared-agent": return "Shared agent"
    default: return "System daemon"
    }
  }
  var symbol: String {
    if kind == "cron" { return "terminal" }
    if scope == "system-daemon" { return "cpu" }
    if scope == "shared-agent" { return "person.2" }
    if keepAlive == true { return "waveform.path.ecg" }
    switch scheduleData.type {
    case "weekly": return "calendar"
    case "daily":
      switch scheduleData.time?.prefix(2) {
      case "00", "01", "02", "03", "04", "05", "20", "21", "22", "23": return "moon.stars"
      case "06", "07", "08", "09": return "sunrise"
      default: return "sun.max"
      }
    case "interval": return "timer"
    case "login": return "power"
    default: return "square.stack.3d.up"
    }
  }
  var timing: String {
    let s = scheduleData
    if let t = s.time, s.type == "daily" { return "Daily · " + t }
    if let t = s.time, let w = s.weekday, (0...7).contains(w), s.type == "weekly" {
      return Calendar.current.weekdaySymbols[w % 7] + " · " + t
    }
    if s.type == "interval", let sec = s.seconds {
      return "Every "
        + (sec % 3600 == 0 ? "\(sec / 3600) hr" : sec % 60 == 0 ? "\(sec / 60) min" : "\(sec) sec")
    }
    return schedule == "On demand / other trigger" ? "On demand" : schedule
  }
  func upcoming(after now: Date) -> Date? {
    guard enabled, managed, !archived, ["daily", "weekly"].contains(scheduleData.type),
      let t = scheduleData.time?.split(separator: ":"), t.count == 2,
      let h = Int(t[0]), let m = Int(t[1])
    else { return nil }
    var match = DateComponents(hour: h, minute: m)
    if let day = scheduleData.weekday { match.weekday = day % 7 + 1 }
    return Calendar.current.nextDate(after: now, matching: match, matchingPolicy: .nextTime)
  }
}

enum Phase: String, CaseIterable, Identifiable {
  case running = "Running"
  case scheduled = "Scheduled"
  case paused = "Paused"
  case stopped = "Stopped"
  case archived = "Archived"
  var id: String { rawValue }
  var color: Color {
    switch self {
    case .running: return mintLight
    case .scheduled: return ice
    case .paused: return gold
    case .stopped: return Color(red: 0.65, green: 0.71, blue: 0.83)
    case .archived: return lilac
    }
  }
  var symbol: String {
    switch self {
    case .running: return "waveform"
    case .scheduled: return "clock"
    case .paused: return "pause.fill"
    case .stopped: return "stop.fill"
    case .archived: return "archivebox"
    }
  }
  static let current: [Self] = [.running, .scheduled, .paused, .stopped]
}

enum Page: String, CaseIterable, Identifiable {
  case overview = "Overview"
  case all = "All jobs"
  case pinned = "Pinned"
  case managed = "My jobs"
  case agents = "Launch agents"
  case cron = "Cron jobs"
  case system = "System daemons"
  case archived = "Archived"
  var id: String { rawValue }
  var symbol: String {
    switch self {
    case .overview: return "square.grid.2x2"
    case .all: return "list.bullet.rectangle"
    case .pinned: return "pin"
    case .managed: return "person.crop.circle"
    case .agents: return "square.stack.3d.up"
    case .cron: return "terminal"
    case .system: return "cpu"
    case .archived: return "archivebox"
    }
  }
}

struct Reply: Decodable {
  var rows: [String]?
  var sentinel: SentinelScan?
  var jobs: [Job]?
  var warning, error, text, message, id: String?
}

enum Engine {
  static func request(_ payload: [String: Any]) async throws -> Reply {
    let input = try JSONSerialization.data(withJSONObject: payload)
    return try await Task.detached(priority: .userInitiated) {
      let process = Process()
      let send = Pipe()
      let receive = Pipe()
      process.executableURL = Bundle.main.executableURL!.deletingLastPathComponent()
        .appendingPathComponent("JobdeckEngine")
      process.currentDirectoryURL = FileManager.default.homeDirectoryForCurrentUser
      process.standardInput = send
      process.standardOutput = receive
      try process.run()
      // Only read-only inventory and log children may be interrupted. Never
      // retry or kill a job mutation just because its response is late.
      let watchdog = DispatchWorkItem { [weak process] in
        if let process, process.isRunning { process.terminate() }
      }
      if let op = payload["operation"] as? String, ["inventory","logs"].contains(op) {
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 45, execute: watchdog)
      }
      defer { watchdog.cancel() }
      do {
        try send.fileHandleForWriting.write(contentsOf: input)
        try send.fileHandleForWriting.close()
      } catch {
        try? send.fileHandleForWriting.close()
        throw error
      }
      let data = receive.fileHandleForReading.readDataToEndOfFile()
      process.waitUntilExit()
      guard process.terminationStatus == 0 else {
        throw failure("The bundled job engine stopped. Check the Jobdeck installation.")
      }
      let reply = try JSONDecoder().decode(Reply.self, from: data)
      if let error = reply.error { throw failure(error) }
      return reply
    }.value
  }
  static func failure(_ message: String) -> NSError {
    NSError(domain: "Jobdeck", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
  }
}

struct Editor: Identifiable {
  let id = UUID()
  var job: Job?
  var duplicate = false
  var draftName: String?
  var draftTime: Date?
}

@MainActor
final class Dashboard: ObservableObject {
  let dwelling = HomeStation()
  let providers = ProviderChecks()
  let learner = LocalAgent()
  let pulse = Pulse()
  let flight = FlightCenter()
  let desk = DisplayDesk()
  let reply = VoiceReply()
  let day = DayCenter()
  let care = CareMonitor()
  let controls = ControlRoom()
  let personal = PersonalCenter()
  @Published var bookmark: HorizonBookmark?
  @Published var panel = NexusPage.brief
  func open(_ target: NexusPage) {
    panel = target
    area = .nexus
  }
  let communications = Communications()
  let sentinel = SentinelMonitor()
  var openReviews = false
  var openDevices = false
  enum Area { case jobs, whatsapp, security, nexus }
  @Published var area = Area.jobs
  @Published var jobs = [Job]()
  @Published var page = Page.overview
  @Published var filter: Phase?
  @Published var query = ""
  @Published var pins = Set(UserDefaults.standard.stringArray(forKey: "pins") ?? [])
  @Published var selection: String?
  @Published var editor: Editor?
  @Published var loading = false
  @Published var busy = false
  @Published var warning: String?
  @Published var error: String?
  @Published var message: String?
  @Published var refreshed: Date?
  @Published var focusSearch = 0
  @Published var login = SMAppService.mainApp.status
  private var revision = 0
  private var notice: Task<Void, Never>?
  var active: [Job] { jobs.filter { !$0.archived } }
  var selected: Job? { jobs.first { $0.id == selection } }
  var ordered: [Job] {
    func rank(_ j: Job) -> Int { pins.contains(j.id) ? 0 : j.managed ? 1 : j.controllable ? 2 : 3 }
    return jobs.sorted { a, b in
      if rank(a) != rank(b) { return rank(a) < rank(b) }
      return a.name.localizedStandardCompare(b.name) == .orderedAscending
    }
  }
  func matches(_ j: Job, _ section: Page) -> Bool {
    if section == .archived { return j.archived }
    guard !j.archived else { return false }
    switch section {
    case .overview, .all: return true
    case .pinned: return pins.contains(j.id)
    case .managed: return j.managed
    case .agents: return j.kind == "launchd" && j.scope != "system-daemon"
    case .system: return j.scope == "system-daemon"
    case .cron: return j.kind == "cron"
    case .archived: return false
    }
  }
  var visible: [Job] {
    ordered.filter { j in
      matches(j, page)
        && (filter == nil || filter == j.phase || (filter == .paused && j.status == "disabled"))
        && (query.isEmpty
          || [j.name, j.command, j.label ?? "", j.source, j.kind, j.timing, j.cwd].contains {
            $0.localizedCaseInsensitiveContains(query)
          })
    }
  }
  func navigate(_ to: Page) {
    area = .jobs
    page = to
    query = ""
    filter = nil
    selection = nil
  }
  func pin(_ id: String) {
    if !pins.insert(id).inserted { pins.remove(id) }
    learner.record(pins.contains(id) ? "pin" : "unpin")
    UserDefaults.standard.set(Array(pins), forKey: "pins")
  }
  func notify(_ value: String) {
    notice?.cancel()
    message = value
    notice = Task {
      try? await Task.sleep(for: .seconds(4))
      if !Task.isCancelled { message = nil }
    }
  }
  func refreshOverview() async {
    if area == .jobs && page == .overview {
      Task { await communications.check() }
      if !sentinel.state.paused && !sentinel.busy { Task { await sentinel.run() } }
    }
    await refresh()
  }

  // Automatic callers share a freshness gate. User refreshes and confirmed
  // mutations bypass the gate so an explicit change is visible immediately.
  func refresh(minimumAge: TimeInterval = 0) async {
    if minimumAge > 0, warning == nil, let refreshed,
      (0..<minimumAge).contains(Date().timeIntervalSince(refreshed)) { return }
    guard !loading && !busy else { return }
    let token = revision
    loading = true
    defer { if token == revision { loading = false } }
    do {
      let r = try await Engine.request(["operation": "inventory"])
      guard token == revision else { return }
      guard let inventory = r.jobs else { throw Engine.failure("Missing job inventory.") }
      if jobs != inventory { jobs = inventory }
      if r.warning == nil { pulse.jobs(active) }
      warning = r.warning
      refreshed = Date()
      if selected == nil { selection = nil }
    } catch {
      if token == revision { warning = "Refresh failed. " + error.localizedDescription }
    }
  }
  func mutate(_ payload: [String: Any]) async throws {
    guard !busy else { throw Engine.failure("Another change is in progress.") }
    revision += 1
    busy = true
    loading = false
    let r: Reply
    do { r = try await Engine.request(payload) } catch {
      busy = false
      learner.record("job error")
      throw error
    }
    let verb = (payload["action"] ?? payload["operation"]) as? String ?? ""
    controls.note("Job change · " + (["create","archive","restore","delete","run","stop","start","enable","disable","update","recover"].contains(verb) ? verb : "other"))
    learner.record(
      ["create", "archive", "restore", "delete", "run", "stop", "start", "enable", "disable"]
        .contains(verb) ? verb : "job change")
    busy = false
    notify(r.message ?? "Saved")
    await refresh()
    if let newID = r.id {
      navigate(.managed)
      selection = newID
    }
    if let action = payload["action"] as? String {
      if action == "archive" { navigate(.archived) }
      if action == "restore" { navigate(.all) }
      if action == "delete", let key = payload["id"] as? String, pins.contains(key) { pin(key) }
    }
  }
  func toggleLogin() {
    do {
      if SMAppService.mainApp.status == .requiresApproval {
        SMAppService.openSystemSettingsLoginItems()
      } else if SMAppService.mainApp.status == .enabled {
        try SMAppService.mainApp.unregister()
      } else {
        try SMAppService.mainApp.register()
      }
      login = SMAppService.mainApp.status
      if login == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
    } catch { self.error = error.localizedDescription }
  }
}
