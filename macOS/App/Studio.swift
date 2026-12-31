import SwiftUI

@MainActor final class DisplayDesk: ObservableObject {
  enum Assignment: String, CaseIterable {
    case off = "Off"
    case household = "Household wall"
    case signals = "Agent signals"
    case automatic = "Adaptive"
    case travel = "Travel and network"
    case system = "System health"
    case day = "Daily intelligence"
    case security = "Security"
    var mode: SceneMode {
      self == .travel
        ? .travel : self == .day ? .morning : self == .security ? .security : .developer
    }
  }
  private(set) var island: NSPanel?
  private(set) var boards = [CGDirectDisplayID: NSWindow]()
  @Published var screens = [NSScreen]()
  @Published var assignments = [CGDirectDisplayID: Assignment]()
  @Published var expanded = false
  @Published var hud = false
  func toggleHUD(_ value: Bool) {
    hud = value
    let original = UserDefaults.standard.bool(forKey: "studio.island")
    showIsland(value || original, remember: false)
    resize()
  }
  var present: (() -> Void)?
  private weak var model: Dashboard?
  static func key(_ screen: NSScreen) -> CGDirectDisplayID {
    (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
      ?? 0
  }
  func setup(_ dashboard: Dashboard, show: @escaping () -> Void) {
    model = dashboard
    present = show
    if UserDefaults.standard.string(forKey: "studio.homeZone") == nil {
      UserDefaults.standard.set(TimeZone.current.identifier, forKey: "studio.homeZone")
    }
    layout()
    if UserDefaults.standard.bool(forKey: "studio.island") { showIsland(true) }
  }
  func layout() {
    screens = NSScreen.screens
    for id in Array(boards.keys) {
      if let screen = screens.first(where: { Self.key($0) == id }) {
        boards[id]?.setFrame(screen.visibleFrame, display: true)
      } else {
        remove(id)
      }
    }
    resize()
  }
  func remove(_ id: CGDirectDisplayID) {
    boards.removeValue(forKey: id)?.close()
    assignments[id] = nil
  }
  func assign(_ screen: NSScreen, _ type: Assignment) {
    let id = Self.key(screen)
    remove(id)
    guard type != .off, let model else { return }
    let w = NSWindow(
      contentRect: screen.visibleFrame, styleMask: [.borderless], backing: .buffered, defer: false)
    w.isReleasedWhenClosed = false
    if type == .household || type == .signals {
      w.contentView = NSHostingView(rootView: FlightBoard(model:model,care:model.care,household:type == .household){[weak self] in self?.remove(id)})
    } else {
    w.contentView = NSHostingView(
      rootView: Board(
        model: model, pulse: model.pulse, day: model.day, monitor: model.sentinel, type: type
      ) { [weak self] in self?.remove(id) }.modifier(PrivacyCover(care: model.care)))
    }
    w.setFrame(screen.visibleFrame, display: true)
    boards[id] = w
    assignments[id] = type
    w.orderFront(nil)
  }
  func resize() {
    guard let panel = island, let screen = screens.first else { return }
    let f = screen.visibleFrame
    let width = expanded || hud ? 418.0 : 302.0
    let height = expanded ? 160.0 : hud ? 106.0 : 38.0
    panel.setFrame(
      CGRect(
        x: hud ? f.maxX - width - 14 : f.midX - width / 2, y: f.maxY - height - (hud ? 14 : 5),
        width: width, height: height),
      display: true)
  }
  func showIsland(_ show: Bool, remember: Bool = true) {
    if remember { UserDefaults.standard.set(show, forKey: "studio.island") }
    island?.close()
    if !show { hud = false }
    island = nil
    expanded = false
    guard show, let model else { return }
    let w = NSPanel(
      contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered,
      defer: false)
    w.isReleasedWhenClosed = false
    w.level = .floating
    w.isOpaque = false
    w.backgroundColor = .clear
    w.hidesOnDeactivate = false
    w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
    w.contentView = NSHostingView(
      rootView: Island(
        model: model, desk: self, pulse: model.pulse, day: model.day, monitor: model.sentinel
      ).modifier(PrivacyCover(care: model.care)))
    island = w
    resize()
    w.orderFrontRegardless()
  }
}

private struct Island: View {
  @ObservedObject var model: Dashboard
  @ObservedObject var desk: DisplayDesk
  @ObservedObject var pulse: Pulse
  @ObservedObject var day: DayCenter
  @ObservedObject var monitor: SentinelMonitor
  @AppStorage("studio.mode") var selection = SceneMode.auto
  @AppStorage("studio.theme") var theme = OrbitTheme.orbital
  var body: some View {
    let mode = model.sceneMode(selection)
    VStack(spacing: 6) {
      Button {
        desk.expanded.toggle()
        desk.resize()
      } label: {
        HStack {
          Circle().fill(pulse.reading.pressure || monitor.priorities > 0 ? gold : theme.tint).frame(
            width: 7, height: 7)
          Text(mode.rawValue.uppercased()).micro(10)
          Spacer()
          Text("CPU " + pct(pulse.reading.cpu) + "   RAM " + pct(pulse.reading.memory)).font(
            .caption.monospacedDigit())
          Image(systemName: desk.expanded ? "chevron.up" : "chevron.down")
        }.padding(.horizontal, 14).frame(height: 36).contentShape(Rectangle())
      }.buttonStyle(.plain)
      if desk.hud && !desk.expanded {
        HStack {
          Text("FREE  " + (pulse.reading.free.map(capacity) ?? "—"))
          Spacer()
          Text("↓ " + rate(pulse.reading.down))
          Text("↑ " + rate(pulse.reading.up))
        }.font(.caption.monospacedDigit()).padding(.horizontal, 14)
        Text(
          monitor.priorities > 0
            ? "\(monitor.priorities) Sentinel priorities"
            : pulse.reading.pressure
              ? "Review resource pressure"
              : day.plan?.nextLabel(.now) ?? pulse.reading.temperatureText
        ).foregroundStyle(theme.tint)
        Spacer()
      }
      if desk.expanded {
        ForEach(Array(model.metrics(mode).prefix(2).indices), id: \.self) { i in
          let row = model.metrics(mode)[i]
          HStack {
            Text(row.0).foregroundStyle(steel)
            Spacer()
            Text(row.1)
          }.padding(.horizontal, 16)
        }
        HStack {
          ForEach([NexusPage.brief, .health, .security, .studio], id: \.self) { page in
            Button(page.rawValue) {
              desk.present?()
              if model.editor == nil && model.selection == nil { model.open(page) }
              desk.expanded = false
              desk.resize()
            }
          }
          Button {
            desk.showIsland(false)
          } label: {
            Image(systemName: "xmark")
          }.help("Hide island")
        }.controlSize(.small).padding(.top, 6)
        Spacer()
      }
    }.foregroundStyle(Color.white).background(
      space.opacity(desk.hud ? 0.72 : 1), in: RoundedRectangle(cornerRadius: 19)
    )
    .overlay(RoundedRectangle(cornerRadius: 19).strokeBorder(theme.tint.opacity(0.52)))
    .preferredColorScheme(.dark)
  }
}

private struct Board: View {
  @ObservedObject var model: Dashboard
  @ObservedObject var pulse: Pulse
  @ObservedObject var day: DayCenter
  @ObservedObject var monitor: SentinelMonitor
  let type: DisplayDesk.Assignment
  let close: () -> Void
  @AppStorage("studio.theme") var theme = OrbitTheme.orbital
  var body: some View {
    ZStack {
      space
      Lattice()
      VStack(spacing: 22) {
        HStack {
          Text("J O B D E C K   /   " + type.rawValue.uppercased()).micro(14)
          Spacer()
          Button("Close display", action: close)
        }
        Text(Date(), style: .time).font(.system(size: 54, weight: .thin, design: .rounded))
        EnergyCore(
          voice: pulse.voice, reply: model.reply, agent: model.learner,
          warning: pulse.reading.pressure || monitor.priorities > 0, load: pulse.reading.cpu ?? 0
        ).frame(maxHeight: 320)
        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())]) {
          ForEach(
            Array(
              model.metrics(type == .automatic ? model.sceneMode(.auto) : type.mode).enumerated()),
            id: \.offset
          ) { _, row in
            VStack(spacing: 10) {
              Text(row.0.uppercased()).micro(14).foregroundStyle(theme.tint)
              Text(row.1).font(.system(size: 44, weight: .light, design: .rounded)).lineLimit(1)
                .minimumScaleFactor(0.45)
            }.padding().frame(maxWidth: .infinity).panel()
          }
        }
      }.padding(38)
    }.preferredColorScheme(.dark).foregroundStyle(.white)
  }
}

