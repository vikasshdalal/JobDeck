import SwiftUI

struct HabitatSummary {
  let rows: [HousePoint]
  var sensors: [HousePoint] { rows.filter { !$0.unknown } }
  var on: Int { sensors.filter { $0.powered && $0.state == "on" }.count }
  var off: Int { sensors.filter { $0.powered && $0.state == "off" }.count }
  var open: Int { sensors.filter { $0.opening && $0.active }.count }
  var closed: Int { sensors.filter { $0.opening && $0.reading == "Closed" }.count }
  var unlocked: Int { sensors.filter { $0.kind == "lock" && $0.reading == "Unlocked" }.count }
  var locked: Int { sensors.filter { $0.kind == "lock" && $0.reading == "Locked" }.count }
  var temperature: String? {
    let temps = sensors.filter { $0.kind == "temperature" && $0.number != nil }
    guard let first = temps.first else { return nil }
    guard Set(temps.map(\.unit)).count == 1 else { return "Mixed units" }
    let values = temps.compactMap(\.number)
    guard let low = values.min(), let high = values.max() else { return nil }
    func fmt(_ v: Double) -> String { v.formatted(.number.precision(.fractionLength(0...1))) }
    return (high == low ? fmt(low) : fmt(low) + "–" + fmt(high)) + first.unit
  }
  func tint(_ minutes: Int) -> Color {
    if rows.contains(where: { $0.issue(.now, minutes: minutes) != nil }) { return gold }
    if rows.isEmpty || sensors.isEmpty { return steel }
    return sensors.contains(where: \.active) ? mintLight : ice
  }
  var lines: [String] {
    var result = [String]()
    if open + closed > 0 { result.append(open > 0 ? "\(open) open" : "\(closed) closed") }
    if unlocked + locked > 0 {
      result.append(unlocked > 0 ? "\(unlocked) unlocked" : "\(locked) locked")
    }
    if let temperature { result.append(temperature) }
    if on + off > 0 { result.append("\(on) on · \(off) off") }
    if let sensor = sensors.first(where: { $0.kind == "humidity" }) {
      result.append(sensor.reading)
    }
    if let appliance = sensors.first(where: { ["media_player", "vacuum"].contains($0.kind) }) {
      result.append(appliance.reading)
    }
    if let power = sensors.first(where: { $0.kind == "power" }) { result.append(power.reading) }
    if result.isEmpty, let item = sensors.first { result.append(item.reading) }
    if rows.count > sensors.count { result.append("\(rows.count-sensors.count) offline") }
    return result
  }
}
extension HousePoint {
  var glyph: String {
    switch kind {
    case "camera": return "video.fill"
    case "light": return "lightbulb.fill"
    case "switch", "outlet": return "power"
    case "temperature": return "thermometer.medium"
    case "humidity", "moisture": return "drop.fill"
    case "window": return "window.vertical.closed"
    case "door", "opening", "garage_door", "cover": return "door.left.hand.open"
    case "lock": return reading == "Locked" ? "lock.fill" : "lock.open.fill"
    case "media_player": return "speaker.wave.2.fill"
    case "vacuum": return "washer.fill"
    case "power", "energy": return "bolt.fill"
    case "motion", "presence", "occupancy": return "figure.walk"
    default: return "sensor.fill"
    }
  }
}
struct HabitatPlot: View {
  @Environment(\.accessibilityReduceMotion) private var reduced
  let rooms: [HomeZone], rows: [HousePoint], prefs: HomePreferences
  var image: CGImage?
  let angle: Double, flat: Bool
  let selected: UUID?
  var active: Bool = true
  let pick: (UUID) -> Void
  var body: some View {
    GeometryReader { g in
      let projection = HomeMap.Volumes(
        zones: rooms, size: g.size, angle: flat ? 0 : angle, flat: flat,
        aspect: prefs.plans?[rooms.first?.floor ?? 0]?.aspect ?? 1.48)
      let assigned = Dictionary(grouping: rows) { prefs.assigned[$0.id] }
      ZStack {
        Canvas { ctx, size in
          let p = projection
          if let image, flat {
            let origin = p.at(0, 0)
            ctx.opacity = 0.46
            ctx.draw(
              Image(decorative: image, scale: 1),
              in: CGRect(
                origin: origin, size: CGSize(width: p.scale * 3 * p.aspect, height: p.scale * 3)))
            ctx.opacity = 1
          }
          for i in 0...24 {
            let n = Double(i) / 8
            for line in [[p.at(n, 0), p.at(n, 3)], [p.at(0, n), p.at(3, n)]] {
              var path = Path()
              path.addLines(line)
              ctx.stroke(path, with: .color(ice.opacity(i % 4 == 0 ? 0.18 : 0.065)), lineWidth: 0.8)
            }
          }
          for r in p.ordered {
            let items = assigned[r.id] ?? []
            let summary = HabitatSummary(rows: items)
            let c = summary.tint(prefs.longOn)
            let hi = p.corners(r)
            let lo = p.corners(r, base: true)
            if !flat {
              for i in 0..<4 {
                let j = (i + 1) % 4
                let wall = HomeMap.Volumes.path([lo[i], lo[j], hi[j], hi[i]])
                ctx.fill(wall, with: .color(deck))
                ctx.fill(wall, with: .color(c.opacity(i % 2 == 0 ? 0.23 : 0.10)))
                ctx.stroke(wall, with: .color(c.opacity(0.65)), lineWidth: 0.9)
              }
            }
            let lid = HomeMap.Volumes.path(hi)
            ctx.fill(lid, with: .color(deck.opacity(flat && image != nil ? 0.56 : 0.97)))
            ctx.fill(
              lid,
              with: .linearGradient(
                Gradient(colors: [c.opacity(selected == r.id ? 0.44 : 0.24), c.opacity(0.03)]),
                startPoint: hi[0], endPoint: hi[2]))
            ctx.stroke(lid, with: .color(c.opacity(0.13)), lineWidth: 6)
            ctx.stroke(lid, with: .color(c), lineWidth: selected == r.id ? 2.7 : 1.2)
            for v in hi {
              ctx.fill(
                Path(ellipseIn: CGRect(x: v.x - 1.9, y: v.y - 1.9, width: 3.8, height: 3.8)),
                with: .color(c))
            }
          }
        }
        ForEach(projection.ordered) { r in
          let items = assigned[r.id] ?? []
          let summary = HabitatSummary(rows: items)
          let tint = summary.tint(prefs.longOn)
          let center = projection.position(r, CGPoint(x: 0.5, y: 0.47))
          let w = min(178, max(46, r.area.width * projection.scale * projection.aspect * 2.8))
          let h = r.area.height * projection.scale * (flat ? 3 : 1.75)
          let lines = summary.lines
          let vacant = prefs.assigned.values.contains(r.id) ? "No signal" : "Assign devices"
          VStack(spacing: 4) {
            HStack(spacing: 4) {
              if w > 104 {
                Image(systemName: items.first?.glyph ?? "square.dashed").foregroundStyle(tint)
                  .symbolEffect(.pulse, options: .repeating, isActive: active && !reduced && !ProcessInfo.processInfo.isLowPowerModeEnabled && items.contains(where: { $0.active }))
              }
              Text(r.name).font(.system(size: 14, weight: .semibold))
            }
            if h > 35 {
              Text(active ? (lines.first ?? vacant) : "Offline").foregroundStyle(tint).font(
                .system(size: 12, weight: .semibold, design: .monospaced))
              if h > 72 && lines.count > 1 {
                Text(lines[1]).font(.system(size: 11, design: .monospaced))
              }
            }
          }.lineLimit(1).minimumScaleFactor(0.68).padding(5).frame(width: w).background(
            space.opacity(0.84), in: RoundedRectangle(cornerRadius: 7)
          )
          .position(center).allowsHitTesting(false)
          ForEach(Array(items.filter { prefs.pins?[$0.id] != nil }.prefix(40))) { item in
            if let pin = prefs.pins?[item.id] {
              Image(systemName: item.glyph).font(.system(size: 11, weight: .bold)).foregroundStyle(
                HabitatSummary(rows: [item]).tint(prefs.longOn)
              ).symbolEffect(.pulse, options: .repeating, isActive: active && item.active && !reduced && !ProcessInfo.processInfo.isLowPowerModeEnabled)
                .animation(reduced ? nil : .easeInOut(duration: 0.45), value:item.state)
                .padding(4).background(space, in: Circle()).position(projection.position(r, pin))
                .allowsHitTesting(false)
            }
          }
        }
      }.contentShape(Rectangle()).gesture(
        SpatialTapGesture().onEnded { v in
          if let zone = projection.ordered.reversed().first(where: {
            HomeMap.Volumes.path(projection.corners($0)).contains(v.location)
          }) {
            pick(zone.id)
          }
        })
    }.background(
      RadialGradient(
        colors: [ice.opacity(0.10), space.opacity(0.8)], center: .center, startRadius: 8,
        endRadius: 480), in: RoundedRectangle(cornerRadius: 12))
  }
}

