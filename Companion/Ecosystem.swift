import ActivityKit
import CryptoKit
import HealthKit
import HomeKit
import LocalAuthentication
import SwiftUI
import UserNotifications
import WatchConnectivity

extension Pocket {
  static let instruments = ["CPU", "RAM", "Jobs", "Issues", "Sentinel", "Free"]
  func glance(_ row: PhoneSummary) -> Glance {
    let values = [
      row.cpu.map { "\(Int($0))%" }, row.ram.map { "\(Int($0))%" }, row.running.map(String.init),
      row.issues.map(String.init), row.priority.map(String.init),
      row.free.map { ByteCountFormatter.string(fromByteCount: Int64($0), countStyle: .file) },
    ]
    let items = Self.instruments.enumerated().compactMap { i, title in
      metrics.contains(title) ? Instrument(title: title, reading: values[i] ?? "—") : nil
    }
    return Glance(
      date: row.date, values: items, warning: (row.issues ?? 0) > 0 || (row.priority ?? 0) > 0)
  }
  func publish(_ row: PhoneSummary) {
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
  func submit(_ request: PocketRequest) {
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
      "Connect to show eligible lights, outlets, switches and scenes. Names stay on your iPhone."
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
  struct HomePanel: View {
    @StateObject var desk = HomeDesk()
    @State var review: HomeDesk.Choice?
    var body: some View {
      List {
        Text(desk.status)
        Button("Connect or refresh Home") { desk.connect() }
        ForEach(desk.homes, id: \.uniqueIdentifier) { home in
          Section(home.name) {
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
