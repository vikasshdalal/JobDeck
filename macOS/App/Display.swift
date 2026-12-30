import SwiftUI

struct Constellation: View {
  let model: Dashboard
  @ObservedObject var monitor: SentinelMonitor
  @ObservedObject var hub: Communications
  @ObservedObject var phone: PhoneHost
  enum Layer: String, CaseIterable {
    case devices = "Devices"
    case apps = "Apps"
    case projects = "Projects"
    case links = "Relationships"
  }
  @State private var layer = Layer.devices
  @State var selected = 0
  @State var name = ""
  struct Node {
    var name, icon, status: String
    var color: Color
    var detail: String
  }
  var nodes: [Node] {
    var list = [
      Node(
        name: "This Mac", icon: "desktopcomputer",
        status: monitor.state.paused
          ? "Paused"
          : monitor.stale
            ? "Stale" : monitor.priorities == 1 ? "1 priority" : "\(monitor.priorities) priorities",
        color: monitor.priorities > 0 ? danger : ice,
        detail: "Latest Sentinel assessment · " + (monitor.state.last?.formatted() ?? "pending"))
    ]
    switch layer {
    case .apps:
      list += model.controls.state.spaces.map {
        Node(
          name: $0.name, icon: "macwindow", status: $0.rect == nil ? "Launch" : "Position",
          color: lilac, detail: "Saved workspace · " + $0.id)
      }
      return list
    case .projects:
      list += model.active.filter(\.managed).map { job in
        Node(
          name: job.name, icon: "folder",
          status: job.running ? "Running" : job.enabled ? "Enabled" : "Paused",
          color: job.issue ? gold : mintLight, detail: job.schedule + " · " + job.cwd)
      }
      return list
    case .links:
      list += Thought.unique(model.controls.state.memories).map {
        Node(
          name: $0.subject, icon: "link", status: $0.relation, color: ice,
          detail: $0.subject + " → " + $0.relation + " → " + $0.object)
      }
      return list
    case .devices: break
    }
    for n in 1...2 {
      let a = hub.account[n]
      list.append(
        Node(
          name: "WhatsApp \(n)", icon: "bubble.left.and.bubble.right",
          status: a?.stateLabel ?? "Unavailable", color: a?.operational == true ? mintLight : gold,
          detail: "Local bridge · " + (a?.today?.quotaLabel ?? "—") + " attempts left"))
    }
    list.append(
      Node(
        name: "iPhone", icon: "iphone", status: phone.enabled ? "Sharing on" : "Sharing off",
        color: ice,
        detail: phone.health?.detail
          ?? ("Last phone request · " + (phone.last?.formatted() ?? "none this session"))))
    if let health = phone.health, health.watch == 1 {
      list.append(
        Node(
          name: "Apple Watch", icon: "applewatch", status: health.fresh ? "Paired" : "Stale",
          color: lilac,
          detail: "Phone reports a paired watch. Watch security requires a separate review."))
    }
    list.append(
      Node(
        name: "OneDrive", icon: "cloud", status: "Local mirror", color: lilac,
        detail: monitor.state.current.first { $0.id == "mirror" }?.evidence ?? "No assessment"))
    list += monitor.state.devices.map { d in
      Node(
        name: d.name,
        icon: d.name.lowercased().contains("watch") ? "applewatch" : "laptopcomputer.and.iphone",
        status: d.manual ? (d.notes.isEmpty ? "Unreviewed" : "Manual review") : "\(d.flags) flags",
        color: d.flags > 0 ? gold : ice,
        detail: d.date.formatted() + " · "
          + (d.manual ? "Manual record" : "Imported snapshot · \(d.unknown) unknown") + "\n"
          + d.notes.joined(separator: "\n"))
    }
    return list
  }
  var body: some View {
    let values = nodes
    let item = values.indices.contains(selected) ? values[selected] : values[0]
    let page = max(0, selected - 1) / 8
    let indices = Array(values.indices.dropFirst(1 + 8 * page).prefix(8))
    return VStack(alignment: .leading, spacing: 14) {
      HStack {
        Text("COMMAND GALAXY").micro().foregroundStyle(ice)
        Picker("Layer", selection: $layer) {
          ForEach(Layer.allCases, id: \.self) { Text($0.rawValue).tag($0) }
        }.labelsHidden().pickerStyle(.segmented).onChange(of: layer) { selected = 0 }
      }
      if values.count == 1 {
        Text(
          "Add saved workspace apps, managed jobs or approved relationships to populate this layer."
        ).foregroundStyle(steel)
      }
      GeometryReader { g in
        let c = CGPoint(x: g.size.width / 2, y: g.size.height / 2)
        ZStack {
          Lattice()
          Ellipse().stroke(ice.opacity(0.28), style: StrokeStyle(lineWidth: 1, dash: [5, 8]))
            .padding(.horizontal, 106).padding(.vertical, 50)
          ForEach(indices, id: \.self) { i in
            let angle = Double(i - 1) * 2 * Double.pi / Double(max(1, indices.count))
            let pos = CGPoint(x: c.x + (c.x - 106) * sin(angle), y: c.y - (c.y - 50) * cos(angle))
            Path { p in
              p.move(to: c)
              p.addLine(to: pos)
            }.stroke(values[i].color.opacity(0.48), lineWidth: 1)
            node(values[i], i).position(pos)
          }
          node(values[0], 0).position(c)
        }
      }.frame(height: 350).panel()
      Panel(item.name) {
        Text(item.detail)
        if layer != .devices {
          Button(
            layer == .projects
              ? "Show jobs" : layer == .links ? "Review relationships" : "Review workspace"
          ) {
            if layer == .projects {
              model.area = .jobs
            } else {
              model.open(layer == .links ? .foresight : .analysis)
            }
          }
        } else {
          HStack {
            TextField("Add device nickname", text: $name).textFieldStyle(.roundedBorder).frame(
              maxWidth: 190)
            Button("Track manually") {
              monitor.addDevice(name)
              name = ""
            }
            Button("Reports & devices") {
              model.openDevices = true
              model.area = .security
            }
            Button("Pair iPhone") { model.open(.phone) }
          }.buttonStyle(ControlStyle(tint: ice))
        }
      }
      Panel(layer == .devices ? "Security matrix" : layer.rawValue) {
        ForEach(values.indices, id: \.self) { i in
          Button {
            selected = i
          } label: {
            HStack {
              Label(values[i].name, systemImage: values[i].icon)
              Spacer()
              Text(values[i].status).foregroundStyle(values[i].color)
              Image(systemName: "scope")
            }.contentShape(Rectangle())
          }.buttonStyle(.plain)
        }
      }
    }
  }
  func node(_ n: Node, _ i: Int) -> some View {
    Button {
      selected = i
    } label: {
      VStack(spacing: 4) {
        Image(systemName: n.icon).font(.title2).foregroundStyle(n.color)
        Text(n.name).lineLimit(1).bold()
        Text(n.status).font(.caption).foregroundStyle(n.color)
      }.frame(width: 130, height: 76).background(deck, in: RoundedRectangle(cornerRadius: 16))
        .overlay(
          RoundedRectangle(cornerRadius: 16).stroke(n.color.opacity(i == selected ? 1 : 0.33))
        )
        .shadow(color: n.color.opacity(i == selected ? 0.32 : 0.08), radius: 12)
    }.buttonStyle(.plain)
  }
}

