import Foundation

// H13–H24. Persist names and reviewed recipes, never pending grants or sensor history.
struct HomeSetup: Codable {
  var aliases = [String: String]()
  var reviewed = [String: String]()
  var scenes = [HomeScene]()
  var extra = Set<String>()
  var seen = Set<String>()
}
struct HomeScene: Codable, Identifiable, Equatable {
  enum Trigger: String, CaseIterable, Codable {
    case manual = "Manual"
    case time = "Time of day"
    case rain = "Rain or snow"
    case occupied = "Room occupied"
    case vacant = "Room empty"
    case meeting = "Meeting in progress"
  }
  var id = UUID()
  var name: String
  var actions: [String: String]
  var trigger = Trigger.manual
  var minute = 0
  var room: UUID?
  func matches(_ rows: [HousePoint], config: HomePreferences, now: Date, meeting: Bool) -> Bool {
    switch trigger {
    case .manual: return false
    case .time:
      return Calendar.current.component(.hour, from: now) * 60
        + Calendar.current.component(.minute, from: now) == minute
    case .rain:
      return rows.contains {
        $0.domain == "weather"
          && ["rainy", "pouring", "snowy", "snowy-rainy", "lightning-rainy"].contains($0.state)
      }
    case .meeting: return meeting
    case .occupied, .vacant:
      guard let room else { return false }
      let sensors = rows.filter {
        config.assigned[$0.id] == room && ["occupancy", "presence"].contains($0.kind)
      }
      if trigger == .occupied { return sensors.contains { $0.state == "on" } }
      return !sensors.isEmpty && sensors.allSatisfy { $0.state == "off" }
    }
  }
}

