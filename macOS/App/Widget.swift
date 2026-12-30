import SwiftUI

@MainActor final class WidgetController: NSObject {
  private var item: NSStatusItem?
  private let popover = NSPopover()
  private weak var dashboard: Dashboard?
  private var launch: ((String) -> Void)?
  func setup(_ model: Dashboard, launch: @escaping (String) -> Void) {
    dashboard = model
    self.launch = launch
    popover.behavior = .transient
    if !UserDefaults.standard.bool(forKey: "widget.hidden") { insert() }
  }
  private func insert() {
    guard item == nil, let dashboard else { return }
    let icon = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    icon.button?.target = self
    icon.button?.action = #selector(show)
    icon.button?.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
    icon.button?.setAccessibilityLabel("Jobdeck resources")
    item = icon
    update(dashboard.pulse.reading)
  }
  func toggleVisibility() {
    if let item {
      popover.performClose(nil)
      NSStatusBar.system.removeStatusItem(item)
      self.item = nil
    } else {
      insert()
    }
    UserDefaults.standard.set(item == nil, forKey: "widget.hidden")
  }
  func update(_ r: Readout) {
    guard let button = item?.button else { return }
    let mode = UserDefaults.standard.integer(forKey: "widget.mode")
    let title =
      mode == 1
      ? "CPU " + pct(r.cpu)
      : mode == 2
        ? "↓ " + rate(r.down) + "  ↑ " + rate(r.up)
        : mode == 3
          ? (r.free.map(capacity) ?? "—") + " free"
          : "CPU " + pct(r.cpu) + "  MEM " + pct(r.memory) + "  " + r.temperatureText
    if button.title != title { button.title = title }
    let tooltip =
      "Jobdeck resources · " + (r.free.map(capacity) ?? "—") + " free · ↓ " + rate(r.down) + " ↑ "
      + rate(r.up)
    if button.toolTip != tooltip { button.toolTip = tooltip }
  }
  @objc func show() {
    if popover.isShown {
      popover.performClose(nil)
      return
    }
    if item == nil { toggleVisibility() }
    guard let button = item?.button, let dashboard else { return }
    popover.contentViewController = NSHostingController(
      rootView: ResourceWidget(
        pulse: dashboard.pulse, day: dashboard.day,
        open: { [weak self] id in
          self?.popover.performClose(nil)
          self?.launch?(id)
          if id == "dashboard" { self?.dashboard?.open(.health) }
        }).modifier(PrivacyCover(care:dashboard.care)))
    popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
  }
}

struct TraceLine: View {
  let points: [Double?]
  let tint: Color
  var body: some View {
    Canvas { c, size in
      let top = max(1, points.compactMap { $0 }.max() ?? 1)
      var path = Path()
      var next = false
      for (n, sample) in points.enumerated() {
        guard let value = sample else {
          next = false
          continue
        }
        let point = CGPoint(
          x: Double(n) * size.width / Double(max(1, points.count - 1)),
          y: 1 + (size.height - 2) * (1 - value / top))
        if next { path.addLine(to: point) } else { path.move(to: point) }
        next = true
      }
      c.stroke(path, with: .color(tint), lineWidth: 1.3)
    }.frame(width: 76, height: 23)
  }
}

struct ResourceWidget: View {
  @ObservedObject var pulse: Pulse
  @ObservedObject var day: DayCenter
  let open: (String) -> Void
  @AppStorage("widget.mode") private var mode = 0
  var r: Readout { pulse.reading }
  func metric(
    _ title: String, _ value: String, _ key: KeyPath<Readout, Double?>, _ tint: Color = ice
  ) -> some View {
    HStack {
      Text(title).foregroundStyle(steel)
      Spacer()
      TraceLine(points: pulse.trace.map { $0[keyPath: key] }, tint: tint)
      Text(value).font(.system(size: 14, weight: .medium, design: .monospaced)).foregroundStyle(
        tint
      )
      .frame(width: 115, alignment: .trailing)
    }
  }
  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack {
        Label("Mac resources", systemImage: "waveform.path.ecg").font(.headline).foregroundStyle(
          ice)
        Spacer()
        Text(r.uptime).monospacedDigit().foregroundStyle(steel)
      }
      Divider()
      metric("Processor", pct(r.cpu), \.cpu)
      metric("Memory", pct(r.memory), \.memory, lilac)
      metric("Chip peak", r.temperature == nil ? "—" : r.temperatureText, \.temperature, gold)
      Text("Thermal state · \(r.thermal)    /    Swap · \(r.swap.map(capacity) ?? "—")")
        .foregroundStyle(steel).font(.caption)
      Divider()
      metric("Disk read", rate(r.diskRead), \.diskRead)
      metric("Disk write", rate(r.diskWrite), \.diskWrite, lilac)
      ProgressView(value: r.diskPercent ?? 0, total: 100).tint(ice)
      Text(
        "\(r.free.map(capacity) ?? "—") free of \(r.total.map(capacity) ?? "—")  ·  \(pct(r.diskPercent)) used"
      )
      Divider()
      metric("Download", rate(r.down), \.down, mintLight)
      metric("Upload", rate(r.up), \.up, ice)
      Text("Peak of readable Tp0 chip sensors · up to 60 samples per graph, independently scaled.")
        .font(.caption).foregroundStyle(steel).fixedSize(horizontal: false, vertical: true)
      if day.plan != nil || day.unread != nil || day.due != nil {
        HStack {
          Label(day.remaining + " left", systemImage: "calendar")
          Spacer()
          Label(day.mailbox + " unread", systemImage: "envelope")
          Spacer()
          Label(day.reminders + " due", systemImage: "checklist")
        }.foregroundStyle(ice).font(.callout)
      }
      Picker("Menu bar", selection: $mode) {
        Text("CPU, memory and heat").tag(0)
        Text("CPU only").tag(1)
        Text("Network").tag(2)
        Text("Space available").tag(3)
      }.onChange(of: mode) { pulse.widget.update(r) }
      HStack {
        Button("Mac health") {
          open("dashboard")
        }
        Spacer()
        Button("Ambient display") {
          open("ambient")
        }
      }.buttonStyle(ControlStyle(tint: ice))
    }.padding(18).frame(width: 360).background(deck).preferredColorScheme(.dark)
  }
}
