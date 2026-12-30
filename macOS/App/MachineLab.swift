import ApplicationServices
import SwiftUI

struct WorkspaceApp: Identifiable, Codable {
  let id: String, name: String
  var rect: CGRect?
}
@MainActor enum WindowLayout {
  static func front(_ app: NSRunningApplication) -> AXUIElement? {
    guard AXIsProcessTrusted() else { return nil }
    let process = AXUIElementCreateApplication(app.processIdentifier)
    AXUIElementSetMessagingTimeout(process, 0.25)
    var item: CFTypeRef?
    guard AXUIElementCopyAttributeValue(process, kAXWindowsAttribute as CFString, &item) == .success
    else { return nil }
    return (item as? [AXUIElement])?.first
  }
  static func bounds(_ app: NSRunningApplication) -> CGRect? {
    guard let win = front(app) else { return nil }
    var point = CGPoint.zero
    var size = CGSize.zero
    var pos: CFTypeRef?
    var dim: CFTypeRef?
    guard AXUIElementCopyAttributeValue(win, kAXPositionAttribute as CFString, &pos) == .success,
      AXUIElementCopyAttributeValue(win, kAXSizeAttribute as CFString, &dim) == .success,
      let pos, let dim, CFGetTypeID(pos) == AXValueGetTypeID(),
      CFGetTypeID(dim) == AXValueGetTypeID(),
      AXValueGetValue(pos as! AXValue, .cgPoint, &point),
      AXValueGetValue(dim as! AXValue, .cgSize, &size)
    else { return nil }
    return CGRect(origin: point, size: size)
  }
  static func capture() -> [WorkspaceApp] {
    var seen = Set<String>()
    return NSWorkspace.shared.runningApplications.compactMap { app in
      guard app.activationPolicy == .regular, let id = app.bundleIdentifier,
        id != Bundle.main.bundleIdentifier, seen.insert(id).inserted
      else { return nil }
      return WorkspaceApp(id: id, name: app.localizedName ?? id, rect: bounds(app))
    }
  }
  static func apply(_ row: WorkspaceApp, launch: Bool) async -> Bool {
    var app = NSRunningApplication.runningApplications(withBundleIdentifier: row.id).first
    if app == nil, launch,
      let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: row.id)
    {
      let config = NSWorkspace.OpenConfiguration()
      config.activates = false
      app = try? await NSWorkspace.shared.openApplication(at: url, configuration: config)
      try? await Task.sleep(for: .milliseconds(500))
    }
    guard let app else { return false }
    guard let rect = row.rect else { return true }
    guard let win = front(app) else { return false }
    var point = rect.origin
    var size = rect.size
    guard let pos = AXValueCreate(.cgPoint, &point), let dim = AXValueCreate(.cgSize, &size) else {
      return false
    }
    return AXUIElementSetAttributeValue(win, kAXSizeAttribute as CFString, dim) == .success
      && AXUIElementSetAttributeValue(win, kAXPositionAttribute as CFString, pos) == .success
  }
}
enum MachineEvidence {
  static func growth(_ samples: [Checkpoint]) -> [String] {
    let run = Array(samples.suffix(6))
    guard run.count == 6, let first = run.first, let last = run.last,
      (600...3600).contains(last.date.timeIntervalSince(first.date))
    else { return ["Collecting six samples over 10–60 minutes."] }
    var rows = [String]()
    for name in last.use.keys.sorted() {
      let values = run.compactMap { $0.use[name]?.last }
      if values.count == 6, values[5] - values[0] >= 200,
        zip(values, values.dropFirst()).allSatisfy({ $0.0 < $0.1 })
      {
        rows.append(
          "\(name) · +\(values[5]-values[0]) MiB in six consecutive readings. Check after workload finishes."
        )
      }
    }
    return rows.isEmpty ? ["No sustained growth above 200 MiB in the sampled processes."] : rows
  }
  static func changes(_ samples: [Checkpoint]) -> [String] {
    guard let latest = samples.last else { return [] }
    var result = [String]()
    for (name, values) in latest.use where values.count == 2 {
      let old = samples.dropLast().suffix(60).compactMap { $0.use[name] }
      guard old.count >= 5 else { continue }
      for i in 0...1 {
        let nums = old.compactMap { $0.indices.contains(i) ? $0[i] : nil }.sorted()
        guard nums.count >= 5 else { continue }
        let normal = nums[nums.count / 2]
        if values[i] > max(normal * 2, normal + (i == 0 ? 50 : 500)) {
          result.append("\(name) · \(values[i]) vs median \(normal) \(i==0 ? "% CPU":"MiB")")
        }
      }
    }
    return result.sorted()
  }
  static func drain(_ samples: [Checkpoint]) -> String {
    var costs = [String: Int]()
    var periods = 0
    for (a, b) in zip(samples, samples.dropFirst()) where a.plugged == 0 && b.plugged == 0 {
      guard let first = a.charge, let last = b.charge, first > last,
        b.date.timeIntervalSince(a.date) < 600
      else { continue }
      periods += 1
      for (app, use) in b.use where (use.first ?? 0) > 5 {
        costs[app, default: 0] += use.first ?? 0
      }
    }
    guard periods >= 3, !costs.isEmpty else {
      return "Waiting for three short on-battery charge drops."
    }
    let names = costs.sorted { $0.value > $1.value }.prefix(3).map { $0.key }.joined(
      separator: ", ")
    return
      "Highest sampled CPU during \(periods) battery drops · \(names). Compare after closing unused apps. Correlation only."
  }
}
extension ControlRoom {
  func capture(_ sample: MachineCheck, bundle: String, probe: Bool) {
    guard issue.isEmpty else { return }
    let point = Checkpoint(
      use: sample.resources, charge: sample.battery["charge"], plugged: sample.battery["plugged"],
      dns: nil)
    state.samples.append(point)
    state.samples = Array(state.samples.suffix(144))
    let key = bundle.isEmpty ? "Jobdeck" : bundle
    let grants = sample.grants.sorted().joined(separator: ", ")
    if !grants.isEmpty && state.lastGrants[key] != grants {
      state.lastGrants[key] = grants
      note("Observed access · " + String(key.prefix(100)) + " · " + String(grants.prefix(300)))
    }
    if let stamp = model?.care.journal.permissionStamp, !stamp.isEmpty,
      state.lastGrants["local-sensors"] != stamp
    {
      state.lastGrants["local-sensors"] = stamp
      note("Jobdeck sensors · " + stamp)
    }
    let changes = MachineEvidence.changes(state.samples)
    if !changes.isEmpty { note("Resource outlier · " + changes.prefix(2).joined(separator: " / ")) }
    save()
    if probe && allowed(.probes) {
      note("Name resolution timing · www.apple.com", "System DNS resolver")
      Task {
        let value = try? await CareMonitor.records(["task": "dns_timing"])
        guard let ms = value?.first.flatMap(Double.init), state.samples.last?.date == point.date,
          allowed(.probes), model?.sentinel.state.paused == false
        else { return }
        state.samples[state.samples.count - 1].dns = ms
        save()
      }
    }
  }
  func inspect(_ mode: String) {
    guard !busy, allowed(.files) else {
      status = "Enable folder inspections in Policies."
      return
    }
    let path: URL
    if mode == "downloads" {
      path = home.appendingPathComponent("Downloads")
    } else {
      guard
        let url = CareMonitor.pick(
          folder: true,
          message:
            "Choose a folder for a bounded \(mode) scan. Text review may cause cloud downloads.")
      else { return }
      path = url
    }
    busy = true
    status = "Checking…"
    insights = []
    Task {
      defer { busy = false }
      note("Started " + mode + " inspection of selected folder")
      do {
        let rows = try await CareMonitor.records([
          "task": "inspection", "mode": mode, "folder": path.path,
        ])
        guard allowed(.files) else { return }
        insights = rows
        status = mode.capitalized + " review · " + Date().formatted()
      } catch { status = "Review unavailable. Check folder permissions and avoid linked folders." }
    }
  }
  func applySpace(_ undo: Bool) {
    Task { _ = await restoreSpace(undo) }
  }
  func restoreSpace(_ undo: Bool) async -> Bool {
    guard !busy, allowed(.workspace) else { return false }
    let rows = undo ? state.previous : state.spaces
    if !undo {
      state.previous = WindowLayout.capture().filter { app in
        rows.contains { $0.id == app.id } && app.rect != nil
      }
    }
    busy = true
    do {
      defer { busy = false }
      var ok = 0
      for row in rows {
        guard allowed(.workspace) else { break }
        if await WindowLayout.apply(row, launch: !undo) { ok += 1 }
      }
      if undo && ok == rows.count { state.previous = [] }
      status = "Workspace · \(ok)/\(rows.count) applied. Check windows for partial changes."
      note(status)
      return ok == rows.count
    }
  }
}
struct MachineLab: View {
  @ObservedObject var center: ControlRoom
  @ObservedObject var model: Dashboard
  @ObservedObject var care: CareMonitor
  @ObservedObject var pulse: Pulse
  @State private var apps = [WorkspaceApp]()
  @State private var confirm = false
  var rows: [String] {
    let top = care.journal.last?.resources ?? [:]
    return top.filter { $0.value.count == 2 }.sorted { a, b in
      max(a.value[0], a.value[1] / 20) > max(b.value[0], b.value[1] / 20)
    }.prefix(5).map { "\($0.key) · \($0.value[0])% CPU · \($0.value[1]) MiB" }
  }
  var body: some View {
    Panel("Performance detective  /  Sampled processes") {
      let r = pulse.reading
      Values(items: [
        ("CPU", pct(r.cpu)), ("Memory", pct(r.memory)), ("Thermal", r.thermal),
        ("Free", r.free.map(capacity) ?? "—"),
      ])
      Button("Refresh measurements") { Task { await care.refresh() } }.disabled(
        care.busy || model.sentinel.state.paused)
      Text(
        "Ranked by the larger of CPU or memory divided by 20 MiB. Grouped executable names can include multiple processes."
      ).foregroundStyle(steel)
      if let free = r.free, free < 10e9 {
        Text("Less than 10 GB available. Review storage before a build.").foregroundStyle(gold)
      }
      if (r.cpu ?? 0) > 75 {
        Text("High CPU use. Check the top processes for a busy task before restarting an app.")
          .foregroundStyle(gold)
      }
      if (r.memory ?? 0) > 85 {
        Text(
          "High memory usage. Compare resident growth below and check memory pressure in Activity Monitor."
        ).foregroundStyle(gold)
      }
      Lines(rows)
      Text("Possible memory growth · not proof of a leak").foregroundStyle(ice)
      Lines(MachineEvidence.growth(center.state.samples))
      Text(MachineEvidence.drain(center.state.samples))
      let next = model.active.compactMap { $0.upcoming(after: Date()) }.filter {
        $0.timeIntervalSinceNow <= 3600
      }.count
      let meeting =
        (model.personal.digest.next?.timeIntervalSinceNow).map { (0...3600).contains($0) } ?? false
      Text(
        "Next hour · \(next) managed starts · \(meeting ? "meeting expected":"no confirmed meeting")"
      )
      if (next > 0 || meeting) && (r.pressure || (r.cpu ?? 0) > 75 || (r.memory ?? 0) > 80) {
        Text("Resource contention possible. Delay heavy work if practical.").foregroundStyle(gold)
      }
      Text(CareMath.pressure(pulse.book.history))
    }
    Panel("Connection timeline") {
      Text(
        "Enable packet tests in Operations for loss and latency. Optional DNS timing in Policies includes cache hits and resolver startup."
      )
      ForEach(Array(care.journal.points.suffix(8).reversed()), id: \.date) { point in
        let dns = center.state.samples.last(where: {
          abs($0.date.timeIntervalSince(point.date)) < 30
        })?.dns
        let label = dns.map { $0 < 0 ? "failed" : "\(Int($0)) ms" } ?? "—"
        Text(
          "\(point.date.formatted()) · Wi-Fi \(point.signal.map(String.init) ?? "—") dBm · loss \(pct(point.loss)) · ping \(point.latency.map{String(Int($0))} ?? "—") ms · DNS \(label)"
        ).font(.callout.monospacedDigit())
      }
    }
    Panel("Files and developer tools") {
      Text(
        "Review Download suggestions by age and type, or inspect a project for Git state, dependency locks and failure cues in small build.log and test.log files."
      )
      HStack {
        Button("Suggest organization") { center.inspect("downloads") }
        Button("Inspect project…") { center.inspect("developer") }
        Button("Deep Clean") { model.open(.clean) }
      }.disabled(center.busy)
      Text(center.status).foregroundStyle(ice)
      Lines(center.insights)
    }
    Panel("Workspace  /  App and window restore") {
      Text(
        "Select the running apps to save. With optional Accessibility access, the first window position and size are included. Restore may launch selected apps. Undo only repositions previously open windows."
      )
      HStack {
        Button("List open apps") { apps = WindowLayout.capture() }
        Button("Accessibility settings") {
          if let url = URL(
            string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")
          {
            NSWorkspace.shared.open(url)
          }
        }
      }
      ForEach(apps) { app in
        Toggle(
          app.name + (app.rect == nil ? " · app only" : " · with window"),
          isOn: Binding(
            get: { center.state.spaces.contains { $0.id == app.id } },
            set: { enabled in
              center.state.spaces.removeAll { $0.id == app.id }
              if enabled { center.state.spaces.append(app) }
              center.note("Workspace selection changed")
            })
        ).disabled(center.busy)
      }
      Text("Saved · " + center.state.spaces.map(\.name).joined(separator: ", "))
      HStack {
        Button("Restore workspace") { confirm = true }.disabled(center.state.spaces.isEmpty)
        Button("Undo layout") { center.applySpace(true) }.disabled(center.state.previous.isEmpty)
      }.disabled(center.busy || !center.allowed(.workspace)).confirmationDialog(
        "Launch saved apps and apply available window positions?", isPresented: $confirm
      ) { Button("Restore") { center.applySpace(false) } }
      Text(center.status)
    }
    Panel("Jobdeck diagnostics") {
      let use = care.journal.last?.resources["Jobdeck"]
      Values(items: [
        ("CPU", use.map { "\($0[0])%" } ?? "—"), ("Resident", use.map { "\($0[1]) MiB" } ?? "—"),
        ("Workers", "\(model.communications.workerCount+(model.learner.workerRunning ? 1:0))"),
        ("Peak delay", "\(center.peakDelay) ms"),
      ])
      Text(
        "Main actor scheduling delay · \(center.delay) ms at last tick. Includes timer coalescing. Workers count active local adapters and learner."
      )
      Text(
        "Readable Jobdeck crash reports in 7 days · \(care.journal.last?.crashes["Jobdeck"] ?? 0) · \(care.journal.last?.crashSources ?? 0) report folders accessible"
      )
      if !center.issue.isEmpty { Text(center.issue).foregroundStyle(danger) }
      Button("Updates and rollback") { model.open(.rules) }
    }
  }
}
