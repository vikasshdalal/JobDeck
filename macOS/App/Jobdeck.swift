import ServiceManagement
import SwiftUI

#if !JOBDECK_TEST
  @main
#endif
struct JobdeckApp: App {
  @StateObject private var model = Dashboard()
  @Environment(\.openWindow) var openWindow
  @StateObject private var launch = LaunchSequence()
  var body: some Scene {
    Window("Jobdeck", id: "dashboard") {
      Workspace(model: model)
        .frame(minWidth: 960, minHeight: 640)
        .disabled(launch.visible)
        .accessibilityHidden(launch.visible)
        .overlay {
          if launch.visible {
            Boot(sequence: launch, reply: model.reply)
              .ignoresSafeArea()
              .transition(.opacity)
          }
        }
        .animation(.easeOut(duration: 0.28), value: launch.visible)
        .onDisappear { launch.skip() }
        .onReceive(model.care.$covered) { if $0 { launch.skip() } }
        .onReceive(NotificationCenter.default.publisher(for:NSApplication.didResignActiveNotification)) { _ in
          launch.background()
        }
        .modifier(PrivacyCover(care:model.care))
        .preferredColorScheme(.dark)
        .tint(ice)
        .onOpenURL { url in
          // A browser can bring the window forward, never submit a job or change state.
          guard
            ["jobdeck://open", "jobdeck://whatsapp", "jobdeck://schedules"].contains(
              url.absoluteString)
          else { return }
          launch.skip()
          if url.host != "open" && model.editor == nil && model.selection == nil {
            model.communications.open(url.host == "schedules" ? .queue : .overview)
            model.area = .whatsapp
          }
          NSApp.activate(ignoringOtherApps: true)
        }
        .task {
          model.controls.start(model)
          model.sentinel.start()
          model.learner.start(model)
          model.pulse.start(model)
          model.reply.focusing = { [weak center = model.personal] in center?.focusing == true }
          model.reply.inMeeting = { [weak day = model.day, weak flight = model.flight] in flight?.call == true || day?.plan?.meetings.contains { $0.busy && $0.slot.start <= Date() && Date() < $0.slot.end } == true }
          model.day.start()
          model.care.start(model)
          model.personal.start(model)
          let open = openWindow
          model.desk.setup(model) {
            open(id:"dashboard")
            NSApp.activate(ignoringOtherApps:true)
          }
          model.pulse.widget.setup(model) { id in
            open(id: id)
            NSApp.activate(ignoringOtherApps: true)
          }
          launch.start(model)
          await model.refresh(minimumAge: 2)
        }
        .onReceive(Timer.publish(every: 1, on: .main, in: .common).autoconnect()) { _ in
          if model.reply.talking && (model.reply.discreet || model.care.covered) { model.reply.stop() }
        }
        .onReceive(NotificationCenter.default.publisher(for:NSApplication.didChangeScreenParametersNotification)) { _ in model.care.shield(); model.desk.layout() }
        .onReceive(
          NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)
        ) { _ in
          model.login = SMAppService.mainApp.status
          Task { await model.refresh(minimumAge: 2) }
        }
    }.windowStyle(.hiddenTitleBar).defaultSize(width: 1240, height: 820)
      .commands {
        CommandGroup(replacing: .newItem) {
          Button("New Job…") {
            show()
            model.editor = Editor()
          }.keyboardShortcut("n").disabled(model.busy || model.editor != nil)
          Button("Find Job…") {
            show()
            model.area = .jobs
            model.focusSearch += 1
          }.keyboardShortcut("f").disabled(model.editor != nil || model.selected != nil)
          Button("Ask Jobdeck") {
            show()
            model.open(.brief)
          }.keyboardShortcut("k").disabled(model.selection != nil || model.editor != nil)
          Button("Open Horizon") {
            show()
            model.open(.horizon)
          }.keyboardShortcut("j", modifiers: [.command, .shift])
            .disabled(model.selection != nil || model.editor != nil)
          Button("Ambient display") { openWindow(id: "ambient") }.keyboardShortcut(
            "d", modifiers: [.command, .shift])
          Button("Mac resources") { model.pulse.widget.show() }.keyboardShortcut(
            "u", modifiers: [.command, .shift])
          Button("Refresh Dashboard") { Task { await model.refreshOverview() } }.keyboardShortcut(
            "r")
        }
        CommandGroup(after: .appSettings) {
          Button("Conceal dashboard") { model.care.conceal() }.keyboardShortcut("p",modifiers:[.command,.shift])
          Button(loginTitle(model.login)) { model.toggleLogin() }
        }
      }
    Window("Jobdeck Ambient", id: "ambient") {
      Ambient(
        model: model, pulse: model.pulse, monitor: model.sentinel, hub: model.communications,
        agent: model.learner, day: model.day
      )
      .modifier(PrivacyCover(care:model.care))
      .frame(minWidth: 700, minHeight: 540)
    }.defaultSize(width: 1180, height: 754).windowStyle(.hiddenTitleBar)
    MenuBarExtra("Jobdeck", systemImage: "bolt.circle") {
      Button("Show or hide resources") { model.pulse.widget.toggleVisibility() }
      Button("Mac resources") { model.pulse.widget.show() }
      Button("Ambient display") { openWindow(id: "ambient") }
      Button("Open Jobdeck") { show() }
      Button("Sentinel") {
        show()
        model.area = .security
      }.disabled(model.editor != nil || model.selection != nil)
      Button("WhatsApp") {
        show()
        model.area = .whatsapp
      }.disabled(model.editor != nil || model.selection != nil)
      Button("New Job…") {
        show()
        model.editor = Editor()
      }.disabled(model.busy || model.editor != nil)
      Divider()
      Button("Running jobs") {
        show()
        model.navigate(.all)
        model.filter = .running
      }.disabled(model.editor != nil)
      Button("Pinned jobs") {
        show()
        model.navigate(.pinned)
      }.disabled(model.editor != nil)
      Button("Show logs in Finder") { revealLogs() }
      Divider()
      Button("Quit Jobdeck") { NSApp.terminate(nil) }.disabled(model.busy)
    }
  }
  func show() {
    launch.skip()
    openWindow(id: "dashboard")
    NSApp.activate(ignoringOtherApps: true)
  }
}
func loginTitle(_ status: SMAppService.Status) -> String {
  switch status {
  case .enabled: return "Disable Open at Login"
  case .requiresApproval: return "Approve in Login Items…"
  default: return "Open at Login"
  }
}
func revealLogs() {
  let path = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(
    "Library/Logs/MacJobDashboard")
  NSWorkspace.shared.open(
    FileManager.default.fileExists(atPath: path.path) ? path : path.deletingLastPathComponent())
}

