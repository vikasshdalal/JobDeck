import Charts
import SwiftUI

struct Insights: Decodable {
  struct Day: Decodable {
    let day: String
    let manual, scheduled, automation, imported, external, bridge: Int
    let incoming, outgoing, other, attempts, verified, backoff, withheld, aborted, uncertain,
      drafts, edits, answered, waitMinutes, later, observed, continued: Int
  }
  struct Watchdog: Decodable {
    struct Change: Decodable {
      let at: Int
      let reason: String
    }
    let verified, gap, drops: Int
    let continuous: Int?
    let changes: [Change]
  }
  let watchdog: Watchdog
  let scheduleKnown: Bool
  let days: [Day]
  let activity: [String: Int]
  let held, uncertain, paused, drafts: Int
  let zone: String
}

struct ConversationStats: View {
  let model: Dashboard
  @ObservedObject var pulse: Pulse
  @ObservedObject var hub: Communications
  @State var slot = 1
  @State var period = 7
  @State var report: Insights?
  @State var reportSlot = 0
  @State var status = ""
  @State var pause: PhoneCommand?
  @State var result = ""
  @State var revision = UUID()
  func load(_ number: Int) async {
    if reportSlot != number { report = nil }
    status = "Reading aggregate history…"
    do {
      let response = try await hub.request(number, "/api/insights")
      guard !Task.isCancelled else { return }
      reportSlot = number
      report = try JSONDecoder().decode(
        Insights.self, from: JSONSerialization.data(withJSONObject: response))
      status = "As of " + Date().formatted()
    } catch {
      if !Task.isCancelled {
        report = nil
        status = "Insights unavailable. Refresh to retry."
      }
    }
  }
  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      HStack {
        Picker("Number", selection: $slot) {
          Text("First").tag(1)
          Text("Second").tag(2)
        }.pickerStyle(.segmented).frame(width: 206)
        Picker("Period", selection: $period) {
          Text("Today").tag(1)
          Text("7 days").tag(7)
          Text("30 days").tag(30)
        }.pickerStyle(.segmented).frame(width: 260)
        Spacer()
        Button("Refresh") {
          revision = UUID()
          Task { await hub.check() }
        }
      }
      emergency
      MessageDesk(model:model,hub:hub,slot:slot).id(slot)
      Text(status).foregroundStyle(steel)
      if let report, reportSlot == slot { totals(report) }
      links
    }.task(id: "\(slot)-\(revision)") {
      let key = slot
      await load(key)
      while !Task.isCancelled {
        try? await Task.sleep(for: .seconds(90))
        if !Task.isCancelled && NSApp.isActive { await load(key) }
      }
    }
  }
  func totals(_ r: Insights) -> some View {
    let days = Array(r.days.prefix(period))
    func count(_ k: KeyPath<Insights.Day, Int>) -> String {
      days.reduce(0) { $0 + $1[keyPath: k] }.formatted()
    }
    return Group {
      WeeklyCommunication(report: r, usage: hub.account[slot]?.today)
      Panel("Captured conversations  /  " + r.zone) {
        Values(items: [
          ("Active chats", String(r.activity[String(period)] ?? 0)),
          ("Incoming", count(\.incoming)), ("Outgoing", count(\.outgoing)),
          ("Verified assistant", count(\.automation)),
          ("Scheduled", r.scheduleKnown ? count(\.scheduled) : "—"),
          ("Other bridge", count(\.bridge)), ("Outside bridge", count(\.external)),
          ("Imported", count(\.imported)),
          ("Owner confirmed", count(\.manual)), ("Unattributed", count(\.other)),
        ])
        if period > 1 {
          Chart(days.reversed(), id: \.day) { d in
            BarMark(x: .value("Day", String(d.day.suffix(5))), y: .value("Messages", d.incoming))
              .foregroundStyle(by: .value("Direction", "Incoming"))
            BarMark(x: .value("Day", String(d.day.suffix(5))), y: .value("Messages", d.outgoing))
              .foregroundStyle(by: .value("Direction", "Outgoing"))
          }.frame(height: 132).chartForegroundStyleScale(["Incoming": ice, "Outgoing": lilac])
        }
        Text(
          "Outside bridge includes possible manual sends. Receipt IDs identify assistant and scheduled messages. Only explicit owner evidence counts as confirmed. Captures can be incomplete."
        ).foregroundStyle(steel)
      }
      Panel("Reply activity  /  selected period") {
        Values(items: [
          ("AI attempts", count(\.attempts)), ("Verified sends", count(\.verified)),
          ("Owner reviews", count(\.withheld)), ("AI backoffs", count(\.backoff)),
          ("Didn’t start", count(\.aborted)), ("Uncertain events", count(\.uncertain)),
          ("Drafts created", count(\.drafts)),
        ])
        Text(
          "Verified sends include reactions, check-ins and approved drafts. A backoff records a failed generation attempt. Uncertainty can resolve later."
        ).foregroundStyle(steel)
        if let u = hub.account[slot]?.today {
          Text(u.quotaLabel + " AI attempts left today · " + pulse.book.pace(slot: slot, usage: u))
            .foregroundStyle(ice)
        }
        DisclosureGroup("Daily generation and send history") {
          Lines(
            days.map {
              "\($0.day) · \($0.attempts) AI · \($0.verified) verified · \($0.backoff) backoffs · \($0.aborted) aborted · \($0.uncertain) uncertain"
            })
        }
      }
      Panel("Needs attention  /  current") {
        Values(items: [
          ("Held chats", "\(r.held)"), ("Paused chats", "\(r.paused)"),
          ("Unresolved sends", "\(r.uncertain)"), ("Draft targets", "\(r.drafts)"),
        ])
        Text(
          "Draft targets cover unprocessed messages with saved drafts in the last 30 days. Check eligibility in the original conversation."
        ).foregroundStyle(steel)
        Button("Review conversations") {
          hub.open(.chats, slot)
          model.area = .whatsapp
        }.buttonStyle(ControlStyle(tint: ice))
      }
    }
  }
  func duration(_ seconds: Int) -> String { "\(seconds/3600)h \(seconds/60%60)m \(seconds%60)s" }
  var links: some View {
    let samples = pulse.book.links.filter {
      $0.slot == slot && Date().timeIntervalSince($0.date) < 86400
    }
    let good = samples.filter(\.connected).count
    let lost = zip(samples, samples.dropFirst()).filter { $0.connected && !$1.connected }.count
    return Panel("Bridge · last 24 hours") {
      Values(items: [
        (
          "Verified samples",
          samples.isEmpty ? "—" : pct(Double(good) * 100 / Double(samples.count))
        ), ("Checks", String(samples.count)), ("Link drops", String(lost)),
        ("Status request", hub.account[slot]?.latency.map { "\($0) ms" } ?? "—"),
      ])
      if let w = report?.watchdog {
        Text("Bridge watchdog · independent event history").bold()
        Values(items: [
          ("Verified time", duration(w.verified)), ("Known gaps", duration(w.gap)),
          ("Interruptions", String(w.drops)), ("Continuous", w.continuous.map(duration) ?? "—"),
        ])
        Text(
          "Unaccounted time · " + duration(max(0, 86400 - w.verified - w.gap))
            + " · Capture interruptions include sync and sleep."
        ).foregroundStyle(steel)
        Lines(
          w.changes.map {
            Date(timeIntervalSince1970: Double($0.at)).formatted() + " · "
              + $0.reason.replacingOccurrences(of: "_", with: " ")
          })
      }
      Text(
        "Sampled link status while Jobdeck runs. Latency measures the local pairing check. Offline gaps and missing responses are excluded."
      ).foregroundStyle(steel)
    }
  }
  var emergency: some View {
    Panel("Emergency pause  /  all accounts") {
      HStack {
        Button("Both reply workers") { pause = .replies }
        Button("Schedules only") { pause = .schedules }
        Button("Pause everything") { pause = .both }
      }.buttonStyle(ControlStyle(tint: danger)).disabled(hub.pausing)
      Text(
        hub.pausing
          ? "Requesting pause…"
          : result.isEmpty
            ? "Reply and schedule controls are separate. In-flight sends may finish." : result
      ).foregroundStyle(gold)
    }.alert(
      "Confirm emergency pause",
      isPresented: Binding(get: { pause != nil }, set: { if !$0 { pause = nil } }),
      presenting: pause
    ) { target in
      Button("Pause", role: .destructive) {
        Task {
          result = await hub.pause(target)
          pulse.log("WhatsApp", result, true)
        }
      }
      Button("Cancel", role: .cancel) {}
    } message: { target in
      Text(
        (target == .both
          ? "Pause both reply workers and the scheduled queue?"
          : target == .replies
            ? "Pause replies on both numbers? The queue stays unchanged."
            : "Pause only the scheduled queue?")
          + " In-flight actions may finish. Resume separately in WhatsApp controls.")
    }
  }
}
