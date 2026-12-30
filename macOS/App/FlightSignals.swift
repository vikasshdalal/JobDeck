import SwiftUI

struct FlightNode: Identifiable {
  let id: String, parent: String?, value: String
  let active: Bool
}
@MainActor extension Dashboard {
  var flightTheme: OrbitTheme {
    if flight.call || personal.focusing { return .minimal }
    if pulse.reading.pressure { return .cyberpunk }
    let condition = personal.currentWeather
    if condition.hasPrefix("Snow") { return .minimal }
    if condition.hasPrefix("Rain") || condition.hasPrefix("Thunder") { return .deep }
    switch Calendar.current.component(.hour, from: Date()) {
    case 6..<9, 17..<20: return .tactical
    case 9..<17: return .orbital
    default: return .deep
    }
  }
  var flightTint: Color {
    let t = personal.currentWeather
    if flight.call || personal.focusing { return lilac }
    if t.hasPrefix("Thunder") || t.hasPrefix("Rain") { return Color.indigo }
    if t.hasPrefix("Snow") { return .white }
    if pulse.reading.pressure { return gold }
    switch Calendar.current.component(.hour, from: Date()) {
    case 6..<9, 17..<20: return gold
    case 9..<17: return mintLight
    default: return ice
    }
  }
  func nodes(activity: Bool, now: Date) -> [FlightNode] {
    var list = [FlightNode]()
    func put(_ id: String, _ value: String, _ active: Bool, _ parent: String = "Mac") {
      list.append(.init(id: id, parent: parent, value: value, active: active))
    }
    if activity {
      let receipts = controls.state.receipts
      let memories = receipts.filter {
        $0.action == "Approved memory lookup" && (0...3600).contains(now.timeIntervalSince($0.date))
      }
      let jobs = active.filter(\.running).count
      put(
        "Memory", "\(memories.count) / hour",
        memories.first.map { now.timeIntervalSince($0.date) < 30 } ?? false)
      put(
        "Inference", learner.reasoning || controls.consultTask != nil ? "Routing" : "Idle",
        learner.reasoning || controls.consultTask != nil)
      put("Predictor", learner.training ? "Processing" : "Idle", learner.training)
      put("Jobs", "\(jobs) running", jobs > 0)
      put("Checks", care.executing ? "Running" : "Idle", care.executing)
      put(
        "Speech", reply.talking ? "Speaking" : pulse.voice.active ? "Listening" : "Idle",
        reply.talking || pulse.voice.active)
      put("Shadow AI", controls.comparing ? "Evaluating" : "Idle", controls.comparing)
    } else {
      let phone = pulse.phone
      let connected =
        phone.enabled && (0...90).contains(now.timeIntervalSince(phone.last ?? .distantPast))
      put("Pocket", connected ? "Recent" : "Unconfirmed", connected)
      put("Path", flight.route, flight.pathOnline == true)
      put("Home hub", dwelling.fresh(now) ? "Current" : "No reading", dwelling.fresh(now))
      put(
        "Devices", dwelling.fresh(now) ? "\(dwelling.points.count) points" : "Unknown",
        dwelling.fresh(now), "Home hub")
      for slot in 1...2 {
        let valid =
          (0...120).contains(now.timeIntervalSince(communications.lastCheck))
          && communications.errors[slot] == nil
        let account = valid ? communications.account[slot] : nil
        put("Bridge \(slot)", account?.stateLabel ?? "Unknown", account?.operational == true)
      }
      if !flight.servers.isEmpty {
        put("Server pins", "\(flight.servers.count) manual", false, "Path")
      }
      if connected && phone.health?.watch == 1 { put("Watch", "Reported", true, "Pocket") }
    }
    return list
  }
}
struct FlightSignals: View {
  let model: Dashboard
  @ObservedObject var flight: FlightCenter
  @ObservedObject var agent: LocalAgent
  @ObservedObject var reply: VoiceReply
  @State private var activity = true
  var body: some View {
    Panel("Signal field  /  Live telemetry") {
      Picker("Layer", selection: $activity) {
        Text("Agent activity").tag(true)
        Text("Topology").tag(false)
      }.pickerStyle(.segmented)
      TimelineView(.periodic(from: .now, by: 3)) { tick in
        SignalMap(
          model: model, items: model.nodes(activity: activity, now: tick.date),
          color: model.flightTint)
      }
      Text(
        activity
          ? "Bright connections show active operations or a recent lookup. The core follows voice, inference and load."
          : "Lines show logical relationships. Dim nodes are idle, manual or unverified. Server pins are never probed."
      ).foregroundStyle(steel)
      if !activity {
        ForEach(flight.servers) { pin in Text(pin.title + " · Manual reference only") }
        if model.dwelling.fresh(.now) {
          DisclosureGroup("Home devices") {
            Lines(model.dwelling.points.map { $0.label + " · " + $0.reading })
          }
        }
      }
    }
    Panel("Event trace  /  Recent") {
      let events = (flight.events + model.pulse.book.events.filter { $0.group == "Jobs" }).sorted {
        $0.date > $1.date
      }
      if events.isEmpty { Text("No activity recorded yet.") }
      Lines(
        events.prefix(14).map { LifePlanner.clock($0.date) + " · " + $0.group + " · " + $0.text })
      Button("Clear session trace") { flight.events = [] }
    }
  }
}
struct SignalMap: View {
  let model: Dashboard, items: [FlightNode], color: Color
  @Environment(\.accessibilityReduceMotion) var reduced
  var body: some View {
    GeometryReader { g in
      let mid = CGPoint(x: g.size.width / 2, y: g.size.height / 2)
      let positions = items.indices.map { i in
        let a = 2 * Double.pi * Double(i) / Double(max(1, items.count))
        return CGPoint(x: mid.x + (mid.x - 77) * cos(a), y: mid.y + (mid.y - 41) * sin(a))
      }
      ZStack {
        TimelineView(
          .animation(minimumInterval: 0.06, paused: reduced || !items.contains(where: \.active))
        ) { time in
          Canvas { ctx, _ in
            for i in items.indices {
              let item = items[i]
              let a = items.firstIndex { $0.id == item.parent }.map { positions[$0] } ?? mid
              let b = positions[i]
              var path = Path()
              path.move(to: a)
              path.addLine(to: b)
              ctx.stroke(
                path, with: .color(color.opacity(item.active ? 0.72 : 0.23)),
                style: StrokeStyle(lineWidth: 1, dash: item.active ? [] : [3, 5]))
              if item.active && !reduced {
                let t = (time.date.timeIntervalSinceReferenceDate / 2).truncatingRemainder(
                  dividingBy: 1)
                let point = CGRect(
                  x: a.x + (b.x - a.x) * t - 3, y: a.y + (b.y - a.y) * t - 3, width: 6, height: 6)
                ctx.fill(Path(ellipseIn: point), with: .color(.white))
              }
            }
          }
        }
        EnergyCore(
          voice: model.pulse.voice, reply: model.reply, agent: model.learner,
          warning: model.pulse.reading.pressure, load: model.pulse.reading.cpu ?? 0
        ).frame(width: 215, height: 210)
        ForEach(items.indices, id: \.self) { i in
          VStack {
            Text(items[i].id.uppercased()).micro(11).foregroundStyle(
              items[i].active ? color : steel)
            Text(items[i].value).font(.caption)
          }.frame(width: 132, height: 56).background(space, in: RoundedRectangle(cornerRadius: 12))
            .overlay(
              RoundedRectangle(cornerRadius: 12).stroke(color.opacity(items[i].active ? 0.8 : 0.2))
            ).position(positions[i])
        }
      }
    }.frame(height: 430)
  }
}
struct FlightDisplays: View {
  let model: Dashboard
  @ObservedObject var flight: FlightCenter
  @ObservedObject var desk: DisplayDesk
  @ObservedObject var reply: VoiceReply
  @AppStorage("flight.dynamic") var dynamicColors = false
  @State private var owner = UUID()
  @State private var index = 0
  @State private var chapters = [String]()
  @Environment(\.accessibilityReduceMotion) var reduced
  func play(_ i: Int, _ token: UUID) {
    guard token == owner, chapters.indices.contains(i), !model.care.covered, !reply.discreet else {
      return
    }
    index = i
    reply.say(chapters[i], owner: token) { play(i + 1, token) }
  }
  var body: some View {
    Panel("Cinematic briefing  /  On demand") {
      ZStack {
        RoundedRectangle(cornerRadius: 18).fill(
          RadialGradient(
            colors: [model.flightTint.opacity(0.25), space], center: .center, startRadius: 0,
            endRadius: 260))
        VStack {
          EnergyCore(
            voice: model.pulse.voice, reply: reply, agent: model.learner,
            warning: model.pulse.reading.pressure, load: model.pulse.reading.cpu ?? 0
          ).frame(height: 220)
          if chapters.indices.contains(index) {
            Text(["OUTLOOK", "RESOURCES", "OVERNIGHT", "REVIEW"][index]).micro(13).foregroundStyle(
              model.flightTint)
            Text(chapters[index]).font(.title3).multilineTextAlignment(.center).id(index)
              .transition(reduced ? .identity : .opacity.combined(with: .move(edge: .bottom)))
              .animation(reduced ? nil : .easeInOut(duration: 0.6), value: index)
            ProgressView(value: Double(index + 1), total: Double(chapters.count)).tint(
              model.flightTint)
          }
        }.padding()
      }.frame(minHeight: 265)
      HStack {
        Button("Play narrated briefing") {
          let brief = StaffBrief(model, now: .now)
          chapters = [brief.morning, brief.report.load.reason, model.nightSummary, brief.evening]
          owner = UUID()
          play(0, owner)
        }.disabled(reply.discreet || reply.talking || model.pulse.voice.active)
        Button("Stop") {
          if reply.owner == owner { reply.stop() }
          chapters = []
        }.disabled(chapters.isEmpty)
        Toggle("Floating spoken answers and previews", isOn: $flight.overlay).onChange(
          of: flight.overlay
        ) { _, on in if !on { flight.closeOverlay() } }
      }
      Text(
        "Speech follows quiet settings. Previews can contain action names. Close the overlay before screen sharing."
      ).foregroundStyle(steel)
    }.onDisappear { if reply.owner == owner { reply.stop() } }
    Panel("Display array  /  Session only") {
      Toggle("Adapt Ambient colors to local time, activity and weather", isOn: $dynamicColors)
      Text("Private Ambient keeps your chosen theme.").foregroundStyle(steel)
      Text(
        "Use a connected monitor or a tablet extended through Sidecar. Adaptive colors follow the local hour, current weather, focus and load. Household boards show a clock until you allow counts."
      ).foregroundStyle(steel)
      HStack {
        Button("Coordinate secondary displays") {
          for (i, screen) in desk.screens.dropFirst().enumerated() {
            desk.assign(screen, [DisplayDesk.Assignment.signals, .household, .system, .day][i % 4])
          }
        }.disabled(desk.screens.count < 2)
        Button("Close boards") { for id in Array(desk.boards.keys) { desk.remove(id) } }
      }
      ForEach(Array(desk.screens.enumerated()), id: \.offset) { i, screen in
        Picker(
          "Display \(i+1)",
          selection: Binding(
            get: { desk.assignments[DisplayDesk.key(screen)] ?? .off },
            set: { desk.assign(screen, $0) })
        ) {
          ForEach(DisplayDesk.Assignment.allCases, id: \.self) { Text($0.rawValue).tag($0) }
        }
      }
      Toggle(
        "Allow aggregate device and home issue counts for 15 minutes",
        isOn: Binding(
          get: { flight.wallDetails },
          set: { on in
            flight.wallDetails = on
            flight.wallUntil = on ? Date().addingTimeInterval(900) : .distantPast
          }))
      Button("Privacy cover") { model.care.conceal() }
    }
  }
}
struct FlightBoard: View {
  let model: Dashboard
  @ObservedObject var care: CareMonitor
  let household: Bool, close: () -> Void
  var body: some View {
    TimelineView(.periodic(from: .now, by: 2)) { tick in
      ZStack {
        space
        if !care.covered {
          VStack(spacing: 30) {
            Text(tick.date, style: .time).font(.system(size: 88, weight: .thin, design: .rounded))
            if household {
              if model.flight.wallDetails && tick.date < model.flight.wallUntil {
                let h = model.dwelling
                if h.fresh(tick.date) {
                  let n = h.points.filter {
                    $0.issue(tick.date, minutes: h.preferences.longOn) != nil
                  }.count
                  Text("\(h.points.count) readings   /   \(n) for review").font(.largeTitle)
                    .foregroundStyle(model.flightTint)
                } else {
                  Text("No current home readings")
                }
              }
            } else {
              SignalMap(
                model: model, items: model.nodes(activity: true, now: tick.date),
                color: model.flightTint
              ).frame(maxWidth: 950)
            }
          }
        }
        VStack {
          HStack {
            Spacer()
            Button("Close display", action: close)
          }
          Spacer()
        }.padding(32)
      }
    }.preferredColorScheme(.dark).foregroundStyle(.white)
  }
}
