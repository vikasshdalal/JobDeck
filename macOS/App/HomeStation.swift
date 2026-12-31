import Foundation
import LocalAuthentication
import SwiftUI

struct HomeBridge {
  let root: URL
  private let token: String
  static let local = "http://127.0.0.1:8123"
  static func origin(_ address: String) throws -> URL {
    let text = address.trimmingCharacters(in: .whitespacesAndNewlines)
    guard let c = URLComponents(string: text), let host = c.host?.lowercased(),
      c.user == nil, c.password == nil, c.query == nil, c.fragment == nil,
      ["", "/"].contains(c.path), !text.contains("%"), !text.contains("\\"),
      host.range(of: #"^[a-z0-9][a-z0-9.-]*$"#, options: .regularExpression) != nil,
      (1...65535).contains(c.port ?? 443), let root = c.url,
      c.scheme == "https" || (c.scheme == "http" && ["127.0.0.1", "localhost"].contains(host))
    else {
      throw Engine.failure(
        "Use your server’s trusted HTTPS address or HTTP on this Mac’s loopback only. No paths, query strings or credentials."
      )
    }
    return root
  }
  init(address: String, secret: String) throws {
    let root = try Self.origin(address)
    let token = secret.trimmingCharacters(in: .whitespacesAndNewlines)
    guard (16...4096).contains(token.utf8.count), token.utf8.allSatisfy({ (33...126).contains($0) })
    else {
      throw Engine.failure("Enter a Home Assistant access token. Never use your vendor password.")
    }
    self.root = root
    self.token = token
  }
  private func fetch(_ path: String, entity: String? = nil) async throws -> Data {
    let config = URLSessionConfiguration.ephemeral
    config.urlCredentialStorage = nil
    config.httpCookieStorage = nil
    config.urlCache = nil
    let session = URLSession(configuration: config, delegate: ProviderHTTP(), delegateQueue: nil)
    defer { session.invalidateAndCancel() }
    var req = URLRequest(
      url: root.appendingPathComponent("api/" + path), cachePolicy: .reloadIgnoringLocalCacheData,
      timeoutInterval: 12)
    req.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
    if let entity {
      req.httpMethod = "POST"
      req.httpBody = try JSONEncoder().encode(["entity_id": entity])
      req.setValue("application/json", forHTTPHeaderField: "Content-Type")
    }
    let (bytes, response) = try await session.bytes(for: req)
    if let code = (response as? HTTPURLResponse)?.statusCode, [401, 403].contains(code) {
      throw URLError(.userAuthenticationRequired)
    }
    guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
      response.expectedContentLength < 12_000_000
    else { throw URLError(.badServerResponse) }
    var data = Data()
    for try await b in bytes {
      if data.count >= 12_000_000 { throw URLError(.dataLengthExceedsMaximum) }
      data.append(b)
    }
    return data
  }
  func list() async throws -> [HousePoint] {
    try HousePoint.decode(try await fetch("states"), cameras: true)
  }
  func cameraRequest(_ id: String, still: Bool) throws -> URLRequest {
    guard id.range(of: #"^camera\.[a-z0-9_]+$"#, options: .regularExpression) != nil,
      id.count <= 180
    else { throw URLError(.badURL) }
    let path = still ? "api/camera_proxy/" : "api/camera_proxy_stream/"
    var req = URLRequest(
      url: root.appendingPathComponent(path + id), cachePolicy: .reloadIgnoringLocalCacheData,
      timeoutInterval: 15)
    req.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
    return req
  }
  func read(_ point: HousePoint) async throws -> HousePoint {
    let data = try await fetch("states/" + point.id)
    guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any],
      let row = HousePoint.parse(obj), row.id == point.id
    else { throw URLError(.cannotParseResponse) }
    return row
  }
  func request(_ change: HomeCommand) async throws {
    guard
      HomeCommand.options(change.point).contains(where: {
        $0.service == change.service && $0.expected == change.expected
      })
    else {
      throw URLError(.unsupportedURL)
    }
    _ = try await fetch(
      "services/" + change.point.domain + "/" + change.service, entity: change.point.id)
  }
}

@MainActor final class HomeStation: ObservableObject {
  weak var model: Dashboard?
  @Published private(set) var points = [HousePoint]()
  @Published private(set) var stamp: Date?
  @Published private(set) var room: RoomPacket?
  @Published private(set) var roomUntil = Date.distantPast
  @Published private(set) var connected = false
  @Published private(set) var busy = false
  @Published private(set) var journal = HomeJournal()
  @Published private(set) var status = "Connect Home Assistant or share a room from Pocket."
  @Published private(set) var receipt = ""
  @Published private(set) var away: Date?
  @Published private(set) var awayState = [String: String]()
  @Published private(set) var enabled = Set<String>()
  @Published private(set) var failed = false
  @Published private(set) var cameras = [HousePoint]()
  var inventory: [HousePoint] { points + cameras }
  let video = RoomCamera()
  func viewCamera(_ id: String, still: Bool) {
    guard fresh(.now), connected, let bridge,
      cameras.contains(where: { $0.id == id && !$0.unknown }),
      preferences.assigned[id] != nil, let request = try? bridge.cameraRequest(id, still: still)
    else {
      video.stop()
      return
    }
    video.begin(request, id: id, still: still)
  }
  private var bridge: HomeBridge?
  private var operation: Task<Void, Never>?
  private var version = UUID()
  private var auth: LAContext?
  private var allowUntil = Date.distantPast
  private var lastAttempt = Date.distantPast
  var preferences: HomePreferences { model?.controls.state.dwelling ?? HomePreferences() }
  var acceptsRoom: Bool { Date() < allowUntil }
  func start(_ model: Dashboard) {
    self.model = model
    Task { [weak self] in
      while !Task.isCancelled {
        try? await Task.sleep(for: .seconds(5))
        guard let self else { return }
        if self.room != nil && !self.hasRoom(Date()) { self.clearRoom() }
        if CareMonitor.isHidden { continue }
        if self.connected && Date().timeIntervalSince(self.lastAttempt) >= (self.failed ? 90 : 30) {
          self.refresh()
        }
      }
    }
  }
  func fresh(_ now: Date) -> Bool {
    !CareMonitor.isHidden && !failed
      && stamp.map { (0...90).contains(now.timeIntervalSince($0)) } == true
  }
  func hasRoom(_ now: Date) -> Bool {
    guard let room else { return false }
    return (-10..<300).contains(now.timeIntervalSince(room.date))
  }
  func allowRoom() {
    guard !CareMonitor.isHidden else { return }
    room = nil
    allowUntil = Date().addingTimeInterval(300)
    roomUntil = allowUntil
  }
  func clearRoom() {
    room = nil
    allowUntil = .distantPast
    roomUntil = .distantPast
  }
  func receive(_ packet: RoomPacket) -> Bool {
    guard acceptsRoom, !CareMonitor.isHidden, packet.valid(at: .now) else { return false }
    allowUntil = .distantPast
    room = packet
    roomUntil = packet.date.addingTimeInterval(300)
    return true
  }
  func connect(_ address: String, _ token: String) {
    guard !busy, !CareMonitor.isHidden else { return }
    do {
      let client = try HomeBridge(address: address, secret: token)
      disconnect()
      bridge = client
      connected = true
      status = "Checking server…"
      refresh()
    } catch { status = error.localizedDescription }
  }
  func disconnect() {
    if busy && auth != nil {
      receipt = "Request interrupted. Verify device status before retrying."
    }
    version = UUID()
    auth?.invalidate()
    auth = nil
    operation?.cancel()
    operation = nil
    model?.flight.presence = ""
    video.stop()
    cameras = []
    bridge = nil
    points = []
    journal = HomeJournal()
    enabled = []
    connected = false
    busy = false
    stamp = nil
    failed = false
    clearRoom()
    away = nil
    awayState = [:]
    status = "Disconnected. Current readings and session token cleared."
  }
  func hide() {
    video.stop()
    clearRoom()
    enabled = []
    auth?.invalidate()
    if busy { disconnect() }
  }
  func edit(_ block: (inout HomePreferences) -> Void) {
    guard let controls = model?.controls, controls.issue.isEmpty, !CareMonitor.isHidden else {
      return
    }
    var p = preferences
    block(&p)
    if let id = video.entity, p.assigned[id] != preferences.assigned[id] { video.stop() }
    controls.state.dwelling = p
    controls.save()
  }
  func refresh() {
    guard let client = bridge, !busy, !CareMonitor.isHidden else { return }
    let id = version
    busy = true
    lastAttempt = Date()
    operation = Task {
      do {
        let list = try await client.list()
        let rows = list.filter { $0.domain != "camera" }
        guard version == id else { return }
        if preferences.server != client.root.absoluteString {
          edit { p in
            p.server = client.root.absoluteString
            p.assigned = [:]
            p.pins = nil
            p.appliances = [:]
            p.meter = ""
          }
        }
        cameras = list.filter { $0.domain == "camera" }
        if let id = video.entity, !cameras.contains(where: { $0.id == id && !$0.unknown }) {
          video.stop()
        }
        points = rows
        stamp = Date()
        failed = false
        journal.observe(rows, config: preferences, now: .now)
        status = "\(rows.count) readings · \(cameras.count) cameras · updates every 30 seconds"
      } catch {
        guard version == id else { return }
        video.stop()
        failed = true
        enabled = []
        status =
          (error as? URLError)?.code == .userAuthenticationRequired
          ? "Authorization rejected. Review the token and permissions."
          : "No current readings. Verify the address, HTTPS trust, network and token. Retry or disconnect."
      }
      busy = false
    }
  }
  func permit(_ p: HousePoint, _ on: Bool) {
    if model?.flight.locked == false && on && fresh(.now) && points.contains(p)
      && !HomeCommand.options(p).isEmpty
    {
      enabled.insert(p.id)
    } else {
      enabled.remove(p.id)
    }
  }
  func canSend(_ c: HomeCommand) -> Bool {
    model?.flight.locked == false
      && HomeCommand.options(c.point).contains(where: {
        $0.service == c.service && $0.expected == c.expected
      }) && fresh(.now) && enabled.contains(c.point.id) && points.contains(c.point)
      && (0..<60).contains(Date().timeIntervalSince(c.date))
      && model?.controls.issue.isEmpty == true
      && NSApp.isActive && !CareMonitor.isHidden
  }
  func execute(_ c: HomeCommand) {
    guard let client = bridge, !busy, canSend(c) else {
      receipt = "Expired or disabled. Review again."
      return
    }
    let id = version
    let local = LAContext()
    local.localizedFallbackTitle = ""
    guard local.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil) else {
      receipt = "Biometrics unavailable. Use manual device controls."
      return
    }
    auth = local
    busy = true
    receipt = "Waiting for biometric approval…"
    operation = Task {
      var submitted = false
      defer {
        if version == id {
          busy = false
          auth = nil
          refresh()
        }
      }
      do {
        guard
          try await local.evaluatePolicy(
            .deviceOwnerAuthenticationWithBiometrics,
            localizedReason: "Confirm " + c.title + " for " + c.point.id
          ),
          id == version, canSend(c), try await client.read(c.point) == c.point,
          id == version, canSend(c)
        else {
          if version == id { receipt = "Reading changed or expired. No request sent." }
          return
        }
        enabled.remove(c.point.id)
        submitted = true
        receipt = "Request submitted. Check the device before retrying if verification fails."
        model?.controls.note("Approved Home request · " + c.service, "Home Assistant")
        try await client.request(c)
        try await Task.sleep(for: .seconds(2))
        guard version == id else { return }
        let result = try await client.read(c.point)
        guard version == id else { return }
        receipt =
          c.verifies(result)
          ? "Verified · " + c.title : "Unconfirmed. Check the device before trying again."
        model?.controls.note(receipt, "Home Assistant")
      } catch {
        if version == id {
          receipt =
            submitted
            ? "Unconfirmed. Inspect the device before retrying."
            : "Cancelled or unable to verify. No action sent."
        }
      }
    }
  }
  func depart() {
    away = Date()
    awayState =
      fresh(.now)
      ? Dictionary(uniqueKeysWithValues: points.filter { !$0.unknown }.map { ($0.id, $0.state) })
      : [:]
  }
  func finishReturn() {
    away = nil
    awayState = [:]
  }
  func answer(_ q: String) -> LiveAnswer {
    let now = Date()
    guard !CareMonitor.isHidden else { return .init("Home is concealed.", "home") }
    var rows = fresh(now) ? points : []
    if let room, hasRoom(now) { rows += HousePoint.apple(room) }
    if q.contains("air") {
      rows = rows.filter(\.isClimate)
    } else if q.contains("robot") {
      rows = rows.filter { $0.kind == "vacuum" }
    } else if q.contains("windows") {
      rows = rows.filter { $0.kind == "window" }
    } else if q.contains("security") {
      rows = rows.filter(\.isSecurity)
    } else if q.contains("energy") {
      rows = rows.filter { $0.watts != nil || $0.kWh != nil }
    }
    let valid = rows.filter { !$0.unknown }
    guard !valid.isEmpty else {
      return .init(
        "No current readings for that question. Open Smart Home to check sources.", "home")
    }
    let review = valid.filter { $0.issue(now, minutes: preferences.longOn) != nil }.count
    var speech =
      "\(valid.count) home readings. \(review) need review. \(rows.count-valid.count) unavailable."
    if q.contains("robot") {
      speech =
        "\(valid.filter{$0.state=="cleaning"}.count) of \(valid.count) reporting robots are cleaning. \(rows.count-valid.count) unavailable."
    }
    if q.contains("windows") {
      speech =
        "\(valid.filter(\.active).count) of \(valid.count) reporting windows are open. \(rows.count-valid.count) unavailable."
    }
    if q.contains("energy"), let meter = valid.first(where: { $0.id == preferences.meter }) {
      speech = "Selected meter reads " + meter.reading
    }
    if q.contains("air"), let co2 = valid.first(where: { $0.kind == "carbon_dioxide" }) {
      speech = "First carbon dioxide sensor reads " + co2.reading
    }
    let detail = valid.prefix(8).map { $0.label + " · " + $0.reading }.joined(separator: "\n")
    return .init(speech + "\n" + detail, "home", speak: speech)
  }
}