struct Studio: View {
  @ObservedObject var model: Dashboard
  @ObservedObject var desk: DisplayDesk
  @AppStorage("studio.island") var island = false
  @AppStorage("studio.theme") var theme = OrbitTheme.orbital
  @AppStorage("studio.adaptive") var adaptive = true
  @AppStorage(CalendarAudio.key) var calendarAudio = CalendarAudio.quiet
  @AppStorage(LaunchCue.key) var launchSound = true
  @AppStorage(LaunchCue.result) var launchStatus = ""
  @AppStorage("studio.greet") var greeting = false
  @AppStorage("studio.boot") var boot = true
  @AppStorage(LaunchVoice.key) var launchVoice = LaunchVoice.visual
  @AppStorage("studio.homeZone") var zone = ""
  @AppStorage("studio.personality") var personality = Personality.professional
  @AppStorage("studio.phrase") var phrase = "Hello Orbit"
  var body: some View {
    CommandStrip(model: model, day: model.day, pulse: model.pulse, monitor: model.sentinel)
    Panel("Appearance  /  Ambient") {
      Picker("Theme", selection: $theme) {
        ForEach(OrbitTheme.allCases, id: \.self) { Text($0.rawValue).tag($0) }
      }.pickerStyle(.segmented)
      Toggle("Adapt Ambient to the current context", isOn: $adaptive)
      Toggle(
        "Show the floating command island on the main display",
        isOn: Binding(get: { island }, set: { desk.showIsland($0) }))
      Toggle(
        "Transparent desktop HUD · upper right for this session",
        isOn: Binding(get: { desk.hud }, set: { desk.toggleHUD($0) }))
      Text(
        "Automatic follows Sentinel priorities, current or imminent meetings, travel across time zones, visible developer apps, then time of day. Choose a mode above to override."
      ).foregroundStyle(steel)
      HStack {
        Text("Home time zone · " + zone)
        Button("Use current zone") { zone = TimeZone.current.identifier }
      }
    }
    Panel("Startup  /  Next launch") {
      Toggle("Show the calibration sequence", isOn: $boot)
      Picker("Narration", selection: $launchVoice) {
        ForEach(LaunchVoice.allCases, id: \.self) { Text($0.rawValue).tag($0) }
      }.pickerStyle(.segmented).disabled(!boot)
      Picker("If Calendar is unavailable", selection: $calendarAudio) {
        ForEach(CalendarAudio.allCases, id: \.self) { Text($0.rawValue).tag($0) }
      }.disabled(!boot || launchVoice == .visual)
      Text("If meeting status is unknown, people nearby may hear the briefing. Detected meetings still follow Whisper mode. Reconnect Calendar from Briefing.").font(.caption).foregroundStyle(steel)
      Toggle("Include a greeting", isOn: $greeting)
      Toggle("Play startup and completion sounds", isOn: $launchSound)
        .disabled(!boot || launchVoice == .visual)
      HStack {
        Button("Replay current briefing") {
          let report = LaunchReport.current(model, since: .distantPast)
          model.reply.say(report.summary(now: .now))
        }.disabled(model.reply.discreet || model.care.covered || model.pulse.voice.active)
        Button("Stop audio") { model.reply.stop() }
        Text(launchStatus).font(.caption).foregroundStyle(steel)
      }
      Text("Uses your assistant voice. Spoken checks include counts and device status. Names, titles and message text stay private. Mute and Skip apply to one launch.").foregroundStyle(steel)
    }
    Panel("Assistant  /  On device") {
      Picker("Personality", selection: $personality) {
        ForEach(Personality.allCases, id: \.self) { Text($0.rawValue).tag($0) }
      }.pickerStyle(.segmented)
      DialogueSettings()
      TextField("Wake phrase", text: $phrase)
      Text(
        "Choose 2–5 words. Turn on Hands-free in Briefing for each session. Recognition ends when you leave Briefing or Jobdeck loses focus."
      ).foregroundStyle(steel)
      Button("Open Briefing") { model.open(.brief) }
    }
    Panel("Dedicated displays  /  This session") {
      ForEach(Array(desk.screens.enumerated()), id: \.offset) { n, screen in
        Picker(
          "Display \(n+1) · \(screen.localizedName)",
          selection: Binding(
            get: { desk.assignments[DisplayDesk.key(screen)] ?? .off },
            set: { desk.assign(screen, $0) })
        ) {
          ForEach(DisplayDesk.Assignment.allCases, id: \.self) { Text($0.rawValue).tag($0) }
        }
      }
      Text(
        "Boards use aggregate counts only. Close a board on its display to return to the desktop."
      ).foregroundStyle(steel)
    }
  }
}
