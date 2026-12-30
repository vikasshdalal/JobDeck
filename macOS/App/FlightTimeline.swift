import SwiftUI

struct FlightEvent: Identifiable {
  let date: Date, source: String, title: String
  var warning = false
  var id: String { String(date.timeIntervalSince1970) + source + title }
  static func forecast(
    now: Date, end: Date, jobs: [Job], plans: [DayPlan], tasks: [LifeTask], goals: [StaffGoal],
    services: [HomeService], routines: [RoutineRule], flows: [WorkspaceFlow]
  ) -> [FlightEvent] {
    var rows = [FlightEvent]()
    func add(_ date: Date, _ from: String, _ title: String) {
      if date >= now && date < end { rows.append(.init(date: date, source: from, title: title)) }
    }
    for j in jobs {
      var cursor = now
      for _ in 0..<32 {
        guard let date = j.upcoming(after: cursor), date > cursor, date < end else { break }
        add(date, "Scheduled job", j.name)
        cursor = date
      }
    }
    for plan in plans {
      for event in plan.meetings {
        add(event.slot.start, "Calendar", event.busy ? "Busy event" : "Available event")
      }
    }
    for t in tasks where t.completed == nil { add(t.due, t.kind.rawValue, t.title) }
    for g in goals where !g.progress(tasks).complete { add(g.due, "Goal", g.title) }
    for s in services where s.done == nil || s.interval > 0 { add(s.due, "Home service", s.title) }
    let c = Calendar.current
    for index in 0...31 {
      guard let day = c.date(byAdding: .day, value: index, to: c.startOfDay(for: now)), day < end
      else { break }
      for r in routines where r.weekday == nil || r.weekday == c.component(.weekday, from: day) {
        if let d = c.date(bySettingHour: r.hour, minute: r.minute, second: 0, of: day) {
          add(d, "Routine", r.title)
        }
      }
      for f in flows where f.enabled && f.trigger == .morning {
        if let d = c.date(bySettingHour: f.hour, minute: 0, second: 0, of: day) {
          add(d, "Workspace", f.title)
        }
      }
    }
    return rows.sorted { $0.date == $1.date ? $0.title < $1.title : $0.date < $1.date }
  }
  static func episode(_ rows: [FlightEvent], around date: Date, minutes: Int) -> [FlightEvent] {
    rows.filter { abs($0.date.timeIntervalSince(date)) <= Double(minutes) * 60 }.sorted {
      $0.date < $1.date
    }
  }
}
@MainActor extension Dashboard {
  func flightEvents(_ now: Date, period: Int) -> [FlightEvent] {
    let c = Calendar.current
    let end =
      period == 0
      ? now.addingTimeInterval(86400)
      : c.date(byAdding: period == 1 ? .day : .month, value: period == 1 ? 7 : 1, to: now) ?? now
    let plans = day.fresh(.calendar) ? [day.plan, day.tomorrow].compactMap { $0 } : []
    return FlightEvent.forecast(
      now: now, end: end, jobs: warning == nil ? active : [], plans: plans,
      tasks: controls.state.deadlines ?? [], goals: controls.staff.goals,
      services: dwelling.preferences.services, routines: care.journal.approvals,
      flows: controls.flows)
  }
  var recentEvents: [FlightEvent] {
    var rows = (pulse.book.events + care.journal.incidents + flight.events).map {
      FlightEvent(date: $0.date, source: $0.group, title: $0.text, warning: $0.warning)
    }
    rows += dwelling.journal.events.map {
      FlightEvent(date: $0.time, source: "Home", title: $0.title)
    }
    rows += pulse.book.links.map {
      FlightEvent(
        date: $0.date, source: "Link",
        title: "Account \($0.slot) · " + ($0.connected ? "connected" : "disconnected"),
        warning: !$0.connected)
    }
    rows += controls.state.receipts.prefix(120).map {
      FlightEvent(date: $0.date, source: "Audit", title: $0.action)
    }
    var seen = Set<String>()
    return rows.filter { seen.insert($0.id).inserted }.sorted { $0.date > $1.date }
  }
}
struct FlightTimeline: View {
  let model: Dashboard
  @ObservedObject var flight: FlightCenter
  @State private var mode = 0
  @State private var days = 0
  @State private var source = "All"
  @State private var rows = [FlightEvent]()
  @State private var anchor: Date?
  @State private var span = 15
  @State private var position = 0
  @State private var playing = false
  @State private var limit = 40
  func refresh() {
    playing = false
    position = 0
    source = "All"
    limit = 40
    rows = mode == 0 ? model.flightEvents(Date(), period: days) : model.recentEvents
    anchor = rows.first(where: { $0.warning })?.date ?? rows.first?.date
  }
  var body: some View {
    Panel("Time navigator") {
      Picker("Mode", selection: $mode) {
        Text("Future").tag(0)
        Text("Incident replay").tag(1)
      }.pickerStyle(.segmented)
      if mode == 0 {
        Picker("Range", selection: $days) {
          Text("24 hours").tag(0)
          Text("7 days").tag(1)
          Text("Month").tag(2)
        }.pickerStyle(.segmented)
        Text(
          "Projections from Life, home upkeep, goals and configured schedules. Calendar covers available today and tomorrow readings only. Actual runs require permissions and availability."
        ).foregroundStyle(steel)
      } else {
        Text(
          "Select an event to inspect a time window. Related timing does not establish cause. Playback never reruns actions."
        ).foregroundStyle(steel)
        if let anchor { player(anchor) }
      }
      HStack {
        Picker("Source", selection: $source) {
          Text("All").tag("All")
          ForEach(Set(rows.map(\.source)).sorted(), id: \.self) { Text($0) }
        }.frame(maxWidth: 300)
        Button("Refresh") { refresh() }
      }
      let filtered = rows.filter { source == "All" || source == $0.source }
      if filtered.isEmpty { Text("No matching events in this snapshot.") }
      ForEach(Array(filtered.prefix(limit).enumerated()), id: \.offset) { _, row in
        HStack {
          Text(row.date.formatted()).monospacedDigit().foregroundStyle(steel)
          Text(row.source).foregroundStyle(row.warning ? gold : ice)
          Text(row.title)
          Spacer()
          if mode == 1 {
            Button("Inspect") {
              playing = false
              position = 0
              self.anchor = row.date
            }
          }
        }
      }
      if filtered.count > limit { Button("Show more") { limit += 40 } }
    }.onAppear { refresh() }.onChange(of: days) { _, _ in refresh() }.onChange(of: mode) { _, _ in
      refresh()
    }
  }
  @ViewBuilder func player(_ time: Date) -> some View {
    let clip = FlightEvent.episode(rows, around: time, minutes: span)
    if !clip.isEmpty {
      let cursor = min(position, clip.count - 1)
      let row = clip[cursor]
      Stepper("± \(span) minutes from " + time.formatted(), value: $span, in: 5...120, step: 5)
        .onChange(of: span) { _, _ in
          position = 0
          playing = false
        }
      Text("\(cursor+1) / \(clip.count)   ·   " + row.date.formatted() + "   ·   " + row.source)
        .micro(12).foregroundStyle(ice)
      Text(row.title).font(.headline).foregroundStyle(row.warning ? gold : mintLight)
      HStack {
        Button(playing ? "Pause" : "Play") {
          if !playing && cursor == clip.count - 1 { position = 0 }
          playing.toggle()
        }
        Slider(
          value: Binding(
            get: { Double(cursor) },
            set: { v in
              playing = false
              position = Int(v)
            }), in: 0...Double(max(1, clip.count - 1)), step: 1)
      }.disabled(clip.count < 2).task(id: playing) {
        while playing && !Task.isCancelled {
          do { try await Task.sleep(for: .milliseconds(1450)) } catch { return }
          if position >= clip.count - 1 {
            playing = false
            return
          }
          position += 1
        }
      }
    }
  }
}
