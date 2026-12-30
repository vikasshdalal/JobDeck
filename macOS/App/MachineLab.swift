import ApplicationServices
import SwiftUI

struct WorkspaceApp: Identifiable, Codable, Equatable {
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
  static func visible(_ rect: CGRect, screens: [CGRect]) -> CGRect? {
    guard rect.width > 0, rect.height > 0, !screens.isEmpty else { return nil }
    let best =
      screens.max { a, b in
        let x = rect.intersection(a)
        let y = rect.intersection(b)
        return x.width * x.height < y.width * y.height
      } ?? screens[0]
    let target = best.intersects(rect) ? best : screens[0]
    let w = min(rect.width, target.width)
    let h = min(rect.height, target.height)
    return CGRect(
      x: min(max(rect.minX, target.minX), target.maxX - w),
      y: min(max(rect.minY, target.minY), target.maxY - h), width: w, height: h)
  }
  static func apply(_ row: WorkspaceApp, launch: Bool, permitted: () -> Bool) async -> Bool {
    var app = NSRunningApplication.runningApplications(withBundleIdentifier: row.id).first
    if app == nil, launch,
      let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: row.id)
    {
      let config = NSWorkspace.OpenConfiguration()
      config.activates = false
      app = try? await NSWorkspace.shared.openApplication(at: url, configuration: config)
      try? await Task.sleep(for: .milliseconds(500))
    }
    guard let app, permitted() else { return false }
    guard let saved = row.rect else { return true }
    let top = NSScreen.screens.first?.frame.maxY ?? 0
    let screens = NSScreen.screens.map { screen in
      let frame = screen.visibleFrame
      return CGRect(x: frame.minX, y: top - frame.maxY, width: frame.width, height: frame.height)
    }
    guard let rect = visible(saved, screens: screens), let win = front(app) else { return false }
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
      zip(run, run.dropFirst()).allSatisfy({ $0.date < $1.date }),
      (600...3600).contains(last.date.timeIntervalSince(first.date))
    else { return ["Collecting six samples over 10–60 minutes."] }
    var rows = [String]()
    var comparable = 0
    for name in last.use.keys.sorted() {
      let values = run.compactMap { $0.use[name]?.last }.filter { $0 >= 0 }
      guard values.count == 6 else { continue }
      comparable += 1
      if values[5] - values[0] >= 200,
        zip(values, values.dropFirst()).allSatisfy({ $0.0 < $0.1 })
      {
        rows.append(
          "\(name) · +\(values[5]-values[0]) MiB in six consecutive readings. Check after workload finishes."
        )
      }
    }
    guard comparable > 0 else { return ["No processes present across all six samples."] }
    return rows.isEmpty
      ? ["No sustained growth of 200 MiB or more across \(comparable) comparable processes."] : rows
  }
  static func changes(_ samples: [Checkpoint]) -> [String] {
    guard let latest = samples.last else { return [] }
    var result = [String]()
    for (name, values) in latest.use where values.count == 2 {
      let old = samples.dropLast().suffix(60).filter {
        (0.001...86400).contains(latest.date.timeIntervalSince($0.date))
      }.compactMap { $0.use[name] }
      guard old.count >= 5 else { continue }
      for i in 0...1 {
        let nums = old.compactMap { $0.indices.contains(i) ? $0[i] : nil }.sorted()
        guard nums.count >= 5 else { continue }
        let normal = (Double(nums[nums.count / 2]) + Double(nums[(nums.count - 1) / 2])) / 2
        if Double(values[i]) > max(normal * 2, normal + (i == 0 ? 50 : 500)) {
          result.append(
            "\(name) · \(values[i]) vs median \(normal.formatted()) \(i==0 ? "% CPU":"MiB") · \(nums.count) prior samples"
          )
        }
      }
    }
    return result.sorted()
  }
  static func drain(_ samples: [Checkpoint]) -> String {
    var costs = [String: Int]()
    var periods = 0
    var minutes = 0.0
    var drop = 0
    for (a, b) in zip(samples, samples.dropFirst()) where a.plugged == 0 && b.plugged == 0 {
      guard let first = a.charge, let last = b.charge, first > last,
        (0...100).contains(first), (0...100).contains(last),
        (1..<600).contains(b.date.timeIntervalSince(a.date))
      else { continue }
      periods += 1
      minutes += b.date.timeIntervalSince(a.date) / 60
      drop += first - last
      for (app, use) in b.use where (use.first ?? 0) > 5 {
        costs[app, default: 0] += min(100000, use.first ?? 0)
      }
    }
    guard periods >= 3, !costs.isEmpty else {
      return "Waiting for three short on-battery charge drops."
    }
    let names = costs.sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }
      .prefix(3).map { $0.key }.joined(
        separator: ", ")
    return
      "\(drop) points lost over \(Int(minutes.rounded())) sampled minutes. Highest sampled CPU during \(periods) battery drops · \(names). Compare after closing unused apps. Correlation only."
  }
}
extension ControlRoom {
  func capture(_ sample: MachineCheck, bundle: String, probe: Bool, date: Date) {
    guard issue.isEmpty else { return }
    let point = Checkpoint(
      date: date, use: sample.resources, charge: sample.battery["charge"],
      plugged: sample.battery["plugged"],
      dns: nil)
    state.samples.append(point)
    state.samples = Array(state.samples.suffix(144))
    let key = bundle.isEmpty ? "Jobdeck" : bundle
    let grants = sample.grants.sorted().joined(separator: ", ")
    if !grants.isEmpty && state.lastGrants[key] != grants {
      let change = MachineEvidence.grantChanges(state.lastGrants[key], sample.grants.sorted())
      state.lastGrants[key] = grants
      note("Observed access · " + String(key.prefix(100)) + " · " + String(change.prefix(600)))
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
        guard allowed(.probes), model?.care.journal.packetTest == true,
          model?.sentinel.state.paused == false
        else { return }
        let value = try? await CareMonitor.records(["task": "dns_timing"])
        guard let ms = value?.first.flatMap(Double.init), state.samples.last?.date == point.date,
          allowed(.probes), model?.care.journal.packetTest == true,
          model?.sentinel.state.paused == false
        else { return }
        state.samples[state.samples.count - 1].dns = ms
        save()
      }
    }
  }
  func inspect(_ mode: String) {
    guard !busy, allowed(.files) else {
      inspection = InspectionResult(mode: mode, summary: "Enable folder inspections in Policies.")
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
    let token = inspectionToken
    inspection = InspectionResult(mode: mode, summary: "Checking…")
    Task {
      defer { busy = false }
      guard token == inspectionToken, allowed(.files), !CareMonitor.isHidden else { return }
      note("Started " + mode + " inspection of selected folder")
      do {
        let rows = try await CareMonitor.records([
          "task": "inspection", "mode": mode, "folder": path.path,
        ])
        guard token == inspectionToken, allowed(.files), !CareMonitor.isHidden else { return }
        inspection = InspectionResult(
          mode: mode, summary: mode.capitalized + " review · " + Date().formatted(), items: rows)
        note("Completed " + mode + " inspection")
      } catch {
        guard token == inspectionToken, allowed(.files) else { return }
        inspection = InspectionResult(
          mode: mode,
          summary: "Review unavailable. Check folder permissions and avoid linked folders.")
        note("Could not complete " + mode + " inspection")
      }
    }
  }
  func applySpace(_ undo: Bool) {
    Task { _ = await restoreSpace(undo) }
  }
  func restoreSpace(_ undo: Bool) async -> Bool {
    guard !busy, allowed(.workspace) else { return false }
    let rows = undo ? state.previous : state.spaces
    guard !rows.isEmpty, !CareMonitor.isHidden else { return false }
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
        guard allowed(.workspace), !CareMonitor.isHidden else { break }
        if await WindowLayout.apply(
          row, launch: !undo, permitted: { self.allowed(.workspace) && !CareMonitor.isHidden })
        {
          ok += 1
        }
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
  @State private var order = ProcessOrder.overall
  var rows: [String] {
    order.rank(care.journal.last?.resources ?? [:]).prefix(5).map {
      "\($0.0) · \($0.1[0])% CPU · \($0.1[1]) MiB"
    }
  }
  var body: some View {
    Panel("Performance detective  /  Sampled processes") {
      let r = pulse.reading
      Values(items: [
        ("CPU", pct(r.cpu)), ("Memory", pct(r.memory)), ("Thermal", r.thermal),
        ("Free", r.free.map(capacity) ?? "—"),
      ])
      let last = care.journal.points.last?.date
      let current = MachineEvidence.recent(last) && !model.sentinel.state.paused
      Text(
        (current
          ? "Process snapshot"
          : model.sentinel.state.paused
            ? "Paused · previous snapshot" : "Waiting for a current process snapshot") + " · "
          + (last?.formatted() ?? "no readings")
      ).foregroundStyle(current ? ice : gold)
      Picker("Rank by", selection: $order) {
        ForEach(ProcessOrder.allCases, id: \.self) { Text($0.rawValue).tag($0) }
      }.pickerStyle(.segmented)
      Button("Refresh measurements") { Task { await care.refresh() } }.disabled(
        care.busy || model.sentinel.state.paused)
      Text(
        "Combined uses the larger of CPU or memory divided by 20 MiB. Grouped executable names can include multiple processes."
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
      Lines(rows.isEmpty ? ["No process measurements available."] : rows)
      Text("Possible memory growth · not proof of a leak").foregroundStyle(ice)
      Lines(MachineEvidence.growth(center.state.samples))
      if care.journal.last?.battery["charge"] != nil {
        Text(MachineEvidence.drain(center.state.samples))
      } else {
        Text("Battery correlation unavailable on this Mac or sample.").foregroundStyle(steel)
      }
      let now = Date()
      let schedule = Outlook.schedule(model, now: now, horizon: now.addingTimeInterval(3600))
      Text("Next hour · " + schedule.evidence).foregroundStyle(ice)
      Text(schedule.detail)
      if (schedule.priority >= 72
        || model.active.contains {
          ($0.upcoming(after: now)?.timeIntervalSince(now) ?? .infinity) < 3600
        }) && (r.pressure || (r.cpu ?? 0) > 75 || (r.memory ?? 0) > 80)
      {
        Text("Resource contention possible. Delay heavy work if practical.").foregroundStyle(gold)
      }
      Text(CareMath.pressure(pulse.book.history))
    }
    Panel("Connection timeline") {
      Text(
        "Enable packet tests in Operations for loss and latency. Optional DNS timing in Policies includes cache hits and resolver startup."
      )
      Text(MachineEvidence.network(care.journal.points, samples: center.state.samples))
        .foregroundStyle(ice)
      ForEach(Array(care.journal.points.suffix(8).reversed()), id: \.date) { point in
        let dns = center.state.samples.last(where: {
          $0.date == point.date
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
      InspectionPanel(center: center, privatePage: false)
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
              if enabled {
                center.state.spaces.append(app)
              } else {
                center.state.previous.removeAll { $0.id == app.id }
              }
              center.note("Workspace selection changed")
            })
        ).disabled(center.busy)
      }
      ForEach(center.state.spaces) { saved in
        HStack {
          Text("Saved · " + saved.name + (saved.rect == nil ? " · app only" : " · window"))
          Spacer()
          Button("Forget") {
            center.state.spaces.removeAll { $0.id == saved.id }
            center.state.previous.removeAll { $0.id == saved.id }
            center.note("Removed saved workspace app")
          }.disabled(center.busy)
        }
      }
      Button("Recapture saved windows") {
        let current = WindowLayout.capture()
        apps = current
        var count = 0
        for i in center.state.spaces.indices {
          if let match = current.first(where: { $0.id == center.state.spaces[i].id }),
            match.rect != nil
          {
            center.state.spaces[i] = match
            count += 1
          }
        }
        center.status =
          "Updated \(count) of \(center.state.spaces.count) saved windows. Other positions retained."
        center.note(center.status)
      }.disabled(center.busy || center.state.spaces.isEmpty || !center.allowed(.workspace))

      HStack {
        Button("Restore workspace") { confirm = true }.disabled(center.state.spaces.isEmpty)
        Button("Undo layout") { center.applySpace(true) }.disabled(center.state.previous.isEmpty)
      }.disabled(center.busy || !center.allowed(.workspace)).confirmationDialog(
        "Launch saved apps and apply available window positions?", isPresented: $confirm
      ) { Button("Restore") { center.applySpace(false) } }
      Text(center.status)
    }
    Panel("Jobdeck diagnostics") {
      let use = care.journal.last?.resources["Jobdeck"].flatMap { $0.count == 2 ? $0 : nil }
      let engine = care.journal.last?.resources["JobdeckEngine"].flatMap {
        $0.count == 2 ? $0 : nil
      }
      let recent = center.state.samples.suffix(20).compactMap { $0.use["Jobdeck"]?.last }
      let peak = recent.max().map { "\($0) MiB" } ?? "—"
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
      Text(
        "Peak resident size · \(peak) across \(recent.count) recent app samples. Engine · "
          + (engine.map { "\($0[0])% CPU · \($0[1]) MiB" } ?? "not sampled"))
      if let date = center.state.samples.last?.date {
        Text("Last process sample · " + date.formatted()).foregroundStyle(steel)
      }
      Button("Reset peak delay") { center.peakDelay = 0 }
      if !center.issue.isEmpty { Text(center.issue).foregroundStyle(danger) }
      Button("Updates and rollback") { model.open(.rules) }
    }
  }
}
