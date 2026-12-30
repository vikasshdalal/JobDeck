import AVFoundation
import ActivityKit
import CryptoKit
import LocalAuthentication
import Network
import SwiftUI
import UserNotifications
import VisionKit
import WatchConnectivity
import WidgetKit

struct Scanner: UIViewControllerRepresentable {
  let found: (String) -> Void
  final class Delegate: NSObject, DataScannerViewControllerDelegate {
    var found: (String) -> Void
    init(_ found: @escaping (String) -> Void) { self.found = found }
    func dataScanner(
      _ scanner: DataScannerViewController, didAdd added: [RecognizedItem],
      allItems: [RecognizedItem]
    ) {
      for item in added {
        if case .barcode(let barcode) = item, let text = barcode.payloadStringValue,
          LinkKey(code: text) != nil
        {
          scanner.stopScanning()
          found(text)
          break
        }
      }
    }
  }
  func makeCoordinator() -> Delegate { Delegate(found) }
  func makeUIViewController(context: Context) -> DataScannerViewController {
    let v = DataScannerViewController(
      recognizedDataTypes: [.barcode(symbologies: [.qr])], recognizesMultipleItems: false,
      isHighlightingEnabled: true)
    v.delegate = context.coordinator
    try? v.startScanning()
    return v
  }
  func updateUIViewController(_ v: DataScannerViewController, context: Context) {}
}

