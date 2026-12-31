import Foundation

// Scan only new bytes. An unterminated line must not grow without bound.
struct LocalFrames {
  private var pending = Data()
  private let limit: Int
  init(limit: Int = 32 * 1024 * 1024) { self.limit = limit }
  mutating func append(_ bytes: Data, emit: (Data) throws -> Void) throws {
    var rest = bytes
    while !rest.isEmpty {
      let end = rest.firstIndex(of: 10) ?? rest.endIndex
      let piece = rest[..<end]
      guard piece.count <= limit - pending.count else { throw CocoaError(.fileReadTooLarge) }
      pending.append(piece)
      if end == rest.endIndex { return }
      try emit(pending)
      pending = Data()
      rest = rest[rest.index(after: end)...]
    }
  }
}

// The conversation models cache verified journals. Keep each in a dedicated
// child of Jobdeck, with an immutable account and no network control server.
@MainActor
final class LocalChannel {
  private let slot: Int
  private var process: Process?
  var running: Bool { process?.isRunning == true }
  private var writer: FileHandle?
  private let writes = DispatchQueue(label: "local.jobdeck.requests")
  private var waiting = [String: CheckedContinuation<Any, Error>]()
  init(_ slot: Int) { self.slot = slot }

  private func connect() throws {
    guard process == nil else { return }
    let service = Process()
    let input = Pipe()
    let output = Pipe()
    guard
      let adapter = Bundle.main.url(
        forResource: slot == 4 ? "learner" : "communication", withExtension: "py")
    else {
      throw Engine.failure("Jobdeck is missing the WhatsApp adapter.")
    }
    service.executableURL =
      slot == 4
      ? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(
        ".local/share/mac-job-dashboard/learning/env/bin/python")
      : FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(
        ".local/share/mac-job-dashboard/integrations/env/bin/python")
    service.arguments = ["-I", "-B", "-u", adapter.path, String(slot)]
    service.environment = [
      "HOME": FileManager.default.homeDirectoryForCurrentUser.path,
      "PATH": "/usr/bin:/bin:/usr/sbin:/sbin:/opt/homebrew/bin:/usr/local/bin",
      "USER": NSUserName(), "LOGNAME": NSUserName(), "LANG": "en_US.UTF-8",
      "TMPDIR": NSTemporaryDirectory(),
    ]
    service.currentDirectoryURL = FileManager.default.homeDirectoryForCurrentUser
    service.standardInput = input
    service.standardOutput = output
    service.standardError = FileHandle.nullDevice
    try service.run()
    process = service
    writer = input.fileHandleForWriting
    let source = output.fileHandleForReading
    DispatchQueue.global(qos: .userInitiated).async { [weak self] in
      defer {
        try? source.close()
        DispatchQueue.main.async { self?.disconnected(service) }
      }
      var frames = LocalFrames()
      do {
        while true {
          let part = source.availableData
          if part.isEmpty { return }
          try frames.append(part) { line in
            guard let packet = try JSONSerialization.jsonObject(with: line) as? [String: Any],
              let id = packet["id"] as? String
            else { throw CocoaError(.fileReadCorruptFile) }
            DispatchQueue.main.async { self?.receive(id, packet) }
          }
        }
      } catch { return }
    }
  }

  private func disconnected(_ task: Process) {
    guard process === task else { return }
    process = nil
    writer = nil
    let pending = waiting
    waiting.removeAll()
    for waiter in pending.values {
      waiter.resume(
        throwing: Engine.failure(
          "WhatsApp controls unavailable. Check the local assistant installation. Verify any pending action before trying again."
        ))
    }
  }

  private func receive(_ id: String, _ packet: [String: Any]) {
    guard let waiter = waiting.removeValue(forKey: id) else { return }
    if let reason = packet["error"] as? String {
      waiter.resume(throwing: Engine.failure(reason))
    } else {
      waiter.resume(returning: packet["value"] ?? NSNull())
    }
  }

