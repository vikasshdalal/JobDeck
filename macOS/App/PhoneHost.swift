import CoreImage.CIFilterBuiltins
import Network
import SwiftUI

@MainActor final class PhoneHost: ObservableObject {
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
    do {
      let parameters = key.parameters()
      parameters.prohibitedInterfaceTypes = [.cellular, .other]
      let server = try NWListener(using: parameters)
      listener = server
      server.service = .init(name: key.name, type: LinkKey.service)
      enabled = true
      status =
        pair ? "Scan within two minutes · keep this code private" : "Listening for paired iPhone"
      if pair {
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
          self.accept(conn, pair: pair, server: server)
        }
      }
      server.start(queue: .main)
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
    return PhoneSummary(
      running: current ? active.filter(\.running).count : nil,
      issues: current ? active.filter(\.issue).count : nil,
      priority: sentinel.stale || sentinel.state.paused ? nil : sentinel.priorities,
      cpu: m.cpu, ram: m.memory, free: m.free, accounts: values,
      queue: recent ? queue : "Waiting for fresh data", result: result ?? (care.journal.pocket.map{Date().timeIntervalSince($0)<86400} == true ? "Maintenance report ready on Mac":nil),routineDate:care.journal.pocket)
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
        Toggle("Allow this phone to pause replies or schedules", isOn: $host.allowPause)
          .toggleStyle(.switch)
        Text(
          "Pause permission resets when sharing stops. The phone cannot send messages or resume automation."
        ).foregroundStyle(steel)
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