struct HomeCatalog {
  var points: [HousePoint]
  var candidates: [HousePoint] = []
  var omitted = [String: Int]()
  static func decode(_ data: Data, extras: Set<String>) throws -> Self {
    guard let raw = try JSONSerialization.jsonObject(with: data) as? [[String: Any]],
      raw.count <= 50000
    else { throw URLError(.cannotParseResponse) }
    var result = Self(points: [])
    var seen = Set<String>()
    for row in raw {
      guard let id = row["entity_id"] as? String, id.utf8.count <= 180,
        id.range(of: #"^[a-z_]+\.[a-z0-9_]+$"#, options: .regularExpression) != nil,
        seen.insert(id).inserted
      else { continue }
      if let p = HousePoint.parse(row, cameras: true) {
        result.points.append(p)
        continue
      }
      let domain = String(id.prefix(while: { $0 != "." }))
      // Permit manual read-only import of simple numeric or binary signals only.
      if let s = row["state"] as? String, s.count < 40,
        domain == "sensor" && Double(s).map({ $0.isFinite && abs($0) < 1e12 }) == true
          || domain == "binary_sensor" && ["on", "off"].contains(s)
      {
        let point = HousePoint(id: id, label: id, kind: "custom", state: s)
        if extras.contains(id) {
          result.points.append(point)
        } else {
          result.candidates.append(point)
        }
      } else {
        result.omitted[domain, default: 0] += 1
      }
    }
    result.points.sort { $0.label.localizedStandardCompare($1.label) == .orderedAscending }
    return result
  }
}

struct HomeInsights {
  struct Watt {
    let date: Date
    let value: Double
  }
  var samples = [String: [Watt]]()
  var alerts = [String]()
  var matching = Set<UUID>()
  var suggested = Set<UUID>()
  var costs = [String]()
  var last: Date?
  mutating func observe(
    _ rows: [HousePoint], config: HomePreferences, now: Date, meeting: Bool, away: Bool
  ) {
    if let last, !(0...100).contains(now.timeIntervalSince(last)) { samples.removeAll() }
    last = now
    alerts = []
    costs = []
    let grouped = Dictionary(grouping: rows) { config.assigned[$0.id] }
    let meters = rows.filter { $0.watts != nil }.prefix(100)
    let ids = Set(meters.map(\.id))
    samples = samples.filter { ids.contains($0.key) }
    for p in meters {
      guard let watts = p.watts, (0...1e7).contains(watts) else { continue }
      var h = samples[p.id, default: []].filter { now.timeIntervalSince($0.date) <= 3600 }
      if h.last.map({ now.timeIntervalSince($0.date) >= 15 }) ?? true {
        h.append(Watt(date: now, value: watts))
      }
      samples[p.id] = h
      guard h.count >= 3, let first = h.first, let end = h.last,
        end.date.timeIntervalSince(first.date) >= 50
      else { continue }
      let integral = zip(h, h.dropFirst()).reduce(0.0) {
        $0 + ($1.0.value + $1.1.value) * 0.5 * $1.1.date.timeIntervalSince($1.0.date)
      }
      let mean = integral / end.date.timeIntervalSince(first.date)
      let kWh = mean * 24 / 1000
      let fee =
        config.tariff > 0 ? String(format: " · projected cost %.2f", kWh * config.tariff) : ""
      costs.append(
        p.label
          + String(
            format: " · %.0f W average over %.0f min · %.2f kWh / 24h", mean,
            end.date.timeIntervalSince(first.date) / 60, kWh) + fee)
      if h.count >= 8 {
        let normal = h.dropLast(2).map(\.value).sorted()
        let median = normal[normal.count / 2]
        if h.suffix(2).allSatisfy({ $0.value > max(150, median * 2.5) }) {
          alerts.append(p.label + " · sustained draw above the recent baseline")
        }
      }
      if let room = config.assigned[p.id], let members = grouped[room] {
        let occupancy = members.filter { ["presence", "occupancy"].contains($0.kind) }
        if !occupancy.isEmpty && occupancy.allSatisfy({ $0.state == "off" })
          && h.suffix(3).allSatisfy({ $0.value >= 50 })
        {
          alerts.append(p.label + " · possible waste, at least 50 W while the room reports empty")
        }
      }
    }
    for p in rows where !p.unknown {
      if away && p.active && (p.opening || ["motion", "occupancy", "lock"].contains(p.kind)) {
        alerts.append(p.label + " · activity or access while marked away")
      }
      if p.powered && p.active, let changed = p.changed,
        now.timeIntervalSince(changed) >= Double(max(1, config.longOn)) * 60
      {
        alerts.append(p.label + " · long-running load, check if still needed")
      }
    }
    let active = Set(
      config.setup.scenes.filter { $0.matches(rows, config: config, now: now, meeting: meeting) }
        .map(\.id))
    suggested.formIntersection(active)
    suggested.formUnion(active.subtracting(matching))
    matching = active
  }
}

extension HomePreferences {
  var setup: HomeSetup {
    get { pilot ?? HomeSetup() }
    set { pilot = newValue }
  }
  func binding(_ p: HousePoint) -> String {
    // Any label, room or alias change invalidates approval for the old target.
    [
      p.id, p.label, assigned[p.id]?.uuidString ?? "",
      rooms.first { $0.id == assigned[p.id] }?.name ?? "", setup.aliases[p.id] ?? "",
    ].map { "\($0.utf8.count)#" + $0 }.joined()
  }
}

struct HomeRecall {
  let targets: [String: String]
  let expiry: Date
}
struct HomeProposal: Identifiable {
  let id = UUID()
  let session: UUID
  let created: Date
  let bindings: [String: String]
  let changes: [HomeCommand]
  let camera: HousePoint?
  let still: Bool
  let scene: HomeScene?
  var validAge: Bool { (0..<60).contains(Date().timeIntervalSince(created)) }
  var detail: String {
    if let camera {
      return (still ? "Snapshot" : "Watch for up to 60 seconds") + " · " + camera.label + " · "
        + camera.id
    }
    return changes.map {
      $0.title + " · " + $0.point.label + " · " + $0.point.id + " · " + $0.point.reading
    }.joined(separator: "\n")
  }
  // Check and verify each step separately. The caller owns biometric approval and session revocation.
  @MainActor func apply(
    valid: (HomeCommand) -> Bool, read: (HousePoint) async throws -> HousePoint,
    send: (HomeCommand) async throws -> Void, verified: () -> Void
  ) async throws {
    guard camera == nil, !changes.isEmpty else { throw CancellationError() }
    for command in changes {
      try Task.checkCancellation()
      guard valid(command), try await read(command.point) == command.point, valid(command)
      else { throw CancellationError() }
      try await send(command)
      try Task.checkCancellation()
      guard command.verifies(try await read(command.point)) else { throw CancellationError() }
      verified()
    }
  }
  func direct(_ grants: [String: String], microphone: Bool) -> Bool {
    microphone && scene == nil && camera == nil && !changes.isEmpty
      && changes.allSatisfy {
        $0.point.domain == "light" && ["turn_on", "turn_off"].contains($0.service)
          && grants[$0.point.id] != nil && grants[$0.point.id] == bindings[$0.point.id]
      }
  }
}
enum HomeIntent: Equatable {
  case power(String, Bool)
  case pause(String)
  case dock(String)
  case camera(String, Bool)
  case scene(String)
  case status(String)
  static func key(_ s: String) -> String { Conversation.words(s).joined(separator: " ") }
  static func parse(_ raw: String) -> Self? {
    var s = key(raw)
    for prefix in ["could you ", "can you ", "please "] where s.hasPrefix(prefix) {
      s = String(s.dropFirst(prefix.count))
    }
    for suffix in [" please", " too"] where s.hasSuffix(suffix) {
      s = String(s.dropLast(suffix.count))
    }
    func target(_ s: String) -> String {
      for prefix in ["the ", "my "] where s.hasPrefix(prefix) {
        return String(s.dropFirst(prefix.count))
      }
      return s
    }
    for verb in ["turn ", "switch ", "power "] where s.hasPrefix(verb) {
      let rest = String(s.dropFirst(verb.count))
      for state in ["on", "off"] {
        if rest.hasPrefix(state + " ") {
          return .power(target(String(rest.dropFirst(state.count + 1))), state == "on")
        }
        if rest.hasSuffix(" " + state) {
          return .power(target(String(rest.dropLast(state.count + 1))), state == "on")
        }
      }
    }
    for prefix in ["activate scene ", "run scene ", "start scene ", "scene "]
    where s.hasPrefix(prefix) { return .scene(target(String(s.dropFirst(prefix.count)))) }
    if s.hasPrefix("pause ")
      && ![
        "pause focus", "pause my focus", "pause focus session", "pause briefing", "pause the timer",
        "pause timer",
      ].contains(s)
    {
      return .pause(target(String(s.dropFirst(6))))
    }
    if s.hasPrefix("dock ") { return .dock(target(String(s.dropFirst(5)))) }
    if s.hasPrefix("send ") {
      for suffix in [
        " back to its dock", " back to dock", " back to the dock", " to the dock", " to dock",
        " home", " back to base",
      ] where s.hasSuffix(suffix) {
        return .dock(target(String(s.dropFirst(5).dropLast(suffix.count))))
      }
    }
    for prefix in ["show me ", "show ", "watch ", "snapshot of ", "open "]
    where s.hasPrefix(prefix) && s.contains("camera") {
      return .camera(target(String(s.dropFirst(prefix.count))), prefix == "snapshot of ")
    }
    for prefix in ["status of ", "check "] where s.hasPrefix(prefix) && s.hasSuffix(" lights") {
      return .status(target(String(s.dropFirst(prefix.count))))
    }
    return nil
  }
}

struct HomeRouter {
  let config: HomePreferences
  let rows: [HousePoint]
  let session: UUID
  var now = Date()
  var recall: HomeRecall?
  func names(_ p: HousePoint) -> Set<String> {
    var keys = Set(
      [p.label, config.setup.aliases[p.id] ?? "", String(p.id.split(separator: ".").last ?? "")]
        .map(HomeIntent.key))
    keys.remove("")
    if let room = config.rooms.first(where: { $0.id == config.assigned[p.id] }) {
      let prefix = HomeIntent.key(room.name) + " "
      keys.formUnion(keys.map { prefix + $0 })
      keys.insert(prefix + p.domain.replacingOccurrences(of: "_", with: " "))
    }
    if p.domain == "camera" { keys.formUnion(keys.map { $0 + " camera" }) }
    if p.domain == "light" { keys.formUnion(keys.map { $0 + " light" }) }
    if p.domain == "vacuum" { keys.formUnion(["robot", "vacuum", "robot vacuum"]) }
    if p.domain == "media_player" { keys.insert("speaker") }
    return keys
  }
  func match(_ q: String, domains: Set<String>) throws -> [HousePoint] {
    let candidates = rows.filter { domains.contains($0.domain) }
    if ["those", "them", "it", "that", "those lights"].contains(q) && domains.contains("light") {
      guard let recall, recall.expiry > now else {
        throw Engine.failure("Name the device again. The previous selection expired.")
      }
      let group = candidates.filter { recall.targets[$0.id] == config.binding($0) }
      guard !group.isEmpty, group.count == recall.targets.count else {
        throw Engine.failure("The previous devices changed. Name them again.")
      }
      return group
    }
    let exact = candidates.filter { names($0).contains(q) }
    if q.hasSuffix(" lights"), domains.contains("light") {
      let rooms = config.rooms.filter { HomeIntent.key($0.name) == String(q.dropLast(7)) }
      if rooms.count == 1 {
        let ids = config.assigned.filter { $0.value == rooms[0].id && $0.key.hasPrefix("light.") }
          .keys
        let group = candidates.filter { ids.contains($0.id) }
        guard !group.isEmpty, group.count == ids.count, exact.allSatisfy({ ids.contains($0.id) })
        else { throw Engine.failure("Check room assignments and availability first.") }
        return group
      }
      if rooms.count > 1 {
        throw Engine.failure("That room name is ambiguous. Use a unique alias.")
      }
    }
    guard exact.count == 1 else {
      throw Engine.failure(
        exact.isEmpty
          ? "No exact device match. Set an alias in Smart Home → Pilot."
          : "More than one match. Use a unique room or device alias.")
    }
    return exact
  }
  func proposal(_ intent: HomeIntent) throws -> HomeProposal {
    var requests = [String: String]()
    var scene: HomeScene?
    var camera: HousePoint?
    var still = false
    switch intent {
    case .scene(let name):
      let scenes = config.setup.scenes.filter { HomeIntent.key($0.name) == name }
      guard scenes.count == 1 else { throw Engine.failure("Check the scene name in Pilot.") }
      scene = scenes[0]
      requests = scenes[0].actions
    case .camera(let name, let picture):
      let p = try match(name, domains: ["camera"])[0]
      guard config.assigned[p.id] != nil else {
        throw Engine.failure("Assign this camera to a room first.")
      }
      still = picture
      camera = p
      requests[p.id] = "camera"
    case .power(let name, let on):
      for p in try match(name, domains: ["light", "switch"]) {
        requests[p.id] = on ? "turn_on" : "turn_off"
      }
    case .pause(let name):
      let p = try match(name, domains: ["vacuum", "media_player"])[0]
      requests[p.id] = p.domain == "vacuum" ? "pause" : "media_pause"
    case .dock(let name): requests[try match(name, domains: ["vacuum"])[0].id] = "return_to_base"
    case .status: throw Engine.failure("Read only")
    }
    guard (1...8).contains(requests.count) else {
      throw Engine.failure("Choose one to eight supported devices.")
    }
    var bindings = [String: String]()
    var changes = [HomeCommand]()
    for (id, service) in requests.sorted(by: { $0.key < $1.key }) {
      guard let p = rows.first(where: { $0.id == id }), !p.unknown,
        config.setup.reviewed[id] == config.binding(p)
      else {
        throw Engine.failure(
          "Check availability and enable every target in Smart Home → Pilot first.")
      }
      bindings[id] = config.binding(p)
      if camera == p { continue }
      if ["switch", "light"].contains(p.domain)
        && ((service == "turn_on" && p.state == "on")
          || (service == "turn_off" && p.state == "off"))
      {
        continue
      }
      guard let command = HomeCommand.options(p).first(where: { $0.service == service }) else {
        throw Engine.failure("Action unavailable for the current device state.")
      }
      changes.append(command)
    }
    guard camera != nil || !changes.isEmpty else {
      throw Engine.failure("Already in the requested state. No change needed.")
    }
    return HomeProposal(
      session: session, created: now, bindings: bindings, changes: changes, camera: camera,
      still: still, scene: scene)
  }
}
