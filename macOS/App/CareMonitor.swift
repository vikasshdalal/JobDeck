import AVFoundation
import AppKit
import CoreWLAN
import SwiftUI
import UserNotifications

struct MachineCheck: Codable {
  var crashes = [String: Int]()
  var crashSources = 0
  var resources = [String: [Int]]()
  var battery = [String: Int]()
  var grants = [String]()
  var usb: [String: String]?
  var latency: Double?
  var loss: Double?
}
struct FolderCheck: Decodable {
  let flags, stale, pairs: [String]
  let bytes, scanned: Int
  let partial: Bool
  let stamps: [String: String]
  func changes(from old: Self) -> Int {
    stamps.filter { old.stamps[$0.key] != $0.value }.count
      + old.stamps.keys.filter { stamps[$0] == nil }.count
  }
}
struct CarePoint: Codable {
  let date: Date
  let health, charge, plugged, cycles: Int?
  let latency, loss: Double?
  let signal, noise: Int?
}
struct CareJournal: Codable {
  var points = [CarePoint]()
  var incidents = [Moment]()
  var last: MachineCheck?
  var trusted = [String]()
  var watched = ""
  var packetTest = false
  var folder: String?
  var sample: String?
  var testDate: Date?
  var testResult: String?
  var maintenance = MaintenancePolicy()
  var approvals = [RoutineRule]()
  var alerts = false
  var lastRoutine: Date?
  var latestReport: String?
  var pocket: Date?
  var permissionStamp = ""
  var devices = [String]()
  var initialUSB = false
}

enum CareMath {
  static func pressure(_ samples: [Sample]) -> String {
    let points = Array(samples.suffix(12))
    guard points.count >= 6, let first = points.first, let last = points.last,
      last.date.timeIntervalSince(first.date) >= 1200,
      last.date.timeIntervalSince(first.date) <= 5400, let end = last.memory
    else { return "Learning memory trend · needs 6 recent samples" }
    let pairs = points.compactMap { p in
      p.memory.map { (p.date.timeIntervalSince(first.date) / 60, $0) }
    }
    guard pairs.count >= 6 else { return "Memory trend unavailable" }
    let n = Double(pairs.count)
    let mean = pairs.reduce(0) { $0 + $1.0 } / n
    let avg = pairs.reduce(0) { $0 + $1.1 } / n
    let denom = pairs.reduce(0) { $0 + pow($1.0 - mean, 2) }
    let slope = pairs.reduce(0) { $0 + ($1.0 - mean) * ($1.1 - avg) } / max(denom, 1)
    if end >= 90 { return "Memory usage already at or above 90%" }
    if slope > 0.1 && (90 - end) / slope <= 120 {
      return "90% memory use in about \(Int(ceil((90-end)/slope))) min if the trend continues"
    }
    return "No projected 90% crossing within two hours"
  }
  static func battery(_ points: [CarePoint]) -> String {
    guard let last = points.last, let h = last.health else { return "Battery capacity unavailable" }
    if h <= 80 { return "At or below the 80% planning threshold · review Battery Health" }
    guard let first = points.first(where: { $0.health != nil }), let start = first.health,
      start > h, last.date.timeIntervalSince(first.date) > 30 * 86400
    else { return "Needs 30 days and a measurable decline to estimate the 80% threshold" }
    let days = Double(h - 80) * last.date.timeIntervalSince(first.date) / 86400 / Double(start - h)
    return "Estimated \(Int(days)) days to 80% at this rate · verify in Battery Health"
  }
  static func changes(_ new: MachineCheck, _ old: MachineCheck) -> [String] {
    var changes = [String]()
    for (name, count) in new.crashes where count > (old.crashes[name] ?? 0) {
      changes.append("New diagnostic report · " + name)
    }
    for (app, use) in new.resources where use.count == 2 {
      let was = old.resources[app] ?? [0, 0]
      if use[0] >= 100 && was[0] < 100 { changes.append("CPU crossed one core · " + app) }
      if use[1] >= 2048 && was[1] < 2048 {
        changes.append("Resident memory crossed 2 GiB · " + app)
      }
    }
    if !new.grants.isEmpty && !old.grants.isEmpty && Set(new.grants) != Set(old.grants) {
      changes.append("Selected app permission visibility or grant changed")
    }
    return changes
  }
}

