import ApplicationServices
import SwiftUI

struct WorkspaceFlow: Codable, Identifiable, Equatable {
  enum Trigger: String, Codable, CaseIterable {
    case manual = "On demand"
    case morning = "Every morning"
    case meeting = "After a meeting"
  }
  enum Service: String, Codable, CaseIterable {
    case none = "No service"
    case link = "Pocket connected"
    case bridge = "First WhatsApp bridge"
  }
  var id = UUID()
  var title = "Development workspace"
  var trigger = Trigger.morning
  var hour = 8
  var apps = [WorkspaceApp]()
  var job = ""
  var service = Service.none
  var enabled = true
  var approved = Date()
  var attempted: Date?
  var result: String?
  var failed = false
  var name: String {
    trigger == .morning ? String(format: "Daily · %02d:00", hour) : trigger.rawValue
  }
  func due(now: Date, ended: Date?) -> Bool {
    guard enabled, trigger != .manual else { return false }
    let stamp =
      trigger == .morning
      ? Calendar.current.date(bySettingHour: hour, minute: 0, second: 0, of: now) : ended
    guard let stamp, stamp > approved, stamp > (attempted ?? .distantPast) else { return false }
    return (0..<(trigger == .morning ? 3600.0 : 90.0)).contains(now.timeIntervalSince(stamp))
  }
  func matches(_ saved: [WorkspaceApp]) -> Bool {
    !apps.isEmpty && apps.count <= 12 && Set(apps.map(\.id)).count == apps.count
      && apps.allSatisfy { saved.contains($0) }
  }
  static func ended(_ previous: Date?, last: Date?, now: Date, plan: DayPlan?) -> Date? {
    guard let end = previous, let last, (0...60).contains(now.timeIntervalSince(last)), last < end,
      end <= now,
      let plan, plan.meetings.contains(where: { $0.busy && $0.slot.end == end }),
      !plan.meetings.contains(where: { $0.busy && $0.slot.start <= now && now < $0.slot.end })
    else { return nil }
    return end
  }
}

