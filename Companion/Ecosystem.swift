import ActivityKit
import AppIntents
import CoreBluetooth
import CryptoKit
import HealthKit
import HomeKit
import LocalAuthentication
import SwiftUI
import UniformTypeIdentifiers
import UserNotifications
import WatchConnectivity

extension Pocket {
  static let instruments = ["CPU", "RAM", "Jobs", "Issues", "Sentinel", "Free", "Pending"]
  func glance(_ row: PhoneSummary) -> Glance {
    let values = [
      row.cpu.map { "\(Int($0))%" }, row.ram.map { "\(Int($0))%" }, row.running.map(String.init),
      row.issues.map(String.init), row.priority.map(String.init),
      row.free.map { ByteCountFormatter.string(fromByteCount: Int64($0), countStyle: .file) },
      row.access.map { String($0.tickets.filter { $0.pending && $0.expires > Date() }.count) },
    ]
    let items = Self.instruments.enumerated().compactMap { i, title in
      metrics.contains(title) ? Instrument(title: title, reading: values[i] ?? "—") : nil
    }
    return Glance(
      date: row.date, values: items,
      warning: (row.issues ?? 0) > 0 || (row.priority ?? 0) > 0
        || row.access?.tickets.contains(where: { $0.pending }) == true)
  }
  func publish(_ row: PhoneSummary) {
    if showCounts { cache(row) }
    radio.set(
      advertise && UIApplication.shared.applicationState == .active ? row.access?.proximity : nil)
    if morning, alerts, row.access?.briefing != nil,
      (5..<12).contains(Calendar.current.component(.hour, from: Date())),
      !Calendar.current.isDateInToday(
        UserDefaults.standard.object(forKey: "morningSent") as? Date ?? .distantPast)
    {
      let note = UNMutableNotificationContent()
      note.title = "Jobdeck"
      note.body = "Your morning briefing is ready in Pocket."
      Task {
        try? await UNUserNotificationCenter.current().add(
          .init(identifier: "morning", content: note, trigger: nil))
      }
      UserDefaults.standard.set(Date(), forKey: "morningSent")
    }
    let value = glance(row)
    if watchEnabled { watch.update(value) }
    if live {
      let activity = Activity<PocketActivity>.activities.first
      live = activity != nil
      Task {
        await activity?.update(
          ActivityContent(state: value, staleDate: row.date.addingTimeInterval(90)))
      }
    }
    if alerts, let pending = row.access?.tickets.first(where: { $0.pending }),
      lastNotice != pending.id
    {
      lastNotice = pending.id
      let note = UNMutableNotificationContent()
      note.title = "Jobdeck"
      note.body = "An action is waiting for your review."
      note.sound = .default
      Task {
        try? await UNUserNotificationCenter.current().add(
          .init(identifier: "pocket.pending", content: note, trigger: nil))
      }
    }
  }
  func end() {
    live = false
    for activity in Activity<PocketActivity>.activities {
      Task { await activity.end(nil, dismissalPolicy: .immediate) }
    }
  }
  func start() {
    guard let row = summary, !glance(row).stale, ActivityAuthorizationInfo().areActivitiesEnabled
    else {
      result = "Refresh and enable Live Activities in Settings."
      return
    }
    do {
      _ = try Activity<PocketActivity>.request(
        attributes: PocketActivity(),
        content: ActivityContent(state: glance(row), staleDate: row.date.addingTimeInterval(90)),
        pushType: nil)
      live = true
    } catch { result = "Could not start a Live Activity." }
  }
  func resetSession() {
    showCounts = false
    UserDefaults.standard.set(false, forKey: "showCounts")
    cache(nil)
    advertise = false
    radio.set(nil)
    file = nil
    morning = false
    watchRequest = ""
    end()
    watchEnabled = false
    watch.update(nil)
    direct = false
    address = ""
    question = ""
    signingKey = nil
    fingerprint = ""
    ticket = nil
    healthTotals = nil
    alerts = false
  }
  func submit(_ input: PocketRequest) {
    var request = input
    request.clientBuild = 12
    guard !busy, paired, let data = try? request.packet() else {
      result = "Busy or request too long. Refresh and retry."
      return
    }
    result = "Waiting for Mac…"
    ask(.pocket, packet: data)
  }
  func enroll() {
    guard SecureEnclave.isAvailable,
      let access = SecAccessControlCreateWithFlags(
        nil, kSecAttrAccessibleWhenUnlockedThisDeviceOnly, [.privateKeyUsage, .biometryCurrentSet],
        nil)
    else {
      result = "A device with Secure Enclave and biometrics is required."
      return
    }
    do {
      let key = try SecureEnclave.P256.Signing.PrivateKey(accessControl: access)
      signingKey = key.dataRepresentation
      let publicKey = key.publicKey.x963Representation
      fingerprint = PocketAccess.fingerprint(publicKey)
      submit(PocketRequest(kind: .enroll, bytes: publicKey))
    } catch { result = "Check enrolled biometrics and try again." }
  }
  func sign(_ action: PocketTicket, accept: Bool) async {
    guard !authenticating, !busy, let key = signingKey, summary?.access?.enrolled == fingerprint,
      action.expires > Date()
    else {
      result = "Refresh or re-enroll the approval key."
      return
    }
    authenticating = true
    defer { authenticating = false }
    do {
      let auth = LAContext()
      auth.localizedFallbackTitle = ""
      defer { auth.invalidate() }
      guard
        try await auth.evaluatePolicy(
          .deviceOwnerAuthenticationWithBiometrics,
          localizedReason: (accept ? "Approve " : "Decline ") + action.title)
      else { return }
      guard paired, !busy, signingKey == key, action.expires > Date(),
        summary?.access?.tickets.contains(action) == true
      else {
        result = "Expired or changed. Refresh first."
        return
      }
      let signer = try SecureEnclave.P256.Signing.PrivateKey(
        dataRepresentation: key, authenticationContext: auth)
      let signature = try signer.signature(for: action.proof(accept))
      submit(
        PocketRequest(
          kind: accept ? .approve : .decline, id: action.id, bytes: signature.derRepresentation))
    } catch { result = "Biometric approval cancelled or unavailable. Nothing submitted." }
  }
}