  func request(_ path: String, body: String? = nil) async throws -> Any {
    try connect()
    guard let writer, let service = process else { throw Engine.failure("Connection unavailable.") }
    let id = UUID().uuidString
    var input = ["path": path, "method": body == nil ? "GET" : "POST", "id": id]
    input["body"] = body
    let line = try JSONEncoder().encode(input) + Data([10])
    return try await withCheckedThrowingContinuation { waiter in
      waiting[id] = waiter
      writes.async { [weak self] in
        do { try writer.write(contentsOf: line) } catch {
          DispatchQueue.main.async { self?.disconnected(service) }
        }
      }
      // Never retry a command when its outcome is unknown.
      DispatchQueue.main.asyncAfter(deadline: .now() + (body == nil ? 45 : 360)) { [weak self] in
        self?.waiting.removeValue(forKey: id)?.resume(
          throwing: Engine.failure(
            "Response timed out. Verify the current state before trying again."))
      }
    }
  }
}

struct DailyUsage: Decodable {
  let records, incoming, outgoing, sent, capped, used, limit, contactLimit: Int
  let zone, day: String
  var remaining: Int { max(0, limit - used) }
  var fraction: Double { min(1, Double(remaining) / Double(max(limit, 1))) }
  var quotaLabel: String { "\(remaining.formatted()) / \(limit.formatted())" }
  var city: String {
    String(zone.split(separator: "/").last ?? "").replacingOccurrences(of: "_", with: " ")
  }
  func current(at date: Date) -> Bool {
    guard let tz = TimeZone(identifier: zone) else { return false }
    let c = Calendar(identifier: .gregorian).dateComponents(in: tz, from: date)
    return day == String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
  }
}

struct AccountHealth: Decodable {
  let slot, contacts: Int
  let ending, away: String
  let connected, verified, running, paused: Bool
  let latency: Int?
  var needsOwner, beforeHolds, afterHolds, safeguards: Int?
  let usage: DailyUsage?
  var today: DailyUsage? { usage.flatMap { $0.current(at: Date()) ? $0 : nil } }
  var operational: Bool { connected && verified && running && !paused }
  var stateLabel: String {
    if !connected { return "Disconnected" }
    if !verified { return "Check link" }
    if !running { return "Stopped" }
    return paused ? "Paused" : "Running"
  }
}
struct QueueHealth: Decodable {
  var queueProtocol: Int?
  let armed, count: Int
  let enabled, paused: Bool
  let tick: Double?
}

enum Pane: String, CaseIterable, Identifiable {
  case overview = "Status"
  case chats = "Conversations"
  case recap = "Catch-up"
  case away = "Sassy"
  case pair = "Bridge"
  case queue = "Schedules"
  case accounts = "Accounts"
  var id: String { rawValue }
  var path: String {
    switch self {
    case .away: return "/away"
    case .pair: return "/pair"
    case .accounts: return "/accounts"
    default: return "/"
    }
  }
  var icon: String {
    switch self {
    case .overview: return "waveform.path.ecg"
    case .chats: return "bubble.left.and.bubble.right"
    case .recap: return "text.bubble"
    case .away: return "moon.stars"
    case .pair: return "link"
    case .queue: return "calendar"
    case .accounts: return "person.2"
    }
  }
}

