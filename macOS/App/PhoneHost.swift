import CoreImage.CIFilterBuiltins
import Network
import SwiftUI

@MainActor final class PhoneHost: ObservableObject {
  let session = PocketSession()
  @Published var routeAddress = ""
  @Published var routePort = "49764"
  @Published var direct = false
  weak var model: Dashboard?
  private var listener: NWListener?
  private var connections = [ObjectIdentifier: NWConnection]()
  private var expires: Date?
  @Published var code: String?
  @Published var enabled = false
  @Published var allowPause = false
  @Published var last: Date?
  @Published var health: PocketHealth?
  @Published var status = "Sharing off"
  func stop(_ message: String = "Sharing off") {
    model?.dwelling.clearRoom()
    session.reset()
    listener?.cancel()
    listener = nil
    for conn in connections.values { conn.cancel() }
    connections.removeAll()
    last = nil
    health = nil
    enabled = false
    allowPause = false
    code = nil
    status = message
    expires = nil
  }
  func resume() {
    guard let key = PairStore.read() else {
      status = "No accessible pairing. Choose Pair iPhone."
      return
    }
    start(key, pair: false)
  }
  func forget() {
    stop()
    status = PairStore.remove() ? "Pairing removed" : "Check Keychain access"
  }
  func start(_ key: LinkKey, pair: Bool) {
    stop()
    guard model?.controls.allowed(.pocket) == true else {
      status = "Sharing disabled in Policies."
      return
    }
    model?.controls.note("Pocket session requested", "Paired network · session-approved data")
    do {
      let parameters = key.parameters()
      let routed = direct && !pair
      if routed {
        guard let endpoint = PrivateRoute.endpoint(routeAddress, routePort) else {
          status = "Use a private IPv4 address and a port from 1024 to 65535."
          return
        }
        parameters.requiredLocalEndpoint = endpoint
        parameters.allowLocalEndpointReuse = true
      } else {
        parameters.prohibitedInterfaceTypes = [.cellular, .other]
        parameters.acceptLocalOnly = true
      }
      let server = try NWListener(using: parameters)
      listener = server
      if !routed { server.service = .init(name: key.name, type: LinkKey.service) }
      enabled = true
      status =
        pair ? "Scan within two minutes · keep this code private" : "Listening for paired iPhone"
      if routed { status = "Private connection · " + routeAddress + " · " + routePort }
      if pair {
        direct = false
        code = key.code
        expires = Date().addingTimeInterval(120)
        Task { [weak server] in
          try? await Task.sleep(for: .seconds(120))
          if let server, self.listener === server { self.stop("Code expired") }
        }
      }
      server.stateUpdateHandler = { [weak self, weak server] state in
        MainActor.assumeIsolated {
          guard let self, let server, self.listener === server else { return }
          if case .failed = state { self.stop("Sharing failed · check Local Network access") }
        }
      }
      server.newConnectionHandler = { [weak self, weak server] conn in
        MainActor.assumeIsolated {
          guard let self, let server, self.listener === server, self.connections.count < 5 else {
            conn.cancel()
            return
          }
          if routed {
            guard case .hostPort(.ipv4(let address), _) = conn.endpoint,
              PrivateRoute.valid(address.debugDescription)
            else {
              conn.cancel()
              return
            }
          }
          self.accept(conn, pair: pair, server: server)
        }
      }
      server.start(queue: .main)
      Task { [weak server] in
        while let server, self.listener === server {
          self.session.update()
          if self.session.beacon != nil, self.session.nearby.expired {
            self.session.beacon = nil
            self.session.nearby.stop()
            self.model?.care.conceal()
          }
          try? await Task.sleep(for: .seconds(2))
        }
      }
    } catch { stop("Unable to start local sharing") }
  }
  private func accept(_ conn: NWConnection, pair: Bool, server: NWListener) {
    let id = ObjectIdentifier(conn)
    connections[id] = conn
    conn.start(queue: .main)
    Task {
      try? await Task.sleep(for: .seconds(15))
      conn.cancel()
      connections[id] = nil
    }
    conn.receive(minimumIncompleteLength: 1, maximumLength: 1) { [weak self] data, _, _, error in
      MainActor.assumeIsolated {
        guard let self, self.listener === server, error == nil, let byte = data?.first,
          let request = PhoneCommand(rawValue: byte)
        else {
          conn.cancel()
          return
        }
        if pair {
          guard request == .pair, let expiry = self.expires, expiry > Date(), self.code != nil
          else {
            conn.cancel()
            return
          }
          self.code = nil
          let key = LinkKey()
          guard PairStore.store(key) else {
            self.stop("Could not save pairing to Keychain")
            return
          }
          self.respond(conn, Data(key.code.utf8)) {
            if self.listener === server { self.start(key, pair: false) }
          }
        } else if request != .pair, let model = self.model {
          if request == .parcel {
            self.readFile(conn, server: server, model: model)
            return
          }
          if request == .pocket {
            self.readPocket(conn, server: server, model: model)
            return
          }
          if request == .health {
            conn.receive(minimumIncompleteLength: 7, maximumLength: 7) { data, _, _, error in
              MainActor.assumeIsolated {
                guard self.listener === server, error == nil, let data,
                  let health = PocketHealth(data)
                else {
                  conn.cancel()
                  return
                }
                self.health = health
                self.last = Date()
                self.respond(conn, (try? JSONEncoder().encode(model.snapshot(nil))) ?? Data()) {}
              }
            }
            return
          }
          if request == .summary { self.health = nil }
          self.last = Date()
          Task { @MainActor in
            guard self.listener === server else { return }
            var result: String?
            if request != .summary {
              result =
                self.allowPause
                ? await model.communications.pause(request) : "Remote pause disabled on Mac"
              model.pulse.log("Companion", result ?? "Pause status unknown", true)
            }
            guard self.listener === server else { return }
            let snap = model.snapshot(result)
            self.respond(conn, (try? JSONEncoder().encode(snap)) ?? Data()) {}
          }
        } else {
          conn.cancel()
        }
      }
    }
  }
  private func readFile(_ conn: NWConnection, server: NWListener, model: Dashboard) {
    guard session.receiveID != nil, model.controls.allowed(.handoffFiles) else {
      conn.cancel()
      return
    }
    conn.receive(minimumIncompleteLength: 4, maximumLength: 4) { header, _, _, error in
      guard let header, header.count == 4, error == nil else {
        conn.cancel()
        return
      }
      let length = header.reduce(0) { $0 * 256 + Int($1) }
      guard (1...PocketFile.wireLimit).contains(length) else {
        conn.cancel()
        return
      }
      conn.receive(minimumIncompleteLength: length, maximumLength: length) { data, _, _, error in
        Task { @MainActor in
          guard self.listener === server, self.connections[ObjectIdentifier(conn)] === conn,
            error == nil,
            let data, data.count == length,
            let file = try? JSONDecoder().decode(PocketFile.self, from: data)
          else {
            conn.cancel()
            return
          }
          let ok = self.session.receive(file, model: model)
          let reply = model.snapshot(
            ok ? "File received for review on Mac." : "Transfer unavailable. Ask for a new offer.")
          self.respond(conn, (try? JSONEncoder().encode(reply)) ?? Data()) {}
        }
      }
    }
  }
  private func readPocket(_ conn: NWConnection, server: NWListener, model: Dashboard) {
    conn.receive(minimumIncompleteLength: 2, maximumLength: 2) { header, _, _, error in
      guard error == nil, let header, header.count == 2 else {
        conn.cancel()
        return
      }
      let count = Int(header.first!) * 256 + Int(header.last!)
      guard (1...2048).contains(count) else {
        conn.cancel()
        return
      }
      conn.receive(minimumIncompleteLength: count, maximumLength: count) { data, _, _, error in
        Task { @MainActor in
          guard self.listener === server, self.connections[ObjectIdentifier(conn)] === conn,
            error == nil, let data, data.count == count,
            let req = try? JSONDecoder().decode(PocketRequest.self, from: data)
          else {
            conn.cancel()
            return
          }
          self.last = Date()
          self.session.clientBuild = req.clientBuild
          if req.kind == .reviewCard {
            self.session.update()
            guard self.session.handoff, model.controls.allowed(.pocket), !CareMonitor.isHidden else {
              conn.cancel()
              return
            }
            var snapshot = model.snapshot(nil)
            let totals = model.reviewCounts()
            self.session.reviewBaseline = totals
            let counts = (1...2).map { slot -> String in
              let key = "Account \(slot) waiting for you"
              return key + " · " + (totals[key].map(String.init) ?? "unavailable")
            }
            let plan = self.session.morning ? "\n" + model.makePlan(model.horizon(at:.now)).brief : ""
            snapshot.reviewCard = (counts + ["Job issues · " + (snapshot.issues.map(String.init) ?? "—"),
              "Sentinel priorities · " + (snapshot.priority.map(String.init) ?? "—")]).joined(separator:"\n") + plan
            self.respond(conn,(try? JSONEncoder().encode(snapshot)) ?? Data()) {}
            return
          }
          if req.kind == .fetch, let file = self.session.outgoing, req.id == file.id,
            self.session.fileExpiry > Date(), model.controls.allowed(.handoffFiles),
            !CareMonitor.isHidden
          {
            self.session.outgoing = nil
            var reply = model.snapshot("Review your download before saving.")
            reply.download = file
            model.controls.note("Offered file handed to paired connection", "Paired Pocket")
            let encoder = JSONEncoder()
            encoder.outputFormatting = .withoutEscapingSlashes
            self.respond(conn, (try? encoder.encode(reply)) ?? Data()) {}
            return
          }
          let result = await self.session.handle(req, model: model)
          guard self.listener === server else { return }
          self.respond(conn, (try? JSONEncoder().encode(model.snapshot(result))) ?? Data()) {}
        }
      }
    }
  }
  private func respond(_ conn: NWConnection, _ data: Data, done: @escaping () -> Void) {
    conn.send(
      content: data, contentContext: .finalMessage, isComplete: true,
      completion: .contentProcessed { _ in
        MainActor.assumeIsolated {
          conn.cancel()
          self.connections[ObjectIdentifier(conn)] = nil
          done()
        }
      })
  }
}

