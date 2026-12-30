import SwiftUI

enum MessageSignals {
  static func review(_ input: String) -> [String] {
    let text = String(input.prefix(6000)).lowercased()
    var rows = LinkReview.flags(text)
    for (pattern, reason) in [
      (
        #"(new number|lost my phone|it.s me|your (boss|ceo)|don.t call|can.t talk)"#,
        "Possible impersonation or channel change"
      ),
      (
        #"(scan (this|the) qr|remote access|anydesk|screen.?shar|install this)"#,
        "Device access or QR request"
      ),
      (
        #"(change.{0,24}bank|new.{0,16}account|different.{0,12}payment|payee)"#,
        "Possible payment redirection"
      ),
      (
        #"(delivery failed|parcel held|customs fee|toll overdue|missed delivery)"#,
        "Unexpected delivery or fee"
      ),
    ] where text.range(of: pattern, options: .regularExpression) != nil { rows.append(reason) }
    return rows.isEmpty ? ["No matching cues. Authenticity remains unknown."] : rows
  }
}
extension ControlRoom {
  func connections() {
    guard !busy, model?.sentinel.state.paused == false else { return }
    busy = true
    status = "Checking visible connections…"
    insights = []
    Task {
      defer { busy = false }
      do {
        let raw = try await CareMonitor.records(["task": "flows"])
        guard model?.sentinel.state.paused == false else { return }
        let items = Set(
          raw.map { $0.components(separatedBy: "  ·  ").dropLast().joined(separator: " · ") })
        let added = items.subtracting(state.network)
        let first = state.networkAt == nil
        insights = Array((first ? items : added).sorted().prefix(80))
        state.network = items.sorted()
        state.networkAt = Date()
        status =
          first
          ? "Baseline · \(items.count) observed app, scope and port groups"
          : "\(added.count) groups new since the prior snapshot"
        note(status)
      } catch { status = "Network view unavailable. Prior baseline retained." }
    }
  }
}
struct PrivacyDesk: View {
  @ObservedObject var center: ControlRoom
  @ObservedObject var model: Dashboard
  @ObservedObject var monitor: SentinelMonitor
  @ObservedObject var phone: PhoneHost
  @State private var message = ""
  @State private var findings = [String]()
  @State private var confirm = false
  var exposure: [String] {
    var events = model.pulse.book.events.filter { $0.group == "Identity" }.map {
      ($0.date, $0.text)
    }
    for topic in ReviewTopic.all {
      if let row = monitor.state.reviews[topic.id] {
        events.append((row.date, topic.title + (row.followUp ? " · follow-up" : " · reviewed")))
      }
    }
    for event in monitor.state.events where event.important {
      events.append((event.date, event.title))
    }
    return events.sorted { $0.0 > $1.0 }.prefix(30).map { $0.0.formatted() + " · " + $0.1 }
  }
  var body: some View {
    Panel("Containment  /  Manual") {
      Button("Emergency pause and conceal", role: .destructive) { confirm = true }
        .confirmationDialog(
          "Conceal Jobdeck, stop Pocket and provider checks, suspend routines and request both WhatsApp pauses?",
          isPresented: $confirm
        ) {
          Button("Pause and conceal", role: .destructive) { center.panic() }
        }
      Text(
        "Does not stop unrelated Mac jobs, recall messages or cancel actions already in progress. Reveal Jobdeck to verify each pause. Review bridge and scheduler status, check your accounts, then re-enable services individually."
      )
      Text(center.emergency).foregroundStyle(gold)
    }
    Panel("Exposure history  /  Devices") {
      Text(
        "This Mac · \(monitor.priorities) priorities · \(monitor.state.last?.formatted() ?? "no scan")"
      )
      Text(phone.health?.detail ?? "No live iPhone health session")
      ForEach(monitor.state.devices) { d in
        Text(
          "\(d.name) · \(d.manual ? "manual":"imported") · \(d.flags) flags · \(d.unknown) unknown · \(d.date.formatted())"
        )
      }
      HStack {
        Button("Review devices") { model.open(.devices) }
        Button("Authorized checks") { model.open(.identity) }
      }
      Text(
        "Imported reports are unverified snapshots. Timeline includes user reviews, provider results and priority changes."
      ).foregroundStyle(steel)
      Lines(exposure.isEmpty ? ["No review evidence recorded yet."] : exposure)
    }
    Panel("Behavior and permission changes") {
      let changes = MachineEvidence.changes(center.state.samples)
      Lines(
        changes.isEmpty
          ? ["No large deviations found or fewer than five comparable process samples."] : changes)
      Text(
        "Compare visible connection groups locally. Coverage is limited to observable sockets. A new group alone does not establish a threat."
      )
      Button("Compare and update network baseline") { center.connections() }.disabled(
        center.busy || monitor.state.paused)
      if let date = center.state.networkAt { Text("Last baseline · " + date.formatted()) }
      Button("Choose an app in Shield") { model.open(.shield) }
      Lines(
        center.state.receipts.filter {
          $0.action.hasPrefix("Observed access") || $0.action.hasPrefix("Jobdeck sensors")
        }.prefix(12).map { $0.date.formatted() + " · " + $0.action })
    }
    Panel("Before sharing  /  Folder checks") {
      Text(
        "Text scans inspect up to 16 MiB and 512 KiB per file, including hidden files. Results show paths and categories. Cloud metadata checks use local permissions and names only. Opening placeholders may fetch content. Skipped files, Git history and provider ACLs require separate review."
      ).foregroundStyle(steel)
      HStack {
        Button("Personal data…") { center.inspect("personal") }
        Button("GitHub review…") { center.inspect("release") }
        Button("Cloud folder…") { center.inspect("cloud") }
      }.disabled(center.busy)
      Text(center.status).foregroundStyle(ice)
      Lines(center.insights)
      if !center.insights.isEmpty {
        Button("Dismiss results") {
          center.insights = []
          center.status = ""
        }
      }
    }
    DrivePanel(provider: model.providers, model: model)
    Panel("Suspicious email or WhatsApp message") {
      Text(
        "Paste selected text without credentials or one-time codes. The review runs locally and does not open links. Verify requests through a separate known contact method."
      )
      TextEditor(text: $message).frame(height: 84).onChange(of: message) { findings = [] }
      HStack {
        Button("Check cues") {
          findings = MessageSignals.review(message)
          center.note("Selected message checked locally")
        }.disabled(message.isEmpty)
        Button("Clear") {
          message = ""
          findings = []
        }
      }
      Lines(findings)
    }.onDisappear {
      message = ""
      findings = []
    }
  }
}