struct EcosystemView: View {
  @ObservedObject var pocket: Pocket
  @State var confirmLive = false
  @State var confirmWatch = false
  var body: some View {
    Section("Pocket link") {
      if !pocket.result.isEmpty { Text(pocket.result).foregroundStyle(.orange) }
      NavigationLink("Lock Screen & Watch") { GlancePanel(pocket: pocket) }
      NavigationLink("Private network") {
        Form {
          Text(
            "Use the same private Mac address and port as Nexus → iPhone over your existing VPN. No port forwarding is needed."
          )
          TextField("Mac private IPv4", text: $pocket.address).keyboardType(.decimalPad).disabled(
            pocket.direct)
          TextField("Port", text: $pocket.port).keyboardType(.numberPad).disabled(pocket.direct)
          Toggle("Connect directly", isOn: $pocket.direct).onChange(of: pocket.direct) { _, _ in
            pocket.cancel()
            pocket.summary = nil
            pocket.ask(.summary)
          }
          Text(pocket.status)
          Button("Try now") { pocket.ask(.summary) }
        }.navigationTitle("Private network")
      }
    }
    if let access = pocket.summary?.access {
      Section("Mac approvals") {
        if !pocket.fingerprint.isEmpty {
          Text(pocket.fingerprint).monospaced()
          Text(
            access.enrolled == pocket.fingerprint
              ? "Key trusted for this session"
              : "Compare with the fingerprint in Nexus → iPhone before trusting."
          ).font(.caption)
        }
        if access.enrolled == nil {
          Button("Enable approvals") { pocket.enroll() }.disabled(pocket.busy)
        } else if access.enrolled != pocket.fingerprint {
          Text("Revoke the previous key on your Mac, then enroll this session.")
        } else {
          if access.tickets.isEmpty {
            Text("Offer an action on your Mac.").foregroundStyle(.secondary)
          }
          ForEach(access.tickets) { ticket in
            Button {
              pocket.ticket = ticket
            } label: {
              VStack(alignment: .leading) {
                Text(ticket.title)
                Text(ticket.pending ? "Pending · one decision" : "Run once · session permission")
                  .font(.caption)
              }
            }.disabled(pocket.busy || pocket.authenticating)
          }
        }
      }.confirmationDialog(
        "Review Mac action",
        isPresented: Binding(
          get: { pocket.ticket != nil }, set: { if !$0 { pocket.ticket = nil } }),
        titleVisibility: .visible, presenting: pocket.ticket
      ) { ticket in
        Button("Approve with biometrics") { Task { await pocket.sign(ticket, accept: true) } }
        if ticket.pending {
          Button("Decline", role: .destructive) {
            Task { await pocket.sign(ticket, accept: false) }
          }
        }
        Button("Cancel", role: .cancel) {}
      } message: { ticket in
        Text(ticket.title + "\nThis requests one run on your Mac.")
      }
      Section("Continue Briefing") {
        if access.handoff {
          ForEach(access.turns.indices, id: \.self) { i in Text(access.turns[i]) }
          TextField("Ask about memory, jobs or quota", text: $pocket.question)
            .autocorrectionDisabled().privacySensitive()
          Button("Ask Mac") {
            pocket.submit(PocketRequest(kind: .ask, text: pocket.question))
            pocket.question = ""
          }.disabled(pocket.busy || pocket.question.isEmpty || pocket.question.utf8.count > 300)
          HStack {
            Button("Continue · memory") { pocket.submit(PocketRequest(kind: .ask, text: "memory")) }
            Button("And free?") { pocket.submit(PocketRequest(kind: .ask, text: "and free")) }
          }.buttonStyle(.borderless).disabled(pocket.busy)
          Button("Clear on both devices") { pocket.submit(PocketRequest(kind: .clear)) }.disabled(
            pocket.busy)
          Text("Read-only. Only aggregate topics and answers are retained for five minutes.").font(
            .caption)
        } else {
          Text("Enable shared assistant topics on your Mac.")
        }
      }
    }
  }
}
struct GlancePanel: View {
  @ObservedObject var pocket: Pocket
  @State var confirm = false
  var body: some View {
    Form {
      Section("Choose up to four metrics") {
        ForEach(Pocket.instruments, id: \.self) { title in
          Toggle(
            title,
            isOn: Binding(
              get: { pocket.metrics.contains(title) },
              set: { value in
                if value { pocket.metrics.insert(title) } else { pocket.metrics.remove(title) }
                if let row = pocket.summary { pocket.publish(row) }
              })
          ).disabled(
            pocket.metrics.contains(title) ? pocket.metrics.count == 1 : pocket.metrics.count >= 4)
        }
      }
      Section("Live Activity") {
        Button(pocket.live ? "End Live Activity" : "Start Live Activity") {
          if pocket.live { pocket.end() } else { confirm = true }
        }
        .alert(
          "Show selected Mac readings on the Lock Screen and Dynamic Island?", isPresented: $confirm
        ) {
          Button("Cancel", role: .cancel) {}
          Button("Start") { pocket.start() }
        }
        Text(
          "Updates while Pocket is active. A snapshot is stale after 90 seconds. Anyone viewing the Lock Screen can see it."
        )
      }
      Section("Apple Watch") {
        Toggle("Share readings and issue flag", isOn: $pocket.watchEnabled).onChange(
          of: pocket.watchEnabled
        ) { _, enabled in
          if !enabled {
            pocket.watch.update(nil)
          } else if let row = pocket.summary {
            pocket.publish(row)
          }
        }
        Text(
          "Enable Alerts on the Watch for new issues. Refresh retrieves the latest phone snapshot. A disconnected Watch may retain its last reading."
        )
      }
      Text(pocket.result)
    }.navigationTitle("Glances").onAppear {
      pocket.live = !Activity<PocketActivity>.activities.isEmpty
    }
  }
}

