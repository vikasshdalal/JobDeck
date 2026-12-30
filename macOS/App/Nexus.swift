import Charts
import SwiftUI

enum NexusPage: String, CaseIterable {
  case flight = "Flight Deck"
  case chief = "Chief of Staff"
  case smartHome = "Smart Home"
  case planner = "Task planner"
  case trends = "Mac history"
  case redact = "Redact text"
  case horizon = "Horizon"
  case foresight = "Foresight"
  case lab = "Shadow AI"
  case analysis = "Mac insights"
  case clean = "Deep Clean"
  case privacy = "Privacy desk"
  case rules = "Policies"
  case learning = "Local AI"
  case brief = "Briefing"
  case personal = "Intelligence"
  case studio = "Studio"
  case timeline = "Timeline"
  case operations = "Operations"
  case shield = "Shield"
  case health = "Mac health"
  case storage = "Storage"
  case devices = "Devices"
  case identity = "Identity"
  case trust = "App trust"
  case security = "Security history"
  case remedy = "Remediation"
  case network = "Network"
  case wa = "WhatsApp"
  case phone = "iPhone"
  var symbol: String {
    switch self {
    case .flight: return "globe.americas.fill"
    case .chief: return "circle.hexagongrid.fill"
    case .smartHome: return "house.lodge.fill"
    case .planner: return "calendar.badge.clock"
    case .trends: return "chart.xyaxis.line"
    case .redact: return "text.badge.xmark"
    case .horizon: return "sun.horizon.fill"
    case .foresight: return "point.3.connected.trianglepath.dotted"
    case .lab: return "brain"
    case .analysis: return "chart.xyaxis.line"
    case .clean: return "internaldrive.fill"
    case .privacy: return "hand.raised.fill"
    case .rules: return "slider.horizontal.3"
    case .learning: return "brain.head.profile"
    case .personal: return "sparkles.rectangle.stack"
    case .studio: return "slider.horizontal.3"
    case .brief: return "sparkles"
    case .timeline: return "point.3.connected.trianglepath.dotted"
    case .operations: return "gauge.with.dots.needle.67percent"
    case .shield: return "lock.shield"
    case .health: return "waveform.path.ecg"
    case .storage: return "internaldrive"
    case .devices: return "circle.hexagongrid"
    case .identity: return "person.badge.shield.checkmark"
    case .trust: return "checkmark.seal"
    case .security: return "shield.lefthalf.filled"
    case .remedy: return "wrench.and.screwdriver"
    case .network: return "network"
    case .wa: return "bubble.left.and.bubble.right"
    case .phone: return "iphone"
    }
  }
}

