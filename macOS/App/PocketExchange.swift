import CoreBluetooth
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class NearbyMonitor: NSObject, ObservableObject, @preconcurrency CBCentralManagerDelegate {
  private var central: CBCentralManager?
  private var service: CBUUID?
  @Published var last = Date.distantPast
  @Published var status = ""
  var expired: Bool { Date().timeIntervalSince(last) > 45 }
  func begin(_ id: UUID) {
    stop()
    last = Date()
    status = "Waiting for Pocket signal"
    service = CBUUID(nsuuid: id)
    central = CBCentralManager(delegate: self, queue: .main)
  }
  func stop() {
    if central?.isScanning == true { central?.stopScan() }
    central = nil
    service = nil
    status = ""
  }
  func centralManagerDidUpdateState(_ central: CBCentralManager) {
    guard central === self.central, let service else { return }
    guard central.state == .poweredOn else {
      status = "Bluetooth unavailable · cover timer running"
      return
    }
    central.scanForPeripherals(
      withServices: [service], options: [CBCentralManagerScanOptionAllowDuplicatesKey: true])
  }
  func centralManager(
    _ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
    advertisementData: [String: Any], rssi RSSI: NSNumber
  ) {
    guard central === self.central, (-80 ... -1).contains(RSSI.intValue) else { return }
    last = Date()
    status = "Nearby signal received"
  }
}
struct PocketExchange: View {
  let model: Dashboard
  @ObservedObject var session: PocketSession
  @ObservedObject var controls: ControlRoom
  @State private var pick = false
  @State private var draft: PocketFile?
  @State private var issue = ""
  var body: some View {
    Toggle("Allow fresh resource checks from Pocket", isOn: $session.diagnostics)
    Toggle("Share daily counts for morning briefing and follow-ups", isOn: $session.morning)
    DisclosureGroup("Nearby privacy and file handoff") {
      Text(
        "Enable proximity on the phone too. After 45 seconds without its Bluetooth signal Jobdeck conceals itself once. Closing Pocket can trigger this. Signal range varies. Only reveal manually."
      ).foregroundStyle(steel)
      if session.beacon != nil {
        NearbyState(nearby: session.nearby)
        Button("Disarm proximity") {
          session.beacon = nil
          session.nearby.stop()
        }
      } else {
        Button("Arm proximity cover") {
          let id = UUID()
          session.nearby.begin(id)
          session.beacon = id
        }
      }
      Divider()
      if controls.allowed(.handoffFiles) {
        Text("PDF, images, text, Markdown, CSV, JSON or RTF · 512 KiB · expires in five minutes.")
        if let draft {
          Text(draft.offer.label)
          Button("Offer this file to paired Pocket") {
            session.outgoing = draft
            session.fileExpiry = Date().addingTimeInterval(300)
            self.draft = nil
          }
          Button("Cancel") { self.draft = nil }
        } else if let offer = session.outgoing {
          Text("Offered · " + offer.offer.label)
        } else if session.incoming != nil {
          SaveHandoff(item: $session.incoming)
        } else if session.receiveID != nil {
          Text("Waiting for one file from Pocket…")
        } else {
          HStack {
            Button("Select file…") { pick = true }
            Button("Receive one file") {
              session.receiveID = UUID()
              session.fileExpiry = Date().addingTimeInterval(300)
            }
          }
        }
        if session.fileExpiry > Date() { Button("Cancel handoff") { session.discardFiles() } }
        Text(issue).foregroundStyle(gold)
      } else {
        Text("Enable selected file transfers in Policies first.").foregroundStyle(steel)
      }
    }.fileImporter(isPresented: $pick, allowedContentTypes: [.data]) { result in
      guard controls.allowed(.handoffFiles), !CareMonitor.isHidden else { return }
      draft = try? PocketFile.read(result.get())
      issue = draft == nil ? "Choose a supported file under the limit." : ""
    }.onChange(of: controls.allowed(.handoffFiles)) { _, _ in draft = nil }
      .onDisappear { draft = nil }
  }
}
private struct NearbyState: View {
  @ObservedObject var nearby: NearbyMonitor
  var body: some View { Text(nearby.status).foregroundStyle(ice) }
}