struct LiveBar: View {
  let model: Dashboard
  @ObservedObject var pulse: Pulse
  var body: some View {
    let r = pulse.reading
    return Button {
      model.open(.health)
    } label: {
      HStack(spacing: 14) {
        Label("CPU " + pct(r.cpu), systemImage: "cpu")
        Text("RAM " + pct(r.memory))
        Text((r.free.map(capacity) ?? "—") + " free")
        Spacer(minLength: 2)
        Text("↓ " + rate(r.down) + "  ↑ " + rate(r.up))
        Label(r.thermal, systemImage: "thermometer.medium").foregroundStyle(
          r.pressure ? danger : mintLight)
        Image(systemName: "chevron.right")
      }.font(.system(size: 12, weight: .medium, design: .monospaced)).foregroundStyle(ice)
        .lineLimit(1).minimumScaleFactor(0.7)
        .padding(.horizontal, 14).frame(height: 33).background(
          ice.opacity(0.05), in: RoundedRectangle(cornerRadius: 9)
        ).contentShape(Rectangle())
    }.buttonStyle(.plain)
  }
}
struct Reactor: View {
  @ObservedObject var model: Dashboard
  @ObservedObject var pulse: Pulse
  @ObservedObject var monitor: SentinelMonitor
  @ObservedObject var hub: Communications
  var body: some View {
    let red = monitor.priorities > 0 || pulse.reading.pressure
    let amber =
      model.warning != nil || model.active.contains(where: { $0.issue }) || monitor.stale
      || monitor.state.paused || hub.account.values.contains(where: { !$0.operational })
      || !hub.errors.isEmpty
    let color = red ? danger : amber ? gold : ice
    return Dial(jobs: model.active, tone: color)
      .help(
        "Job total · red for Sentinel priority or system pressure · amber for job, monitoring or bridge issues"
      )
  }
}
struct Boot: View {
  @ObservedObject var model: Dashboard
  @ObservedObject var monitor: SentinelMonitor
  @ObservedObject var hub: Communications
  @Environment(\.accessibilityReduceMotion) var reduced
  @State var ready = false
  var body: some View {
    ZStack {
      space
      Lattice()
      VStack(spacing: 20) {
        EnergyCore(
          voice: model.pulse.voice, reply: model.reply, agent: model.learner,
          warning: monitor.priorities > 0
        ).frame(width: 152, height: 152)
          .shadow(color: ice, radius: 16)
          .scaleEffect(ready || reduced ? 1 : 0.65)
        Text("J O B D E C K    /    N E X U S").micro(14)
        StartupReadings(pulse: model.pulse)
        Text(
          "JOBS " + (model.refreshed == nil ? "…" : "\(model.active.count)") + "    SENTINEL "
            + (monitor.stale ? "…" : "\(monitor.state.current.count)")
            + "    BRIDGES \(hub.account.count)/2"
        ).micro(11).foregroundStyle(steel)
      }
    }.onAppear { withAnimation(.easeOut(duration: 0.7)) { ready = true } }
  }
}

private struct StartupReadings: View {
  @ObservedObject var pulse: Pulse
  var body: some View {
    let r = pulse.reading
    Text(
      "CPU " + pct(r.cpu) + "    RAM " + pct(r.memory) + "    DISK FREE "
        + (r.free.map(capacity) ?? "—")
    ).micro(11).foregroundStyle(ice)
  }
}
