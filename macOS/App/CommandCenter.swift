import SwiftUI

enum SceneMode: String, CaseIterable {
  case auto = "Automatic"
  case morning = "Morning"
  case work = "Work"
  case developer = "Developer"
  case meeting = "Meeting"
  case travel = "Travel"
  case evening = "Evening"
  case security = "Security"
  case night = "Night"

  static func choose(hour: Int, alert: Bool, meeting: Bool, travel: Bool, developing: Bool) -> Self
  {
    if alert { return .security }
    if meeting { return .meeting }
    if travel { return .travel }
    if developing { return .developer }
    switch hour {
    case 5..<9: return .morning
    case 9..<17: return .work
    case 17..<22: return .evening
    default: return .night
    }
  }
  var page: NexusPage {
    switch self {
    case .morning, .meeting: return .brief
    case .work, .evening: return .timeline
    case .developer, .night: return .health
    case .travel: return .network
    case .security: return .security
    case .auto: return .studio
    }
  }
}

@MainActor extension Dashboard {
  func sceneMode(_ selection: SceneMode, now: Date = .now) -> SceneMode {
    guard selection == .auto else { return selection }
    #if JOBDECK_SCREENSHOTS
      return .morning
    #else
      let next = day.plan?.next(now)?.timeIntervalSince(now) ?? .infinity
      let away =
        TimeZone.current.identifier != UserDefaults.standard.string(forKey: "studio.homeZone")
        && UserDefaults.standard.string(forKey: "studio.homeZone") != nil
      let ids = [
        "com.apple.dt.Xcode", "com.microsoft.VSCode", "com.apple.Terminal", "com.googlecode.iterm2",
      ]
      let dev = NSWorkspace.shared.runningApplications.contains {
        ids.contains($0.bundleIdentifier ?? "") && !$0.isHidden
      }
      return .choose(
        hour: Calendar.current.component(.hour, from: now),
        alert: !sentinel.stale && !sentinel.state.paused && sentinel.priorities > 0,
        meeting: (day.plan?.ongoing(now) ?? 0) > 0 || next <= 600,
        travel: away, developing: dev)
    #endif
  }
  func metrics(_ mode: SceneMode, at now: Date = .now) -> [(String, String)] {
    #if JOBDECK_SCREENSHOTS
      let now = day.now
    #endif
    let r = pulse.reading
    let cpu = ("CPU", pct(r.cpu))
    let ram = ("Memory", pct(r.memory))
    let disk = ("Disk free", r.free.map(capacity) ?? "—")
    let jobs = ("Running", refreshed == nil ? "—" : String(active.filter(\.running).count))
    let issues = ("Job issues", refreshed == nil ? "—" : String(active.filter(\.issue).count))
    let next = (
      "Next start",
      day.plan.map {
        $0.next(now)?.formatted(date: .omitted, time: .shortened) ?? "None left"
      } ?? "—"
    )
    let due = ("Due", day.due.map(String.init) ?? "—")
    let mail = ("Unread", day.unread.map(String.init) ?? "—")
    let left = ("Starts left", day.plan.map { String($0.pending(now)) } ?? "—")
    let heat = ("Thermal", r.temperatureText)
    let net = ("Download", rate(r.down))
    switch mode {
    case .meeting:
      return [("In progress", day.plan.map { String($0.ongoing(now)) } ?? "—"), next, left, net]
    case .morning: return [next, left, due, mail]
    case .evening: return [due, mail, issues, disk]
    case .night: return [heat, disk, jobs, issues]
    case .travel:
      return [("Power", String(r.battery.prefix(18))), net, ("Upload", rate(r.up)), next]
    case .security:
      let ready = !sentinel.stale && !sentinel.state.paused
      return [
        ("Priorities", ready ? String(sentinel.priorities) : "—"),
        ("Reviews", String(sentinel.pendingReviews)),
        ("Sentinel", sentinel.state.paused ? "Paused" : ready ? "Current" : "Stale"), issues,
      ]
    case .developer: return [cpu, ram, heat, disk]
    default: return [next, jobs, issues, due]
    }
  }
}

extension OrbitTheme {
  var tint: Color {
    switch self {
    case .orbital: return ice
    case .cyberpunk: return Color(red: 1, green: 0.38, blue: 0.83)
    case .deep: return lilac
    case .minimal: return .white
    case .tactical: return mintLight
    }
  }
}

struct GlassPanel: ViewModifier {
  let radius: CGFloat
  @AppStorage("studio.theme") private var theme = OrbitTheme.orbital
  @Environment(\.accessibilityReduceTransparency) var opaque
  @Environment(\.accessibilityReduceMotion) var reduced
  @State private var hover = false
  func body(content: Content) -> some View {
    let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
    let accent = theme.tint
    return content.background {
      if opaque {
        shape.fill(deck)
      } else {
        shape.fill(
          LinearGradient(
            colors: [deck.opacity(0.94), accent.opacity(hover ? 0.10 : 0.045), deck.opacity(0.64)],
            startPoint: .topLeading, endPoint: .bottomTrailing))
      }
    }.clipShape(shape).overlay(
      shape.stroke(
        LinearGradient(
          colors: [accent.opacity(hover ? 0.62 : 0.30), stroke, accent.opacity(0.15)],
          startPoint: .topLeading, endPoint: .bottomTrailing)
      ).allowsHitTesting(false)
    )
    .shadow(color: accent.opacity(hover ? 0.10 : 0), radius: 12, y: 4)
    .offset(y: hover && !reduced ? -1 : 0)
    .animation(reduced ? nil : .easeOut(duration: 0.23), value: hover)
    .onHover { hover = $0 }
  }
}