extension Dashboard {
  func reviewCounts(now: Date = Date()) -> [String:Int] {
    var totals = [String:Int]()
    if refreshed.map({(0..<120).contains(now.timeIntervalSince($0))}) == true, warning == nil {
      totals["Job issues"] = active.filter(\.issue).count
    }
    if !sentinel.stale && !sentinel.state.paused { totals["Sentinel priorities"] = sentinel.priorities }
    if (0..<120).contains(now.timeIntervalSince(communications.lastCheck)) {
      for slot in 1...2 where communications.errors[slot] == nil {
        totals["Account \(slot) waiting for you"] = communications.account[slot]?.needsOwner
      }
    }
    return totals
  }
  func snapshot(_ result: String?) -> PhoneSummary {
    let m = pulse.reading
    let current = refreshed.map { Date().timeIntervalSince($0) < 120 } == true && warning == nil
    let recent = Date().timeIntervalSince(communications.lastCheck) < 120
    let values = (1...2).map { n in
      guard recent else { return "Waiting for fresh data" }
      guard let account = communications.account[n] else { return "Unavailable" }
      return account.stateLabel + (account.today.map { " · " + $0.quotaLabel + " left" } ?? "")
    }
    let queue =
      communications.queue.map {
        ($0.paused ? "Paused" : $0.enabled ? "Enabled" : "Disabled") + " · \($0.armed) armed"
      } ?? "Unavailable"
    var sharing = pulse.phone.enabled ? pulse.phone.session.access() : nil
    sharing?.macProtocol = 8
    sharing?.acceptsHome = dwelling.acceptsRoom && !CareMonitor.isHidden
    if pulse.phone.session.morning { sharing?.briefing = pulse.phone.session.brief(self) }
    return PhoneSummary(
      running: current ? active.filter(\.running).count : nil,
      issues: current ? active.filter(\.issue).count : nil,
      priority: sentinel.stale || sentinel.state.paused ? nil : sentinel.priorities,
      cpu: m.cpu, ram: m.memory, free: m.free, accounts: values,
      queue: recent ? queue : "Waiting for fresh data",
      result: result
        ?? (care.journal.pocket.map { Date().timeIntervalSince($0) < 86400 } == true
          ? "Maintenance report ready on Mac" : nil),
      routineDate: care.journal.pocket,
      access: sharing)
  }
}
struct PairPanel: View {
  @ObservedObject var host: PhoneHost
  @State var confirm = false
  func image(_ code: String) -> NSImage? {
    let filter = CIFilter.qrCodeGenerator()
    filter.message = Data(code.utf8)
    guard let ci = filter.outputImage, let cg = CIContext().createCGImage(ci, from: ci.extent)
    else { return nil }
    return NSImage(cgImage: cg, size: ci.extent.size)
  }
  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      Label(host.status, systemImage: "iphone.radiowaves.left.and.right").font(.title2)
        .foregroundStyle(ice)
      Text(
        "Use Jobdeck Pocket on your private Wi-Fi. Sharing runs while Jobdeck is open. The iPhone receives system health, job counts, Sentinel priority count and WhatsApp status and quotas. No messages or credentials are shared."
      )
      if let code = host.code, let qr = image(code) {
        Image(nsImage: qr).interpolation(.none).resizable().frame(width: 224, height: 224).padding(
          22
        ).background(.white)
        Text("Scanning replaces any saved phone. Anyone who can see this code could pair first.")
          .foregroundStyle(gold)
      } else if host.enabled {
        if let health = host.health { Text(health.detail).foregroundStyle(ice) }
        if let date = host.last { Text("Last request · " + date.formatted()) }
        if let model = host.model {
          PocketControls(session: host.session, model: model, care: model.care)
        }
        Toggle("Allow this phone to pause replies or schedules", isOn: $host.allowPause)
          .toggleStyle(.switch)
        Text(
          "Pause permission resets when sharing stops. The phone cannot send messages or resume automation."
        ).foregroundStyle(steel)
      }
      if !host.enabled {
        Toggle("Reconnect through an existing private network", isOn: $host.direct)
        if host.direct {
          Text(
            "Enter this Mac’s private IPv4 address on your trusted VPN. Pair on Wi-Fi first. Never forward the port to the internet."
          ).foregroundStyle(gold)
          HStack {
            TextField("Mac private IPv4", text: $host.routeAddress)
            TextField("Port", text: $host.routePort).frame(width: 95)
          }
        }
      }
      HStack {
        if host.enabled {
          Button("Stop sharing") { host.stop() }
        } else {
          Button("Pair iPhone") { host.start(LinkKey(), pair: true) }
          Button("Reconnect saved iPhone") { host.resume() }
        }
        Button("Forget iPhone") { confirm = true }.foregroundStyle(danger)
      }.buttonStyle(ControlStyle())
    }.padding(20).panel().alert("Revoke the saved phone and stop sharing?", isPresented: $confirm) {
      Button("Forget", role: .destructive) { host.forget() }
      Button("Cancel", role: .cancel) {}
    }
  }
}