extension ControlRoom {
  var flows: [WorkspaceFlow] { state.flows ?? [] }
  func clearFlowResults() {
    state.flows = flows.map {
      var f = $0
      f.result = nil
      f.failed = false
      return f
    }
  }
  func finishDemo(clear: Bool = false) {
    if let demoToken { NSWorkspace.shared.notificationCenter.removeObserver(demoToken) }
    demoToken = nil
    teaching = false
    if clear { demo = [] }
  }
  func beginDemo() {
    finishDemo(clear: true)
    guard allowed(.workflows), allowed(.workspace), !CareMonitor.isHidden else { return }
    teaching = true
    demoStart = Date()
    demoToken = NSWorkspace.shared.notificationCenter.addObserver(
      forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
    ) { [weak self] event in
      MainActor.assumeIsolated {
        guard let self, self.teaching, self.allowed(.workflows), self.allowed(.workspace),
          !CareMonitor.isHidden,
          Date().timeIntervalSince(self.demoStart) < 180,
          let app = event.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
          let row = self.state.spaces.first(where: { $0.id == app.bundleIdentifier }),
          !self.demo.contains(row), self.demo.count < 12
        else { return }
        self.demo.append(row)
      }
    }
    let stamp = demoStart
    Task { [weak self] in
      try? await Task.sleep(for: .seconds(180))
      if self?.demoStart == stamp { self?.finishDemo() }
    }
  }
  func blockers(_ flow: WorkspaceFlow, automatic: Bool) -> [String] {
    guard let model else { return ["Dashboard unavailable"] }
    var problems = [String]()
    if automatic && flows.contains(where:{FlightStatus.overlapping(flow,$0)}) {problems.append("Another active automation targets the same app at this trigger. Review Flight Deck.")}
    if automatic && model.flight.call {problems.append("Likely call in progress. Review manually later.")}
    if !allowed(.workflows) || !allowed(.workspace) || !allowed(.routines) {
      problems.append("Enable Workflows, Workspace and Operations in Policies.")
    }
    if !flow.enabled { problems.append("Resume this workflow.") }
    if model.care.level.rawValue < (automatic ? 3 : 2) {
      problems.append(
        automatic
          ? "Select Automate or Adaptive in Routines." : "Select Assist or higher in Routines.")
    }
    if !flow.matches(state.spaces) {
      problems.append("Choose up to twelve unchanged saved apps in Mac insights.")
    }
    if flow.apps.contains(where: { $0.rect != nil }) && !AXIsProcessTrusted() {
      problems.append("Window positioning needs Accessibility access.")
    }
    if flow.apps.contains(where: {
      NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0.id) == nil
    }) {
      problems.append("Check that the selected apps are installed.")
    }
    if automatic && flow.trigger == .meeting && model.day.plan == nil {
      problems.append("Connect Calendar in Briefing.")
    }
    if !flow.job.isEmpty {
      let job = model.active.first { $0.id == flow.job }
      if model.warning != nil || Date().timeIntervalSince(model.refreshed ?? .distantPast) > 120 {
        problems.append("Refresh job inventory.")
      }
      if job?.enabled != true || job?.issue != false {
        problems.append("Review the prerequisite job and its last exit.")
      }
    }
    switch flow.service {
    case .link:
      if Date().timeIntervalSince(model.pulse.phone.last ?? .distantPast) > 90 {
        problems.append("Reconnect Pocket.")
      }
    case .bridge:
      let hub = model.communications
      if hub.account[1]?.verified != true || hub.account[1]?.connected != true
        || Date().timeIntervalSince(hub.lastCheck) > 120
      {
        problems.append("Check the first WhatsApp connection.")
      }
    case .none: break
    }
    if CareMonitor.isHidden { problems.append("Privacy cover active.") }
    if automatic
      && (CGSessionCopyCurrentDictionary() as? [String: Any])?["CGSSessionScreenIsLocked"] as? Bool
        == true
    {
      problems.append("Unlock this Mac before retrying.")
    }
    if automatic && model.care.level == .adaptive
      && (model.pulse.reading.pressure || model.day.plan?.ongoing(Date()) ?? 0 > 0)
    {
      problems.append("Busy or under resource pressure. Retry when clear.")
    }
    return problems
  }
  func tickFlows(now: Date) async {
    let plan = model?.day.plan
    let end = WorkspaceFlow.ended(lastBusyEnd, last: lastFlowCheck, now: now, plan: plan)
    lastBusyEnd = plan?.meetings.filter { $0.busy && $0.slot.start <= now && now < $0.slot.end }
      .map(\.slot.end).max()
    lastFlowCheck = now
    guard allowed(.workflows), allowed(.routines), allowed(.workspace), !busy,
      model?.care.level.rawValue ?? 0 >= 3
    else { return }
    for flow in flows where flow.due(now: now, ended: end) {
      await runFlow(flow, automatic: true)
    }
  }
  func updateFlow(_ flow: WorkspaceFlow, action: String) {
    guard let i = flows.firstIndex(where: { $0.id == flow.id }) else { return }
    state.flows?[i] = flow
    note("Workflow · " + String(flow.id.uuidString.prefix(8)) + " · " + action)
  }
  func runFlow(_ expected: WorkspaceFlow, automatic: Bool) async {
    guard !busy, flows.contains(expected), issue.isEmpty else { return }
    var flow = expected
    let reasons = blockers(flow, automatic: automatic)
    flow.attempted = Date()
    flow.failed = true
    flow.result = reasons.first ?? "Interrupted · check open apps before retrying."
    updateFlow(
      flow, action: reasons.first ?? "Started · " + (automatic ? flow.name : "Manual approval"))
    guard reasons.isEmpty, issue.isEmpty else { return }
    busy = true
    defer { busy = false }
    let before = WindowLayout.capture().filter { row in
      row.rect != nil && flow.apps.contains(where: { $0.id == row.id && $0.rect != nil })
    }
    if !before.isEmpty {
      state.previous = before
      save()
    }
    var count = 0
    for app in flow.apps {
      guard flows.contains(flow), blockers(flow, automatic: automatic).isEmpty else { break }
      guard
        await WindowLayout.apply(
          app, launch: true,
          permitted: {
            self.flows.contains(flow) && self.blockers(flow, automatic: automatic).isEmpty
          })
      else { break }
      count += 1
    }
    guard flows.contains(flow) else {
      note("Workflow revoked during execution")
      return
    }
    flow.failed = count != flow.apps.count
    flow.result =
      flow.failed
      ? "\(count)/\(flow.apps.count) ready · inspect permissions, app availability and windows before retrying."
      : "\(count) apps ready"
    updateFlow(flow, action: flow.result ?? "Finished")
  }
}