struct Rail: View {
  @ObservedObject var model: Dashboard
  var body: some View {
    VStack(alignment: .leading, spacing: 4) {
      HStack(spacing: 10) {
        ZStack {
          Circle().stroke(ice.opacity(0.48), lineWidth: 1)
          Circle().trim(from: 0.08, to: 0.82).stroke(ice, lineWidth: 2).padding(4)
          Image(systemName: "bolt.fill").foregroundStyle(ice).font(.system(size: 19))
        }.frame(width: 37, height: 37).shadow(color: ice.opacity(0.55), radius: 6)
        Text("Jobdeck").font(.system(size: 24, weight: .semibold, design: .rounded)).tracking(-0.6)
      }.padding(.leading, 10).padding(.bottom, 14)
      railTitle("WORKSPACE")
      ScrollView {
        VStack(alignment: .leading, spacing: 4) {
          ForEach([Page.overview, .all, .pinned, .managed]) { item in link(item) }
          railTitle("SCHEDULERS").padding(.top, 10)
          ForEach([Page.agents, .cron, .system, .archived]) { item in link(item) }
        }
      }
      Button {
        model.open(.brief)
      } label: {
        HStack {
          Image(systemName: "sparkles")
          Text("Nexus").font(.system(size: 14, weight: .semibold))
          Spacer()
          Text("⌘K").font(.caption)
        }.foregroundStyle(ice).padding(11).background(
          ice.opacity(0.1), in: RoundedRectangle(cornerRadius: 8)
        ).contentShape(Rectangle())
      }.buttonStyle(.plain).help("Briefing, timeline, system health and iPhone")
      SentinelLink(monitor: model.sentinel) { model.area = .security }
      Button {
        model.area = .whatsapp
      } label: {
        HStack {
          Image(systemName: "bubble.left.and.bubble.right.fill").foregroundStyle(mintLight)
          Text("WhatsApp").font(.system(size: 14, weight: .semibold))
          Spacer()
          Image(systemName: "chevron.right").font(.caption)
        }.foregroundStyle(.white).padding(11).background(
          mintLight.opacity(0.07), in: RoundedRectangle(cornerRadius: 8)
        ).contentShape(Rectangle())
      }.buttonStyle(.plain).help("Conversations, Sassy, bridges and schedules")
      Divider().padding(.vertical, 10)
      HStack(spacing: 9) {
        Image(systemName: "desktopcomputer").font(.system(size: 17)).foregroundStyle(ice)
        VStack(alignment: .leading, spacing: 2) {
          #if JOBDECK_SCREENSHOTS
            Text("Example Mac").font(.system(size: 12, weight: .semibold))
            Text("Demo").font(.caption).foregroundStyle(steel)
          #else
            Text(Host.current().localizedName ?? "This Mac").font(
              .system(size: 12, weight: .semibold)
            ).lineLimit(1).minimumScaleFactor(0.82)
            Text(NSUserName()).font(.caption).foregroundStyle(steel)
          #endif
        }
        Spacer(minLength: 0)
        Menu {
          Button("Conceal dashboard") { model.care.conceal() }.keyboardShortcut("p",modifiers:[.command,.shift])
          Button(loginTitle(model.login)) { model.toggleLogin() }
          Button("Show logs in Finder") { revealLogs() }
          Button("Show LaunchAgents in Finder") {
            NSWorkspace.shared.open(
              FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(
                "Library/LaunchAgents"))
          }
        } label: {
          Image(systemName: "gearshape").foregroundStyle(steel)
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help("Mac integration")
      }.padding(.horizontal, 7)
    }.padding(.horizontal, 15).padding(.top, 43).padding(.bottom, 22)
      .frame(width: 226).background(deck.opacity(0.52))
      .overlay(alignment: .trailing) { Rectangle().fill(stroke).frame(width: 1) }
  }
  func railTitle(_ title: String) -> some View {
    Text(title).micro().foregroundStyle(steel).padding(.leading, 12).padding(.bottom, 6)
  }
  func link(_ page: Page) -> some View {
    let active = model.page == page
    return Button {
      model.navigate(page)
    } label: {
      HStack(spacing: 10) {
        Image(systemName: page.symbol).font(.system(size: 15)).frame(width: 20)
        Text(page.rawValue).font(.system(size: 13, weight: active ? .semibold : .medium)).lineLimit(
          1
        ).minimumScaleFactor(0.88)
        Spacer(minLength: 2)
        if page != .overview {
          Text("\(model.jobs.filter { model.matches($0,page) }.count)").font(
            .system(size: 11, design: .monospaced)
          ).foregroundStyle(active ? ice : steel)
        }
      }.foregroundStyle(active ? ice : Color.white.opacity(0.82))
        .padding(.horizontal, 12).frame(height: 36).contentShape(Rectangle())
        .background(active ? ice.opacity(0.11) : .clear, in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(active ? ice.opacity(0.25) : .clear))
        .overlay(alignment: .leading) {
          if active {
            Capsule().fill(ice).frame(width: 3, height: 18).shadow(color: ice, radius: 5)
          }
        }
    }.buttonStyle(.plain)
  }
}

struct Workspace: View {
  @ObservedObject var model: Dashboard
  @FocusState var search: Bool
  @Environment(\.openWindow) var openWindow
  var body: some View {
    GeometryReader { geo in
      let compact = geo.size.width < 1120 || geo.size.height < 745
      HStack(spacing: 0) {
        if model.area == .nexus {
          Nexus(
            model: model, pulse: model.pulse, monitor: model.sentinel, hub: model.communications)
        } else if model.area == .security {
          SentinelWorkspace(monitor: model.sentinel, model: model)
        } else if model.area == .whatsapp {
          WhatsAppWorkspace(hub: model.communications, care: model.care, reply: model.reply, insights: { model.open(.wa) }) {
            model.area = .jobs
          }
        } else {
          Rail(model: model)
          VStack(spacing: compact ? 8 : 13) {
            header
            if let warning = model.warning {
              HStack {
                Image(systemName: "exclamationmark.triangle")
                Text(warning).lineLimit(2)
                Spacer()
              }
              .font(.callout).foregroundStyle(gold).help(warning)
            }
            if model.page == .overview {
              LiveBar(model: model, pulse: model.pulse)
              DayStrip(model: model, day: model.day)
              Overview(model: model, compact: compact)
              WorkspaceSummary(
                model: model, monitor: model.sentinel, hub: model.communications, compact: compact)
            }
            inventory
          }.padding(.horizontal, compact ? 20 : 30).padding(.top, compact ? 34 : 42).padding(
            .bottom, 20)
        }
      }.background(
        RadialGradient(
          colors: [ice.opacity(0.07), .clear], center: .top, startRadius: 0, endRadius: 540)
      )
      .background(space)
    }
    .ignoresSafeArea()
    .onChange(of: model.focusSearch) { search = true }
    .alert(
      "Jobdeck",
      isPresented: Binding(get: { model.error != nil }, set: { if !$0 { model.error = nil } })
    ) {
      Button("OK") { model.error = nil }
    } message: {
      Text(model.error ?? "")
    }
    .overlay(alignment: .bottom) {
      if let message = model.message {
        Label(message, systemImage: "checkmark.circle.fill").foregroundStyle(mintLight).padding(13)
          .background(deck, in: Capsule()).padding(23).shadow(radius: 9)
      }
    }
    .sheet(
      isPresented: Binding(
        get: { model.selected != nil || model.editor != nil },
        set: {
          if !$0 {
            model.selection = nil
            model.editor = nil
          }
        })
    ) {
      Group {
        if let editor = model.editor {
          EditJob(model: model, editor: editor).id(editor.id)
        } else if let job = model.selected {
          Inspector(model: model, job: job).id(job.id)
        }
      }.modifier(PrivacyCover(care:model.care)).preferredColorScheme(.dark).tint(ice).interactiveDismissDisabled(
        model.busy || model.editor != nil)
    }
  }
  var header: some View {
    HStack(spacing: 14) {
      Text(model.page.rawValue).font(.system(size: 30, weight: .semibold)).tracking(-0.8)
      Spacer()
      Button { model.open(.studio) } label: {
        Label("Studio",systemImage:"slider.horizontal.3")
      }.buttonStyle(.plain).help("Studio · Context, island, displays and voice").accessibilityLabel("Studio")
      Button {
        model.open(.brief)
      } label: {
        Label("Ask  ⌘K", systemImage: "sparkles")
      }.buttonStyle(ControlStyle(tint: ice))
      Button {
        openWindow(id: "ambient")
      } label: {
        Image(systemName: "display.2")
      }.buttonStyle(.plain).help("Ambient display · ⇧⌘D")
      Circle().fill(model.warning == nil ? mintLight : gold).frame(width: 6, height: 6).shadow(
        color: mintLight, radius: 4)
      Text(model.warning != nil ? "CHECK ACCESS" : model.refreshed == nil ? "SYNCING" : "LOCAL")
        .micro().foregroundStyle(model.warning == nil ? mintLight : gold)
      TimelineView(.periodic(from: .now, by: 1)) { ctx in
        #if JOBDECK_SCREENSHOTS
          Text("10:20:00").foregroundStyle(steel)
        #else
          Text(clockTime(ctx.date, seconds: true)).font(
            .system(size: 13, weight: .medium, design: .monospaced)
          ).foregroundStyle(steel)
        #endif
      }
      Button {
        Task { await model.refreshOverview() }
      } label: {
        Image(systemName: "arrow.clockwise").frame(width: 30, height: 32).contentShape(Rectangle())
      }.buttonStyle(.plain).disabled(model.loading || model.busy).help("Refresh dashboard (⌘R)")
      Button {
        model.editor = Editor()
      } label: {
        Label("New job", systemImage: "plus")
      }
      .buttonStyle(ControlStyle(primary: true)).disabled(model.busy).help("New job (⌘N)")
    }
  }
  var inventory: some View {
    let jobs = model.visible
    return VStack(spacing: 0) {
      HStack(spacing: 12) {
        Text(model.page == .overview ? "Job inventory" : "Jobs").font(
          .system(size: 18, weight: .semibold))
        Text("\(jobs.count)").font(.system(size: 12, weight: .medium, design: .monospaced))
          .foregroundStyle(ice).padding(.horizontal, 8).padding(.vertical, 3).background(
            ice.opacity(0.11), in: Capsule())
        Spacer()
        HStack(spacing: 7) {
          Image(systemName: "magnifyingglass").foregroundStyle(steel)
          TextField("Search jobs", text: $model.query).textFieldStyle(.plain).focused($search)
          if model.query.isEmpty {
            Text("⌘F").foregroundStyle(steel).font(.caption)
          } else {
            Button {
              model.query = ""
            } label: {
              Image(systemName: "xmark.circle.fill")
            }.buttonStyle(.plain)
          }
        }.padding(.horizontal, 10).frame(width: 201, height: 31).background(
          space, in: RoundedRectangle(cornerRadius: 8)
        )
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(search ? ice : stroke))
        if model.page != .archived {
          Menu {
            Button("All statuses") { model.filter = nil }
            ForEach(Phase.current) { p in Button(p.rawValue) { model.filter = p } }
          } label: {
            HStack {
              Image(systemName: "line.3.horizontal.decrease")
              Text(model.filter?.rawValue ?? "All statuses")
              Image(systemName: "chevron.down").font(.caption2)
            }.padding(.horizontal, 10).frame(height: 31).background(
              .white.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
          }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().foregroundStyle(ice)
        }
      }.padding(.horizontal, 19).frame(height: 62)
      HStack(spacing: 12) {
        Text("JOB NAME").frame(maxWidth: .infinity, alignment: .leading)
        Text("SCHEDULE").frame(width: 157, alignment: .leading)
        Text("STATUS").frame(width: 110, alignment: .leading)
        Text("PID").frame(width: 52, alignment: .trailing)
        Color.clear.frame(width: 16, height: 1)
      }.micro().foregroundStyle(steel).padding(.horizontal, 20).frame(height: 31).background(
        ice.opacity(0.044))
      if jobs.isEmpty {
        VStack(spacing: 9) {
          if model.loading && model.refreshed == nil {
            ProgressView().controlSize(.small)
            Text("Reading schedules…")
          } else if model.page == .pinned && model.pins.isEmpty {
            Text("Pin a job from its details for quick access.")
          } else if model.filter != nil || !model.query.isEmpty {
            Text("No jobs match your filters.")
            Button("Clear filters") { model.navigate(model.page) }
          } else {
            Text("No jobs here yet.")
          }
        }.foregroundStyle(steel).frame(maxWidth: .infinity, maxHeight: .infinity)
      } else {
        ScrollView {
          LazyVStack(spacing: 0) {
            ForEach(jobs) { job in JobRow(model: model, job: job) }
          }
        }.id(model.page.rawValue + (model.filter?.rawValue ?? "") + model.query)
      }
      Divider()
      HStack {
        Image(systemName: "lock").font(.caption)
        Text("Shared and system jobs are read-only")
        Spacer()
        if let time = model.refreshed {
          Text("Updated " + clockTime(time, seconds: true)).monospacedDigit()
        }
      }.font(.system(size: 11)).foregroundStyle(steel).padding(.horizontal, 20).frame(height: 32)
    }.panel()
  }
}

struct PhaseBadge: View {
  let phase: Phase
  var body: some View {
    HStack(spacing: 6) {
      Image(systemName: phase.symbol).font(.system(size: 10, weight: .semibold))
      Text(phase.rawValue).font(.system(size: 12, weight: .medium))
    }.padding(.horizontal, 9).frame(height: 23).foregroundStyle(phase.color)
      .background(phase.color.opacity(0.095), in: Capsule())
      .overlay(Capsule().stroke(phase.color.opacity(0.20)))
  }
}

struct JobRow: View {
  @ObservedObject var model: Dashboard
  let job: Job
  @State private var hover = false
  var body: some View {
    let color = job.managed ? ice : job.controllable ? lilac : steel
    Button {
      model.selection = job.id
    } label: {
      HStack(spacing: 12) {
        HStack(spacing: 12) {
          Image(systemName: job.symbol).font(.system(size: 16)).foregroundStyle(color)
            .frame(width: 33, height: 33).background(
              color.opacity(0.1), in: RoundedRectangle(cornerRadius: 9))
          VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 5) {
              Text(job.name).font(.system(size: 13.5, weight: .medium)).lineLimit(1).truncationMode(
                .middle)
              if model.pins.contains(job.id) {
                Image(systemName: "pin.fill").font(.caption).foregroundStyle(ice)
              }
              if job.issue {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(gold).help(
                  "Last exit \(job.lastExit ?? "")")
              }
            }
            Text(job.source).font(.system(size: 11.5)).foregroundStyle(steel)
          }
        }.frame(maxWidth: .infinity, alignment: .leading)
        Text(job.timing).lineLimit(1).foregroundStyle(.white.opacity(0.78)).frame(
          width: 157, alignment: .leading)
        PhaseBadge(phase: job.phase).frame(width: 110, alignment: .leading)
        Text(job.pid.map(String.init) ?? "—").font(.system(size: 12, design: .monospaced))
          .foregroundStyle(steel).frame(width: 52, alignment: .trailing)
        Image(systemName: "chevron.right").font(.caption).foregroundStyle(hover ? ice : steel)
          .frame(width: 16)
      }.padding(.horizontal, 20).frame(height: 58).background(ice.opacity(hover ? 0.075 : 0))
        .overlay(alignment: .bottom) { Rectangle().fill(stroke).frame(height: 0.5) }.contentShape(
          Rectangle())
    }.buttonStyle(.plain).onHover { hover = $0 }.help(job.name + " • " + job.timing)
      .contextMenu {
        Button("View details") { model.selection = job.id }
        Button(model.pins.contains(job.id) ? "Unpin" : "Pin job") { model.pin(job.id) }.disabled(
          job.archived)
        if job.managed { Button("Duplicate…") { model.editor = Editor(job: job, duplicate: true) } }
      }
  }
}
