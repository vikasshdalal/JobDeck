import Foundation

struct HomeZone: Codable, Identifiable, Equatable {
  var id = UUID()
  var name: String
  var floor = 0
  var column = 0
  var row = 0
  var footprint: CGRect?
  var area: CGRect {
    if let r = footprint, r.width >= 0.03, r.height >= 0.03,
      CGRect(x: 0, y: 0, width: 1, height: 1).contains(r)
    {
      return r
    }
    return CGRect(
      x: Double(column) / 3 + 0.01, y: Double(row) / 3 + 0.01, width: 0.313, height: 0.313)
  }
}
struct HomeService: Codable, Identifiable {
  var id = UUID()
  var title: String
  var due: Date
  var interval: Int
  var done: Date?
}
// Mapping data is isolated per hub. No measurements or credentials are included.
struct HomeMapping: Codable {
  var assigned: [String: UUID]
  var pins: [String: CGPoint]?
  var meter: String
  var appliances: [String: Double]
  var devices: [String]?
  var pilot: HomeSetup?
  mutating func remove(_ id: UUID) {
    assigned = assigned.filter { $0.value != id }
    pins = pins?.filter { assigned[$0.key] != nil }
  }
}

struct HomePreferences: Codable {
  var rooms = [HomeZone]()
  var assigned = [String: UUID]()
  var services = [HomeService]()
  var manual = [String]()
  var tariff = 0.0
  var meter = ""
  var office: UUID?
  var server = ""
  var appliances = [String: Double]()
  var longOn = 120
  var plans: [Int: FloorReference]?
  var pins: [String: CGPoint]?
  var rememberedHub: String?
  var autoReconnect: Bool?
  var otherHubs: [String: HomeMapping]?
  var devices: [String]?
  var pilot: HomeSetup?
  var savedIDs: [String] { Set(devices ?? []).union(assigned.keys).sorted() }

  static func hubID(_ address: String) -> String {
    guard let root = try? HomeBridge.origin(address) else { return address }
    var url = URLComponents(url: root, resolvingAgainstBaseURL: false)!
    if url.scheme == "http" && url.host == "localhost" { url.host = "127.0.0.1" }
    return url.string ?? address
  }
  mutating func switchHub(_ address: String) {
    let oldID = Self.hubID(server)
    let nextID = Self.hubID(address)
    if !server.isEmpty && nextID != oldID {
      if otherHubs == nil { otherHubs = [:] }
      otherHubs?[oldID] = HomeMapping(
        assigned: assigned, pins: pins, meter: meter, appliances: appliances, devices: devices, pilot: pilot)
      let saved = otherHubs?.removeValue(forKey: nextID)
      assigned = saved?.assigned ?? [:]
      pins = saved?.pins
      appliances = saved?.appliances ?? [:]
      meter = saved?.meter ?? ""
      devices = saved?.devices
      pilot = saved?.pilot
    }
    server = address
  }
  mutating func forgetHubs() {
    rememberedHub = nil
    autoReconnect = nil
    server = ""
    assigned = [:]
    pins = nil
    appliances = [:]
    meter = ""
    devices = nil
    pilot = nil
    otherHubs = nil
  }
  mutating func assign(_ entity: String, to room: UUID?) {
    if assigned[entity] != room { pins?[entity] = nil; pilot?.reviewed[entity] = nil }
    assigned[entity] = room
  }
  mutating func remove(_ id: UUID) {
    rooms.removeAll { $0.id == id }
    if let keys = otherHubs?.keys { for key in keys { otherHubs?[key]?.remove(id) } }
    assigned = assigned.filter { $0.value != id }
    pins = pins?.filter { assigned[$0.key] != nil }
    if office == id { office = nil }
  }
  mutating func complete(_ id: UUID, at now: Date) {
    guard let i = services.firstIndex(where: { $0.id == id }) else { return }
    services[i].done = now
    if services[i].interval > 0 {
      services[i].due =
        Calendar.current.date(byAdding: .day, value: services[i].interval, to: now) ?? now
    }
  }
}

