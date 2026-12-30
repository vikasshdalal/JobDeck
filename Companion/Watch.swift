import SwiftUI
import UserNotifications
import WatchConnectivity

final class Wrist: NSObject, ObservableObject, WCSessionDelegate {
  @Published var glance: Glance?
  @Published var alerts = false
  @Published var message = "Enable Watch in Pocket"
  override init() {
    super.init()
    if WCSession.isSupported() {
      WCSession.default.delegate = self
      WCSession.default.activate()
    }
  }
  func session(
    _ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: Error?
  ) {
    consume(session.receivedApplicationContext)
  }
  func session(_ session: WCSession, didReceiveApplicationContext app: [String: Any]) {
    consume(app)
  }
  func consume(_ app: [String: Any]) {
    DispatchQueue.main.async {
      guard let data = app["sample"] as? Data,
        let next = try? JSONDecoder().decode(Glance.self, from: data)
      else {
        self.glance = nil
        return
      }
      guard self.glance?.date != next.date else { return }
      if self.alerts && next.warning && !next.stale && self.glance?.warning != true {
        let note = UNMutableNotificationContent()
        note.title = "Jobdeck"
        note.body = "Review Mac alerts in Pocket."
        note.sound = .default
        UNUserNotificationCenter.current().add(
          .init(identifier: "watch.alert", content: note, trigger: nil), withCompletionHandler: nil)
      }
      self.glance = next
      self.message = "Updated"
    }
  }
  func refresh(_ review: Bool = false) {
    guard WCSession.default.isReachable else {
      message = "Open Pocket on iPhone"
      return
    }
    message = "Requesting snapshot…"
    WCSession.default.sendMessage(
      ["read": true, "review": review], replyHandler: { self.consume($0) },
      errorHandler: { _ in DispatchQueue.main.async { self.message = "Phone unavailable" } })
  }
}
@main struct WatchDeck: App {
  @StateObject var wrist = Wrist()
  var body: some Scene {
    WindowGroup {
      TimelineView(.periodic(from: .now, by: 30)) { _ in
        ScrollView {
          VStack(alignment: .leading) {
            Label("JOBDECK", systemImage: "waveform.path.ecg").foregroundStyle(.cyan).font(
              .headline)
            if let row = wrist.glance {
              Text(row.stale ? "Stale snapshot" : row.warning ? "Review alerts" : "Last update")
                .foregroundStyle(row.stale || row.warning ? Color.orange : Color.mint)
              Text(row.date, style: .relative).font(.caption2)
              ForEach(row.values) { item in
                HStack {
                  Text(item.title)
                  Spacer()
                  Text(item.reading).monospacedDigit().bold()
                }
              }
            }
            Text(wrist.message).font(.caption2)
            Button("Refresh") { wrist.refresh() }
            if let row = wrist.glance, row.warning, !row.stale {
              Button("Review on phone") { wrist.refresh(true) }
              Button("Acknowledge") {
                UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [
                  "watch.alert"
                ])
                wrist.message = "Acknowledged on Watch"
              }
            }
            Toggle(
              "Alerts",
              isOn: Binding(
                get: { wrist.alerts },
                set: { value in
                  Task {
                    wrist.alerts =
                      value
                      ? (try? await UNUserNotificationCenter.current().requestAuthorization(
                        options: [.alert, .sound])) == true : false
                  }
                }))
          }.padding(.horizontal, 6)
        }
      }
    }
  }
}
