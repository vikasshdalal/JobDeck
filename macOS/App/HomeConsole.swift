import SwiftUI

struct HomeConsole: View {
  @ObservedObject var model: Dashboard
  @ObservedObject var station: HomeStation
  @ObservedObject var controls: ControlRoom
  @ObservedObject var day: DayCenter
  @State private var section = "Overview"
  @State private var selected: UUID?
  @State private var sample = false
  @State private var detail: HomeZone?
  @AppStorage("habitat.level") private var floor = 0
  @State private var completed = Set<String>()
  @State private var manual = ""
  @State private var officeFocus = false
  var config: HomePreferences { station.preferences }
  static let demo = [
    HomeZone(name: "Study", column: 0, row: 0), HomeZone(name: "Kitchen", column: 1, row: 0),
    HomeZone(name: "Entrance", column: 2, row: 0), HomeZone(name: "Lounge", column: 0, row: 1),
    HomeZone(name: "Utility", column: 1, row: 1), HomeZone(name: "Garage", column: 2, row: 1),
  ]
  static let readings: [HousePoint] = [
    .init(id: "light.desk", label: "Desk light", kind: "light", state: "on"),
    .init(id: "binary_sensor.window", label: "Window", kind: "window", state: "on"),
    .init(id: "binary_sensor.front", label: "Door", kind: "door", state: "off"),
    .init(id: "media_player.lounge", label: "Speaker", kind: "media_player", state: "playing"),
    .init(id: "vacuum.robot", label: "Robot", kind: "vacuum", state: "docked"),
    .init(id: "sensor.garage", label: "Wall meter", kind: "power", state: "240", unit: "W"),
  ]
  static var example: (HomePreferences, [HousePoint]) {
    var p = HomePreferences(rooms: demo)
    let boxes = [
      CGRect(x: 0.02, y: 0.03, width: 0.27, height: 0.38),
      CGRect(x: 0.30, y: 0.03, width: 0.41, height: 0.38),
      CGRect(x: 0.72, y: 0.03, width: 0.26, height: 0.50),
      CGRect(x: 0.02, y: 0.42, width: 0.46, height: 0.55),
      CGRect(x: 0.49, y: 0.42, width: 0.22, height: 0.55),
      CGRect(x: 0.72, y: 0.54, width: 0.26, height: 0.43),
    ]
    for i in p.rooms.indices {
      p.rooms[i].footprint = boxes[i]
      p.assign(readings[i].id, to: p.rooms[i].id)
    }
    let extra: [HousePoint] = [
      .init(id: "sensor.study", label: "Study", kind: "temperature", state: "21.4", unit: "°C"),
      .init(id: "sensor.kitchen", label: "Kitchen", kind: "temperature", state: "23", unit: "°C"),
      .init(id: "lock.entry", label: "Entrance", kind: "lock", state: "locked"),
      .init(id: "light.lounge", label: "Reading lamp", kind: "light", state: "off"),
      .init(id: "sensor.utility", label: "Humidity", kind: "humidity", state: "44", unit: "%"),
      .init(id: "cover.garage", label: "Garage door", kind: "door", state: "closed"),
    ]
    for i in extra.indices { p.assign(extra[i].id, to: p.rooms[i].id) }
    p.pins = Dictionary(uniqueKeysWithValues: extra.map { ($0.id, CGPoint(x: 0.15, y: 0.80)) })
    return (p, readings + extra)
  }
  var body: some View {
    TimelineView(.periodic(from: .now, by: 5)) { tick in
      let now = tick.date
      let fresh = station.fresh(now)
      let live = fresh ? station.points : []
      let apple = station.hasRoom(now) ? station.room.map(HousePoint.apple) ?? [] : []
      let all = live + apple
      VStack(alignment: .leading, spacing: 16) {
        HStack {
          Label("ORBIT   /   HOME", systemImage: "house.lodge.fill").foregroundStyle(ice).font(
            .headline)
          Spacer()
          if station.busy { ProgressView().controlSize(.small) }
          if station.connected {
            Button("Refresh") { station.refresh() }.disabled(station.busy)
            Button("Disconnect") { station.disconnect() }
          }
        }
        Text(station.status).foregroundStyle(fresh ? mintLight : steel)
        if let date = station.stamp {
          Text(
            "Server checked " + date.formatted() + (fresh ? "" : " · stale, live actions locked")
          ).font(.caption)
        }
        if !station.receipt.isEmpty { Text(station.receipt).foregroundStyle(gold) }
        Picker("Home tools", selection: $section) {
          ForEach(
            ["Overview", "Floor plan", "Sources", "Pilot", "Routines", "Energy", "Safety", "Upkeep"],
            id: \.self
          ) {
            Text($0)
          }
        }.pickerStyle(.segmented).labelsHidden()
        if !station.insights.suggested.isEmpty && fresh && section != "Pilot" {
          Button("\(station.insights.suggested.count) scene suggestions · Review in Pilot") { section="Pilot" }
        }
        switch section {
        case "Pilot": HomePilotView(station:station,controls:controls,now:now)
          .id(config.server)
        case "Floor plan":
          HomePlanEditor(station: station, controls: controls, selected: $selected, level: $floor)
        case "Sources":
          HomeSources(station: station, controls: controls, host: model.pulse.phone, now: now)
        case "Routines": routines(all, now)
        case "Energy": HomeEnergy(station: station, controls: controls, live: live)
        case "Safety": safety(all, now)
        case "Upkeep": HomeUpkeep(station: station, controls: controls, points: all)
        default: overview(live, apple, now)
        }
      }.buttonStyle(ControlStyle(tint: ice))
    }.sheet(item: $detail) { zone in
      HabitatRoom(station: station, controls: controls, room: zone)
    }
  }
  @ViewBuilder func overview(_ live: [HousePoint], _ apple: [HousePoint], _ now: Date) -> some View
  {
    let all = live + apple
    let warnings = all.filter { $0.issue(now, minutes: config.longOn) != nil }
    if !station.connected && apple.isEmpty {
      Panel(config.server.isEmpty ? "Get started" : "Saved home   /   Offline") {
        Text(
          config.server.isEmpty
            ? "Add rooms below. Share Apple Home readings from Pocket or connect a Home Assistant server."
            : "\(config.rooms.count) rooms · \(config.savedIDs.count) saved entities · \(config.assigned.count) assigned. Reconnect to refresh live states."
        )
        HStack {
          Button(config.server.isEmpty ? "Set up devices" : "Reconnect in Sources") {
            section = "Sources"
          }
          Button(sample ? "Exit sample" : "Explore sample house") {
            sample.toggle()
            selected = nil
          }
        }
      }
    }
    if sample && !station.connected && apple.isEmpty {
      Panel("Sample house   /   Fictional data only") {
        let demo = Self.example
        HabitatBoard(
          prefs: demo.0, rows: demo.1, active: true,
          folder: controls.file.deletingLastPathComponent(), level: $floor, selected: $selected,
          rememberView: false
        ) { _ in }
        if let zone = demo.0.rooms.first(where: { $0.id == selected }) {
          Text(zone.name).font(.headline)
          ForEach(demo.1.filter { demo.0.assigned[$0.id] == zone.id }) { p in
            Text(p.label + " · " + p.reading)
          }
        }
      }
    } else {
      let due = config.services.filter { ($0.done == nil || $0.interval > 0) && $0.due <= now }
        .count
      if due > 0 { Button("\(due) maintenance items due · Review") { section = "Upkeep" } }
      let current = station.fresh(now)
      let inventory = current ? station.inventory : []
      let missing = inventory.filter { config.assigned[$0.id] == nil }.count
      if current {
        let discovered=station.inventory.filter { !config.setup.seen.contains($0.id) && config.assigned[$0.id]==nil }
        if !discovered.isEmpty || !station.insights.alerts.isEmpty {
          Panel("Home signals") {
            if !discovered.isEmpty { Button("\(discovered.count) unreviewed devices · Open Pilot"){section="Pilot"} }
            ForEach(station.insights.alerts.prefix(4),id:\.self){Text($0).foregroundStyle(gold)}
          }
        }
      }
      Panel("Habitat   /   Whole house") {
        HStack {
          Button(config.rooms.isEmpty ? "Create or import a plan" : "Edit floor plan") {
            section = "Floor plan"
          }
          if missing > 0 { Button("Assign \(missing) devices") { section = "Sources" } }
          Spacer()
          Text("\(config.rooms.count) ROOMS").micro().foregroundStyle(steel)
        }
        if !controls.issue.isEmpty { Text(controls.issue).foregroundStyle(gold) }
        if !config.rooms.isEmpty {
          if !current {
            Text("Live readings unavailable. Connect or refresh in Sources.").foregroundStyle(gold)
          }
          HabitatBoard(
            prefs: config, rows: inventory, active: current,
            folder: controls.file.deletingLastPathComponent(), level: $floor, selected: $selected
          ) { id in detail = config.rooms.first { $0.id == id } }
        } else {
          Text("Draw rooms or trace an imported plan, then select a room to add devices.")
          if current {
            Values(items: [
              ("Readings", String(live.count)), ("Cameras", String(station.cameras.count)),
              ("Review", String(warnings.count)),
            ])
          }
        }
      }
      if !warnings.isEmpty {
        Panel("Review   /   \(warnings.count) signals") {
          ForEach(warnings.prefix(8)) { p in
            let room = config.rooms.first { $0.id == config.assigned[p.id] }
            HStack {
              Label(
                p.label + " · " + (p.issue(now, minutes: config.longOn) ?? ""), systemImage: p.glyph
              ).foregroundStyle(gold)
              Spacer()
              if let room { Button(room.name) { detail = room } }
            }
          }
        }
      }
      if !apple.isEmpty, let packet = station.room {
        Panel("Apple Home   /   " + packet.room) {
          Text(
            "One snapshot · " + packet.date.formatted() + " · expires at "
              + LifePlanner.clock(station.roomUntil))
          ForEach(apple) { p in Text(p.label + " · " + p.kind + " · " + p.reading) }
          Button("Erase snapshot") { station.clearRoom() }
        }
      }
      Panel("Activity   /   This connection") {
        if station.journal.events.isEmpty {
          Text("No observed transitions yet. Refreshes can miss short events.")
        }
        ForEach(station.journal.events.prefix(12)) { e in
          Text(LifePlanner.clock(e.time) + " · " + e.title)
        }
      }
    }
  }
  @ViewBuilder func routines(_ all: [HousePoint], _ now: Date) -> some View {
    let report = model.horizon(at: now)
    let meeting = report.day.meetings.first
    let office = all.filter { config.office != nil && config.assigned[$0.id] == config.office }
    Panel("Smart office   /   Meeting preparation") {
      Picker(
        "Workspace",
        selection: Binding(get: { config.office }, set: { v in station.edit { $0.office = v } })
      ) {
        Text("Choose room").tag(UUID?.none)
        ForEach(config.rooms) { z in Text(z.name).tag(Optional(z.id)) }
      }
      if let m = meeting {
        Text(
          "Next busy interval · " + LifePlanner.clock(m.start) + " – " + LifePlanner.clock(m.end))
        if m.start.timeIntervalSince(now) <= 900 {
          Button("Focus until meeting ends") { officeFocus = true }.confirmationDialog(
            "Quiet routine Jobdeck notices and speech until this meeting ends?",
            isPresented: $officeFocus
          ) {
            Button("Start focus") {
              if m.end > Date(), model.horizon(at: .now).day.meetings.first == m {
                model.personal.focusUntil = m.end
              }
            }
          }
        }
      } else {
        Text(report.day.plan == nil ? "No fresh calendar." : "No upcoming busy meeting today.")
      }
      if let end = model.personal.focusUntil, end > now {
        Button("End focus · " + LifePlanner.clock(end)) { model.personal.focusUntil = nil }
      }
      if office.isEmpty { Text("Assign office sensors and lamps in Sources for room advice.") }
      ForEach(office) { item in
        Text(item.label + " · " + item.reading)
        if item.kind == "illuminance", let n = item.number, n < 150 && item.unit == "lx" {
          Text("Desk looks dim. Review lighting before the call.").foregroundStyle(gold)
        }
      }
      ForEach(all.filter { $0.state == "cleaning" || $0.state == "playing" }) { p in
        Text(p.label + " may interrupt a call. Review pause options in Sources.")
      }
      HStack {
        Button("Review devices") { section = "Sources" }
        Button("Meeting workspace") { model.open(.operations) }
      }
    }
    Panel("Departure   /   Review before leaving") {
      if let trip = model.personal.trip, trip.leave > now {
        Text("Leave by " + LifePlanner.clock(trip.leave))
      }
      let checks = all.filter {
        $0.unknown || $0.active || $0.issue(now, minutes: config.longOn) != nil
      }
      if all.isEmpty {
        Text("No current device readings. Check the home manually.").foregroundStyle(gold)
      } else if checks.isEmpty {
        Text("No flagged readings from connected sources. Verify uncovered areas.")
      }
      ForEach(checks) { p in Text(p.label + " · " + p.reading) }
      HStack {
        TextField("Add manual check, e.g. close garage", text: $manual)
        Button("Add") {
          station.edit { $0.manual.append(manual) }
          manual = ""
        }.disabled(
          manual.trimmingCharacters(in: .whitespaces).isEmpty || manual.count > 90
            || config.manual.contains(manual))
      }
      ForEach(config.manual, id: \.self) { item in
        HStack {
          Toggle(
            item,
            isOn: Binding(
              get: { completed.contains(item) },
              set: { b in if b { completed.insert(item) } else { completed.remove(item) } }))
          Spacer()
          Button("Remove") {
            station.edit { $0.manual.removeAll { $0 == item } }
            completed.remove(item)
          }
        }
      }
      if station.away == nil {
        Button("Mark leaving · remember current states") {
          station.depart()
          completed = []
        }
      }
    }
    if let since = station.away {
      Panel("Arrival   /   Changes since " + LifePlanner.clock(since)) {
        let diff = all.filter {
          station.awayState[$0.id] != nil && station.awayState[$0.id] != $0.state
        }
        if !station.fresh(now) || station.awayState.isEmpty {
          Text("No comparable server snapshot. Verify devices manually.")
        } else {
          let missing = Set(station.awayState.keys).subtracting(all.map(\.id))
          Text("\(diff.count) changed · \(missing.count) no longer reporting")
          ForEach(diff) { p in Text(p.label + " · " + p.reading) }
        }
        ForEach(station.journal.events.filter { $0.time >= since }.prefix(6)) { e in
          Text(LifePlanner.clock(e.time) + " · " + e.title)
        }
        Text("Arrival lights and switches require individual review. No location tracking.")
        HStack {
          Button("Review arrival settings") { section = "Sources" }
          Button("Finish return") { station.finishReturn() }
        }
      }
    }
  }
  @ViewBuilder func safety(_ all: [HousePoint], _ now: Date) -> some View {
    let security = all.filter(\.isSecurity)
    let climate = all.filter(\.isClimate)
    Panel("Perimeter   /   Sensor events only") {
      Text(
        "No video, recordings or lock controls. Readings may lag. Keep original alarms and vendor notifications enabled."
      ).foregroundStyle(steel)
      if security.isEmpty {
        Text("No current supported sensor readings. Ring events require a connected integration.")
      }
      ForEach(security) { p in
        HStack {
          Text(p.label + " · " + p.kind)
          Spacer()
          Text(p.reading).foregroundStyle(p.active || p.recentEvent(now) ? gold : ice)
          if let t = p.confirmed {
            Text(t.formatted(date: .abbreviated, time: .shortened)).font(.caption)
          }
        }
      }
    }
    Panel("Environment   /   Indoor and outdoor") {
      if climate.isEmpty {
        Text("No compatible weather or room readings. Connect climate sensors in Sources.")
      }
      ForEach(climate) { p in
        HStack {
          Text(p.label + " · " + p.kind)
          Spacer()
          Text(p.reading)
          if let t = p.confirmed {
            Text(t.formatted(date: .abbreviated, time: .shortened)).font(.caption)
          }
        }
      }
    }
  }
}