struct Panel<Content: View>: View {
  let title: String
  @ViewBuilder var content: () -> Content
  init(_ title: String, @ViewBuilder content: @escaping () -> Content) {
    self.title = title
    self.content = content
  }
  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      Text(title.uppercased()).micro(11).foregroundStyle(ice)
      content()
    }.padding(18).frame(maxWidth: .infinity, alignment: .leading).panel()
  }
}
struct Values: View {
  let items: [(String, String)]
  var body: some View {
    LazyVGrid(
      columns: [GridItem(.adaptive(minimum: 128), spacing: 10)], alignment: .leading, spacing: 10
    ) {
      ForEach(items.indices, id: \.self) { i in
        VStack(alignment: .leading, spacing: 7) {
          Text(items[i].0).foregroundStyle(steel).font(.callout)
          Text(items[i].1).font(.system(size: 21, weight: .medium, design: .rounded))
            .monospacedDigit().lineLimit(1).minimumScaleFactor(0.55)
        }.frame(maxWidth: .infinity, alignment: .leading).padding(13).background(
          ice.opacity(0.048), in: RoundedRectangle(cornerRadius: 9))
      }
    }
  }
}
struct Lines: View {
  let rows: [String]
  init(_ rows: [String]) { self.rows = rows }
  var body: some View {
    ForEach(rows.indices, id: \.self) { i in
      HStack(alignment: .firstTextBaseline, spacing: 9) {
        Image(systemName: "circle.fill").font(.system(size: 5)).foregroundStyle(ice)
        Text(rows[i]).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
      }
    }
  }
}
struct Nexus: View {
  @ObservedObject var model: Dashboard
  @ObservedObject var pulse: Pulse
  @ObservedObject var monitor: SentinelMonitor
  @ObservedObject var hub: Communications
  @Environment(\.accessibilityReduceMotion) var reducedMotion
  @State var app = ""
  @State var undo: ReviewUndo?
  @State var pending: ReviewTopic?
  @State var selected: Moment?
  @State var range = 24
  @State var filter = "All"
  var state: SentinelHistory { monitor.state }
  var stats: Readout { pulse.reading }
  var history: [Sample] {
    pulse.book.history.suffix(2016).filter { Date().timeIntervalSince($0.date) < 604800 }
  }
  struct ReviewUndo {
    var topic: ReviewTopic
    var record: ReviewRecord?
  }
  var body: some View {
    HStack(spacing: 0) {
      ReviewNavigation(model:model,controls:model.controls)
      VStack(alignment:.leading,spacing:14) {
        ReviewHeader(model:model,hub:hub,controls:model.controls,host:pulse.phone)
        if let problem = pulse.problem { Text(problem).foregroundStyle(gold) }
        ScrollViewReader { proxy in
          ScrollView {
            VStack(alignment: .leading, spacing: 14) {
              if !model.controls.issue.isEmpty { Text(model.controls.issue).foregroundStyle(danger) }
              page
            }.frame(maxWidth: .infinity, alignment: .leading).padding(1).id("pageTop")
          }.id(model.panel)
            .transition(reducedMotion ? .opacity : .scale(scale:0.975,anchor:.topLeading).combined(with:.opacity))
            .onChange(of: selected?.id) { _, id in
            if id != nil { proxy.scrollTo("pageTop", anchor: .top) }
          }
        }
      }.animation(reducedMotion ? nil:.easeOut(duration:0.24),value:model.panel)
        .padding(.horizontal, 26).padding(.top, 38).padding(.bottom, 16)
    }
    .alert(
      "Record this review as complete?",
      isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }),
      presenting: pending
    ) { topic in
      Button("Approve review") {
        undo = ReviewUndo(topic: topic, record: state.reviews[topic.id])
        monitor.review(topic, followUp: false)
      }
      Button("Cancel", role: .cancel) {}
    } message: { topic in
      Text(
        topic.title
          + ". Confirm only after checking the original service. This updates your local review record."
      )
    }
  }
  @ViewBuilder var page: some View {
    switch model.panel {
    case .flight: FlightDesk(model:model,center:model.flight,controls:model.controls,home:model.dwelling)
    case .chief: ChiefDesk(model:model, center:model.controls, day:model.day, agent:model.learner)
    case .smartHome: HomeConsole(model:model,station:model.dwelling,controls:model.controls,day:model.day)
    case .planner: PlannerView(model:model,controls:model.controls,day:model.day)
    case .trends: MacHistoryView(pulse:pulse,day:model.day)
    case .redact: RedactionView(care:model.care)
    case .horizon: HorizonView(model:model,day:model.day,center:model.personal,controls:model.controls,reply:model.reply)
    case .foresight: Foresight(center:model.controls,model:model,agent:model.learner)
    case .lab: ShadowLab(center:model.controls,agent:model.learner)
    case .analysis: MachineLab(center:model.controls,model:model,care:model.care,pulse:pulse)
    case .clean: CleanRoom(center:model.controls,pulse:pulse)
    case .privacy: PrivacyDesk(center:model.controls,model:model,monitor:monitor,phone:pulse.phone)
    case .rules:
      ValueReview(controls:model.controls)
      RuleBook(center:model.controls,model:model)
    case .learning: LearningView(agent: model.learner, model: model)
    case .personal: IntelligenceView(model:model,center:model.personal,day:model.day,agent:model.learner)
    case .studio: Studio(model: model, desk: model.desk)
    case .brief: briefing
    case .timeline: timeline
    case .operations: OperationsView(care:model.care,model:model,pulse:pulse,monitor:monitor)
    case .shield: ShieldView(care:model.care,model:model,pulse:pulse,monitor:monitor,providers:model.providers)
    case .health: health
    case .storage: storage
    case .devices: Constellation(model: model, monitor: monitor, hub: hub, phone: pulse.phone)
    case .identity: identity
    case .trust: trust
    case .security: security
    case .remedy: remediation
    case .network: network
    case .wa:
      AccountRatings(controls:model.controls)
      ComponentReview(hub:hub,host:pulse.phone,session:pulse.phone.session)
      ConversationStats(model: model, pulse: pulse, hub: hub)
    case .phone:
      ComponentReview(hub:hub,host:pulse.phone,session:pulse.phone.session)
      PairPanel(host: pulse.phone)
    }
  }
  var briefing: some View {
    let h = Calendar.current.component(.hour, from: model.day.now)
    return Group {
      CommandStrip(model: model, day: model.day, pulse: pulse, monitor: monitor)
      Ask(model: model, voice: pulse.voice, agent: model.learner, reply: model.reply)
      ForEach((model.controls.state.promoted ?? []).sorted(),id:\.self){ name in
        if SkillScore.qualified(name,model.controls.state.skills ?? [],now:.now) {
          Button("Local · " + name) {
            let command = ["Mail":"unread mail","Jobs":"how many jobs","Travel":"when should i leave","Quota":"whatsapp quota"][name]
            if let command { Task {await model.learner.classify(command,model:model)} }
          }
        }
      }
      HandoffStrip(model:model,hub:hub,session:pulse.phone.session)
      Button("Chief of Staff  /  Plan, goals and advisors"){model.open(.chief)}
      DailyStrip(model:model,center:model.personal)
      DayPanel(day: model.day)
      Panel("Daily briefing  /  " + Date().formatted(date: .long, time: .omitted)) {
        Text(h < 12 ? "Good morning" : h < 18 ? "Good afternoon" : "Good evening").font(
          .title.bold())
        Values(items: [
          ("Running", "\(model.active.filter(\.running).count)"),
          ("Exit issues", "\(model.active.filter(\.issue).count)"),
          ("Priorities", monitor.stale ? "—" : String(monitor.priorities)),
          ("Reviews due", "\(monitor.pendingReviews)"),
        ])
        Text(model.upcomingBrief)
        Lines(model.quotas)
        Text(pulse.book.freePrediction).foregroundStyle(steel)
      }
      Panel("Recommended checks") {
        Lines(model.advises)
        HStack {
          Button("Review incidents") { model.open(.timeline) }
          Button("Open remediation") { model.open(.remedy) }
          Button("WhatsApp insights") { model.open(.wa) }
        }.buttonStyle(ControlStyle(tint: ice))
      }
    }
  }
  var timeline: some View {
    let all = model.events
    let recent = all.filter {
      Date().timeIntervalSince($0.date) < Double(range) * 3600
        && (filter == "All" || $0.group == filter)
    }
    return Group {
      Panel("Incident replay  /  History") { IncidentReplay(model:model,pulse:pulse,care:model.care) }
      TimeTunnel(model:model,events:all)
      HStack {
        Picker("Period", selection: $range) {
          Text("24 hours").tag(24)
          Text("7 days").tag(168)
          Text("30 days").tag(720)
        }.frame(width: 180)
        Picker("Source", selection: $filter) {
          ForEach(
            [
              "All", "System", "Sentinel", "Network", "Jobs", "WhatsApp", "Identity", "Companion",
              "Trust",
            ],
            id: \.self
          ) { Text($0).tag($0) }
        }.frame(width: 180)
        Spacer()
        Text("\(recent.count) observations").foregroundStyle(steel)
      }
      if let event = selected, recent.contains(where: { $0.id == event.id }) {
        Panel("Investigation · within 10 minutes") {
          Text(event.text).bold()
          Lines(pulse.book.investigation(event, events: all))
          let neighbors = all.filter {
            $0.id != event.id && abs($0.date.timeIntervalSince(event.date)) <= 600
          }
          Lines(
            neighbors.prefix(12).map { clockTime($0.date) + " · " + $0.group + " · " + $0.text })
          if let sample = pulse.book.history.min(by: {
            abs($0.date.timeIntervalSince(event.date)) < abs($1.date.timeIntervalSince(event.date))
          }), abs(sample.date.timeIntervalSince(event.date)) <= 600 {
            Text(
              "Nearest sample · CPU " + pct(sample.cpu) + " · RAM " + pct(sample.memory)
                + " · free " + (sample.free.map(capacity) ?? "—"))
          }
          Text("Nearby observations may be unrelated. Gaps include sleep and time outside Jobdeck.")
            .foregroundStyle(steel)
          Button("Close investigation") { selected = nil }
        }
      }
      Text("Select an event to investigate. Job transitions are sampled. Short runs can be missed.")
        .foregroundStyle(steel)
      LazyVStack(alignment: .leading, spacing: 6) {
        ForEach(recent) { e in
          Button {
            selected = e
          } label: {
            HStack(alignment: .top) {
              Text(e.date.formatted(date: .abbreviated, time: .shortened)).frame(
                width: 155, alignment: .leading
              ).foregroundStyle(steel)
              Text(e.group).frame(width: 85, alignment: .leading).foregroundStyle(
                e.warning ? gold : ice)
              Text(e.text).lineLimit(3).multilineTextAlignment(.leading)
              Spacer()
              Image(systemName: "scope")
            }.padding(12).panel(8).contentShape(Rectangle())
          }.buttonStyle(.plain)
        }
      }
    }
  }
  var health: some View {
    Group {
      Panel("Live telemetry") {
        Values(items: [
          ("CPU", pct(stats.cpu)), ("RAM est.", pct(stats.memory)),
          ("Swap", stats.swap.map(capacity) ?? "—"), ("Thermal", stats.thermal),
          ("Free space", stats.free.map(capacity) ?? "—"), ("Uptime", stats.uptime),
          ("Download", rate(stats.down)), ("Upload", rate(stats.up)),
        ])
        Text(
          "Chip peak · " + (stats.temperature == nil ? "unavailable" : stats.temperatureText)
            + "    /    Disk read " + rate(stats.diskRead) + "    /    write "
            + rate(stats.diskWrite))
        Text(stats.battery).foregroundStyle(mintLight)
        Text("Thermal pressure from macOS · network rates across en interfaces").foregroundStyle(
          steel)
      }
      Panel("CPU and RAM · up to 7 days") {
        if history.count > 1 {
          Chart(history) { s in
            if let v = s.cpu {
              LineMark(x: .value("Time", s.date), y: .value("Percent", v)).foregroundStyle(
                by: .value("Metric", "CPU"))
            }
            if let v = s.memory {
              LineMark(x: .value("Time", s.date), y: .value("Percent", v)).foregroundStyle(
                by: .value("Metric", "RAM"))
            }
          }.chartYScale(domain: 0...100).frame(height: 130)
        }
        let flags = pulse.book.anomalies(stats)
        if flags.isEmpty {
          Text(
            history.count < 12
              ? "Learning normal usage · \(history.count) of 12 samples"
              : "No CPU or memory spikes against recent samples."
          ).foregroundStyle(steel)
        }
        Lines(flags)
      }
      Diagnostic(
        task: "resources", title: "Resource leaders",
        hint:
          "Top five processes by CPU, then memory. CPU is per core. A process may appear in both lists.",
        auto: true)
      Button("Activity Monitor") { openSentinelTarget("activity", model: model) }.buttonStyle(
        ControlStyle())
    }
  }
  var storage: some View {
    Group {
      Panel("Disk headroom") {
        Text((stats.free.map(capacity) ?? "—") + " free of " + (stats.total.map(capacity) ?? "—"))
          .font(.title)
        Text(pulse.book.freePrediction)
        if history.count > 1 {
          Chart(history) { s in
            if let v = s.free {
              AreaMark(x: .value("Time", s.date), y: .value("GB free", v / 1e9)).foregroundStyle(
                ice.opacity(0.28))
            }
          }.frame(height: 110)
        }
        Text(
          "Time Machine · "
            + (state.current.first { $0.id == "backup" }?.evidence ?? "No assessment"))
        if let j = model.active.first(where: {
          $0.name.contains("Developer") && $0.name.contains("OneDrive")
        }) {
          Button(
            "OneDrive mirror · " + j.phase.rawValue + " · last exit " + (j.lastExit ?? "unknown")
          ) { model.selection = j.id }.buttonStyle(ControlStyle(tint: ice))
        }
        Text("A local mirror result cannot verify cloud upload.").foregroundStyle(steel)
      }
      DrivePanel(provider: model.providers, model: model)
      Cleanup(agent: model.learner)
      Diagnostic(
        task: "cloud", title: "OneDrive · mirrored metadata",
        hint:
          "Compare up to 150,000 source files with local OneDrive sizes. No file contents are opened."
      )
      Diagnostic(
        task: "storage", title: "Mirror log and developer storage",
        hint:
          "Latest local mirror event, Xcode caches, simulator status and Docker VM space. May take a minute."
      )
      Diagnostic(
        task: "inventory", title: "Developer · large files and cloud exposure",
        hint:
          "Checks names and sizes in ~/Developer, including hidden files. Lists up to 15 large files and 60 sensitive names within mirror scope. Review in Finder before cleanup. Deletions can propagate."
      )
      HStack {
        Button("Open Developer") { openSentinelTarget("developer", model: model) }
        Button("Storage settings") {
          NSWorkspace.shared.open(
            URL(string: "x-apple.systempreferences:com.apple.settings.Storage")!)
        }
        Button("Time Machine") { openSentinelTarget("backup", model: model) }
      }.buttonStyle(ControlStyle())
    }
  }
  var identity: some View {
    Group {
      BreachPanel(provider: model.providers, model: model)
      Text(
        "Record outstanding alerts from your providers. Counts are entered by you and kept locally. Jobdeck never requests your passwords."
      ).foregroundStyle(steel)
      ForEach(ReviewTopic.all.filter { ["Accounts", "Identity"].contains($0.section) }) { t in
        Panel(t.title) {
          Text(t.guidance)
          if let record = state.reviews[t.id] {
            Text(
              (record.followUp ? "Flagged for follow-up" : state.due(t) ? "Due again" : "Reviewed")
                + " · " + record.date.formatted()
            )
            .foregroundStyle(state.due(t) ? gold : mintLight)
          }
          HStack {
            Button(t.button) { openSentinelTarget(t.target, model: model) }.buttonStyle(
              ControlStyle(tint: ice))
            Spacer()
            Text(pulse.book.identity[t.id].map { "\($0) alerts" } ?? "No count entered")
              .foregroundStyle((pulse.book.identity[t.id] ?? 0) > 0 ? gold : steel)
            AlertCount(topic: t, pulse: pulse)
          }
        }
      }
    }
  }
  var trust: some View {
    let apps = state.current.first { $0.id == "applications" }?.details ?? []
    return Group {
      Panel("Background signature checks") {
        let results = (pulse.book.signatures ?? [:]).filter { state.marks[$0.key] == $0.value.mark }
        Text("\(results.count) of \(apps.count) applications checked · changed bundles first")
        DisclosureGroup("Show results") {
          Lines(results.sorted { $0.key < $1.key }.map { $0.key + " · " + $0.value.summary })
        }
      }
      Picker("Application", selection: $app) {
        Text("Select a bundle").tag("")
        ForEach(apps, id: \.self) { Text($0).tag($0) }
      }
      if !app.isEmpty {
        Diagnostic(
          task: "trust", title: app,
          hint:
            "Verify bundle signature and ask macOS Gatekeeper for its assessment. System policy may contact Apple. A signature does not establish safe behavior.",
          app: app
        ).id(app)
      }
      Panel("Permission review") {
        Lines(ReviewTopic.all.filter { $0.section == "Apps" }.map(\.guidance))
        Button("Privacy & Security") { openSentinelTarget("privacy", model: model) }.buttonStyle(
          ControlStyle(tint: ice))
      }
    }
  }
  var security: some View {
    Group {
      Panel("Security trend · up to 7 days") {
        Chart(history) { s in
          if let high = s.high {
            LineMark(x: .value("Date", s.date), y: .value("Checks", high)).foregroundStyle(
              by: .value("Status", "Priority")
            ).symbol(.circle)
          }
          if let review = s.review {
            LineMark(x: .value("Date", s.date), y: .value("Checks", review)).foregroundStyle(
              by: .value("Status", "Review")
            ).symbol(.square)
          }
          if let unknown = s.unknown {
            LineMark(x: .value("Date", s.date), y: .value("Checks", unknown)).foregroundStyle(
              by: .value("Status", "Unknown")
            ).symbol(.diamond)
          }
        }.frame(height: 160)
        Text("Fresh assessments sampled every five minutes while running.").foregroundStyle(steel)
      }
      Panel("Drift · recent Sentinel observations") {
        Lines(
          state.events.prefix(40).map { $0.date.formatted() + " · " + $0.title + " · " + $0.detail }
        )
      }
    }
  }
  var remediation: some View {
    Group {
      ForEach(
        [
          ".local/share/mac-job-dashboard",
          ".local/share/mac-job-dashboard/integrations/WhatsAppConversationAssistant/.private",
          ".local/share/mac-job-dashboard/integrations/WhatsAppConversationAssistant/.private/second-account/.private",
          ".local/share/mac-job-dashboard/integrations/WhatsAppScheduler/.runtime",
        ], id: \.self
      ) { path in
        PermissionPanel(monitor: monitor, path: path)
      }
      Text(
        "Review changes in the original settings. Rerun checks after making changes. Review records and folder permissions have separate undo controls."
      ).foregroundStyle(steel)
      Button("Recheck Mac") { Task { await monitor.run() } }.disabled(monitor.busy)
      ForEach(state.current.filter { $0.priority <= 2 }) { row in
        Panel(row.title + "  /  " + row.label) {
          Text(row.evidence)
          Text(row.advice).foregroundStyle(steel)
          if !row.target.isEmpty {
            Button("Review settings") { openSentinelTarget(row.target, model: model) }
          }
        }
      }
      if let action = undo {
        Button("Undo review · " + action.topic.title) {
          monitor.restoreReview(action.topic, action.record)
          undo = nil
        }
      }
      ForEach(ReviewTopic.all.filter { state.due($0) }) { topic in
        Panel(topic.title) {
          Text(topic.guidance)
          HStack {
            Button(topic.button) { openSentinelTarget(topic.target, model: model) }
            Button("Approve completion…") { pending = topic }
          }
        }
      }
    }.buttonStyle(ControlStyle(tint: ice))
  }
  var network: some View {
    Group {
      Panel("Connection health") {
        Values(items: [
          ("Down", rate(stats.down)), ("Up", rate(stats.up)), ("Endpoint", pulse.internet),
        ])
        Toggle(
          "Test apple.com over HTTPS about once a minute",
          isOn: Binding(get: { pulse.probe }, set: { _ in pulse.toggleProbe() })
        ).toggleStyle(.switch)
        Text(
          "Optional external HEAD request. Timing covers this endpoint only. A failed probe can indicate an endpoint or network problem."
        ).foregroundStyle(steel)
      }
      NetworkAtlas(center:model.personal)
      Panel("App connections · TCP and UDP") {
        Text(
          "Latest sample · " + (pulse.book.flowDate?.formatted() ?? "waiting")
            + " · IP addresses discarded. Short-lived connections can be missed."
        ).foregroundStyle(steel)
        DisclosureGroup("Show processes, peer scope and port") { Lines(pulse.book.flows ?? []) }
      }
      Panel("Visible TCP connections") {
        let row = state.current.first { $0.id == "connections" }
        Text(row?.advice ?? "Waiting for assessment")
        Text("Last assessment · " + (state.last?.formatted() ?? "—")).foregroundStyle(steel)
        Text(row?.details.joined(separator: "  ·  ") ?? "Unavailable").textSelection(.enabled)
        Button("Refresh snapshot") { Task { await monitor.run(full: false) } }.disabled(
          monitor.busy)
      }
      Panel("Application and endpoint history") {
        Lines(
          pulse.book.events.filter { $0.group == "Network" }.prefix(40).map {
            $0.date.formatted() + " · " + $0.text
          })
      }
    }
  }
}
struct AlertCount: View {
  let topic: ReviewTopic
  let pulse: Pulse
  @State var value = ""
  var body: some View {
    TextField("Count", text: $value).frame(width: 68)
    Button("Save") {
      pulse.mark(topic.id, Int(value))
      value = ""
    }.disabled(!(0...999999).contains(Int(value) ?? -1))
    Button("Clear") { pulse.mark(topic.id, nil) }.disabled(pulse.book.identity[topic.id] == nil)
  }
}
struct Diagnostic: View {
  let task, title, hint: String
  var auto = false
  var app = ""
  @State var busy = false
  @State var rows = [String]()
  func run() async {
    guard !busy else { return }
    busy = true
    rows = []
    defer { busy = false }
    do {
      rows =
        try await Engine.request(["operation": "diagnostics", "task": task, "app": app]).rows ?? []
      if rows.isEmpty { rows = ["No readable results."] }
    } catch { rows = ["Diagnostic unavailable · " + error.localizedDescription] }
  }
  var body: some View {
    Panel(title) {
      HStack {
        Text(hint).foregroundStyle(steel).fixedSize(horizontal: false, vertical: true)
        Spacer()
        Button(busy ? "Checking…" : "Check now") { Task { await run() } }.buttonStyle(
          ControlStyle(tint: ice)
        ).disabled(busy)
      }
      if task == "inventory" {
        ForEach(rows.indices, id: \.self) { index in
          let row = rows[index]
          if let sep = row.range(of: "  ·  ") {
            Button {
              let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(
                "Developer"
              ).appendingPathComponent(String(row[sep.upperBound...]))
              NSWorkspace.shared.activateFileViewerSelecting([url])
            } label: {
              Label(row, systemImage: "folder")
            }.buttonStyle(.plain).help("Reveal in Finder")
          } else {
            Text(row)
          }
        }
      } else {
        Lines(rows)
      }
    }.task { if auto { await run() } }
  }
}
