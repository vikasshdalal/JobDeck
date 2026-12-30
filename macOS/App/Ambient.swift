import Combine
import SwiftUI

// Follow the window that actually owns the instrument, including after closing
// and reopening the scene. A dashboard or a menu popover can be key instead.
@MainActor final class OrbitWindow: ObservableObject {
  private weak var window: NSWindow?
  private var notifications = Set<AnyCancellable>()
  @Published private(set) var fullScreen = false
  @Published private(set) var transitioning = false
  private var timeout: Task<Void, Never>?

  func attach(_ host: NSWindow?) {
    guard host !== window else { return }
    notifications.removeAll()
    window = host
    sync()
    guard let host else { return }
    configure(host)
    for name in [
      NSWindow.willEnterFullScreenNotification, NSWindow.willExitFullScreenNotification,
      NSWindow.didEnterFullScreenNotification, NSWindow.didExitFullScreenNotification,
    ] {
      NotificationCenter.default.publisher(for: name, object: host)
        .sink { [weak self] note in
          if note.name == NSWindow.willEnterFullScreenNotification
            || note.name == NSWindow.willExitFullScreenNotification
          {
            self?.begin()
          } else {
            self?.sync()
          }
        }.store(in: &notifications)
    }
  }

  private func configure(_ host: NSWindow) {
    if !host.styleMask.contains(.resizable) { host.styleMask.insert(.resizable) }
    var behavior = host.collectionBehavior
    behavior.subtract([.fullScreenNone, .fullScreenAuxiliary])
    behavior.insert(.fullScreenPrimary)
    if behavior != host.collectionBehavior { host.collectionBehavior = behavior }
  }

  private func sync() {
    timeout?.cancel()
    timeout = nil
    transitioning = false
    fullScreen = window?.styleMask.contains(.fullScreen) == true
  }

  private func begin() {
    guard !transitioning else { return }
    transitioning = true
    // AppKit may refuse a request during another Space transition.
    timeout = Task { [weak self] in
      do { try await Task.sleep(for: .seconds(3)) } catch { return }
      self?.sync()
    }
  }

  func toggle() {
    guard let window, !transitioning else { return }
    configure(window)
    window.makeKeyAndOrderFront(nil)
    begin()
    window.toggleFullScreen(nil)
  }
}

private final class InstrumentView: NSView {
  override var isFlipped: Bool { true }
  weak var orbitWindow: OrbitWindow?
  var data = OrbitData()
  var motion = true { didSet { if oldValue != motion { schedule() } } }
  private var timer: Timer?
  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    schedule()
    DispatchQueue.main.async { [weak self] in
      guard let self, let host = self.window else { return }
      self.orbitWindow?.attach(host)
    }
  }
  private func schedule() {
    timer?.invalidate()
    timer = nil
    guard window != nil else { return }
    let interval: TimeInterval =
      motion ? (ProcessInfo.processInfo.isLowPowerModeEnabled ? 0.25 : 0.125) : 1
    let tick = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) {
      [weak self] timer in
      MainActor.assumeIsolated {
        guard let self, let window = self.window else {
          timer.invalidate()
          return
        }
        if window.occlusionState.contains(.visible) { self.needsDisplay = true }
      }
    }
    tick.tolerance = interval * 0.1
    timer = tick
  }
  override func draw(_ rect: NSRect) {
    OrbitDrawing.render(bounds, data: data, date: Date(), motion: motion, drift: false)
  }
}

private struct InstrumentFace: NSViewRepresentable {
  let data: OrbitData
  let motion: Bool
  let orbitWindow: OrbitWindow
  func makeNSView(context: Context) -> InstrumentView {
    let view = InstrumentView()
    view.orbitWindow = orbitWindow
    return view
  }
  func updateNSView(_ view: InstrumentView, context: Context) {
    view.data = data
    view.motion = motion
    view.needsDisplay = true
  }
}

