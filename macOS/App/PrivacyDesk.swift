import SwiftUI

enum MessageSignals {
  static func review(_ input: String) -> [String] {
    let text = String(input.prefix(6000)).lowercased()
    var rows = LinkReview.flags(text)
    if text.contains(where: { $0.isLetter }) {
      let simplified = text.folding(
        options: [.widthInsensitive, .diacriticInsensitive],
        locale: Locale(identifier: "en_US_POSIX")
      )
      .replacingOccurrences(
        of: #"[\u200b-\u200f\u202a-\u202e\u2060-\u2069\ufeff]"#, with: "",
        options: .regularExpression)
      for cue in LinkReview.flags(simplified) where !rows.contains(cue) { rows.append(cue) }
    }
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
      (
        #"(?:do not|don.t|never) (?:tell|contact|verify|call)|only (?:text|message) me"#,
        "Pressure to avoid independent verification"
      ),
      (
        #"(?:send|share|read|forward).{0,20}(?:otp|code|pin\b)|(?:ओटीपी|पासवर्ड|वेरिफिकेशन कोड)"#,
        "Request for a private code"
      ),
      (
        #"(?:upi|paytm|gpay|बैंक|पैसे).{0,30}(?:collect|request|transfer|भेज|जल्दी)"#,
        "Payment or collect request"
      ),
    ] where text.range(of: pattern, options: .regularExpression) != nil { rows.append(reason) }
    if input.count > 6000 { rows.append("Review limited to the first 6,000 characters.") }
    return rows.isEmpty ? ["No matching cues. Authenticity remains unknown."] : rows
  }
}
extension ControlRoom {
  func connections() {
    guard !busy, model?.sentinel.state.paused == false else { return }
    busy = true
    let token = previewToken
    networkStatus = "Checking visible connections…"
    comparison = nil
    Task {
      defer { busy = false }
      do {
        guard token == previewToken, model?.sentinel.state.paused == false else { return }
        let raw = try await CareMonitor.records(["task": "flows"])
        guard token == previewToken else { return }
        guard model?.sentinel.state.paused == false,
          let result = NetworkComparison(
            raw: raw, previous: state.network, baseline: state.networkAt)
        else {
          networkStatus = "Incomplete snapshot. Prior baseline retained."
          return
        }
        comparison = result
        networkStatus = result.summary
        note("Compared visible connections · " + result.summary)
      } catch {
        if token == previewToken {
          networkStatus = "Network view unavailable. Prior baseline retained."
        }
      }
    }
  }
  func acceptComparison() {
    guard !busy, issue.isEmpty, !CareMonitor.isHidden, model?.sentinel.state.paused == false,
      let result = comparison, !result.capped, result.baseline == state.networkAt,
      MachineEvidence.recent(result.date)
    else {
      networkStatus = "Capture a fresh, complete comparison before updating."
      return
    }
    state.network = result.groups
    state.networkAt = result.date
    networkStatus = "Baseline saved · \(result.groups.count) observed groups"
    comparison = nil
    note(networkStatus)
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
  @State private var onlyPriority = false
  @State private var showNetwork = false
  var exposure: [String] {
    var events = model.pulse.book.events.filter { $0.group == "Identity" }.map {
      ($0.date, $0.text)
    }
    for topic in ReviewTopic.all {
      if let row = monitor.state.reviews[topic.id] {
        events.append((row.date, topic.title + (row.followUp ? " · follow-up" : " · reviewed")))
      }
    }
    if onlyPriority { events = [] }
    for event in monitor.state.events where event.important {
      events.append((event.date, event.title))
    }
    return events.sorted { $0.0 > $1.0 }.prefix(30).map { $0.0.formatted() + " · " + $0.1 }
  }
  var body: some View {
    Panel("Containment  /  Manual") {
      Button("Emergency pause and conceal", role: .destructive) { confirm = true }.disabled(
        center.containing
      )
      .confirmationDialog(
        "Conceal Jobdeck, stop Pocket and provider checks, disable active network probes and API comparisons, suspend routines and request both account and scheduler pauses?",
        isPresented: $confirm
      ) {
        Button("Pause and conceal", role: .destructive) { center.panic() }
      }
      Text(
        "Does not stop unrelated Mac jobs, recall messages or cancel actions already in progress. Reveal Jobdeck to verify each pause. Review bridge and scheduler status, check your accounts, then re-enable services individually."
      )
      if !center.emergency.isEmpty {
        Text(center.emergency).foregroundStyle(gold)
        ContainmentStatus(hub: model.communications, center: center)
      }
      if !center.issue.isEmpty { Text(center.issue).foregroundStyle(danger) }
    }
    Panel("Exposure history  /  Devices") {
      let stale = monitor.stale || monitor.state.paused
      Values(items: [
        ("Mac", monitor.state.paused ? "Paused" : stale ? "Refresh" : "Current"),
        ("Priorities", stale ? "—" : String(monitor.priorities)),
        ("Reviews due", String(monitor.pendingReviews)),
        ("Device records", String(monitor.state.devices.count)),
      ])
      Text("Last Mac assessment · " + (monitor.state.last?.formatted() ?? "no scan"))
        .foregroundStyle(stale ? gold : steel)
      if monitor.pendingReviews > 0 {
        DisclosureGroup("Review queue") {
          ForEach(ReviewTopic.all.filter { monitor.state.due($0) }) { topic in
            let record = monitor.state.reviews[topic.id]
            Text(
              topic.title + " · "
                + (record == nil
                  ? "Never reviewed"
                  : record?.followUp == true ? "Follow-up requested" : "Due again"))
          }
          Button("Open review checklist") { model.open(.remedy) }
        }
      }
      TimelineView(.periodic(from: .now, by: 15)) { _ in
        if let health = phone.health {
          Text(health.detail).foregroundStyle(health.fresh ? ice : gold)
          if !health.fresh { Text("Refresh Pocket before relying on these readings.") }
        } else {
          Text("No live iPhone health session")
        }
      }
      ForEach(monitor.state.devices.sorted { $0.date > $1.date }) { d in
        let age = Date().timeIntervalSince(d.date)
        let status =
          age < 0
          ? "Check date"
          : d.manual && d.notes.isEmpty
            ? "Unreviewed" : age >= 30 * 86400 ? "Over 30 days old" : "Snapshot"
        Text(
          status + " · "
            + "\(d.name) · \(d.manual ? "manual":"imported") · \(d.flags) flags · \(d.unknown) unknown · \(d.date.formatted())"
        )
      }
      HStack {
        Button("Review devices") { model.open(.devices) }
        Button("Authorized checks") { model.open(.identity) }
      }
      Text(
        "Imported reports are unverified snapshots. Timeline includes user reviews, provider results and priority changes."
      ).foregroundStyle(steel)
      Toggle("Priority changes only", isOn: $onlyPriority)
      Lines(exposure.isEmpty ? ["No review evidence recorded yet."] : exposure)
    }
    Panel("Behavior and permission changes") {
      let samples = center.state.samples
      let changes = MachineEvidence.changes(samples)
      if let date = samples.last?.date {
        Text("Compared with up to 60 prior readings in 24 hours · last sample " + date.formatted())
          .foregroundStyle(MachineEvidence.recent(date) && !monitor.state.paused ? steel : gold)
      }
      Lines(
        changes.isEmpty
          ? ["No large deviations found or fewer than five comparable process samples."] : changes)
      Text(
        "Compare visible connection groups locally. Coverage is limited to observable sockets. A new group alone does not establish a threat."
      )
      Button("Compare visible connections") { center.connections() }.disabled(
        center.busy || monitor.state.paused)
      if let date = center.state.networkAt { Text("Saved baseline · " + date.formatted()) }
      Text(center.networkStatus).foregroundStyle(ice)
      if let delta = center.comparison {
        Text("Observed " + delta.date.formatted() + " · missing groups may simply be idle.")
        if delta.capped {
          Text("Reached the 300-group reporting limit. The saved baseline is unchanged.")
            .foregroundStyle(gold)
        }
        DisclosureGroup("Visible changes", isExpanded: $showNetwork) {
          Lines(delta.rows)
        }
        HStack {
          Button("Use snapshot as baseline") { center.acceptComparison() }.disabled(
            monitor.state.paused || delta.capped)
          Button("Discard") {
            center.comparison = nil
            center.networkStatus = ""
          }
        }
      }
      Text(
        "Permission changes reflect available records. Lost visibility does not establish revocation."
      ).foregroundStyle(steel)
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
      InspectionPanel(center: center, privatePage: true)
    }
    DrivePanel(provider: model.providers, model: model)
    Panel("Suspicious email or WhatsApp message") {
      Text(
        "Paste selected text without credentials or one-time codes. The review runs locally and does not open links. Verify requests through a separate known contact method."
      )
      TextEditor(text: $message).frame(height: 84).onChange(of: message) { findings = [] }
        .onReceive(model.care.$covered) {
          if $0 {
            message = ""
            findings = []
          }
        }
      if message.count > 6000 {
        Text("Only the first 6,000 characters will be checked.").foregroundStyle(gold)
      }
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
  @State private var filter = ""
  @State private var target = ""
  private var filtered: [AccessNote] {
    center.state.receipts.filter { $0.matches(filter, destination: target) }
  }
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
        "Clear local activity, performance samples, network and permission baselines, layout undo and Trash recovery records? Files in Trash stay there. Approved memories and settings stay.",
        isPresented: $purge
      ) {
        Button("Clear local records", role: .destructive) {
          center.clearPreviews()
          center.state.previous = []
          center.clearFlowResults()
          target = ""
          filter = ""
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
      HStack {
        TextField("Search actions and destinations", text: $filter).textFieldStyle(.roundedBorder)
        Picker("Destination", selection: $target) {
          Text("All").tag("")
          ForEach(Set(center.state.receipts.map(\.destination)).sorted(), id: \.self) {
            Text($0).tag($0)
          }
        }.frame(maxWidth: 310)
        Button("Reset") {
          filter = ""
          target = ""
        }
      }
      let matches = filtered
      Text("\(matches.count) of \(center.state.receipts.count) recorded actions").foregroundStyle(
        steel)
      LazyVStack(alignment: .leading, spacing: 10) {
        ForEach(matches) { item in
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