struct HabitatBoard: View {
  let prefs: HomePreferences, rows: [HousePoint], active: Bool
  let folder: URL
  @Binding var level: Int
  @Binding var selected: UUID?
  var rememberView = true
  @State var mode = "3D"
  @AppStorage("habitat.angle") private var angle = -21.0
  @AppStorage("habitat.view") private var lastView = "3D"
  @State private var image: CGImage?
  var action: (UUID) -> Void
  var floors: [Int] { Array(Set(prefs.rooms.map(\.floor))).sorted() }
  var current: Int { floors.contains(level) ? level : floors.first ?? 0 }
  var summary: HabitatSummary { HabitatSummary(rows: rows) }
  func counts(_ a: Int, _ b: Int) -> String { a + b > 0 ? "\(a) / \(b)" : "—" }
  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      let stats = summary
      Values(items: [
        ("On / Off", counts(stats.on, stats.off)),
        ("Open / Closed", counts(stats.open, stats.closed)),
        ("Unlocked / Locked", counts(stats.unlocked, stats.locked)),
        ("Temperature", stats.temperature ?? "—"),
        ("Unavailable", active ? "\(rows.filter(\.unknown).count)" : "—"),
      ])
      HStack {
        Picker("Display", selection: $mode) {
          ForEach(["2D", "3D", "All floors"], id: \.self) { Text($0) }
        }.pickerStyle(.segmented).labelsHidden().frame(width: 212)
        if mode != "All floors" {
          Picker(
            "Level",
            selection: Binding(
              get: { current },
              set: {
                level = $0
                selected = nil
              })
          ) {
            ForEach(floors, id: \.self) { f in Text("Floor \(f+1)").tag(f) }
          }.labelsHidden().frame(width: 110)
        }
        Spacer()
        if mode != "2D" {
          Image(systemName: "rotate.3d")
          Slider(value: $angle, in: -75...75).frame(maxWidth: 156).accessibilityLabel(
            "Rotate floor")
        }
      }
      ForEach(mode == "All floors" ? floors.reversed().map { $0 } : [current], id: \.self) {
        floor in
        let rooms = prefs.rooms.filter { $0.floor == floor }
        let compact = mode == "All floors" && floors.count > 1
        if compact { Text("FLOOR 0\(floor+1)").micro(11).foregroundStyle(ice) }
        HabitatPlot(
          rooms: rooms, rows: rows, prefs: prefs, image: image, angle: angle, flat: mode == "2D",
          selected: selected, active: active
        ) { id in
          level = floor
          selected = id
          action(id)
        }.frame(height: compact ? 320 : 426)
      }
      HStack(spacing: 14) {
        ForEach(["Active", "Idle", "Review", "No reading"], id: \.self) { s in
          Label(s, systemImage: "circle.fill").foregroundStyle(
            s == "Active" ? mintLight : s == "Idle" ? ice : s == "Review" ? gold : steel)
        }
        Spacer()
        Text("Select a room ↗").foregroundStyle(steel)
      }.font(.caption)
      LazyVGrid(columns: [GridItem(.adaptive(minimum: 172))], alignment: .leading) {
        ForEach(prefs.rooms) { room in
          let items = rows.filter { prefs.assigned[$0.id] == room.id }
          let sm = HabitatSummary(rows: items)
          Button {
            level = room.floor
            selected = room.id
            action(room.id)
          } label: {
            VStack(alignment: .leading, spacing: 5) {
              Text("F\(room.floor+1)   /   \(room.name)").fontWeight(.medium)
              Text(
                sm.lines.isEmpty
                  ? (active ? "No live readings" : "Offline") : sm.lines.joined(separator: "  ·  ")
              ).foregroundStyle(sm.tint(prefs.longOn)).font(.caption)
            }.frame(maxWidth: .infinity, alignment: .leading).padding(10).background(
              ice.opacity(0.055), in: RoundedRectangle(cornerRadius: 8))
          }.buttonStyle(.plain)
        }
      }
    }.onAppear {
      if rememberView && ["2D", "3D", "All floors"].contains(lastView) { mode = lastView }
    }
    .onChange(of: mode) { _, value in if rememberView { lastView = value } }
    .task(id: prefs.plans?[current]?.id) { image = prefs.plans?[current]?.load(folder) }
  }
}