#if !POCKET_BASIC
  struct HealthBrief: View {
    @ObservedObject var pocket: Pocket
    @State private var state =
      "Read only today’s step count and exercise minutes. Nothing is sent to your Mac until you choose Share."
    @State private var loading = false
    private let store = HKHealthStore()
    func total(_ type: HKQuantityType, unit: HKUnit, at now: Date) async -> Int? {
      let filter = HKQuery.predicateForSamples(
        withStart: Calendar.current.startOfDay(for: now), end: now, options: .strictStartDate)
      return await withCheckedContinuation { c in
        store.execute(
          HKStatisticsQuery(
            quantityType: type, quantitySamplePredicate: filter, options: .cumulativeSum
          ) { _, row, _ in
            c.resume(returning: row?.sumQuantity().map { Int($0.doubleValue(for: unit)) })
          })
      }
    }
    func refresh() async {
      guard HKHealthStore.isHealthDataAvailable() else {
        state = "Apple Health unavailable on this device."
        return
      }
      loading = true
      defer { loading = false }
      let steps = HKQuantityType(.stepCount)
      let minutes = HKQuantityType(.appleExerciseTime)
      do {
        try await store.requestAuthorization(toShare: [], read: [steps, minutes])
        let now = Date()
        let totals = Wellness(
          date: now, steps: await total(steps, unit: .count(), at: now),
          minutes: await total(minutes, unit: .minute(), at: now))
        guard UIApplication.shared.applicationState == .active else { return }
        pocket.healthTotals = totals.valid ? totals : nil
        state =
          totals.valid
          ? "Available totals only. Sharing lasts up to an hour on your Mac."
          : "No totals available. Check Health permissions and available samples."
      } catch { state = "Health request unavailable. Review access in Settings." }
    }
    var body: some View {
      Form {
        Text(state)
        Button("Read today’s totals") { Task { await refresh() } }.disabled(loading)
        if let h = pocket.healthTotals, h.valid {
          Text(h.briefing).privacySensitive()
          Button("Clear phone preview") { pocket.healthTotals = nil }
        }
        if pocket.summary?.access?.acceptHealth == true {
          if let h = pocket.healthTotals, h.valid {
            Button("Share this summary with my Mac") {
              pocket.submit(PocketRequest(kind: .wellness, wellness: h))
            }.disabled(pocket.busy)
          }
          Button("Clear summary on Mac") { pocket.submit(PocketRequest(kind: .wellness)) }.disabled(
            pocket.busy)
          Text(pocket.result)
        } else {
          Text("To share totals, enable them in Nexus → iPhone on the paired Mac.")
        }
      }.navigationTitle("Apple Health").onDisappear { pocket.healthTotals = nil }
    }
  }

  @MainActor final class HomeDesk: NSObject, ObservableObject, HMHomeManagerDelegate {
    @Published var homes = [HMHome]()
    @Published var status =
      "Connect to show eligible lights, outlets, switches and scenes. Names stay on your iPhone unless you send a reviewed snapshot."
    @Published var busy = false
    private var manager: HMHomeManager?
    func connect() {
      status = "Loading your authorized homes…"
      manager = HMHomeManager()
      manager?.delegate = self
    }
    nonisolated func homeManagerDidUpdateHomes(_ manager: HMHomeManager) {
      Task { @MainActor in
        guard self.manager === manager else { return }
        homes = manager.homes
        status =
          homes.isEmpty
          ? "No homes available. Check Home permissions."
          : "Select a device or scene and review the requested change."
      }
    }
    func disconnect() {
      manager?.delegate = nil
      manager = nil
      homes = []
    }
    struct Choice: Identifiable {
      let id = UUID()
      let title: String
      let home: UUID
      let target: UUID
      let state: Bool?
      let details: [String]
    }
    func power(_ home: HMHome) -> [HMCharacteristic] {
      home.accessories.filter(\.isReachable).flatMap(\.services).filter {
        [HMServiceTypeLightbulb, HMServiceTypeSwitch, HMServiceTypeOutlet].contains($0.serviceType)
      }.flatMap(\.characteristics).filter {
        $0.characteristicType == HMCharacteristicTypePowerState
          && $0.properties.contains(HMCharacteristicPropertyWritable)
      }
    }
    func name(_ c: HMCharacteristic) -> String {
      [c.service?.accessory?.name, c.service?.name].compactMap { $0 }.joined(separator: " · ")
    }
    func details(_ scene: HMActionSet, in home: HMHome) -> [String]? {
      let available = power(home)
      var outputs = [String]()
      for action in scene.actions {
        guard let change = action as? HMCharacteristicWriteAction<NSNumber>,
          let c = available.first(where: {
            $0.uniqueIdentifier == change.characteristic.uniqueIdentifier
          })
        else { return nil }
        outputs.append(
          name(c) + (change.targetValue.boolValue ? " ON" : " OFF") + " · "
            + c.uniqueIdentifier.uuidString)
      }
      return outputs.isEmpty ? nil : outputs.sorted()
    }
    func apply(_ choice: Choice) async {
      guard !busy else { return }
      busy = true
      defer { busy = false }
      let auth = LAContext()
      auth.localizedFallbackTitle = ""
      do {
        guard
          try await auth.evaluatePolicy(
            .deviceOwnerAuthenticationWithBiometrics, localizedReason: choice.title),
          let home = homes.first(where: { $0.uniqueIdentifier == choice.home })
        else {
          status = "Cancelled"
          return
        }
        if let on = choice.state,
          let c = power(home).first(where: { $0.uniqueIdentifier == choice.target }),
          choice.details == [name(c)]
        {
          try await c.writeValue(NSNumber(value: on))
        } else if choice.state == nil,
          let scene = home.actionSets.first(where: { $0.uniqueIdentifier == choice.target }),
          details(scene, in: home) == choice.details
        {
          try await home.executeActionSet(scene)
        } else {
          status = "Device or scene changed. Review again."
          return
        }
        status = "Home accepted the request."
      } catch { status = "Cancelled or unavailable. Verify the device in Home." }
    }
  }
  struct RoomShare: View {
    @ObservedObject var pocket: Pocket
    @ObservedObject var desk: HomeDesk
    let home: HMHome
    @State private var snapshot: RoomPacket?
    @State private var generation = UUID()
    @State private var message = ""
    @Environment(\.scenePhase) var phase
    private func kind(_ c: HMCharacteristic) -> String? {
      switch c.characteristicType {
      case HMCharacteristicTypePowerState:
        switch c.service?.serviceType {
        case HMServiceTypeLightbulb: return "light"
        case HMServiceTypeSwitch: return "switch"
        case HMServiceTypeOutlet: return "outlet"
        default: return nil
        }
      case HMCharacteristicTypeCurrentTemperature: return "temperature"
      case HMCharacteristicTypeCurrentRelativeHumidity: return "humidity"
      case HMCharacteristicTypeCurrentLightLevel: return "illuminance"
      case HMCharacteristicTypeCarbonDioxideLevel: return "carbon_dioxide"
      case HMCharacteristicTypeContactState: return "door"
      case HMCharacteristicTypeOccupancyDetected: return "occupancy"
      case HMCharacteristicTypeMotionDetected: return "motion"
      case HMCharacteristicTypeLeakDetected: return "leak"
      case HMCharacteristicTypeBatteryLevel: return "battery"
      default: return nil
      }
    }
    private func preview(_ room: HMRoom) async {
      guard !desk.busy else {return}
      desk.busy = true
      defer {desk.busy = false}
      let token = generation
      snapshot = nil
      message = "Reading up to ten compatible sensors…"
      let start = Date()
      var readings = [RoomPacket.Reading]()
      let candidates = room.accessories.filter(\.isReachable).flatMap(\.services).flatMap(\.characteristics)
        .filter {kind($0) != nil && $0.properties.contains(HMCharacteristicPropertyReadable)}
      for item in candidates.prefix(10) {
        guard phase == .active, token == generation, Date().timeIntervalSince(start) < 35 else {break}
        guard let tag = kind(item) else {continue}
        do {try await item.readValue()} catch {continue}
        guard let n = item.value as? NSNumber else {continue}
        let label = String((item.service?.accessory?.name ?? "Accessory").prefix(12))
        let reading = RoomPacket.Reading(label:label,kind:tag,value:n.doubleValue)
        if reading.valid {readings.append(reading)}
      }
      guard token == generation, phase == .active else {return}
      let packet = RoomPacket(room:String(room.name.prefix(12)),date:start,items:readings)
      guard packet.valid(at:.now) else {message = "No fresh supported values in this room.";return}
      snapshot = packet
      message = "Review all names and values below. Only this snapshot will go to the paired Mac for five minutes."
    }
    var body: some View {
      DisclosureGroup("Share one room with Mac") {
        Text("In Smart Home on the Mac, choose Allow one snapshot. No cameras, audio or home address are shared.").font(.caption)
        ForEach(home.rooms,id:\.uniqueIdentifier) { room in
          Button("Preview · " + room.name) {Task {await preview(room)}}
        }
        Text(message)
        if let packet = snapshot {
          Text(packet.room).bold()
          ForEach(packet.items.indices,id:\.self) { i in
            let item = packet.items[i]
            Text(item.label + " · " + item.kind + " · " + item.value.formatted())
          }
          Button("Send reviewed values with biometrics") {
            let token = generation
            Task {
              guard (try? await LAContext().evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics,
                localizedReason:"Share reviewed room readings once with the paired Mac")) == true,
                token == generation, snapshot?.date == packet.date, phase == .active, packet.valid(at:.now)
              else {message = "Cancelled or expired. Preview the room again.";return}
              snapshot = nil
              message = ""
              pocket.submit(PocketRequest(kind:.homeSnapshot,home:packet))
            }
          }.disabled(!pocket.paired || pocket.busy)
          Button("Discard") {generation = UUID();snapshot = nil;message = ""}
        }
        if !pocket.result.isEmpty {Text(pocket.result).font(.caption)}
      }.onDisappear {generation = UUID();snapshot = nil}
        .onChange(of:phase) { _,state in
          if state == .background { generation = UUID();snapshot = nil;message = "" }
        }
    }
  }

  struct HomePanel: View {
    @ObservedObject var pocket:Pocket
    @StateObject var desk = HomeDesk()
    @State var review: HomeDesk.Choice?
    var body: some View {
      List {
        Text(desk.status)
        Button("Connect or refresh Home") { desk.connect() }
        ForEach(desk.homes, id: \.uniqueIdentifier) { home in
          Section(home.name) {
            RoomShare(pocket:pocket,desk:desk,home:home)
            ForEach(desk.power(home), id: \.uniqueIdentifier) { item in
              VStack(alignment: .leading) {
                Text(desk.name(item))
                HStack {
                  ForEach([true, false], id: \.self) { on in
                    Button(on ? "Turn on" : "Turn off") {
                      review = HomeDesk.Choice(
                        title: (on ? "Turn on " : "Turn off ") + desk.name(item),
                        home: home.uniqueIdentifier, target: item.uniqueIdentifier, state: on,
                        details: [desk.name(item)])
                    }.buttonStyle(.bordered)
                  }
                }
              }
            }
            ForEach(home.actionSets, id: \.uniqueIdentifier) { scene in
              if let details = desk.details(scene, in: home) {
                Button("Scene · " + scene.name) {
                  review = HomeDesk.Choice(
                    title: "Run " + scene.name, home: home.uniqueIdentifier,
                    target: scene.uniqueIdentifier, state: nil, details: details)
                }
              }
            }
          }
        }
        Text(
          "Only reachable power switches and scenes containing exclusively those changes are shown. Check connected equipment before confirming."
        )
      }.navigationTitle("Home").disabled(desk.busy)
        .alert(
          "Confirm Home request",
          isPresented: Binding(get: { review != nil }, set: { if !$0 { review = nil } }),
          presenting: review
        ) { choice in
          Button("Cancel", role: .cancel) {}
          Button("Approve with biometrics") { Task { await desk.apply(choice) } }
        } message: { choice in
          Text(
            choice.title + "\n"
              + choice.details.map {
                String(
                  $0.components(separatedBy: " · ").dropLast(choice.state == nil ? 1 : 0).joined(
                    separator: " · "))
              }.joined(separator: "\n"))
        }
        .onDisappear { desk.disconnect() }
    }
  }