@MainActor
final class Communications: ObservableObject {
  private let pipes = [1: LocalChannel(1), 2: LocalChannel(2), 3: LocalChannel(3)]
  @Published var composer: ComposeTarget?
  var recapIntent: RecapIntent?
  @Published var pane: Pane = .overview
  @Published var slot = 1
  @Published var account = [Int: AccountHealth]()
  @Published var queue: QueueHealth?
  @Published var errors = [Int: String]()
  @Published var revision = UUID()
  @Published var contact: String?
  @Published var preview: String?
  @Published var formError: String?
  @Published var checking = false
  private(set) var lastCheck = Date.distantPast
  var receipt: ((String) -> Void)?
  var workerCount: Int { pipes.values.filter { $0.running }.count }
  var controlEvent: ((String) -> Void)?
  var updated: ((Communications) -> Void)?
  @Published var pausing = false
  var source: Int { pane == .queue ? 3 : pane == .accounts ? 1 : slot }
  func open(_ target: Pane, _ owner: Int? = nil, contact: String? = nil) {
    if let owner, [1, 2].contains(owner) { slot = owner }
    composer = nil
    recapIntent = nil
    self.contact = contact
    preview = nil
    formError = nil
    pane = target
    revision = UUID()
  }
  func check(minimumAge: TimeInterval = 0) async {
    if minimumAge > 0, (0..<minimumAge).contains(Date().timeIntervalSince(lastCheck)) { return }
    #if JOBDECK_SCREENSHOTS
      return
    #else
      guard !checking else { return }
      checking = true
      defer {
        checking = false
        lastCheck = Date()
        updated?(self)
      }
      await withTaskGroup(of: Void.self) { group in
        for slot in 1...3 {
          group.addTask { await self.refresh(slot) }
        }
      }
    #endif
  }
  private func refresh(_ key: Int) async {
    do {
      let reply = try await request(key, "/api/summary")
      let data = try JSONSerialization.data(withJSONObject: reply)
      if key == 3 {
        queue = try JSONDecoder().decode(QueueHealth.self, from: data)
      } else {
        account[key] = try JSONDecoder().decode(AccountHealth.self, from: data)
      }
      errors[key] = nil
    } catch {
      errors[key] = error.localizedDescription
      account[key] = nil
      if key == 3 { queue = nil }
    }
  }
  private var reviewingDelivery = false
  func request(_ key: Int, _ path: String, body: String? = nil) async throws -> Any {
    let delivery = ["/api/arm", "/api/control/send_web_draft", "/native/compose/send"].contains(path) && body != nil
    if delivery {
      guard !reviewingDelivery else { throw Engine.failure("Another delivery is in review. Refresh first.") }
      reviewingDelivery = true
    }
    defer { if delivery { reviewingDelivery = false } }
    var target = key
    if key != 3 && path == "/api/control/request_account_contact", let body {
      struct ContactTarget: Decodable { let slot: Int }
      target = try JSONDecoder().decode(ContactTarget.self, from: Data(body.utf8)).slot
      guard [1, 2].contains(target) else { throw Engine.failure("Invalid account.") }
    }
    guard let channel = pipes[target] else { throw Engine.failure("Workspace unavailable.") }
    do {
      let value = try await channel.request(path, body: body)
      if body != nil {
        let verb = path.split(separator: "/").last.map(String.init) ?? ""
        let event =
          ["pause", "resume", "start", "stop", "draft", "cancel", "arm", "edit"].contains(verb)
          ? verb
          : verb.contains("draft")
            ? (verb.contains("send") ? "send" : "draft")
            : verb.contains("contact")
              ? "contact"
              : verb.contains("away") ? "away" : key == 3 ? "schedule" : "whatsapp control"
        controlEvent?(event)
        receipt?(event)
      }
      return value
    } catch {
      if body != nil { controlEvent?(key == 3 ? "schedule error" : "whatsapp error") }
      throw error
    }
  }
}

extension Communications {
  static func targets(_ command: PhoneCommand) -> [Int] {
    switch command {
    case .replies: return [1, 2]
    case .schedules: return [3]
    case .both: return [1, 2, 3]
    default: return []
    }
  }
  func pause(_ command: PhoneCommand, refreshAfter: Bool = true) async -> String {
    guard !pausing else { return "Pause already in progress" }
    pausing = true
    defer { pausing = false }
    var results = [String]()
    await withTaskGroup(of: String.self) { group in
      for key in Self.targets(command) {
        group.addTask {
          let name = key == 3 ? "Schedules" : "Account \(key)"
          do {
            let output =
              try await self.request(
                key, key == 3 ? "/api/pause" : "/api/control/pause",
                body: key == 3 ? #"{"paused":true}"# : "{}") as? [String: Any]
            let ok =
              key == 3 ? output?["ok"] as? Bool == true : output?["status"] as? String == "paused"
            if ok { return name + " paused" }
          } catch {}
          return name + " unconfirmed · verify locally"
        }
      }
      for await result in group { results.append(result) }
    }
    if refreshAfter {
      Task {
        while checking {
          do { try await Task.sleep(for: .milliseconds(200)) } catch { return }
        }
        await check()
      }
    }
    return results.sorted().joined(separator: " · ") + ". In-flight actions may finish."
  }
}