struct FlowDesk: View {
  @ObservedObject var center: ControlRoom
  @ObservedObject var care: CareMonitor
  @ObservedObject var model: Dashboard
  @State private var draft = WorkspaceFlow()
  @State private var preview: WorkspaceFlow?
  @State private var request: WorkspaceFlow?
  @State private var save = false
  @State private var status = ""
  var body: some View {
    Group {
      Panel("Teach by demonstration  /  Approved apps") {
        Text(
          "Save apps in Mac insights first. During a three-minute demonstration, switch to the saved apps you want, then return here. Jobdeck records their first activation order only."
        ).foregroundStyle(steel)
        HStack {
          Button("Mac insights") { model.open(.analysis) }
          Button("Policies") { model.open(.rules) }
          if center.teaching {
            Button("Finish and suggest") {
              center.finishDemo()
              suggest()
            }
            Button("Discard") { center.finishDemo(clear: true) }
          } else {
            Button("Start demonstration") { center.beginDemo() }.disabled(
              !center.allowed(.workflows) || !center.allowed(.workspace)
                || center.state.spaces.isEmpty)
            if !center.demo.isEmpty { Button("Use recorded apps") { suggest() } }
          }
        }
        if center.teaching {
          Text("Recording saved apps · \(center.demo.count)").foregroundStyle(gold)
        }
      }
      Panel("Workspace goal  /  Simulation") {
        TextField("Goal name", text: $draft.title)
        HStack {
          Button("Development morning") {
            draft = WorkspaceFlow(apps: Array(center.state.spaces.prefix(12)))
          }
          Button("Prepare after meetings") {
            draft = WorkspaceFlow(
              title: "Return to focus", trigger: .meeting,
              apps: Array(center.state.spaces.prefix(12)))
          }
        }
        Picker("Trigger", selection: $draft.trigger) {
          ForEach(WorkspaceFlow.Trigger.allCases, id: \.self) { Text($0.rawValue).tag($0) }
        }.pickerStyle(.segmented)
        if draft.trigger == .morning {
          Stepper("Daily at \(draft.hour):00 · local time", value: $draft.hour, in: 5...11)
        }
        ForEach(center.state.spaces) { app in
          Toggle(
            app.name + (app.rect == nil ? " · launch" : " · launch and position"),
            isOn: Binding(
              get: { draft.apps.contains(app) },
              set: { on in
                draft.apps.removeAll { $0.id == app.id }
                if on { draft.apps.append(app) }
              }))
        }
        Picker("Prerequisite", selection: $draft.job) {
          Text("No job required").tag("")
          ForEach(model.active) { job in Text(job.name).tag(job.id) }
        }
        Picker("Connection", selection: $draft.service) {
          ForEach(WorkspaceFlow.Service.allCases, id: \.self) { Text($0.rawValue).tag($0) }
        }
        Button("Simulate workflow") { preview = draft }.disabled(
          draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || draft.title.count > 80)
        if let flow = preview, flow == draft {
          map(flow)
          let problems = center.blockers(flow, automatic: flow.trigger != .manual)
          if problems.isEmpty {
            Text(
              "Ready · opens missing apps and applies saved window positions. Apps may resume their own activity. Job and service checks are read-only."
            ).foregroundStyle(mintLight)
            Button("Review approval…") {
              request = flow
              save = true
            }.disabled(center.busy || center.flows.count >= 20)
          } else {
            Lines(problems)
          }
        }
        if !status.isEmpty { Text(status).foregroundStyle(ice) }
      }
      Panel("Active workflows  /  Dependencies and recovery") {
        if center.flows.isEmpty { Text("No workflows approved.").foregroundStyle(steel) }
        ForEach(center.flows) { flow in
          Divider()
          map(flow)
          if let result = flow.result {
            Text(result).foregroundStyle(flow.failed ? gold : mintLight)
          }
          if let stamp = flow.attempted { Text(stamp.formatted()).font(.caption) }
          let reasons = center.blockers(flow, automatic: false)
          if !reasons.isEmpty { Lines(reasons) }
          HStack {
            Button(flow.failed ? "Review retry…" : "Run once…") {
              save = false
              request = flow
            }.disabled(!reasons.isEmpty)
            Button(flow.enabled ? "Suspend" : "Resume") {
              var row = flow
              row.enabled.toggle()
              row.approved = Date()
              center.updateFlow(row, action: row.enabled ? "Resumed" : "Suspended")
            }
            Button("Revoke") {
              center.state.flows?.removeAll { $0.id == flow.id }
              center.note("Revoked workflow · " + String(flow.id.uuidString.prefix(8)))
            }
          }.disabled(center.busy)
        }
        HStack {
          Button("Undo last window positions") { center.applySpace(true) }.disabled(
            center.busy || center.state.previous.isEmpty || !center.allowed(.workspace))
          Button("Action history") { model.open(.rules) }
        }
        Text("Undo restores captured window positions where possible. It leaves apps running.")
          .foregroundStyle(steel)
      }
    }.onDisappear { center.finishDemo(clear: true) }
      .confirmationDialog(
        save ? "Approve this exact workflow?" : "Run these steps once?",
        isPresented: Binding(get: { request != nil }, set: { if !$0 { request = nil } }),
        titleVisibility: .visible, presenting: request
      ) { flow in
        Button(save ? "Approve workflow" : "Run once") {
          if save {
            guard flow == draft, center.blockers(flow, automatic: flow.trigger != .manual).isEmpty
            else {
              status = "Conditions changed · simulate again."
              return
            }
            guard
              !center.flows.contains(where: {
                $0.apps == flow.apps && $0.trigger == flow.trigger
                  && ($0.trigger != .morning || $0.hour == flow.hour) && $0.service == flow.service
                  && $0.job == flow.job
              })
            else {
              status = "This workflow is already approved."
              return
            }
            var row = flow
            row.id = UUID()
            row.approved = Date()
            center.state.flows = center.flows + [row]
            center.note(
              "Approved workflow · " + String(row.id.uuidString.prefix(8)) + " · " + row.name)
            preview = nil
            status = center.issue.isEmpty ? "Workflow saved." : center.issue
          } else {
            Task { await center.runFlow(flow, automatic: false) }
          }
        }
      } message: { flow in
        Text(
          flow.title + " · " + (save ? flow.name : "Manual run") + "\n"
            + flow.apps.map(\.name).joined(separator: " → ") + "\nMay open apps and move windows.")
      }
  }
  func suggest() {
    draft = WorkspaceFlow(title: "Demonstrated workspace", trigger: .manual, apps: center.demo)
    preview = draft
  }
  func map(_ flow: WorkspaceFlow) -> some View {
    let job = model.active.first { $0.id == flow.job }
    return VStack(alignment: .leading, spacing: 8) {
      Text(flow.title + " · " + String(flow.id.uuidString.prefix(8))).bold()
      Label(flow.name, systemImage: "bolt.circle").foregroundStyle(ice)
      if !flow.job.isEmpty {
        Label(
          "↳ " + (job?.name ?? "Missing job") + " · " + (job?.status ?? "unavailable"),
          systemImage: "gearshape.2")
      }
      if flow.service != .none { Label("↳ " + flow.service.rawValue, systemImage: "network") }
      ForEach(flow.apps) { app in
        Label(
          "↳ " + app.name + (app.rect == nil ? " · open" : " · open and position"),
          systemImage: "macwindow")
      }
    }.padding(12).frame(maxWidth: .infinity, alignment: .leading).background(
      ice.opacity(0.05), in: RoundedRectangle(cornerRadius: 10))
  }
}