#endif

struct ReadJobdeck: AppIntent {
  static var title: LocalizedStringResource = "Read Jobdeck status"
  static var authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication
  func perform() async throws -> some IntentResult & ProvidesDialog {
    guard UserDefaults.standard.bool(forKey: "showCounts"), let v = PocketCounts.read() else {
      return .result(dialog: "Open Pocket to enable summaries and refresh.")
    }
    let answer = "Snapshot from \(v.date.formatted(date:.omitted,time:.shortened)). " + v.line
    return .result(dialog: "\(answer)")
  }
}
struct OpenJobdeck: AppIntent {
  static var title: LocalizedStringResource = "Refresh Jobdeck Pocket"
  static var openAppWhenRun: Bool = true
  @MainActor func perform() async throws -> some IntentResult {
    NotificationCenter.default.post(name: .init("RefreshJobdeck"), object: nil)
    return .result()
  }
}
struct PocketShortcuts: AppShortcutsProvider {
  static var appShortcuts: [AppShortcut] {
    AppShortcut(
      intent: ReadJobdeck(),
      phrases: ["Get my \(.applicationName) status", "Read my \(.applicationName) priorities"],
      shortTitle: "Read Mac status", systemImageName: "desktopcomputer")
    AppShortcut(
      intent: OpenJobdeck(), phrases: ["Refresh \(.applicationName)"], shortTitle: "Refresh Pocket",
      systemImageName: "arrow.clockwise")
  }
}