// Project a rotating, deforming spherical shell. Draw the far layer first.
struct EnergyCore: View {
  @ObservedObject var voice: VoiceInput
  @ObservedObject var reply: VoiceReply
  @ObservedObject var agent: LocalAgent
  var warning: Bool
  var load: Double = 0
  @Environment(\.scenePhase) private var phase
  @AppStorage("studio.theme") var theme = OrbitTheme.orbital
  @Environment(\.accessibilityReduceMotion) var reduced
  var state: String {
    voice.active
      ? "Listening"
      : agent.reasoning ? "Thinking" : reply.talking ? "Speaking" : warning ? "Review" : "Ready"
  }
  var body: some View {
    let hue =
      voice.active
      ? mintLight : reply.talking ? lilac : agent.reasoning ? gold : warning ? danger : theme.tint
    let amplitude = voice.recording ? voice.level : reply.talking ? reply.beat : 0
    let energy=min(1,max(0,load/100))
    let speed = agent.reasoning ? 2.3 : voice.active || reply.talking ? 1.2 : 0.38 + energy*0.62
    let engaged = voice.active || reply.talking || agent.reasoning
    let rate: Double = ProcessInfo.processInfo.isLowPowerModeEnabled ? 5 : (engaged ? 20 : 10)
    TimelineView(.animation(minimumInterval: 1 / rate, paused: reduced || phase != .active)) { tick in
      Canvas { c, s in
        let t = reduced ? 0 : tick.date.timeIntervalSinceReferenceDate * speed
        let r = min(s.width, s.height) * 0.385
        let mid = CGPoint(x: s.width / 2, y: s.height / 2)
        c.fill(
          Path(ellipseIn: CGRect(origin: .zero, size: s)),
          with: .radialGradient(
            Gradient(colors: [hue.opacity(0.65), hue.opacity(0.10), .clear]), center: mid,
            startRadius: 0, endRadius: r * 1.3))
        for rail in 0..<3 {
          let a=Double(rail)*2.094+t*0.15
          let radius=r*(1.02+Double(rail)*0.09)
          var ring=Path()
          ring.addArc(center:mid,radius:radius,startAngle:.radians(a),endAngle:.radians(a+0.25+energy*1.78),clockwise:false)
          c.stroke(ring,with:.color(warning ? danger:hue.opacity(0.8)),lineWidth:rail==0 ? 2.4:1)
        }
        let tilt = 0.6 + 0.45 * sin(t)
        for front in [false, true] {
          for i in 1..<19 {
            let a = Double(i) * Double.pi / 19
            let y = cos(a)
            var path = Path()
            for j in 0...36 {
              let b = Double(j) * Double.pi / 36 + (front ? 0 : Double.pi)
              let z = sin(b) * sin(a)
              let x = cos(b) * sin(a)
              let swell = 0.92 + 0.06 * sin(4 * b + t * 3 + a * 5) + 0.14 * min(1, amplitude)
              let depth = y * sin(tilt) + z * cos(tilt)
              let scale = swell * r / (1 - 0.15 * depth)
              let v = y * cos(tilt) - z * sin(tilt)
              let p = CGPoint(
                x: mid.x + (x * 0.96 - v * 0.28) * scale, y: mid.y + (v * 0.96 + x * 0.28) * scale)
              if j == 0 { path.move(to: p) } else { path.addLine(to: p) }
            }
            c.stroke(
              path, with: .color(hue.opacity(front ? 0.8 : 0.21)), lineWidth: front ? 0.95 : 0.55)
          }
        }
      }
    }.aspectRatio(1, contentMode: .fit).accessibilityLabel("Assistant · " + state)
  }
}

struct CommandStrip: View {
  @ObservedObject var model: Dashboard
  @ObservedObject var day: DayCenter
  @ObservedObject var pulse: Pulse
  @ObservedObject var monitor: SentinelMonitor
  @AppStorage("studio.mode") var selection = SceneMode.auto
  @AppStorage("studio.theme") var theme = OrbitTheme.orbital
  @Environment(\.accessibilityReduceMotion) var reduced
  var body: some View {
    let mode = model.sceneMode(selection)
    HStack(spacing: 16) {
      EnergyCore(
        voice: pulse.voice, reply: model.reply, agent: model.learner,
        warning: pulse.reading.pressure || monitor.priorities > 0, load:pulse.reading.cpu ?? 0
      ).frame(width: 108, height: 108)
      VStack(alignment: .leading, spacing: 10) {
        HStack {
          Text(mode.rawValue.uppercased() + "   /   COMMAND").micro(12).foregroundStyle(theme.tint)
          Picker("Context", selection: $selection) {
            ForEach(SceneMode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
          }.labelsHidden().frame(width: 130)
          Spacer()
          if model.panel != mode.page { Button(mode.page.rawValue) { model.open(mode.page) } }
          if model.panel != .studio { Button("Studio") { model.open(.studio) } }
        }.buttonStyle(ControlStyle(tint: theme.tint))
        Values(items: model.metrics(mode)).id(mode).transition(
          reduced ? .opacity : .move(edge: .bottom).combined(with: .opacity))
      }
    }.padding(14).panel().animation(reduced ? nil : .easeInOut(duration: 0.34), value: mode)
  }
}