@MainActor final class CareMonitor: ObservableObject {
  @Published var journal = CareJournal()
  @Published var busy = false
  @Published var checkingFiles = false
  @Published var testing = false
  @Published var error = ""
  @Published var sensor = ""
  @Published var folderStatus = ""
  @Published var report = ""
  @Published var cleanup: FolderCheck?
  @Published var sensitive: FolderCheck?
  @Published var caches = [String]()
  static var isHidden = false
  @Published var covered = false { didSet { Self.isHidden = covered } }
  @Published var recovery: RecoveryApproval?
  @Published var executing = false
  var evaluating = false
  @Published var retryReport:RoutineRule?
  @Published var prompt = ""
  @Published var shieldEnabled = UserDefaults.standard.bool(forKey: "care.shield")
  private var shieldOverride = false
  private var screenIDs = Set<CGDirectDisplayID>()
  init() {
    #if !JOBDECK_TEST
      shield()
    #endif
  }
  private var started = false
  private var allowSave = true
  private var lastWatch: FolderCheck?
  private var lastNotice = [String: Date]()
  private var checkingWatch = false
  private var previousMedia = false
  private var lastCheck = Date.distantPast
  private var watchKey = UUID()
  private let path = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(
    ".local/share/mac-job-dashboard/operations/state.json")
  weak var model: Dashboard?
  private func checkOwnership(_ url: URL, type: FileAttributeType, mode: Int) throws {
    let a = try FileManager.default.attributesOfItem(atPath: url.path)
    guard a[.type] as? FileAttributeType == type,
      (a[.ownerAccountID] as? NSNumber)?.uint32Value == getuid(),
      (a[.posixPermissions] as? NSNumber)?.intValue == mode
    else {
      throw CocoaError(.fileReadNoPermission)
    }
  }
  func start(_ model: Dashboard) {
    guard !started else { return }
    self.model = model
    started = true
    let fm = FileManager.default
    do {
      let directory = path.deletingLastPathComponent()
      try fm.createDirectory(
        at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
      try checkOwnership(directory, type: .typeDirectory, mode: 0o700)
      if fm.fileExists(atPath: path.path) {
        try checkOwnership(path, type: .typeRegular, mode: 0o600)
        let saved = try JSONDecoder().decode(CareJournal.self, from: Data(contentsOf: path))
        guard
          saved.approvals.allSatisfy({ rule in
            (0..<24).contains(rule.hour) && (0..<60).contains(rule.minute)
              && (1...7).contains(rule.weekday ?? 1)
          }), saved.last?.resources.values.allSatisfy({ $0.count == 2 }) ?? true
        else { throw CocoaError(.fileReadCorruptFile) }
        journal = saved
      }
    } catch {
      self.error = "Operations history unavailable. Automation is suspended."
      allowSave = false
    }
    shield()
    Task {
      var tick = 0
      while !Task.isCancelled {
        shield()
        if tick % 5 == 0 {
          if model.sentinel.state.paused { lastWatch = nil }
          sensors()
          volumes()
        }
        if tick % 20 == 0 {
          if !model.sentinel.state.paused && journal.folder != nil { Task { await watch() } }
          if !model.sentinel.state.paused && !busy && Date().timeIntervalSince(lastCheck) > 180 {
            Task { await refresh() }
          }
          if allowSave {
            Task { await evaluate(model) }
            Task { await model.controls.tickFlows(now:Date()) }
          }
        }
        tick = (tick + 1) % 3600
        try? await Task.sleep(for: .seconds(1))
      }
    }
  }
  @discardableResult func save() -> Bool {
    guard allowSave else { return false }
    do {
      try FileManager.default.createDirectory(
        at: path.deletingLastPathComponent(), withIntermediateDirectories: true,
        attributes: [.posixPermissions: 0o700])
      try checkOwnership(path.deletingLastPathComponent(), type: .typeDirectory, mode: 0o700)
      try JSONEncoder().encode(journal).write(to: path, options: .atomic)
      try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: path.path)
      return true
    } catch {
      self.error = "Cannot save Operations state. Automatic actions suspended."
      allowSave = false
      return false
    }
  }
  func incident(_ group: String, _ text: String, _ warning: Bool = false, persist: Bool = true) {
    journal.incidents.insert(Moment(group: group, text: text, warning: warning), at: 0)
    journal.incidents = Array(journal.incidents.prefix(240))
    if persist { save() }
    if warning { notify(group, "Open Jobdeck to review a \(group.lowercased()) change.") }
  }
  func notify(_ key: String, _ message: String) {
    guard journal.alerts, Date().timeIntervalSince(lastNotice[key] ?? .distantPast) > 300 else {
      return
    }
    if model?.flight.deferAlert("Operations",urgent:["Recovery","Sensors","Connectivity","Security"].contains(key))==true { return }
    lastNotice[key] = Date()
    let note = UNMutableNotificationContent()
    note.title = "Jobdeck · " + key
    note.body = message
    Task {
      try? await UNUserNotificationCenter.current().add(
        .init(identifier: "care." + key, content: note, trigger: nil))
    }
  }
  func toggleAlerts(_ enabled: Bool) async {
    journal.alerts =
      enabled
      ? (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert]))
        == true : false
    if enabled && !journal.alerts { error = "Check Jobdeck notification permission." }
    save()
  }
  func shield() {
    let ids = Set(NSScreen.screens.map { DisplayDesk.key($0) })
    if ids != screenIDs {
      screenIDs = ids
      shieldOverride = false
    }
    let active =
      NSScreen.screens.count > 1
      || NSScreen.screens.contains { screen in
        let id = DisplayDesk.key(screen)
        return CGDisplayIsInMirrorSet(id) != 0 || CGDisplayIsBuiltin(id) == 0
      }
    if !active { shieldOverride = false }
    let value = manual || (shieldEnabled && active && !shieldOverride)
    if value != covered {
      covered = value
      if value {
        model?.flight.conceal()
        model?.dwelling.hide()
        model?.pulse.phone.session.discardFiles()
        model?.controls.clearPreviews()
        model?.reply.stop()
        model?.pulse.voice.stop()
      }
    }
  }
  private var manual = false
  func conceal() {
    manual = true
    shield()
  }
  func reveal() {
    manual = false
    shieldOverride = true
    covered = false
  }
  func setShield(_ value: Bool) {
    shieldEnabled = value
    shieldOverride = false
    UserDefaults.standard.set(value, forKey: "care.shield")
    shield()
  }
  func sensors() {
    guard model?.sentinel.state.paused != true else { return }
    func state(_ type: AVMediaType) -> String {
      switch AVCaptureDevice.authorizationStatus(for: type) {
      case .authorized: return "allowed"
      case .denied: return "denied"
      case .restricted: return "restricted"
      default: return "not requested"
      }
    }
    let grants = "Camera \(state(.video)) · Microphone \(state(.audio))"
    let camera = AVCaptureDevice.default(for: .video)?.isInUseByAnotherApplication
    let microphone = AVCaptureDevice.default(for: .audio)?.isInUseByAnotherApplication
    func activity(_ active: Bool?) -> String {
      active.map { $0 ? "another app" : "no other use reported" } ?? "unknown"
    }
    let label =
      "Camera · \(activity(camera))\nMicrophone · \(model?.pulse.voice.recording == true ? "Jobdeck listening":activity(microphone))\nJobdeck access · \(grants)"
    if label != sensor { sensor = label }
    if grants != journal.permissionStamp {
      let prior = journal.permissionStamp
      journal.permissionStamp = grants
      if !prior.isEmpty {
        incident("Sensors", "Jobdeck permissions changed · " + grants, true)
      } else {
        save()
      }
    }
    let active = camera == true || microphone == true
    if active && !previousMedia {
      incident("Sensors", "Default camera or microphone reports another app in use", true)
    }
    previousMedia = active
  }
  @Published var mounted = [String: String]()
  func volumes() {
    guard model?.sentinel.state.paused != true else { return }
    let keys: Set<URLResourceKey> = [
      .volumeIsRemovableKey, .volumeIsInternalKey, .volumeIsLocalKey, .volumeUUIDStringKey,
      .volumeNameKey,
    ]
    guard
      let urls = FileManager.default.mountedVolumeURLs(
        includingResourceValuesForKeys: Array(keys), options: [.skipHiddenVolumes])
    else { return }
    var current = [String: String]()
    for url in urls {
      guard let v = try? url.resourceValues(forKeys: keys), v.volumeIsLocal == true,
        v.volumeIsRemovable == true || v.volumeIsInternal == false
      else { continue }
      let name = v.volumeName ?? url.lastPathComponent
      let key = v.volumeUUIDString ?? "unknown:" + name
      current[key] = name
      if mounted[key] == nil && !journal.trusted.contains(key) {
        incident("Devices", "Unfamiliar external volume · " + name, true)
      }
    }
    if mounted != current { mounted = current }
  }
  static func records(_ values: [String: Any]) async throws -> [String] {
    var payload = values
    payload["operation"] = "diagnostics"
    return try await Engine.request(payload).rows ?? []
  }
  static func object<T: Decodable>(_ payload: [String: Any]) async throws -> T {
    let rows = try await records(payload)
    return try JSONDecoder().decode(T.self, from: Data((rows.first ?? "").utf8))
  }
  func refresh() async {
    guard !busy, model?.sentinel.state.paused != true else { return }
    busy = true
    lastCheck = Date()
    defer { busy = false }
    do {
      let bundle = journal.watched
      let probe = journal.packetTest
      let sample: MachineCheck = try await Self.object([
        "task": "care", "probe": probe, "bundle": bundle,
      ])
      guard model?.sentinel.state.paused != true, bundle == journal.watched else { return }
      let stamp = Date()
      model?.controls.capture(sample, bundle:bundle, probe:probe && journal.packetTest, date:stamp)
      if let old = journal.last {
        for row in CareMath.changes(sample, old).prefix(8) { incident("Applications", row, true, persist: false) }
      }
      if let devices = sample.usb, model?.sentinel.state.paused != true {
        if journal.initialUSB && journal.last?.usb != nil {
          for (key, label) in devices
          where journal.last?.usb?[key] == nil && !journal.devices.contains(key) {
            incident("Devices", "Unfamiliar USB device · " + label, true, persist: false)
          }
        }
        journal.initialUSB = true
      }
      let wifi = CWWiFiClient.shared().interface()
      let r = wifi?.rssiValue()
      let n = wifi?.noiseMeasurement()
      let b = sample.battery
      let point = CarePoint(
        date: stamp, health: b["health"], charge: b["charge"], plugged: b["plugged"],
        cycles: b["cycles"], latency: sample.latency, loss: sample.loss, signal: r == 0 ? nil : r,
        noise: n == 0 ? nil : n)
      if point.loss == 100 && journal.points.last?.loss != 100 {
        incident("Network", "No replies to the fixed ICMP test. Filtering is possible.", true, persist: false)
      }
      if let last = journal.points.last, last.plugged != point.plugged, let power = point.plugged {
        incident("Power", power == 1 ? "External power connected" : "On battery", persist: false)
      }
      journal.points.append(point)
      if journal.points.count > 20000 { journal.points.removeFirst(journal.points.count - 20000) }
      journal.last = sample
      save()
    } catch { self.error = "Machine measurements unavailable. Try Refresh." }
  }
  static func pick(folder: Bool, message: String) -> URL? {
    let panel = NSOpenPanel()
    panel.canChooseDirectories = folder
    panel.canChooseFiles = !folder
    panel.allowsMultipleSelection = false
    panel.message = message
    return panel.runModal() == .OK ? panel.url : nil
  }
  func inspect(_ mode: String) async {
    guard !checkingFiles,
      let url = Self.pick(
        folder: true,
        message: mode == "cleanup"
          ? "Compare ordinary file content for duplicates and list old files. No deletions."
          : "Review sensitive filenames and access bits. File contents stay unread.")
    else { return }
    checkingFiles = true
    defer { checkingFiles = false }
    do {
      let result: FolderCheck = try await Self.object(["task": mode, "folder": url.path])
      if mode == "cleanup" { cleanup = result } else { sensitive = result }
    } catch { self.error = "Could not inspect the selected folder." }
  }
  func watchFolder(_ url: URL?) {
    journal.folder = url?.path
    lastWatch = nil
    watchKey = UUID()
    folderStatus = url == nil ? "Stopped" : "Preparing baseline…"
    save()
    if url != nil { Task { await watch() } }
  }
  func watch() async {
    guard !checkingWatch, let path = journal.folder else { return }
    let key = watchKey
    checkingWatch = true
    defer { checkingWatch = false }
    do {
      let sample: FolderCheck = try await Self.object(["task": "watch", "folder": path])
      guard model?.sentinel.state.paused != true, watchKey == key else { return }
      let count = lastWatch.map { sample.changes(from: $0) } ?? 0
      folderStatus =
        "\(sample.scanned) entries · \(count) changes · \(sample.partial ? "partial":"sampled") · "
        + Date().formatted(date: .omitted, time: .shortened)
      if lastWatch != nil && count >= 30 {
        incident(
          "Files",
          "Burst of \(count) changes in the selected folder. Verify expected sync or bulk edits.",
          true)
      }
      lastWatch = sample
    } catch {
      lastWatch = nil
      folderStatus = "Folder inaccessible. Monitoring gap."
    }
  }
  func restore() async {
    guard !testing, let path = journal.sample else { return }
    testing = true
    defer { testing = false }
    let result = try? await Self.records(["task": "restore_sample", "file": path])
    guard journal.sample == path else { return }
    journal.testDate = Date()
    journal.testResult = result?.first ?? "Test failed. Check access, size and source stability."
    incident("Backup", journal.testResult!, result?.first == nil)
  }
}