@MainActor final class PocketRadio: NSObject, @preconcurrency CBPeripheralManagerDelegate {
  private var radio: CBPeripheralManager?
  private var service: UUID?
  func set(_ id: UUID?) {
    guard id != service else { return }
    radio?.stopAdvertising()
    service = id
    if id == nil {
      radio = nil
      return
    }
    if let radio {
      peripheralManagerDidUpdateState(radio)
    } else {
      radio = CBPeripheralManager(delegate: self, queue: .main)
    }
  }
  func peripheralManagerDidUpdateState(_ peripheral: CBPeripheralManager) {
    guard peripheral === radio, let service, peripheral.state == .poweredOn else { return }
    peripheral.startAdvertising([CBAdvertisementDataServiceUUIDsKey: [CBUUID(nsuuid: service)]])
  }
}

struct SatelliteView: View {
  @ObservedObject var pocket: Pocket
  @Environment(\.scenePhase) var phase
  @State private var draft: PocketFile?
  @State private var picking = false
  var body: some View {
    Section("Connected tools") {
      if !pocket.watchRequest.isEmpty {
        Button(pocket.watchRequest + " Dismiss") { pocket.watchRequest = "" }
      }
      Toggle("Widget and Siri summaries", isOn: $pocket.showCounts)
        .onChange(of: pocket.showCounts) { _, on in
          UserDefaults.standard.set(on, forKey: "showCounts")
          pocket.cache(pocket.summary)
        }
      Text(
        "Share counts and CPU and RAM percentages for ten minutes. Add the medium Jobdeck widget and use its switch to change views."
      ).font(.caption)
      if let info = pocket.summary?.access {
        if info.diagnostics == true {
          Button("Run fresh Mac diagnostics") { pocket.submit(PocketRequest(kind: .diagnose)) }
            .disabled(pocket.busy)
        }
        if let briefing = info.briefing {
          Text(briefing).privacySensitive()
          Toggle("Morning notice with alerts", isOn: $pocket.morning)
          Text("Once between 5 am and noon on a connected refresh with alerts enabled.").font(
            .caption)
        }
        Toggle("Nearby privacy signal", isOn: $pocket.advertise).onChange(of: pocket.advertise) {
          _, on in
          pocket.radio.set(on ? info.proximity : nil)
        }
        if pocket.advertise {
          Text(
            "Keep Pocket open and arm proximity on the Mac. A temporary Bluetooth signal can trigger concealment when lost."
          ).font(.caption)
        }
      }
      if pocket.summary?.access != nil && !pocket.result.isEmpty {
        Text(pocket.result).foregroundStyle(.cyan)
      }
    }.onReceive(NotificationCenter.default.publisher(for: .init("RefreshJobdeck"))) { _ in
      if pocket.paired { pocket.ask(.summary) }
    }
    if let offer = pocket.summary?.access?.offer, pocket.file == nil {
      Section("File offered by Mac") {
        Text(offer.label)
        Button("Receive for review") { pocket.submit(PocketRequest(kind: .fetch, id: offer.id)) }
          .disabled(pocket.busy)
      }
    }
    if pocket.file != nil { Section("From Mac") { SaveHandoff(item: $pocket.file) } }
    if let id = pocket.summary?.access?.receiveID {
      Section("Send one file to Mac") {
        if let draft, draft.id == id {
          Text(draft.offer.label)
          Button("Send this file") {
            if let packet = try? draft.packet() {
              pocket.ask(.parcel, packet: packet)
              self.draft = nil
            }
          }.disabled(pocket.busy)
          Button("Cancel") { self.draft = nil }
        } else {
          Button("Select file…") { picking = true }
          Text("PDF, PNG, JPEG, TXT, Markdown, CSV, JSON or RTF up to 512 KiB.").font(.caption)
        }
      }.fileImporter(isPresented: $picking, allowedContentTypes: [.data]) { result in
        draft = try? PocketFile.read(result.get(), id: id)
        if draft == nil { pocket.result = "Unsupported or unavailable file." }
      }.onChange(of: phase) { _, p in if p == .background { draft = nil } }
    }
  }
}
