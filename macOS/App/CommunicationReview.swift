import SwiftUI

extension TurnReport.Row {
  var fading: Bool { prior >= 4 && recent * 2 <= prior }
  func due(_ cadence: Int?, now: Date) -> Bool {
    guard let last, let cadence, cadence > 0 else { return false }
    return now.timeIntervalSince1970 - Double(last) >= Double(cadence) * 86400
  }
}

struct CatchUp: Decodable {
  struct Entry: Decodable, Identifiable {
    let id, text: String
    let at: Int
    var stamp: String {
      Date(timeIntervalSince1970: Double(at)).formatted(date: .abbreviated, time: .shortened)
    }
  }
  let count, questions: Int
  let highlights, latest, promises: [Entry]
}

struct RadarDesk: View {
  let model: Dashboard
  @ObservedObject var hub: Communications
  @ObservedObject var controls: ControlRoom
  let slot: Int
  let report: TurnReport
  @State private var selected = ""
  @State private var result: CatchUp?
  @State private var status = ""
  @State private var revision = UUID()
  @State private var alertTitle = ""
  @State private var due = Date()
  @State private var expanded = false
  func clear() {
    revision = UUID()
    status = ""
    result = nil
    alertTitle = ""
  }
  func load(_ row: TurnReport.Row) async {
    clear()
    let key = revision
    guard !CareMonitor.isHidden,
      let id = row.id.addingPercentEncoding(withAllowedCharacters: .alphanumerics)
    else { return }
    status = "Reading selected conversation…"
    do {
      let raw = try await hub.request(slot, "/api/catchup?contact=" + id)
      guard key == revision, selected == row.id, !CareMonitor.isHidden else { return }
      result = try JSONDecoder().decode(
        CatchUp.self, from: JSONSerialization.data(withJSONObject: raw))
      status = ""
    } catch { if key == revision { status = "Cannot review this conversation." } }
  }
  func followUp() {
    due = Date().addingTimeInterval(3600)
    alertTitle = "WhatsApp follow-up"
  }
  var body: some View {
    let rows = report.rows
    let now = Date()
    let dueRows = rows.filter { $0.due(controls.state.reconnect?[$0.token], now: now) }
    let signals = rows.filter {
      $0.delayed || $0.fading || $0.due(controls.state.reconnect?[$0.token], now: now)
    }
    VStack(alignment: .leading, spacing: 12) {
      Values(items: [
        ("Slow replies", "\(rows.filter(\.delayed).count)"),
        ("Losing momentum", "\(rows.filter(\.fading).count)"), ("Reconnect", "\(dueRows.count)"),
        ("Tracked", "\(rows.filter{controls.state.reconnect?[$0.token] != nil}.count)"),
      ])
      Text(
        "Activity compares the last seven days with the prior seven. Slow replies take at least twice your median and two hours, or a day with limited history."
      ).foregroundStyle(steel)
      ForEach(Array(signals.prefix(expanded ? signals.count : 5))) { row in
        HStack {
          Button(row.label) { selected = row.id }
          if row.delayed { Text("Waiting \(row.minutes) min").foregroundStyle(gold) }
          if row.fading { Text("\(row.prior) → \(row.recent) messages") }
          if row.due(controls.state.reconnect?[row.token], now: now) {
            Text("Reconnect").foregroundStyle(mintLight)
          }
        }
      }
      if signals.count > 5 { Button(expanded ? "Show less" : "All signals") { expanded.toggle() } }
      HStack {
        Picker("Conversation", selection: $selected) {
          Text("Choose a contact").tag("")
          ForEach(rows) { Text($0.label).tag($0.id) }
        }.onChange(of: selected) { _, _ in clear() }
        if let row = rows.first(where: { $0.id == selected }) {
          Button("Catch up") { Task { await load(row) } }
          Button("Plan reminder") { followUp() }
        }
      }
      if let row = rows.first(where: { $0.id == selected }) {
        Picker(
          "Suggest reconnecting after",
          selection: Binding(
            get: { controls.state.reconnect?[row.token] ?? 0 },
            set: { value in
              var choices = controls.state.reconnect ?? [:]
              choices[row.token] = value == 0 ? nil : value
              controls.state.reconnect = choices
              controls.note("Updated reconnect cadence")
            })
        ) {
          Text("Off").tag(0)
          ForEach([3, 7, 14, 30, 60], id: \.self) { Text("\($0) days").tag($0) }
        }.pickerStyle(.segmented)
        Text(
          "Last captured activity · "
            + (row.last.map { Date(timeIntervalSince1970: Double($0)).formatted() } ?? "Unknown")
        ).foregroundStyle(steel)
      }
      if !alertTitle.isEmpty {
        Text("The default Reminders list may sync. Review the title and date.")
        TextField("Title", text: $alertTitle)
        HStack {
          DatePicker("Due", selection: $due, in: Date()...)
          Button("Add reminder") {
            let action = VoicePlan.reminder(alertTitle, due)
            alertTitle = ""
            Task { status = (try? await action.approve(model)) ?? "Check Reminders access." }
          }.disabled(alertTitle.trimmingCharacters(in: .whitespaces).isEmpty || due <= Date())
          Button("Cancel") { alertTitle = "" }
        }
      }
      if !status.isEmpty { Text(status) }
      if let result { review(result) }
      if !controls.issue.isEmpty { Text(controls.issue).foregroundStyle(gold) }
    }.onDisappear { clear() }.onReceive(model.care.$covered) { if $0 { clear() } }
  }
  @ViewBuilder func review(_ r: CatchUp) -> some View {
    HStack {
      Text("30 days  /  \(r.count) since last reply · \(r.questions) possible open questions")
        .bold()
      Spacer()
      Button("Hide excerpts") { clear() }
    }
    ForEach(r.highlights) { item in Text(item.stamp + " · " + item.text).foregroundStyle(gold) }
    ForEach(r.latest) { item in Text(item.stamp + " · " + item.text) }
    Text(
      "Newest questions and updates only. Check possible promises against the chat. Automated replies count."
    ).foregroundStyle(steel)
    ForEach(r.promises) { item in
      let done = controls.state.resolvedPromises?.contains(item.id) == true
      HStack {
        Text(item.stamp + " · " + item.text).strikethrough(done)
        Spacer()
        if !done { Button("Follow up") { followUp() } }
        Button(done ? "Reopen" : "Resolved") {
          var items = controls.state.resolvedPromises ?? []
          if done { items.removeAll { $0 == item.id } } else { items.append(item.id) }
          controls.state.resolvedPromises = Array(items.suffix(500))
          controls.note("Updated follow-up status")
        }
      }
    }
  }
}