struct HabitatRoom: View {
  @ObservedObject var station: HomeStation
  @ObservedObject var controls: ControlRoom
  let room: HomeZone
  @Environment(\.dismiss) private var dismiss
  @State private var query = ""
  @State private var limit = 24
  @State private var placing: String?
  @State private var pending: HomeCommand?
  var prefs: HomePreferences { station.preferences }
  func members(_ items: [HousePoint]) -> [HousePoint] {
    items.filter { prefs.assigned[$0.id] == room.id }
  }
  var body: some View {
    TimelineView(.periodic(from: .now, by: 2)) { tick in
      VStack(alignment: .leading, spacing: 14) {
        if !CareMonitor.isHidden {
          HStack {
            Text(room.name).font(.title.bold())
            Text("FLOOR 0\(room.floor+1)").micro().foregroundStyle(ice)
            Spacer()
            Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
          }
          if station.fresh(tick.date) {
            let devices = members(station.inventory)
            ScrollView {
              VStack(alignment: .leading, spacing: 14) {
                if !devices.isEmpty {
                  let summary = HabitatSummary(rows: devices)
                  Text(summary.lines.joined(separator: "   ·   ")).foregroundStyle(
                    summary.tint(prefs.longOn)
                  ).font(.headline)
                  if devices.contains(where: { $0.opening && $0.active })
                    && devices.contains(where: { $0.kind == "lock" && $0.reading == "Locked" })
                  {
                    Text(
                      "An opening reports open in a room with a locked device. Check which contact is open."
                    ).foregroundStyle(gold)
                  }
                  let cameras = devices.filter { $0.domain == "camera" }
                  if !cameras.isEmpty {
                    Panel("Cameras   /   On demand") {
                      Text(
                        "One feed at a time. Images stay in memory and close when you leave the app or room. Some cameras supply cached stills only."
                      ).font(.caption).foregroundStyle(steel)
                      ForEach(cameras) { item in
                        RoomFeed(viewer: station.video, camera: item, station: station)
                      }
                    }
                  }
                  Panel("Room sensors   /   \(devices.count) assigned") {
                    if let id = placing, let item = devices.first(where: { $0.id == id }) {
                      HStack {
                        Text("Click to position \(item.label)").foregroundStyle(ice)
                        Spacer()
                        Button("Clear pin") {
                          station.edit { $0.pins?[id] = nil }
                          placing = nil
                        }
                        Button("Cancel") { placing = nil }
                      }
                      GeometryReader { g in
                        ZStack {
                          Rectangle().fill(ice.opacity(0.05)).border(ice)
                          ForEach(devices) { p in
                            if let xy = prefs.pins?[p.id] {
                              Label(p.reading, systemImage: p.glyph).font(.caption).foregroundStyle(
                                mintLight
                              ).position(x: g.size.width * xy.x, y: g.size.height * xy.y)
                            }
                          }
                        }.contentShape(Rectangle()).onTapGesture { pt in
                          let xy = CGPoint(
                            x: min(0.95, max(0.05, pt.x / g.size.width)),
                            y: min(0.95, max(0.05, pt.y / g.size.height)))
                          station.edit { p in
                            if p.pins == nil { p.pins = [:] }
                            p.pins?[id] = xy
                          }
                          placing = nil
                        }
                      }.frame(height: 182)
                    }
                    if !station.receipt.isEmpty { Text(station.receipt).foregroundStyle(gold) }
                    ForEach(devices) { point in
                      Divider()
                      HStack {
                        Image(systemName: point.glyph).foregroundStyle(ice).frame(width: 22)
                        VStack(alignment: .leading) {
                          Text(point.label).fontWeight(.medium)
                          Text(
                            point.kind + " · "
                              + (point.confirmed.map {
                                "Updated " + $0.formatted(date: .abbreviated, time: .shortened)
                              } ?? "Time unavailable")
                          ).font(.caption).foregroundStyle(steel)
                          if let issue = point.issue(tick.date, minutes: prefs.longOn) {
                            Text(issue).font(.caption).foregroundStyle(gold)
                          }
                        }
                        Spacer()
                        Text(point.reading).foregroundStyle(
                          HabitatSummary(rows: [point]).tint(prefs.longOn))
                        Button(prefs.pins?[point.id] == nil ? "Pin" : "Move pin") {
                          placing = point.id
                        }
                        Button("Unassign") {
                          station.permit(point, false)
                          station.edit { $0.assign(point.id, to: nil) }
                          placing = nil
                        }
                      }
                      if !HomeCommand.options(point).isEmpty {
                        HStack {
                          Toggle(
                            "Permit one command",
                            isOn: Binding(
                              get: { station.enabled.contains(point.id) },
                              set: { station.permit(point, $0) }))
                          if station.enabled.contains(point.id) {
                            ForEach(HomeCommand.options(point)) { cmd in
                              Button(cmd.title + "…") { pending = cmd }
                            }
                          }
                        }.disabled(station.busy)
                      }
                    }
                  }
                }
                let present = Set(station.inventory.map(\.id))
                let absent = prefs.assigned.filter {
                  $0.value == room.id && !present.contains($0.key)
                }.keys.sorted()
                ForEach(absent, id: \.self) { id in
                  HStack {
                    Text(id + " · No longer reported").foregroundStyle(gold)
                    Spacer()
                    Button("Unassign") { station.edit { $0.assign(id, to: nil) } }
                  }
                }
                assignment
              }.padding(2)
            }
          } else {
            let stored = prefs.assigned.filter { $0.value == room.id }.keys.sorted()
            Text("Offline · \(stored.count) assigned. Reconnect in Sources to refresh readings.")
              .foregroundStyle(gold)
            ScrollView {
              LazyVStack(alignment: .leading) {
                ForEach(stored, id: \.self) { id in
                  HStack {
                    Label(id, systemImage: "link")
                    Spacer()
                    Text("No live state").foregroundStyle(steel)
                  }
                }
              }
            }
            Spacer()
          }
        } else {
          Text("Home concealed")
        }
      }.padding(22).frame(width: 710, height: 640).background(space).preferredColorScheme(.dark)
    }.onDisappear {
      station.video.stop()
      for item in members(station.points) { station.permit(item, false) }
    }
    .alert(
      "Review device command",
      isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }),
      presenting: pending
    ) { cmd in
      Button("Authenticate and send") { station.execute(cmd) }
      Button("Cancel", role: .cancel) {}
    } message: { cmd in
      Text(
        cmd.title + " · " + cmd.point.label + "\n" + cmd.point.id + " · " + cmd.point.reading
          + "\nThis changes a real device. Verify the attached equipment.")
    }
  }
  var assignment: some View {
    let all = station.inventory.filter { prefs.assigned[$0.id] == nil }
    let matches = all.filter {
      query.isEmpty
        || ($0.label + " " + $0.id + " " + $0.kind).localizedCaseInsensitiveContains(query)
    }
    let suggested = matches.filter {
      $0.label.localizedCaseInsensitiveContains(room.name)
        || $0.id.replacingOccurrences(of: "_", with: " ").localizedCaseInsensitiveContains(
          room.name)
    }
    let ids = Set(suggested.map(\.id))
    return Panel("Assign to \(room.name)   /   \(all.count) available") {
      TextField("Filter unassigned devices by name, ID or type", text: $query)
      if !suggested.isEmpty {
        Text("Name matches first · verify each suggestion").foregroundStyle(steel).font(.caption)
      }
      ForEach((suggested + matches.filter { !ids.contains($0.id) }).prefix(limit)) { p in
        HStack {
          Label(p.label, systemImage: p.glyph)
          Spacer()
          Text(p.kind + " · " + p.reading).foregroundStyle(steel)
          Button("Assign") { station.edit { $0.assign(p.id, to: room.id) } }
        }.help(p.id)
      }
      if matches.count > limit { Button("More devices") { limit += 24 } }
      if all.isEmpty {
        Text("All readings assigned. Use Sources to move one from another room.").foregroundStyle(
          steel)
      }
    }
  }
}