struct HousePoint: Identifiable, Equatable {
  var id, label, kind, state: String
  var unit = ""
  var changed: Date? = nil
  var confirmed: Date? = nil
  var number: Double? {
    guard let x = Double(state), x.isFinite, abs(x) < 1e12 else { return nil }
    return x
  }
  var domain: String { String(id.prefix(while: { $0 != "." })) }
  var isClimate: Bool {
    [
      "temperature", "humidity", "carbon_dioxide", "pm25", "aqi", "illuminance", "carbon_monoxide",
      "weather",
    ].contains(kind)
  }
  var isSecurity: Bool {
    [
      "door", "window", "opening", "garage_door", "cover", "lock", "motion", "occupancy",
      "presence",
      "moisture", "leak", "smoke", "gas", "tamper", "event", "safety", "carbon_monoxide",
    ].contains(kind)
  }
  var unknown: Bool { ["unavailable", "unknown", "none", ""].contains(state) }
  var active: Bool {
    [
      "on", "open", "opening", "unlocked", "cleaning", "playing", "returning", "error", "problem",
      "home", "jammed",
    ].contains(state)
  }
  var watts: Double? {
    guard kind == "power", let x = number, ["W", "kW"].contains(unit) else { return nil }
    return x * (unit == "kW" ? 1000 : 1)
  }
  var kWh: Double? {
    guard kind == "energy", let x = number, x >= 0, ["Wh", "kWh"].contains(unit) else { return nil }
    return x / (unit == "Wh" ? 1000 : 1)
  }
  static func instant(_ s: String?) -> Date? {
    guard let s else { return nil }
    let f = ISO8601DateFormatter()
    f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    return f.date(from: s) ?? ISO8601DateFormatter().date(from: s)
  }
  func recentEvent(_ now: Date) -> Bool {
    kind == "event"
      && Self.instant(state).map { (0...300).contains(now.timeIntervalSince($0)) } == true
  }
  var opening: Bool { ["door", "window", "garage_door", "opening", "cover"].contains(kind) }
  var powered: Bool { ["switch", "light", "fan", "outlet"].contains(kind) }
  var reading: String {
    if unknown { return "Unavailable" }
    if kind == "event" {
      return Self.instant(state)?.formatted(date: .abbreviated, time: .shortened) ?? "No event time"
    }
    if domain == "binary_sensor" && kind == "lock" && ["on", "off"].contains(state) {
      return active ? "Unlocked" : "Locked"
    }
    if opening && ["on", "off"].contains(state) {
      return active ? "Open" : "Closed"
    }
    if let n = number { return n.formatted(.number.precision(.fractionLength(0...2))) + " " + unit }
    return state.replacingOccurrences(of: "_", with: " ").capitalized
  }
  func issue(_ now: Date, minutes: Int) -> String? {
    guard !unknown else { return nil }
    if recentEvent(now) { return "Recent event" }
    if isSecurity && (active || state == "closing" || state == "locking" || state == "unlocking")
      && !["motion", "occupancy", "presence", "event"].contains(kind)
    {
      return reading
    }
    if kind == "battery", let x = number, x <= 20 { return "Low battery" }
    if kind == "vacuum" && state == "error" { return "Check robot" }
    if ["light", "switch", "outlet"].contains(kind), active, let changed,
      now.timeIntervalSince(changed) >= Double(minutes) * 60
    {
      return "On at least \(minutes) min"
    }
    return nil
  }
  // Decode only a narrow projection. Media metadata, location, URLs, attributes
  // containing access tokens never enter the model. Camera metadata is opt-in.
  static func parse(_ raw: [String: Any], cameras: Bool = false) -> HousePoint? {
    guard let id = raw["entity_id"] as? String, id.utf8.count <= 180,
      id.range(of: #"^[a-z_]+\.[a-z0-9_]+$"#, options: .regularExpression) != nil,
      let value = raw["state"] as? String, value.count < 80
    else { return nil }
    let attr = raw["attributes"] as? [String: Any] ?? [:]
    let domain = String(id.prefix(while: { $0 != "." }))
    let kind: String
    switch domain {
    case "sensor", "binary_sensor":
      guard let c = attr["device_class"] as? String,
        [
          "power", "energy", "battery", "temperature", "humidity", "carbon_dioxide",
          "carbon_monoxide",
          "pm25", "aqi", "illuminance", "door", "window", "opening", "garage_door", "occupancy",
          "presence", "motion",
          "moisture", "smoke", "safety", "gas", "tamper", "running", "problem", "vibration",
          "sound", "plug", "lock", "leak",
        ].contains(c)
      else { return nil }
      kind = c
    case "event":
      guard
        ["doorbell", "motion"].contains(attr["device_class"] as? String ?? "")
          || ["doorbell", "motion", "ding"].contains(where: id.contains)
      else { return nil }
      kind = domain
    case "climate":
      let name = String(
        ((attr["friendly_name"] as? String) ?? id).components(separatedBy: .controlCharacters)
          .joined(separator: " ").prefix(80))
      let n = attr["current_temperature"] as? Double
      let available = !["unknown", "unavailable"].contains(value) && n?.isFinite == true
      let unit = attr["temperature_unit"] as? String ?? "°"
      return .init(
        id: id, label: name, kind: "temperature", state: available ? String(n ?? 0) : "unavailable",
        unit: ["°C", "°F"].contains(unit) ? unit : "°",
        changed: instant(raw["last_changed"] as? String),
        confirmed: instant(raw["last_updated"] as? String))
    case "camera" where cameras: kind = domain
    case "cover":
      let c = attr["device_class"] as? String ?? ""
      kind =
        ["door", "garage", "gate", "window"].contains(c)
        ? (c == "window" ? "window" : "door") : "cover"
    case "switch", "light", "fan", "vacuum", "media_player", "lock", "weather": kind = domain
    default: return nil
    }
    let label = String(
      ((attr["friendly_name"] as? String) ?? id).components(separatedBy: .controlCharacters).joined(
        separator: " "
      ).prefix(80))
    let unit = String((attr["unit_of_measurement"] as? String ?? "").prefix(12))
    if domain == "sensor" && !["unknown", "unavailable"].contains(value) {
      guard let x = Double(value), x.isFinite, abs(x) < 1e12 else { return nil }
    }
    if domain != "sensor" && domain != "event"
      && value.range(of: #"^[a-z0-9_-]+$"#, options: .regularExpression) == nil
    {
      return nil
    }
    return .init(
      id: id, label: label, kind: kind, state: value, unit: unit,
      changed: instant(raw["last_changed"] as? String),
      confirmed: instant(raw["last_updated"] as? String))
  }
  static func decode(_ data: Data, cameras: Bool = false) throws -> [HousePoint] {
    guard let rows = try JSONSerialization.jsonObject(with: data) as? [[String: Any]],
      rows.count <= 50000
    else {
      throw URLError(.cannotParseResponse)
    }
    var ids = Set<String>()
    return rows.compactMap { parse($0, cameras: cameras) }.filter { ids.insert($0.id).inserted }
      .sorted {
        $0.label.localizedStandardCompare($1.label) == .orderedAscending
      }
  }
  static func apple(_ room: RoomPacket) -> [HousePoint] {
    room.items.enumerated().map { i, v in
      let units = [
        "temperature": "°C", "humidity": "%", "battery": "%", "carbon_dioxide": "ppm",
        "illuminance": "lx",
      ]
      let unit = units[v.kind] ?? ""
      return HousePoint(
        id: "pocket.\(i)", label: v.label, kind: v.kind,
        state: unit.isEmpty ? (v.value == 1 ? "on" : "off") : String(v.value), unit: unit,
        confirmed: room.date)
    }
  }
}

struct HomeJournal {
  struct Event: Identifiable {
    let id = UUID()
    let time: Date, title: String
  }
  struct Cycle {
    var start: Date?
    var samples = 0
    var low = 0
  }
  var events = [Event]()
  var cycles = [String: Cycle]()
  var meterID = ""
  var baseline: Double?
  var current: Double?
  var since: Date?
  var peak: Double?
  var previous = [String: HousePoint]()
  var last = Date.distantPast
  var delta: Double? {
    guard let baseline, let current, current >= baseline else { return nil }
    return current - baseline
  }
  mutating func log(_ message: String, _ now: Date) {
    events.insert(Event(time: now, title: message), at: 0)
    events = Array(events.prefix(80))
  }
  mutating func observe(_ points: [HousePoint], config: HomePreferences, now: Date) {
    let gap = !(0...100).contains(now.timeIntervalSince(last))
    if gap {
      cycles.removeAll()
      previous.removeAll()
    }
    if meterID != config.meter {
      meterID = config.meter
      current = nil
      baseline = nil
      since = nil
      peak = nil
    }
    current = nil
    if let meter = points.first(where: { $0.id == meterID }) {
      if let x = meter.kWh {
        if baseline == nil || x < (previous[meterID]?.kWh ?? baseline ?? x) {
          baseline = x
          since = now
        }
        current = x
      }
      if let x = meter.watts { peak = max(peak ?? x, x) }
    }
    let keys = Set(points.map(\.id))
    cycles = cycles.filter { keys.contains($0.key) && config.appliances[$0.key] != nil }
    for p in points {
      if let old = previous[p.id], old.state != p.state {
        if p.kind == "vacuum" && old.state == "cleaning"
          && ["returning", "docked"].contains(p.state)
        {
          log("\(p.label) · Cleaning stopped, \(p.reading)", now)
        } else if p.isSecurity
          || ["light", "switch", "vacuum", "media_player", "running"].contains(p.kind)
        {
          log(p.label + " · " + p.reading, now)
        }
      }
      guard let limit = config.appliances[p.id], limit > 0, let watts = p.watts else {
        cycles[p.id] = nil
        continue
      }
      var c = cycles[p.id] ?? Cycle()
      if watts >= limit {
        if c.start == nil { c.start = now }
        c.samples += 1
        c.low = 0
      } else if let start = c.start {
        c.low += 1
        if c.low >= 3 {
          if c.samples >= 3 && now.timeIntervalSince(start) >= 120 {
            log(p.label + " · Possible cycle finished after three low readings", now)
          }
          c = Cycle()
        }
      }
      cycles[p.id] = c
    }
    previous = Dictionary(uniqueKeysWithValues: points.map { ($0.id, $0) })
    last = now
  }
}

struct HomeCommand: Identifiable {
  let id = UUID()
  let point: HousePoint
  let service, expected: String
  let date = Date()
  static func options(_ p: HousePoint) -> [HomeCommand] {
    guard p.domain == p.kind else { return [] }
    switch (p.domain, p.state) {
    case ("light", "on"), ("switch", "on"):
      return [.init(point: p, service: "turn_off", expected: "off")]
    case ("light", "off"), ("switch", "off"):
      return [.init(point: p, service: "turn_on", expected: "on")]
    case ("vacuum", "cleaning"):
      return [
        .init(point: p, service: "pause", expected: "paused"),
        .init(point: p, service: "return_to_base", expected: "returning"),
      ]
    case ("vacuum", "paused"):
      return [.init(point: p, service: "return_to_base", expected: "returning")]
    case ("media_player", "playing"):
      return [.init(point: p, service: "media_pause", expected: "paused")]
    default: return []
    }
  }
  func verifies(_ result: HousePoint) -> Bool {
    result.id == point.id
      && (result.state == expected || (expected == "returning" && result.state == "docked"))
  }
  var title: String { service.replacingOccurrences(of: "_", with: " ").capitalized }
}
