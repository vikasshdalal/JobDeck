import SwiftUI

struct OperationsView: View {
  @ObservedObject var care: CareMonitor
  @ObservedObject var model: Dashboard
  @ObservedObject var pulse: Pulse
  @ObservedObject var monitor: SentinelMonitor
  @State var page = 0
  var body: some View {
    Picker("Operations", selection: $page) {
      Text("Forecast").tag(0)
      Text("Routines").tag(1)
      Text("Cleanup").tag(2)
      Text("Changes").tag(3)
      Text("Workflows").tag(4)
    }.pickerStyle(.segmented).labelsHidden().onAppear { if !care.prompt.isEmpty { page = 1 } }
    if monitor.state.paused {
      Text("Sentinel paused · periodic measurements suspended.").foregroundStyle(gold)
    }
    if !care.error.isEmpty { Text(care.error).foregroundStyle(gold) }
    Group {
      switch page {
      case 1: ArchitectPane(care: care, model: model)
      case 2: cleanup
      case 3: changes
      case 4: FlowDesk(center: model.controls, care: care, model: model)
      default: forecast
      }
    }.buttonStyle(ControlStyle(tint: ice))
  }
  @ViewBuilder var forecast: some View {
    let latest = care.journal.last
    let points = care.journal.points
    let b = latest?.battery ?? [:]
    let recurring = (latest?.crashes ?? [:]).filter { $0.value >= 2 }
    Panel("Maintenance  /  Forecast") {
      HStack {
        Text("Trend estimates · five-minute system history").foregroundStyle(steel)
        Spacer()
        Button(care.busy ? "Checking…" : "Refresh") { Task { await care.refresh() } }.disabled(
          care.busy || monitor.state.paused)
      }
      Values(items: [
        ("CPU", pct(pulse.reading.cpu)), ("Memory", pct(pulse.reading.memory)),
        ("Free", pulse.reading.free.map(capacity) ?? "—"),
        ("Repeat reports", String(recurring.count)),
      ])
      Lines(
        [pulse.book.freePrediction, CareMath.pressure(pulse.book.history)]
          + pulse.book.anomalies(pulse.reading))
      if !recurring.isEmpty {
        ForEach(recurring.keys.sorted().prefix(4), id: \.self) { app in
          let count = recurring[app] ?? 0
          Text(
            "\(app) · about \(max(1,168/count)) hours per report at this week’s rate. Check repeated failures."
          )
          .foregroundStyle(gold)
        }
      }
    }
    Panel("Application health  /  Seven days") {
      if let latest {
        let rows = latest.crashes.keys.sorted().map {
          "\($0) · \(latest.crashes[$0] ?? 0) diagnostic reports"
        }
        if rows.isEmpty {
          Text(
            latest.crashSources > 0
              ? "No recent reports found in readable locations." : "No report locations available.")
        }
        Lines(Array(rows.prefix(8)))
        Text(
          "Reports can include hangs and other diagnostics. Process groups below are ranked by CPU or resident memory."
        ).foregroundStyle(steel)
        let sorted = latest.resources.sorted {
          max($0.value[0], $0.value[1] / 20) > max($1.value[0], $1.value[1] / 20)
        }
        ForEach(sorted.prefix(8), id: \.key) { name, data in
          HStack {
            Text(name).lineLimit(1)
            Spacer()
            Text("\(data[0])% CPU    \(data[1]) MiB").monospacedDigit().foregroundStyle(
              data[0] >= 100 || data[1] >= 2048 ? gold : ice)
          }
        }
      } else {
        Text("Waiting for local measurements.")
      }
    }
    if b["health"] != nil || (b["cycles"] ?? 0) > 0 || (b["charge"] ?? 0) > 0 {
    Panel("Power  /  Battery intelligence") {
      Text(pulse.reading.battery)
      let samples = points.suffix(480).compactMap(\.plugged)
      Values(items: [
        ("Capacity", b["health"].map { "\($0)%" } ?? "—"),
        ("Cycles", b["cycles"].map(String.init) ?? "—"),
        (
          "Plugged samples",
          samples.isEmpty ? "—" : "\(100*samples.filter{$0==1}.count/samples.count)%"
        ), ("Charging", b["charging"].map { $0 == 1 ? "Yes" : "No" } ?? "—"),
      ])
      Text(CareMath.battery(points)).foregroundStyle(steel)
      Lines(
        Array(
          care.journal.incidents.filter { $0.group == "Power" }.prefix(3).map {
            $0.date.formatted() + " · " + $0.text
          }))
    }
    }
    Panel("Internet quality  /  Local Wi-Fi") {
      let tests = points.suffix(480).filter { $0.loss != nil }
      let last = points.last
      let breaks = pulse.book.events.filter {
        $0.group == "Network" && $0.warning && $0.date.timeIntervalSinceNow > -86400
      }.count
      Values(items: [
        ("Ping", last?.latency.map { "\(Int($0)) ms" } ?? "—"), ("Loss", pct(last?.loss)),
        ("Wi-Fi RSSI", last?.signal.map { "\($0) dBm" } ?? "—"),
        ("Noise", last?.noise.map { "\($0) dBm" } ?? "—"),
      ])
      Text("HTTPS · \(pulse.internet) · \(breaks) warnings in 24 h")
      Toggle(
        "HTTPS test to Apple each minute",
        isOn: Binding(get: { pulse.probe }, set: { _ in pulse.toggleProbe() }))
      Toggle(
        "Send four ICMP probes to www.apple.com per refresh",
        isOn: Binding(
          get: { care.journal.packetTest },
          set: {
            care.journal.packetTest = $0
            care.save()
            Task { await care.refresh() }
          }))
      Text(
        "ICMP can be filtered. A missed response alone does not establish an outage. Missing Wi-Fi readings are shown as dashes."
      ).foregroundStyle(steel)
      Lines(
        tests.suffix(5).reversed().map {
          $0.date.formatted() + " · " + pct($0.loss) + " loss · "
            + ($0.latency.map { "\(Int($0)) ms" } ?? "no timing")
        })
    }
  }
  @ViewBuilder var cleanup: some View {
    Panel("Cleanup  /  Review only") {
      Text(
        "Select Downloads or another folder for 90-day candidates and duplicate comparisons. Up to 12,000 entries, 32 MiB per file and 256 MiB of comparisons. No deletion."
      ).foregroundStyle(steel)
      HStack {
        Button("Choose folder") { Task { await care.inspect("cleanup") } }.disabled(
          care.checkingFiles)
        Button("Check developer caches and unused apps") {
          Task {
            care.checkingFiles = true
            defer { care.checkingFiles = false }
            care.caches =
              (try? await CareMonitor.records(["task": "cleanup_inventory"])) ?? [
                "Inventory unavailable"
              ]
          }
        }.disabled(care.checkingFiles)
        if care.checkingFiles { ProgressView().controlSize(.small) }
      }
      if let r = care.cleanup {
        Text(
          "\(r.scanned) entries · \(capacity(Double(r.bytes))) duplicate content"
            + (r.partial ? " · partial scan" : "")
        ).foregroundStyle(ice)
        Text("Duplicate pairs").bold()
        Lines(r.pairs)
        Text("Older than 90 days").bold()
        Lines(r.stale)
        Button("Clear results") { care.cleanup = nil }
      }
      Lines(care.caches)
    }
  }
  @ViewBuilder var changes: some View {
    let start = Calendar.current.startOfDay(
      for: Calendar.current.date(byAdding: .day, value: -1, to: Date()) ?? Date())
    let rows = (care.journal.incidents + model.events).filter { $0.date >= start }.sorted {
      $0.date > $1.date
    }
    Panel("Since yesterday  /  Changes and problems") {
      Text(
        "Matches show the nearest preceding change within 30 minutes. Timing alone cannot establish cause."
      ).foregroundStyle(steel)
      if rows.isEmpty { Text("No observations in this period.") }
      ForEach(rows.prefix(60)) { item in
        VStack(alignment: .leading, spacing: 4) {
          Text(item.date.formatted() + "   ·   " + item.group).font(.caption).foregroundStyle(steel)
          Text(item.text).foregroundStyle(item.warning ? gold : .white).textSelection(.enabled)
          if item.warning,
            let near = rows.first(where: {
              $0.date < item.date && !$0.warning && item.date.timeIntervalSince($0.date) <= 1800
            })
          {
            Text("Earlier · " + near.text).foregroundStyle(ice)
          }
        }
      }
    }
  }
}

