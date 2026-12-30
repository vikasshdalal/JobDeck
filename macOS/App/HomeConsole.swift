import SwiftUI

struct HomeConsole: View {
  @ObservedObject var model: Dashboard
  @ObservedObject var station: HomeStation
  @ObservedObject var controls: ControlRoom
  @ObservedObject var day: DayCenter
  @State private var section = "Overview"
  @State private var selected: UUID?
  @State private var sample = false
  @State private var name = ""
  @State private var floor = 0
  @State private var tile = 0
  @State private var toRemove: HomeZone?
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
          ForEach(["Overview", "Sources", "Routines", "Energy", "Safety", "Upkeep"], id: \.self) {
            Text($0)
          }
        }.pickerStyle(.segmented).labelsHidden()
        switch section {
        case "Sources":
          HomeSources(station: station, controls: controls, host: model.pulse.phone, now: now)
        case "Routines": routines(all, now)
        case "Energy": HomeEnergy(station: station, controls: controls, live: live)
        case "Safety": safety(all, now)
        case "Upkeep": HomeUpkeep(station: station, controls: controls, points: all)
        default: overview(live, apple, now)
        }
      }.buttonStyle(ControlStyle(tint: ice))
    }
  }
  @ViewBuilder func overview(_ live: [HousePoint], _ apple: [HousePoint], _ now: Date) -> some View
  {
    let all = live + apple
    let warnings = all.filter { $0.issue(now, minutes: config.longOn) != nil }
    if !station.connected && apple.isEmpty {
      Panel("Get started") {
        Text(
          "Add your rooms below. Share compatible Apple Home readings from Pocket or connect a Home Assistant server for other devices."
        )
        HStack {
          Button("Set up devices") { section = "Sources" }
          Button(sample ? "Exit sample" : "Explore sample house") {
            sample.toggle()
            selected = nil
          }
        }
      }
    }
    if sample && !station.connected && apple.isEmpty {
      Panel("Sample house   /   Fictional data only") {
        HomeMap(
          rooms: Self.demo, points: Self.readings,
          assignments: Dictionary(
            uniqueKeysWithValues: zip(Self.readings.map(\.id), Self.demo.map(\.id))), minutes: 120,
          selected: $selected)
      }
    } else {
      let due = config.services.filter { ($0.done == nil || $0.interval > 0) && $0.due <= now }
        .count
      if due > 0 { Button("\(due) maintenance items due · Review") { section = "Upkeep" } }
      if !all.isEmpty {
        Values(items: [
          ("Readings", String(all.count)), ("Unavailable", String(all.filter(\.unknown).count)),
          ("Review", String(warnings.count)),
        ])
        ForEach(warnings.prefix(5)) { p in
          Text(p.label + " · " + (p.issue(now, minutes: config.longOn) ?? "")).foregroundStyle(gold)
        }
      }
      if !config.rooms.isEmpty {
        Panel("House   /   Select a room") {
          HomeMap(
            rooms: config.rooms, points: live, assignments: config.assigned, minutes: config.longOn,
            selected: $selected)
          if !live.isEmpty {
            let missing = live.filter { config.assigned[$0.id] == nil }.count
            if missing > 0 { Button("Assign \(missing) readings to rooms") { section = "Sources" } }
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
      layout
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
  var roomName: String { String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(48)) }
  var layout: some View {
    Panel("Layout   /   3 × 3 per floor") {
      if config.rooms.isEmpty {
        Button("Start with six editable rooms") { station.edit { $0.rooms = Self.demo } }
      }
      TextField("Room name", text: $name)
      HStack {
        Stepper("Floor \(floor+1)", value: $floor, in: 0...5)
        Picker("Position", selection: $tile) {
          ForEach(0..<9, id: \.self) { i in Text("Row \(i/3+1) · Column \(i%3+1)").tag(i) }
        }.fixedSize()
        let conflict = config.rooms.contains {
          $0.floor == floor && $0.column == tile % 3 && $0.row == tile / 3
        }
        Button("Add room") {
          station.edit {
            $0.rooms.append(HomeZone(name: roomName, floor: floor, column: tile % 3, row: tile / 3))
          }
          name = ""
        }.disabled(roomName.isEmpty || conflict || config.rooms.contains { $0.name == roomName })
        if conflict { Text("Occupied").foregroundStyle(gold) }
      }
      DisclosureGroup("Edit rooms") {
        ForEach(config.rooms) { zone in
          HStack {
            Text(zone.name)
            Text("F\(zone.floor+1) · \(zone.row+1),\(zone.column+1)").foregroundStyle(steel)
            Spacer()
            Button("Use name and position above") {
              station.edit { p in
                guard let i = p.rooms.firstIndex(where: { $0.id == zone.id }) else { return }
                p.rooms[i] = HomeZone(
                  id: zone.id, name: roomName, floor: floor, column: tile % 3, row: tile / 3)
              }
            }.disabled(
              roomName.isEmpty
                || config.rooms.contains {
                  $0.id != zone.id
                    && ($0.name == roomName
                      || ($0.floor == floor && $0.column == tile % 3 && $0.row == tile / 3))
                })
            Button("Remove") { toRemove = zone }
          }
        }
      }
    }.confirmationDialog(
      "Remove this room and its display assignments?",
      isPresented: Binding(get: { toRemove != nil }, set: { if !$0 { toRemove = nil } }),
      presenting: toRemove
    ) { z in
      Button("Remove from Jobdeck", role: .destructive) { station.edit { $0.remove(z.id) } }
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