struct WeeklyCommunication: View {
  let report: Insights
  let usage: DailyUsage?
  func total(_ field: KeyPath<Insights.Day, Int>, offset: Int = 0) -> Int {
    report.days.dropFirst(offset).prefix(7).reduce(0) { $0 + $1[keyPath: field] }
  }
  var body: some View {
    let replies = total(\.answered)
    let previous = total(\.answered, offset: 7)
    let wait = replies > 0 ? "\(total(\.waitMinutes)/replies) min" : "—"
    let failures = total(\.aborted) + total(\.uncertain)
    Panel("Communication health  /  Rolling week") {
      Values(items: [
        ("Answered turns", "\(replies)"), ("Prior week", "\(previous)"), ("Mean wait", wait),
        ("Draft edits", "\(total(\.edits))"),
      ])
      Text(
        "\(total(\.drafts)) drafts · \(total(\.attempts)) quota attempts · \(total(\.verified)) verified sends · \(total(\.withheld)) held for review · \(failures) aborted or uncertain · \(total(\.backoff)) backoffs"
      )
      Text(
        "Today and six prior account days. Wait runs from the first incoming message to a captured reply of any origin. Edits count revisions."
      ).foregroundStyle(steel)
      if total(\.observed) > 0 {
        Text(
          "\(total(\.continued)) of \(total(\.observed)) replies with a full day of follow-up received another message within 24 hours."
        ).foregroundStyle(mintLight)
      }
      if let u = usage, u.day == report.days.first?.day {
        Text("\(u.remaining) of \(u.limit) left today · " + u.forecast()).foregroundStyle(ice)
        let active = report.days.dropFirst().prefix(14).filter { $0.attempts > 0 }
        if active.count >= 3 {
          let rest = active.map(\.later).sorted()
          let later = (rest[(rest.count - 1) / 2] + rest[rest.count / 2] + 1) / 2
          Text(
            "Median for the rest of the day across \(active.count) active days · \(later) attempts. "
              + (later > u.remaining ? "At risk of reaching the limit." : "Within remaining quota.")
          ).foregroundStyle(later > u.remaining ? gold : mintLight)
        }
      } else {
        Text("Waiting for current quota.").foregroundStyle(steel)
      }
    }
  }
}