struct ArchitectPane: View {
  @ObservedObject var care: CareMonitor
  @ObservedObject var model: Dashboard
  @State private var draft: RoutineRule?
  @State private var selecting = ""
  @State private var intent = ""
  @State private var confirm = false
  @State private var retryChecks = false
  @State private var approvedJob: Job?
  @State private var approvalStamp: String?
  var body: some View {
    Panel("Automation authority  /  New routines and recovery") {
      Picker("Level", selection: Binding(get: { care.level }, set: { care.changeLevel($0) })) {
        ForEach(Delegation.allCases, id: \.self) { Text("\($0.rawValue) · \($0.name)").tag($0) }
      }.pickerStyle(.segmented).labelsHidden()
      Text(care.level.detail).foregroundStyle(ice)
      Text(
        "This controls Operations and scheduled restore drills. Existing schedules, WhatsApp automation and Sentinel controls remain independent."
      ).foregroundStyle(steel)
    }
    Panel("Routine architect  /  Preview") {
      TextField(
        "Every Friday evening, check my backups and prepare a system health report",
        text: $care.prompt, axis: .vertical
      ).lineLimit(2...4)
        .onChange(of: care.prompt) { draft = nil }
      HStack {
        Button("Example") {
          care.prompt =
            "Every Friday evening, check my backups, identify unnecessary files, prepare a weekly system health report and notify me on my iPhone."
        }
        Button("Simulate") { draft = RoutineRule.parse(care.prompt) }
      }
      if let rule = draft {
        Text(care.simulate(rule)).fixedSize(horizontal: false, vertical: true).foregroundStyle(
          mintLight)
        HStack {
          Button("Run once…") {
            intent = "Run once"
            confirm = true
          }.disabled(
            care.level.rawValue < 2 || care.executing || rule.notify && !care.journal.alerts)
          Button("Approve schedule…") {
            intent = "Activate"
            confirm = true
          }.disabled(care.level.rawValue < 3 || rule.notify && !care.journal.alerts)
        }.confirmationDialog(intent + " the listed steps?", isPresented: $confirm) {
          Button(intent) {
            if intent == "Activate" {
              var active = rule
              active.last = Date()
              care.journal.approvals.append(active)
              if !care.save() { care.journal.approvals.removeLast() }
              care.prompt = ""
              draft = nil
            } else {
              Task { await care.execute(rule, automatic: false) }
            }
          }
        }
      } else {
        Text(
          "Use daily or one weekday, a time, and health, backup or cleanup checks. Only previewed steps are supported."
        ).foregroundStyle(steel)
      }
      CareAlertToggle(care: care)
      ForEach(care.journal.approvals) { r in
        HStack {
          VStack(alignment: .leading) {
            Text(r.title).bold()
            Text(r.steps.joined(separator: " · ")).foregroundStyle(steel)
          }
          Spacer()
          Button("Revoke") {
            care.journal.approvals.removeAll { $0.id == r.id }
            care.save()
          }
        }
      }
      if let retry = care.retryReport {
        Text("Incomplete measurements · check metadata access and retry the listed checks once.")
          .foregroundStyle(gold)
        Text(retry.steps.joined(separator: " · "))
        Button("Review retry…") { retryChecks = true }
          .confirmationDialog(
            "Repeat these checks and listed notifications once?", isPresented: $retryChecks,
            titleVisibility: .visible
          ) {
            Button("Retry once") { Task { await care.execute(retry, automatic: false) } }
          } message: {
            Text(retry.steps.joined(separator: "\n"))
          }
          .disabled(care.executing || care.level.rawValue < 2 || !model.controls.allowed(.routines))
      }
      if let report = care.journal.latestReport {
        Text(care.journal.lastRoutine?.formatted() ?? "").micro()
        Text(report).textSelection(.enabled)
      }
    }
    Panel("Recovery  /  One approved retry") {
      Text(
        "Choose only a safe, repeatable managed user LaunchAgent. After two minutes of observed failure, Jobdeck may start it once while enabled. Approval expires on quit, configuration change or a lower level. Never select sending or destructive jobs."
      ).foregroundStyle(steel)
      let jobs = model.active.filter {
        $0.managed && $0.kind == "launchd" && $0.controllable && $0.enabled && $0.manualRun != true
      }
      Picker("Service", selection: $selecting) {
        Text("Choose a managed agent").tag("")
        ForEach(jobs) { Text($0.name).tag($0.id) }
      }
      if let j = jobs.first(where: { $0.id == selecting }) {
        Text(j.command).font(.body.monospaced()).textSelection(.enabled)
        Button("Review retry…") {
          approvedJob = j
          approvalStamp = RecoveryApproval.stamp(j)
        }.disabled(care.level.rawValue < 3)
          .confirmationDialog(
            "Allow one automatic retry of this command?",
            isPresented: Binding(
              get: { approvedJob != nil }, set: { if !$0 { approvedJob = nil } }),
            presenting: approvedJob
          ) { job in
            Button("Arm one retry") {
              if let approvalStamp, approvalStamp == RecoveryApproval.stamp(job) {
                care.recovery = RecoveryApproval(id: job.id, digest: approvalStamp)
              } else {
                care.error = "Configuration unavailable or changed."
              }
            }
          } message: { job in
            Text(job.name + "\n" + job.command)
          }
      }
      if let approval = care.recovery { Button("Disarm · " + approval.id) { care.recovery = nil } }
    }
  }
}

struct CareAlertToggle: View {
  @ObservedObject var care: CareMonitor
  var body: some View {
    Toggle(
      "Allow Operations and Shield notifications",
      isOn: Binding(
        get: { care.journal.alerts }, set: { on in Task { await care.toggleAlerts(on) } }))
  }
}
