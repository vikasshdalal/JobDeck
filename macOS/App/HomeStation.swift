import Foundation
import LocalAuthentication
import Security
import SwiftUI

// Single device-local Keychain item. Bind the address inside the protected
// payload as well, so an edited preferences file cannot redirect a secret.
struct HubCredential: Codable {
  let origin: String
  let token: String
  func client(for address: String) throws -> HomeBridge {
    guard try HomeBridge.origin(address).absoluteString == origin else { throw URLError(.badURL) }
    return try HomeBridge(address: origin, secret: token)
  }
}
actor HomeKeychain {
  static let shared = HomeKeychain()
  private var query: [String: Any] {
    [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: "local.jobdeck.home-assistant",
      kSecAttrAccount as String: "verified-hub",
      kSecAttrSynchronizable as String: false,
    ]
  }
  func read(_ origin: String) throws -> HomeBridge {
    var q = query
    q[kSecReturnData as String] = true
    q[kSecMatchLimit as String] = kSecMatchLimitOne
    var result: CFTypeRef?
    guard SecItemCopyMatching(q as CFDictionary, &result) == errSecSuccess,
      let bytes = result as? Data
    else { throw URLError(.userAuthenticationRequired) }
    return try JSONDecoder().decode(HubCredential.self, from: bytes).client(for: origin)
  }
  func save(_ value: HubCredential) -> Bool {
    guard let data = try? JSONEncoder().encode(value) else { return false }
    var add = query
    add[kSecAttrLabel as String] = "Jobdeck · Home Assistant"
    add[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
    add[kSecValueData as String] = data
    let result = SecItemAdd(add as CFDictionary, nil)
    if result == errSecDuplicateItem {
      return SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        == errSecSuccess
    }
    return result == errSecSuccess
  }
  func clear() -> Bool {
    let result = SecItemDelete(query as CFDictionary)
    return result == errSecSuccess || result == errSecItemNotFound
  }
}

struct HomeBridge {
  let root: URL
  private let token: String
  func remember() async -> Bool {
    await HomeKeychain.shared.save(HubCredential(origin: root.absoluteString, token: token))
  }
  static let local = "http://127.0.0.1:8123"
  static func origin(_ address: String) throws -> URL {
    let text = address.trimmingCharacters(in: .whitespacesAndNewlines)
    guard var c = URLComponents(string: text), let host = c.host?.lowercased(),
      c.user == nil, c.password == nil, c.query == nil, c.fragment == nil,
      ["", "/"].contains(c.path), !text.contains("%"), !text.contains("\\"),
      host.range(of: #"^[a-z0-9][a-z0-9.-]*$"#, options: .regularExpression) != nil,
      (1...65535).contains(c.port ?? 443),
      c.scheme == "https" || (c.scheme == "http" && ["127.0.0.1", "localhost"].contains(host))
    else {
      throw Engine.failure(
        "Use your server’s trusted HTTPS address or HTTP on this Mac’s loopback only. No paths, query strings or credentials."
      )
    }
    c.path = ""
    c.host = host
    if c.port == (c.scheme == "https" ? 443 : 80) { c.port = nil }
    guard let root = c.url else { throw URLError(.badURL) }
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
  func list(extras: Set<String>) async throws -> HomeCatalog {
    try HomeCatalog.decode(try await fetch("states"), extras: extras)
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
  @Published private(set) var insights = HomeInsights()
  @Published private(set) var extraCandidates = [HousePoint]()
  @Published private(set) var omitted = [String: Int]()
  @Published private(set) var directLights = [String: String]()
  @Published private(set) var proposal: HomeProposal?
  @Published private(set) var voiceCamera: HousePoint?
  private var recall: HomeRecall?
  private var proposedByVoice = false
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
  private var rememberAfterVerification = false
  @Published private(set) var keychainNotice = ""
  @Published private(set) var checkingKeychain = false
  private var operation: Task<Void, Never>?
  private var version = UUID()
  private var auth: LAContext?
  private var allowUntil = Date.distantPast
  private var lastAttempt = Date.distantPast
  var preferences: HomePreferences { model?.controls.state.dwelling ?? HomePreferences() }
  var acceptsRoom: Bool { Date() < allowUntil }
  func start(_ model: Dashboard) {
    self.model = model
    let bootID = version
    Task { [weak self] in
      await Task.yield()
      if let self, self.version == bootID, self.preferences.autoReconnect == true,
        self.preferences.server == self.preferences.rememberedHub
      {
        self.reconnect()
      }
    }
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
  func connect(_ address: String, _ token: String, remember: Bool = false) {
    guard !connected, !busy, !checkingKeychain, !CareMonitor.isHidden else { return }
    do {
      let client = try HomeBridge(address: address, secret: token)
      begin(client, remember: remember)
    } catch { status = error.localizedDescription }
  }
  private func begin(_ client: HomeBridge, remember: Bool) {
    clearSession()
    keychainNotice = ""
    rememberAfterVerification = remember
    bridge = client
    connected = true
    status = "Checking server…"
    refresh()
  }
  func reconnect() {
    guard let address = preferences.rememberedHub, !connected, !busy, !checkingKeychain,
      !CareMonitor.isHidden, model?.controls.issue.isEmpty == true
    else { return }
    let key = version
    checkingKeychain = true
    keychainNotice = "Opening the saved hub in Keychain…"
    Task {
      let saved = try? await HomeKeychain.shared.read(address)
      checkingKeychain = false
      guard key == version, !CareMonitor.isHidden, preferences.rememberedHub == address else {
        return
      }
      guard let saved else {
        keychainNotice =
          "Keychain unavailable. Retry when unlocked or enter a new token. Your settings are intact."
        return
      }
      begin(saved, remember: false)
      usingSaved = true
    }
  }
  private var usingSaved = false
  func forget(alsoMappings: Bool) {
    guard !connected, !checkingKeychain, !CareMonitor.isHidden else { return }
    disconnect()
    let key = version
    let hasKey = preferences.rememberedHub != nil
    checkingKeychain = true
    Task {
      let removed = hasKey ? await HomeKeychain.shared.clear() : true
      checkingKeychain = false
      guard key == version, !CareMonitor.isHidden else { return }
      guard removed else {
        keychainNotice = "Keychain removal failed. Retry when unlocked."
        return
      }
      edit { p in
        p.rememberedHub = nil
        p.autoReconnect = nil
        if alsoMappings { p.forgetHubs() }
      }
      keychainNotice =
        alsoMappings
        ? "Hubs and assignments removed. Rooms kept." : "Token removed. Device assignments kept."
    }
  }
  func disconnect() {
    clearSession()
    // An explicit disconnect or emergency pause must survive relaunch, even
    // when the privacy cover blocks ordinary edits.
    if let controls = model?.controls, controls.state.dwelling?.autoReconnect == true {
      controls.state.dwelling?.autoReconnect = false
      controls.save()
    }
  }
  private func clearSession() {
    rememberAfterVerification = false
    usingSaved = false
    keychainNotice = ""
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
    resetPilot()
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
    resetPilot()
    clearRoom()
    enabled = []
    auth?.invalidate()
    if busy || checkingKeychain { clearSession() }
  }
  func edit(_ block: (inout HomePreferences) -> Void) {
    guard let controls = model?.controls, controls.issue.isEmpty, !CareMonitor.isHidden else {
      return
    }
    var p = preferences
    block(&p)
    if let id = video.entity, p.assigned[id] != preferences.assigned[id] { video.stop() }
    if p.pilot?.reviewed != preferences.pilot?.reviewed || p.assigned != preferences.assigned
      || p.server != preferences.server
    {
      proposal = nil
      recall = nil
      directLights = directLights.filter { p.setup.reviewed[$0.key] == $0.value }
      if p.server != preferences.server { directLights.removeAll() }
    }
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
        let catalog = try await client.list(extras: preferences.setup.extra)
        let list = catalog.points
        let rows = list.filter { $0.domain != "camera" }
        guard version == id else { return }
        let ids = list.map(\.id).sorted()
        let saveToken = rememberAfterVerification
        rememberAfterVerification = false
        var stored = false
        if saveToken && model?.controls.issue.isEmpty == true {
          checkingKeychain = true
          stored = await client.remember()
          checkingKeychain = false
          guard version == id, !CareMonitor.isHidden else { return }
          keychainNotice =
            stored
            ? "Saved in Keychain · reconnect on launch"
            : "Connected for this session. Keychain could not save the token."
          usingSaved = stored
        }
        if preferences.server != client.root.absoluteString || preferences.devices != ids || stored
          || (preferences.autoReconnect == true) != usingSaved
        {
          edit { p in
            p.switchHub(client.root.absoluteString)
            p.devices = ids
            if stored { p.rememberedHub = client.root.absoluteString }
            p.autoReconnect = usingSaved
          }
        }
        cameras = list.filter { $0.domain == "camera" }
        if let id = video.entity, !cameras.contains(where: { $0.id == id && !$0.unknown }) {
          video.stop()
        }
        points = rows
        stamp = Date()
        failed = false
        extraCandidates = catalog.candidates
        omitted = catalog.omitted
        directLights = directLights.filter { id, binding in
          rows.contains { $0.id == id && !$0.unknown && preferences.binding($0) == binding }
        }
        journal.observe(rows, config: preferences, now: .now)
        let meeting =
          model?.day.plan?.meetings.contains { $0.busy && $0.slot.contains(Date()) } == true
        let prior = insights.suggested
        insights.observe(rows, config: preferences, now: .now, meeting: meeting, away: away != nil)
        if !insights.suggested.subtracting(prior).isEmpty, model?.flight.locked == false {
          model?.flight.record("Home scene ready for review",group:"Home")
        }
        status = "\(rows.count) readings · \(cameras.count) cameras · updates every 30 seconds"
      } catch {
        guard version == id else { return }
        video.stop()
        if (error as? URLError)?.code == .userAuthenticationRequired {
          disconnect()
          status =
            "Authorization rejected. Check the account or replace the token in Sources. Saved devices are intact."
          return
        }
        failed = true
        resetPilot()
        enabled = []
        status =
          "No current readings. Verify the address, HTTPS trust and network. Retry or disconnect."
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

// Session grants never come from a transcript, a scene file or the learner.
extension HomeStation {
  private func resetPilot() {
    voiceCamera = nil
    proposal = nil
    recall = nil
    directLights = [:]
    insights = HomeInsights()
    extraCandidates = []
    omitted = [:]
  }
  func clearVoiceContext() {
    if voiceCamera != nil { video.stop() }
    voiceCamera = nil
    recall = nil
    proposal = nil
  }
  func dismissScene(_ id: UUID) { insights.suggested.remove(id) }
  func cancelReview() { proposal = nil }
  func revoke(_ id: String) {
    directLights[id] = nil
    proposal = nil
    recall = nil
  }
  private var pilotReady: Bool {
    connected && fresh(.now) && model?.flight.locked == false && NSApp.isActive
      && model?.controls.issue.isEmpty == true && model?.care.covered == false
      && bridge?.root.absoluteString == preferences.server
  }
  func enableLight(_ p: HousePoint) {
    guard pilotReady, !busy, let model, points.contains(p), p.domain == "light", !p.unknown,
      preferences.setup.reviewed[p.id] == preferences.binding(p)
    else { return }
    let binding = preferences.binding(p)
    let id = version
    let local = LAContext()
    local.localizedFallbackTitle = ""
    auth = local
    busy = true
    operation = Task {
      defer {
        if version == id {
          auth = nil
          busy = false
        }
      }
      do {
        guard
          try await local.evaluatePolicy(
            .deviceOwnerAuthenticationWithBiometrics,
            localizedReason:
              "Allow direct voice power for this noncritical light until disconnect: " + p.id),
          id == version, pilotReady, preferences.binding(p) == binding,
          preferences.setup.reviewed[p.id] == binding,
          points.contains(p)
        else { return }
        directLights[p.id] = binding
        model.controls.note("Session light voice permission approved", "Home Assistant")
        receipt = "Direct voice enabled for one light this session."
      } catch { if version == id { receipt = "Light permission not granted." } }
    }
  }
  func prepare(_ intent: HomeIntent, directVoice: Bool = false, spoken: Bool = false) -> LiveAnswer
  {
    proposal = nil
    receipt = ""
    guard pilotReady else {
      return .init("Check the hub connection, privacy and Home lock in Smart Home.", "home")
    }
    let router = HomeRouter(config: preferences, rows: inventory, session: version, recall: recall)
    recall = nil
    do {
      if case .status(let target) = intent {
        let found = try router.match(target, domains: ["light"])
        recall = HomeRecall(
          targets: Dictionary(uniqueKeysWithValues: found.map { ($0.id, preferences.binding($0)) }),
          expiry: Date().addingTimeInterval(25))
        let spoken =
          "\(found.filter{$0.state=="on"}.count) on, \(found.filter{$0.state=="off"}.count) off, \(found.filter(\.unknown).count) unavailable."
        return .init(
          spoken + "\n"
            + found.prefix(8).map { $0.label + " · " + $0.reading }.joined(separator: "\n"), "home",
          speak: spoken)
      }
      let plan = try router.proposal(intent)
      if plan.direct(directLights, microphone: directVoice) {
        guard !busy else { return .init("A device check is running. Please ask again.", "home") }
        run(plan, direct: true, spoken: spoken)
        return .init("Checking the approved lights…", "home", speak: "")
      }
      proposedByVoice = spoken
      proposal = plan
      return .init("Review the target and authenticate on this Mac.", "home")
    } catch {
      recall = nil
      return .init(error.localizedDescription, "home")
    }
  }
  func approve(_ item: HomeProposal, spoken: Bool) {
    guard proposal?.id == item.id, !busy else { return }
    proposal = nil
    run(item, direct: false, spoken: spoken && proposedByVoice)
  }
  private func valid(_ plan: HomeProposal, direct: Bool) -> Bool {
    guard plan.session == version, pilotReady, plan.validAge,
      plan.scene.map({ preferences.setup.scenes.contains($0) }) ?? true,
      !direct || plan.direct(directLights, microphone: true)
    else { return false }
    return plan.bindings.allSatisfy { id, binding in
      preferences.setup.reviewed[id] == binding
        && inventory.contains { $0.id == id && !$0.unknown && preferences.binding($0) == binding }
    }
  }
  private func run(_ plan: HomeProposal, direct: Bool, spoken: Bool) {
    guard let client = bridge, !busy, valid(plan, direct: direct) else {
      receipt = "Expired or unavailable. Review again."
      return
    }
    let id = version
    let local = LAContext()
    local.localizedFallbackTitle = ""
    auth = local
    busy = true
    receipt = direct ? "Verifying light state…" : "Waiting for biometric approval…"
    operation = Task {
      var verified = 0
      var submitted = false
      defer {
        if id == version {
          busy = false
          auth = nil
          if spoken && NSApp.isActive && !CareMonitor.isHidden
            && UserDefaults.standard.object(forKey: "briefing.speakAnswers") as? Bool != false
            && model?.pulse.voice.active == false
          {
            model?.reply.say(receipt)
          }
          if plan.camera == nil { refresh() }
        }
      }
      do {
        if !direct {
          let reason =
            plan.camera == nil
            ? "Approve \(plan.changes.count) reviewed home action(s)"
            : "View the selected camera on this Mac"
          guard
            try await local.evaluatePolicy(
              .deviceOwnerAuthenticationWithBiometrics, localizedReason: reason)
          else { throw CancellationError() }
        }
        guard valid(plan, direct: direct) else { throw CancellationError() }
        if let camera = plan.camera {
          guard cameras.contains(camera), preferences.assigned[camera.id] != nil else {
            throw CancellationError()
          }
          voiceCamera = camera
          viewCamera(camera.id, still: plan.still)
          receipt = "Opening the camera preview on screen."
          return
        }
        // A scene is a sequence of individual operations. A failure stops the remainder.
        try await plan.apply(
          valid: { valid(plan, direct: direct) && points.contains($0.point) },
          read: { point in
            guard id == version else { throw CancellationError() }
            let result = try await client.read(point)
            guard id == version else { throw CancellationError() }
            return result
          },
          send: { command in
            enabled.remove(command.point.id)
            model?.controls.note(
              direct ? "Approved light voice request" : "Reviewed home action", "Home Assistant")
            guard valid(plan, direct: direct) else { throw CancellationError() }
            submitted = true
            try await client.request(command)
            try await Task.sleep(for: .seconds(2))
          },
          verified: { verified += 1; submitted = false })
        if let scene = plan.scene { dismissScene(scene.id) }
        if plan.scene == nil
          && plan.changes.allSatisfy({ ["switch", "light"].contains($0.point.domain) })
        {
          recall = HomeRecall(targets: plan.bindings, expiry: Date().addingTimeInterval(25))
        }
        receipt = verified == 1 ? "Device change verified." : "\(verified) changes verified."
        model?.controls.note(receipt, "Home Assistant")
      } catch {
        guard id == version else { return }
        recall = nil
        receipt =
          "Stopped. \(verified) verified. "
          + (submitted ? "Check the device before retrying." : "No further requests sent.")
        model?.controls.note(receipt, "Home Assistant")
      }
    }
  }
}