final class WatchStatus: NSObject, WCSessionDelegate {
  func session(
    _ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState,
    error: Error?
  ) { DispatchQueue.main.async { self.flush() } }
  func sessionDidBecomeInactive(_ session: WCSession) {}
  func sessionDidDeactivate(_ session: WCSession) { session.activate() }
  func session(
    _ session: WCSession, didReceiveMessage message: [String: Any],
    replyHandler: @escaping ([String: Any]) -> Void
  ) {
    DispatchQueue.main.async {
      NotificationCenter.default.post(
        name: .init("PocketWatchRead"), object: nil, userInfo: message)
      replyHandler(session.applicationContext)
    }
  }
  private var next: [String: Any]?
  func update(_ row: Glance?) {
    guard WCSession.isSupported() else { return }
    let value: [String: Any]
    if let row, let data = try? JSONEncoder().encode(row) {
      value = ["sample": data]
    } else {
      value = ["clear": true]
    }
    next = value
    _ = paired()
    flush()
  }
  func flush() {
    let session = WCSession.default
    if let next, session.activationState == .activated, session.isWatchAppInstalled {
      do {
        try session.updateApplicationContext(next)
        self.next = nil
      } catch {}
    }
  }
  func paired() -> UInt8 {
    guard WCSession.isSupported() else { return 2 }
    let session = WCSession.default
    if session.activationState != .activated {
      session.delegate = self
      session.activate()
      return 2
    }
    return session.isPaired ? 1 : 0
  }
}
@MainActor final class Pocket: ObservableObject {
  let watch = WatchStatus()
  let radio = PocketRadio()
  @Published var advertise = false
  @Published var morning = false
  @Published var file: PocketFile?
  @Published var watchRequest = ""
  @Published var showCounts = UserDefaults.standard.bool(forKey: "showCounts")
  func cache(_ row: PhoneSummary?) {
    let counts =
      showCounts
      ? row.map {
        PocketCounts(
          date: $0.date, priority: $0.priority, issues: $0.issues,
          pending: $0.access?.tickets.filter { $0.pending && $0.expires > Date() }.count,
          cpu: $0.cpu.map { Int($0) }, memory: $0.ram.map { Int($0) })
      } : nil
    if !PocketCounts.store(counts) && showCounts {
      result = "Widget storage unavailable. Check signing."
    }
    WidgetCenter.shared.reloadTimelines(ofKind: "JobdeckCounts")
  }
  @Published var watchEnabled = false
  @Published var live = false
  @Published var metrics: Set<String> = ["CPU", "RAM", "Jobs"]
  @Published var direct = false
  @Published var address = ""
  @Published var port = "49764"
  @Published var fingerprint = ""
  var signingKey: Data?
  @Published var question = ""
  @Published var ticket: PocketTicket?
  @Published var healthTotals: Wellness?
  @Published var lastNotice: UUID?
  @Published var shareHealth = false
  func report() -> Data {
    let os = ProcessInfo.processInfo.operatingSystemVersion
    let phone = UIDevice.current
    phone.isBatteryMonitoringEnabled = true
    let charge = phone.batteryLevel
    let auth = LAContext()
    return Data([
      PhoneCommand.health.rawValue, UInt8(clamping: os.majorVersion),
      UInt8(clamping: os.minorVersion),
      charge < 0 ? 255 : UInt8(clamping: Int((charge * 100).rounded())),
      phone.batteryState == .charging ? 1 : 0,
      auth.canEvaluatePolicy(.deviceOwnerAuthentication, error: nil) ? 1 : 0,
      auth.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil) ? 1 : 0,
      watch.paired(),
    ])
  }
  @Published var summary: PhoneSummary?
  @Published var status = "Waiting for Mac"
  @Published var result = ""
  @Published var paired = PairStore.read() != nil
  @Published var alerts = false
  @Published var busy = false
  @Published var authenticating = false
  @Published var review: String?
  private var reviewRequest: NWConnection?
  private var reviewID = UUID()
  func concealReview() {
    reviewID = UUID()
    review = nil
    reviewRequest = nil
  }
  func revealReview() async {
    guard paired, !busy, !authenticating, summary?.access?.handoff == true else { return }
    concealReview()
    let token = reviewID
    authenticating = true
    defer { authenticating = false }
    let auth = LAContext()
    guard (try? await auth.evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics,
        localizedReason:"View current Jobdeck review counts")) == true,
      token == reviewID, UIApplication.shared.applicationState == .active,
      paired, !busy, summary?.access?.handoff == true,
      let packet = try? PocketRequest(kind:.reviewCard, clientBuild:12).packet()
    else { result = "Review unavailable. Refresh and authenticate again."; return }
    ask(.pocket, packet: packet)
    reviewRequest = connection
    Task {
      try? await Task.sleep(for:.seconds(30))
      if reviewID == token { concealReview() }
    }
  }
  private var lastAlert = ""
  private var connection: NWConnection?
  private var buffer = Data()
  func cancel() {
    connection?.cancel()
    connection = nil
    busy = false
  }
  func ask(_ action: PhoneCommand, bootstrap: LinkKey? = nil, packet: Data? = nil) {
    guard !busy, let key = bootstrap ?? PairStore.read() else { return }
    busy = true
    buffer.removeAll()
    let target: NWEndpoint
    if direct && bootstrap == nil {
      guard let route = PrivateRoute.endpoint(address, port) else {
        busy = false
        status = "Enter a private IPv4 address and valid port."
        return
      }
      target = route
    } else {
      target = NWEndpoint.service(
        name: key.name, type: LinkKey.service, domain: "local.", interface: nil)
    }
    let c = NWConnection(to: target, using: key.parameters())
    connection = c
    c.start(queue: .main)
    c.send(
      content: packet ?? ((action == .summary && shareHealth) ? report() : Data([action.rawValue])),
      completion: .contentProcessed { _ in })
    receive(c, action)
    Task {
      try? await Task.sleep(for: .seconds(12))
      if self.connection === c { self.failed(action) }
    }
  }
  private func failed(_ action: PhoneCommand) {
    cancel()
    concealReview()
    status = "Offline · check Wi-Fi and Mac sharing"
    if action == .pair { status = "Pairing failed · request a fresh code" }
    if action == .pocket || action == .parcel {
      result = "Unconfirmed · check the Mac before retrying."
    } else if action.rawValue >= 3 {
      result = "Pause unconfirmed · verify on Mac"
    }
  }
  private func receive(_ c: NWConnection, _ action: PhoneCommand) {
    c.receive(minimumIncompleteLength: 1, maximumLength: 4096) { [weak self] data, _, done, error in
      Task { @MainActor in
        guard let self, self.connection === c else { return }
        if let data { self.buffer.append(data) }
        guard error == nil, self.buffer.count <= PocketFile.wireLimit + 32768 else {
          self.failed(action)
          return
        }
        guard done else {
          self.receive(c, action)
          return
        }
        if action == .pair {
          guard let code = String(data: self.buffer, encoding: .utf8),
            let key = LinkKey(code: code), PairStore.store(key)
          else {
            self.failed(action)
            return
          }
          self.paired = true
          self.status = "Paired · connecting"
          self.summary = nil
          self.cancel()
          Task {
            try? await Task.sleep(for: .seconds(1))
            self.ask(.summary)
          }
          return
        }
        guard var row = try? JSONDecoder().decode(PhoneSummary.self, from: self.buffer) else {
          self.failed(action)
          return
        }
        if let file = row.download, file.valid, action == .pocket {
          self.file = file
          row.download = nil
        }
        if let card = row.reviewCard, self.reviewRequest === c,
           UIApplication.shared.applicationState == .active,
           row.access?.handoff == true, abs(row.date.timeIntervalSinceNow) < 30 {
          self.review = card
        }
        row.reviewCard = nil
        if row.access?.handoff != true { self.concealReview() }
        self.summary = row
        self.publish(row)
        self.status = "Connected"
        if let message = row.result { self.result = message }
        self.cancel()
        let warn =
          (row.priority ?? 0) > 0 || (row.issues ?? 0) > 0
          || row.accounts.contains { $0.contains("Disconnected") || $0.contains("Unavailable") }
        let alert =
          warn
          ? "\(row.priority ?? -1)·\(row.issues ?? -1)·\(row.accounts.map{$0.split(separator:" ").first ?? ""})"
          : ""
        if self.alerts && warn && self.lastAlert != alert {
          let message = UNMutableNotificationContent()
          message.title = "Jobdeck"
          message.body = "Check the latest Mac or WhatsApp status."
          message.sound = .default
          try? await UNUserNotificationCenter.current().add(
            .init(identifier: "jobdeck.alert", content: message, trigger: nil))
        }
        if self.alerts, let date = row.routineDate,
          (0..<86400).contains(Date().timeIntervalSince(date)),
          UserDefaults.standard.object(forKey: "lastRoutine") as? Date != date
        {
          let note = UNMutableNotificationContent()
          note.title = "Jobdeck"
          note.body = "Your maintenance report is ready on the Mac."
          try? await UNUserNotificationCenter.current().add(
            .init(identifier: "jobdeck.report", content: note, trigger: nil))
          UserDefaults.standard.set(date, forKey: "lastRoutine")
        }
        self.lastAlert = alert
      }
    }
  }
  func pause(_ action: PhoneCommand) async {
    authenticating = true
    defer { authenticating = false }
    let auth = LAContext()
    guard
      (try? await auth.evaluatePolicy(
        .deviceOwnerAuthenticationWithBiometrics,
        localizedReason: "Approve a WhatsApp pause on your Mac")) == true
    else {
      result = "Biometric approval required"
      return
    }
    guard !busy else {
      result = "Refresh in progress. Try again."
      return
    }
    result = "Waiting for confirmation…"
    ask(action)
  }
}