struct Ambient: View {
  @ObservedObject var model: Dashboard
  @ObservedObject var pulse: Pulse
  @ObservedObject var monitor: SentinelMonitor
  @ObservedObject var hub: Communications
  @ObservedObject var agent: LocalAgent
  @ObservedObject var day: DayCenter
  @AppStorage("flight.dynamic") var dynamicColors=false
  @AppStorage("studio.theme") var theme = OrbitTheme.orbital
  @AppStorage("studio.mode") var mode = SceneMode.auto
  @AppStorage("studio.adaptive") var adaptive = true
  @AppStorage("orbit.day") var showDay = false
  @Environment(\.accessibilityReduceMotion) private var reduced
  @AppStorage("orbit.private") var privateMode = false
  @AppStorage("orbit.still") var still = false
  @State private var timeReview = false
  @State private var homeReview = false
  @State var settings = false
  @StateObject private var hands = OrbitGestures()
  @State private var priority: String?
  @AppStorage("orbit.alerts") private var alerts = true
  @StateObject var orbitWindow = OrbitWindow()
  @State private var controlsVisible = true
  @State private var hideControls: Task<Void, Never>?
  @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
  private func revealControls() {
    hideControls?.cancel()
    controlsVisible = true
    guard orbitWindow.fullScreen, !settings, !voiceOver else { return }
    hideControls = Task { @MainActor in
      do { try await Task.sleep(for: .seconds(3)) } catch { return }
      controlsVisible = false
    }
  }
  @Environment(\.openWindow) private var openWindow
  @State private var selection: String?
  @State private var held = false
  @State private var changed = Date()
  private var snapshot: OrbitData {
    let scene = privateMode || !adaptive ? SceneMode.auto : model.sceneMode(mode)
    let useDay = adaptive ? [.morning, .meeting, .evening].contains(scene) : showDay
    var data = model.orbitSnapshot(privateMode: privateMode, today: useDay)
    data.theme = dynamicColors && !privateMode ? model.flightTheme : theme
    data.adaptive = adaptive
    if adaptive && !privateMode {
      data.scene = scene.rawValue.uppercased()
      data.summary = model.metrics(scene).map { ($0.0.uppercased(), $0.1) }
    }
    data.index = data.signals.firstIndex(where: { $0.id == selection }) ?? 0
    return data
  }
  private func advance(_ data: OrbitData, by direction: Int) {
    guard !data.signals.isEmpty else { return }
    let next = (data.index + direction + data.signals.count) % data.signals.count
    selection = data.signals[next].id
    changed = Date()
  }
  private func reset() {
    selection = nil
    held = false
    changed = Date()
  }
  private func open(_ target: OrbitSignal.Target) {
    guard !privateMode, model.editor == nil, model.selection == nil else { return }
    switch target {
    case .security: model.area = .security
    case .brief: model.open(.brief)
    case .timeline: model.open(.timeline)
    case .wa: model.open(.wa)
    case .learning: model.open(.learning)
    case .network: model.open(.network)
    case .health: model.open(.health)
    case .storage: model.open(.storage)
    }
    openWindow(id: "dashboard")
  }
  var body: some View {
    let data = snapshot
    let motion = !still && !reduced
    let alertIDs = data.signals.filter { $0.level == .urgent }.map(\.id)
    let full = orbitWindow.fullScreen
    let title = full ? "Exit full screen" : "Full screen"
    let icon = full ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right"
    ZStack(alignment: .bottom) {
      InstrumentFace(data: data, motion: motion, orbitWindow: orbitWindow)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.bottom, full ? 0 : 44)
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { orbitWindow.toggle() }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
          "Jobdeck Orbit. \(data.scene). CPU \(pct(data.reading.cpu)), memory \(pct(data.reading.memory)), \(data.reading.temperatureText). "
            + (data.summary.isEmpty
              ? "" : data.summary.map { $0.0 + " " + $0.1 }.joined(separator: ", ") + ". ")
            + (data.selected?.headline ?? "") + ". " + (data.selected?.detail ?? "")
        )
        .onAppear { reset() }
        .onChange(of: privateMode) { reset() }
        .onChange(of: showDay) { reset() }
        .onChange(of: alertIDs) { if !alertIDs.isEmpty { reset() } }
        .onReceive(Timer.publish(every: 1, on: .main, in: .common).autoconnect()) { now in
          guard motion, !held, now.timeIntervalSince(changed) >= 14 else { return }
          if !alertIDs.isEmpty {
            let i = alertIDs.firstIndex(of: data.selected?.id ?? "") ?? -1
            selection = alertIDs[(i + 1) % alertIDs.count]
            changed = now
          } else {
            advance(data, by: 1)
          }
        }
      if !privateMode && !model.care.covered && !settings && priority == nil {
        let alerts = data.alertCount
        Button { timeReview = true } label: {
          ZStack {
            Circle().stroke(ice.opacity(0.18),lineWidth:3)
            Circle().trim(from:0,to:min(1,Double(alerts)/8)).stroke(alerts > 0 ? gold : ice,lineWidth:3).rotationEffect(.degrees(-90))
            Text(String(alerts)).font(.system(size:15,weight:.medium,design:.monospaced))
          }.frame(width:44,height:44).background(deck.opacity(0.84),in:Circle())
        }.buttonStyle(.plain).help("Review signals · Open Orbit preview and replay")
          .accessibilityLabel("\(alerts) signals to review. Open time preview and replay.")
          .padding(22).frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topTrailing)
      }
      if let signal = data.selected, signal.id == priority, alerts, signal.level == .urgent {
        VStack(spacing: 14) {
          Label("PRIORITY   /   " + signal.label, systemImage: "exclamationmark.triangle").micro(15)
            .foregroundStyle(gold)
          Text(signal.headline).font(.title.bold())
          Text(signal.detail).foregroundStyle(steel)
          HStack {
            Button("Dismiss") { priority = nil }
            if !privateMode {
              Button("Inspect") {
                priority = nil
                open(signal.target)
              }
            }
          }.buttonStyle(ControlStyle(tint: gold))
        }.padding(30).frame(maxWidth: 530).background(deck, in: RoundedRectangle(cornerRadius: 22))
          .overlay(RoundedRectangle(cornerRadius: 22).stroke(gold.opacity(0.75)))
          .shadow(color: gold.opacity(0.28), radius: 38).frame(
            maxWidth: .infinity, maxHeight: .infinity
          )
          .background(.black.opacity(0.5)).transition(
            motion ? .scale(scale: 0.94).combined(with: .opacity) : .identity)
      }
      if hands.active || !hands.problem.isEmpty {
        Button(hands.active ? "Camera on · swipe to browse · Stop" : hands.problem + "  ×") {
          hands.stop()
          hands.problem = ""
        }
        .buttonStyle(ControlStyle(tint: gold)).padding(.top, 10).frame(
          maxHeight: .infinity, alignment: .top)
      }
      GeometryReader { geometry in
        let compact = geometry.size.width < 860
        HStack(spacing: compact ? 8 : 14) {
          if !privateMode && !CareMonitor.isHidden {
            Button {homeReview = true} label:{ Image(systemName:"house.lodge.fill").accessibilityLabel("Home overview") }
              .help("Orbit Home").sheet(isPresented:$homeReview) {
                OrbitHome(station:model.dwelling, care:model.care, controls:model.controls)
              }
            Button { timeReview = true } label: { Image(systemName:"clock.arrow.2.circlepath").accessibilityLabel("Time preview and incident replay") }
              .help("Time preview and incident replay")
              .sheet(isPresented:$timeReview) { OrbitReview(model:model,day:day,controls:model.controls,pulse:pulse,care:model.care) }
          }
          Toggle("Private", isOn: $privateMode).help("Show only local device readings and insights")
          Menu {
            Picker("Theme", selection: $theme) {
              ForEach(OrbitTheme.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            Toggle("Adaptive", isOn: $adaptive)
            Toggle("Daylight, activity and weather colors",isOn:$dynamicColors)
            Toggle("Priority spotlight", isOn: $alerts)
            Button(hands.active ? "Stop camera" : "Start camera · swipe insights locally") {
              if hands.active { hands.stop() } else { hands.start() }
            }
            Toggle("Today", isOn: $showDay).disabled(privateMode || adaptive)
          } label: {
            Image(systemName: "slider.horizontal.3")
          }.fixedSize().help("Theme and layout")
          Toggle("Motion", isOn: Binding(get: { motion }, set: { still = !$0 })).disabled(reduced)
          Spacer(minLength: 2)
          HStack(spacing: 10) {
            Button {
              advance(data, by: -1)
            } label: {
              Image(systemName: "chevron.left").frame(width: 18, height: 22)
            }
            .accessibilityLabel("Previous insight").help("Previous insight")
            Button {
              held.toggle()
              changed = Date()
            } label: {
              Image(systemName: held || !motion ? "play.fill" : "pause.fill").frame(
                width: 18, height: 22)
            }
            .disabled(!motion).accessibilityLabel(held ? "Resume insights" : "Hold insight")
            .help(
              motion
                ? (held ? "Resume insight rotation" : "Hold this insight")
                : "Turn on Motion for automatic rotation")
            Button {
              advance(data, by: 1)
            } label: {
              Image(systemName: "chevron.right").frame(width: 18, height: 22)
            }
            .accessibilityLabel("Next insight").help("Next insight")
            if !privateMode, let signal = data.selected {
              Button {
                open(signal.target)
              } label: {
                Label("Inspect", systemImage: "arrow.up.right.square").fixedSize()
              }
              .disabled(model.editor != nil || model.selection != nil).help(
                "Open the relevant dashboard panel")
            }
          }.fixedSize().padding(.horizontal, 10).padding(.vertical, 2).background(
            ice.opacity(0.08), in: Capsule())
          Spacer(minLength: 2)
          Button {
            settings = true
          } label: {
            if compact {
              Image(systemName: "display").accessibilityLabel("Screen saver")
            } else {
              Label("Screen saver", systemImage: "display").fixedSize()
            }
          }
          .popover(isPresented: $settings) { SaverSetup() }
          Button {
            orbitWindow.toggle()
          } label: {
            if compact {
              Image(systemName: icon).accessibilityLabel(title)
            } else {
              Label(title, systemImage: icon).fixedSize()
            }
          }.disabled(orbitWindow.transitioning)
            .help(title + " · ⌃⌘F or double-click the display")
        }.toggleStyle(.switch).controlSize(.small).foregroundStyle(ice)
          .buttonStyle(.plain).padding(.horizontal, 16).padding(.vertical, 9).frame(
            width: geometry.size.width, height: 44)
      }.frame(height: 44)
        .background(Color(red: 0.009, green: 0.024, blue: 0.059).opacity(0.96))
        .opacity(!full || controlsVisible ? 1 : 0)
        .allowsHitTesting(!full || controlsVisible)
        .animation(reduced ? nil : .easeOut(duration: 0.18), value: controlsVisible)
    }
    .onContinuousHover { phase in
      if full, case .active = phase { revealControls() }
    }
    .onChange(of: full) { revealControls() }
    .onChange(of: settings) { revealControls() }
    .onChange(of: voiceOver) { revealControls() }
    .task(id: alertIDs) {
      guard alerts, let first = alertIDs.first else {
        priority = nil
        return
      }
      withAnimation(motion ? .easeOut(duration: 0.28) : nil) { priority = first }
      do { try await Task.sleep(for: .seconds(8)) } catch { return }
      withAnimation(motion ? .easeOut(duration: 0.35) : nil) { priority = nil }
    }
    .onChange(of: hands.movement) { old, new in
      if hands.active {
        advance(data, by: new > old ? 1 : -1)
        revealControls()
      }
    }
    .onReceive(model.care.$covered) { if $0 { hands.stop() } }
    .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification))
    { _ in hands.stop() }
    .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { _ in
      if hands.active { hands.stop() }
    }
    .onDisappear {
      hideControls?.cancel()
      hands.stop()
    }
    .background(Color(red: 0.009, green: 0.024, blue: 0.059)).preferredColorScheme(.dark)
  }
}

struct SaverSetup: View {
  @State private var message = ""
  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      Label("Jobdeck Orbit", systemImage: "moon.stars").font(.title2.bold()).foregroundStyle(ice)
      Text(
        "The screen saver shows the clock and system resources. It has no connection to your messages, jobs or learned data."
      )
      Text(
        "Select Jobdeck Orbit in System Settings → Wallpaper → Screen Saver. Your current lock timing stays under macOS control."
      ).foregroundStyle(steel)
      HStack {
        Button("Install screen saver…") {
          if let file = Bundle.main.url(forResource: "Jobdeck Orbit", withExtension: "saver") {
            if !NSWorkspace.shared.open(file) {
              message = "Open the installer from the disk image."
            }
          } else {
            message = "Use the screen saver from the disk image."
          }
        }
        Button("Open settings") {
          if !NSWorkspace.shared.open(
            URL(string: "x-apple.systempreferences:com.apple.Wallpaper-Settings.extension")!)
          {
            NSWorkspace.shared.open(
              URL(fileURLWithPath: "/System/Applications/System Settings.app"))
          }
        }
      }
      if !message.isEmpty { Text(message).foregroundStyle(gold) }
    }.padding(20).frame(width: 410)
  }
}