struct RuleBook: View {
  @ObservedObject var center: ControlRoom
  @ObservedObject var model: Dashboard
  @State private var purge = false
  var body: some View {
    Panel("Standing permissions  /  Local enforcement") {
      Text(
        "These permissions govern the new tools and Operations routines. Existing job schedules and WhatsApp services retain their separate controls. Disabling a policy prevents new requests. In-flight requests may finish. Turning routines back on may resume previously approved schedules."
      )
      ForEach(Authority.allCases, id: \.self) { key in
        Toggle(
          key.rawValue,
          isOn: Binding(
            get: { center.state.rules.contains(key) }, set: { enabled in center.set(key, enabled) })
        )
        .disabled(!center.issue.isEmpty || (key == .cloud && center.allowed(.offline)))
      }
      Text(
        "Offline mode takes priority over the comparison permission. Each external evaluation also requires confirmation."
      ).foregroundStyle(steel)
      Button("Emergency controls") { model.open(.privacy) }
    }
    ReleasePanel(center: center)
    Panel("Action history  /  Data destinations") {
      Text(
        "Up to 400 local records for these tools, selected provider checks, job changes and bridge commands. This is an app log, not a system traffic monitor. External requests are logged as attempts. Preserves no message bodies or keys."
      )
      HStack {
        Button("Trash recovery · \(center.state.bin.count)") { model.open(.clean) }
        Button("Undo window layout") { center.applySpace(true) }.disabled(
          center.state.previous.isEmpty || center.busy || !center.allowed(.workspace))
        Button("Clear records…") { purge = true }.disabled(center.moving || center.busy)
      }.confirmationDialog(
        "Clear local activity, performance samples, network and permission baselines and Trash recovery records? Files in Trash stay there. Approved memories and settings stay.",
        isPresented: $purge
      ) {
        Button("Clear local records", role: .destructive) {
          center.state.receipts = []
          center.state.samples = []
          center.state.network = []
          center.state.networkAt = nil
          center.state.lastGrants = [:]
          center.state.bin = []
          center.state.batches = []
          center.save()
        }
      }
      Text(
        "Undo is limited to recoverable cache moves, window geometry and app rollback. Job execution, messages and external requests cannot be undone."
      ).foregroundStyle(steel)
      LazyVStack(alignment: .leading, spacing: 10) {
        ForEach(center.state.receipts) { item in
          VStack(alignment: .leading) {
            Text(item.action)
            Text(item.date.formatted() + " · " + item.destination).font(.caption).foregroundStyle(
              steel)
          }
        }
      }
    }
  }
}