class Alerts: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
  func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
  ) -> Bool {
    UNUserNotificationCenter.current().delegate = self
    return true
  }
  func userNotificationCenter(
    _ center: UNUserNotificationCenter, willPresent notification: UNNotification
  ) async -> UNNotificationPresentationOptions { [.banner, .sound] }
}
@main struct PocketApp: App {
  @UIApplicationDelegateAdaptor(Alerts.self) var delegate
  @StateObject var pocket = Pocket()
  @Environment(\.scenePhase) var phase
  @State var scan = false
  @State var pause: PhoneCommand?
  @State var forget = false
  var body: some Scene {
    WindowGroup {
      NavigationStack {
        List {
          Section {
            Label(pocket.status, systemImage: "desktopcomputer").foregroundStyle(.cyan)
            if let row = pocket.summary {
              Text("Snapshot · " + row.date.formatted()).font(.caption)
              LabeledContent("Running jobs", value: count(row.running))
              LabeledContent("Exit issues", value: count(row.issues))
              LabeledContent("Sentinel priorities", value: count(row.priority))
              LabeledContent("CPU / RAM", value: percent(row.cpu) + " / " + percent(row.ram))
              LabeledContent(
                "Free storage",
                value: row.free.map {
                  ByteCountFormatter.string(fromByteCount: Int64($0), countStyle: .file)
                } ?? "—")
            }
          } header: {
            Text("Mac telemetry")
          }
          if pocket.paired {
            SatelliteView(pocket: pocket)
            EcosystemView(pocket: pocket)
            if pocket.summary?.access?.macProtocol == 8 && pocket.summary?.access?.handoff == true {
              Section("Orbit · private review") {
                if let card = pocket.review, phase == .active {
                  Text(card).privacySensitive()
                  Button("Hide now") { pocket.concealReview() }
                } else {
                  Button("Unlock latest priorities") { Task { await pocket.revealReview() } }
                    .disabled(pocket.busy || pocket.authenticating)
                  Text("Biometrics required · counts only · hides after 30 seconds.").font(.caption)
                }
              }
            }
            Section("WhatsApp") {
              if let row = pocket.summary {
                ForEach(row.accounts.indices, id: \.self) { i in
                  LabeledContent("Account \(i+1)", value: row.accounts[i])
                }
                LabeledContent("Schedules", value: row.queue)
              }
              Button("Pause replies on both numbers") { pause = .replies }
              Button("Pause schedules") { pause = .schedules }
              Button("Pause both services", role: .destructive) { pause = .both }
              if pocket.summary?.access == nil && !pocket.result.isEmpty {
                Text(pocket.result).foregroundStyle(.orange)
              }
            }
            Section {
              Toggle("Share device health for this session", isOn: $pocket.shareHealth)
                .onChange(of: pocket.shareHealth) { _, on in
                  if !on { UIDevice.current.isBatteryMonitoringEnabled = false }
                  pocket.ask(.summary)
                }
              Text(
                "Reports iOS version, battery, paired watch and whether device authentication and biometrics are available. No biometric data or device identifiers."
              ).font(.caption).foregroundStyle(.secondary)
              Toggle(
                "Session alerts",
                isOn: Binding(
                  get: { pocket.alerts },
                  set: { on in
                    Task {
                      if on {
                        pocket.alerts =
                          (try? await UNUserNotificationCenter.current().requestAuthorization(
                            options: [.alert, .sound])) == true
                      } else {
                        pocket.alerts = false
                      }
                    }
                  }))
              Button("Refresh") { pocket.ask(.summary) }
              Button("Forget Mac", role: .destructive) { forget = true }
            } footer: {
              Text(
                "Polls while open on the same local network. Alerts cover newly observed issues. Revoke access on the Mac to invalidate this pairing."
              )
            }
          } else {
            Section("Connect") {
              Text(
                "In Jobdeck on your Mac, open Nexus → iPhone → Pair iPhone. Use the same Wi-Fi network."
              )
              Button("Scan private pairing code") {
                Task {
                  if await AVCaptureDevice.requestAccess(for: .video),
                    DataScannerViewController.isSupported, DataScannerViewController.isAvailable
                  {
                    scan = true
                  } else {
                    pocket.status = "Camera unavailable · check permissions"
                  }
                }
              }
            }
          }
          #if !POCKET_BASIC
            Section("On this iPhone") {
              NavigationLink("Apple Health") { HealthBrief(pocket: pocket) }
              NavigationLink("Home controls") { HomePanel(pocket:pocket) }
            }
          #endif
        }.navigationTitle("Jobdeck Pocket")
          .scrollContentBackground(.hidden).background(
            LinearGradient(
              colors: [Color(red: 0.02, green: 0.13, blue: 0.19), .black], startPoint: .topLeading,
              endPoint: .bottomTrailing)
          )
          .sheet(isPresented: $scan) {
            Scanner { code in
              scan = false
              pocket.ask(.pair, bootstrap: LinkKey(code: code))
            }
          }
          .confirmationDialog(
            "Pause on the Mac? In-flight messages may finish.",
            isPresented: Binding(get: { pause != nil }, set: { if !$0 { pause = nil } }),
            titleVisibility: .visible, presenting: pause
          ) { cmd in
            Button("Approve with biometrics", role: .destructive) {
              Task { await pocket.pause(cmd) }
            }
          }
          .alert("Remove this Mac?", isPresented: $forget) {
            Button("Forget", role: .destructive) {
              pocket.cancel()
              pocket.concealReview()
              if PairStore.remove() {
                pocket.resetSession()
                pocket.paired = false
                pocket.shareHealth = false
                pocket.summary = nil
                pocket.status = "Unpaired"
                pocket.result = ""
              }
            }
            Button("Cancel", role: .cancel) {}
          }
      }.tint(.cyan).preferredColorScheme(.dark)
        .onReceive(NotificationCenter.default.publisher(for: .init("PocketWatchRead"))) { event in
          guard pocket.watchEnabled, pocket.paired, phase == .active else { return }
          if event.userInfo?["review"] as? Bool == true {
            pocket.watchRequest = "Review requested on Apple Watch."
          }
          pocket.ask(.summary)
        }
        .task(id: phase) {
          #if targetEnvironment(simulator)
            if ProcessInfo.processInfo.arguments.contains("--demo-pocket") {
              pocket.paired = true
              pocket.status = "Connected · Sample"
              pocket.summary = PhoneSummary(
                running: 4, issues: 0, priority: 2, cpu: 24, ram: 52, free: 186e9,
                accounts: ["Connected · 85 left", "Connected · 74 left"], queue: "Paused",
                access: PocketAccess(
                  handoff: true, diagnostics: true,
                  briefing: "3 appointments left · 2 reminders due · 4 unread · 1 deadline due"))
              return
            }
          #endif
          if phase != .active && pocket.review != nil { pocket.concealReview() }
          guard phase == .active else {
            if phase == .background {
              pocket.concealReview()
              pocket.radio.set(nil)
              pocket.file = nil
              pocket.cancel()
              pocket.ticket = nil
              pocket.question = ""
              pocket.healthTotals = nil
              pocket.summary?.access = nil
            }
            return
          }
          while !Task.isCancelled {
            if pocket.paired && pause == nil && pocket.ticket == nil && !pocket.authenticating {
              pocket.ask(.summary)
            }
            try? await Task.sleep(for: .seconds(20))
          }
        }
    }
  }
  func count(_ x: Int?) -> String { x.map(String.init) ?? "—" }
  func percent(_ x: Double?) -> String { x.map { "\(Int($0))%" } ?? "—" }
}
