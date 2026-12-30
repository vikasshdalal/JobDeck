import EventKit
import SwiftUI

struct LifeDesk: View {
  let model: Dashboard
  @ObservedObject var center: PersonalCenter
  @ObservedObject var day: DayCenter
  @ObservedObject var controls: ControlRoom
  @ObservedObject var recorder: RoutineRecorder
  @AppStorage("life.start") var start = 9
  @AppStorage("life.end") var end = 17
  @State private var page = 0
  @State private var draft: LifeTask?
  @State private var source: UUID?
  @State private var remove: LifeTask?
  var tasks: [LifeTask] { (controls.state.deadlines ?? []).sorted { $0.due < $1.due } }
  var pending: [LifeTask] { tasks.filter { $0.completed == nil } }
  var now: Date { day.now }
  func edit(_ item: LifeTask, from id: UUID? = nil) {
    draft = item
    source = id
  }
  func propose(_ title: String, from id: UUID? = nil, due: Date? = nil) {
    edit(
      LifeTask(
        title: String(title.prefix(180)), kind: .task, due: due ?? now.addingTimeInterval(3600),
        minutes: 25), from: id)
  }
  func save(_ item: LifeTask) {
    let prior = tasks.first { $0.id == item.id }
    controls.decision(.personal, prior == nil ? .accepted : item.completed != nil && prior?.completed == nil ? .completed : .edited)
    var list = tasks.filter { $0.id != item.id }
    list.append(item)
    controls.state.deadlines = list
    controls.note("Updated a local commitment")
  }
  var body: some View {
    Picker("Life", selection: $page) {
      Text("Plan").tag(0)
      Text("Deadlines").tag(1)
      Text("Inbox").tag(2)
      Text("Meeting notes").tag(3)
      Text("Week").tag(4)
      Text("Focus").tag(5)
    }.pickerStyle(.segmented).labelsHidden().disabled(draft != nil)
    if !controls.issue.isEmpty { Text(controls.issue).foregroundStyle(gold) }
    if let item = draft {
      TaskEditor(
        item: item,
        commit: { value in
          save(value)
          if let source, controls.issue.isEmpty { center.dismissed.insert(source) }
          draft = nil
        }, cancel: { draft = nil }
      ).id(item.id)
    }
    Group {
      switch page {
      case 0: plan
      case 1: deadlines
      case 2:
        WorkInbox(model:model,controls:controls,care:model.care,day:day,center:center)
        inbox
      case 3: MeetingReview(care: model.care, propose: { propose($0) })
      case 4: week
      default: FocusDesk(model: model, center: center)
      }
    }.disabled(draft != nil).onReceive(model.care.$covered) {
      if $0 {
        draft = nil
        remove = nil
      }
    }
  }
  var plan: some View {
    let plans = [day.plan, day.tomorrow].compactMap { $0 }.filter { $0.range.end > now }
    let projection = model.horizon(at: now)
    let shared = model.makePlan(projection)
    var schedule = LifePlanner.schedule(
      now: now, plans: projection.day.known ? plans : [], tasks: [], start: start, end: end)
    schedule.booked = shared.booked
    schedule.available = projection.day.free ?? 0
    schedule.tasks = shared.items.map { item in
      let extra = item.blocks.dropFirst().map { LifePlanner.clock($0.start) + "–" + LifePlanner.clock($0.end) }
      return LifePlanner.Proposal(title:item.task.title + (extra.isEmpty ? "" : " · continued " + extra.joined(separator:", ")),
        slot:item.blocks.first, warning:item.hold.isEmpty ? (item.risk ? "Past deadline" : "") : item.hold)
    }
    let deferred = schedule.tasks.filter { $0.slot == nil }.count
    return Group {
      Panel("Daily mission  /  " + now.formatted(date: .complete, time: .omitted)) {
        Values(items: [
          ("Busy today", shared.known ? "\(schedule.occupied) min" : "—"),
          ("Open from now", shared.known ? "\(schedule.available) min" : "—"), ("Planned", "\(schedule.booked) min"),
          ("No room", "\(deferred)"),
        ])
        HStack {
          Button("New task") { propose("") }
          Button("Review inbox") { page = 2 }
          Spacer()
          Stepper("Start \(start):00", value: $start, in: 0...max(0, end - 1)).fixedSize()
          Stepper("End \(end):00", value: $end, in: min(start + 1, 23)...23).fixedSize()
        }
        Text((controls.state.planner ?? PlanSettings()).assumptions).foregroundStyle(ice)
        if !shared.known {
          Text("Calendar unavailable · no task blocks assumed.").foregroundStyle(gold)
        }
        if let count = day.plan?.allDay, count > 0 {
          Text(
            "\(count) all-day \(count == 1 ? "event" : "events") · check availability before committing."
          ).foregroundStyle(
            gold)
        }
        if deferred > 0 || schedule.available < 30 {
          Text("Limited capacity · consider shortening tasks or moving a meeting.").foregroundStyle(
            gold)
        }
        if schedule.tasks.isEmpty {
          Text("Approve items in Inbox or add a deadline to plan your day.").foregroundStyle(steel)
        }
        ForEach(
          schedule.tasks.sorted {
            ($0.slot?.start ?? .distantFuture) < ($1.slot?.start ?? .distantFuture)
          }
        ) { item in proposal(item) }
      }
      Panel("Conflict resolution  /  Calendar") {
        if schedule.changes.isEmpty {
          Text(
            day.plan == nil
              ? "Connect Calendar to check for conflicts." : "No overlapping busy meetings found.")
        }
        ForEach(schedule.changes) { item in proposal(item) }
        Text(
          "Meeting alternatives are previews and do not change your plan. Review before making changes in Calendar."
        ).foregroundStyle(steel)
        HStack {
          Button("Open Calendar") { DaySource.calendar.launch() }
          Button("Plan travel") { center.tab = .day }
          Button("Prepare focus") { page = 5 }
        }
      }
    }
  }
  func proposal(_ item: LifePlanner.Proposal) -> some View {
    HStack {
      if let slot = item.slot {
        Text(
          (Calendar.current.isDate(slot.start, inSameDayAs: now) ? "Today" : "Tomorrow") + "  "
            + LifePlanner.clock(slot.start) + " – " + LifePlanner.clock(slot.end)
        ).foregroundStyle(ice).monospacedDigit()
      }
      Text(item.title).lineLimit(2)
      Spacer()
      Text(item.warning).foregroundStyle(gold)
    }.padding(10).background(ice.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
  }
  var deadlines: some View {
    Panel("Deadline radar  /  Local to this Mac") {
      HStack {
        Button("New task or deadline") { propose("") }
        Text("\(pending.filter{$0.due<now}.count) overdue · \(pending.count) open")
      }
      ForEach(pending + tasks.filter { $0.completed != nil }) { item in
        HStack {
          VStack(alignment: .leading) {
            Text(item.kind.rawValue + " · " + item.title).strikethrough(item.completed != nil)
            Text(item.due.formatted() + " · \(item.minutes) min").foregroundStyle(
              item.completed == nil && item.due < now ? gold : steel)
          }
          Spacer()
          Button(item.completed == nil ? "Done" : "Reopen") {
            var copy = item
            copy.completed = item.completed == nil ? Date() : nil
            save(copy)
          }
          Button("Edit") { edit(item) }
          Button("Delete") { remove = item }
        }
      }
    }.confirmationDialog(
      "Delete this local item?",
      isPresented: Binding(get: { remove != nil }, set: { if !$0 { remove = nil } }),
      presenting: remove
    ) { item in
      Button("Delete", role: .destructive) {
        controls.state.deadlines = tasks.filter { $0.id != item.id }
        controls.note("Removed a local commitment")
      }
    }
  }
  var inbox: some View {
    let leads = center.leads.filter { !center.dismissed.contains($0.id) }
    let events = day.plan?.meetings.filter { $0.slot.start > now } ?? []
    return Panel("Life inbox  /  Review before saving") {
      Values(items: [
        ("Mail unread", day.unread.map(String.init) ?? "—"),
        ("Due reminders", day.due.map(String.init) ?? "—"),
        ("Appointments", day.plan == nil ? "—" : String(events.count)),
        ("Library leads", "\(leads.count)"),
      ])
      HStack {
        Button("Choose mail or files") { center.tab = .sources }
        Button("Review deadlines") { page = 1 }
        Button("Open Reminders") { DaySource.reminders.launch() }
      }
      ReminderReview(
        care: model.care, enabled: day.due != nil, add: { title, date in propose(title, due: date) }
      )
      ForEach(Array(events.enumerated()), id: \.offset) { _, meeting in
        HStack {
          Text(
            LifePlanner.clock(meeting.slot.start) + " · "
              + (meeting.subject ?? "Calendar appointment"))
          Spacer()
          Button("Plan preparation") {
            propose("Prepare for " + (meeting.subject ?? "appointment"), due: meeting.slot.start)
          }
        }
      }
      ForEach(leads) { lead in
        Text(lead.source.kind.rawValue + " · " + lead.source.name).foregroundStyle(ice)
        Text(lead.sentence).lineLimit(3)
        HStack {
          Button("Review as task") { propose(lead.sentence, from: lead.id) }
          Button("Dismiss") { controls.decision(.personal,.dismissed); center.dismissed.insert(lead.id) }
        }
      }
    }
  }
  var week: some View {
    let report = LifePlanner.review(recorder.journal.samples, now: now, start: start, end: end)
    let since = Calendar.current.date(
      byAdding: .day, value: -6, to: Calendar.current.startOfDay(for: now))!
    let done = tasks.filter { ($0.completed ?? .distantPast) >= since }
    return Panel("Seven days  /  Personal review") {
      Values(items: [
        ("Completed", "\(done.count)"), ("Outstanding", "\(pending.count)"),
        ("Overdue", "\(pending.filter{$0.due<now}.count)"),
        ("Reminders done today", day.completedToday.map(String.init) ?? "—"),
      ])
      ForEach(done) { item in Text("✓ " + item.title).foregroundStyle(mintLight) }
      ForEach(pending.prefix(5)) { item in Text(item.due.formatted() + " · " + item.title) }
      Text("Working hours  /  \(start):00 – \(end):00").bold()
      if report.minutes > 0 {
        Values(items: [
          ("Observed", "\(report.minutes) min"), ("During meetings", "\(report.meeting) min"),
          ("Unobserved", "\(max(0,report.capacity-report.minutes)) min"),
          ("App switches", "\(report.switches)"),
        ])
        ForEach(
          report.apps.keys.sorted { report.apps[$0]! > report.apps[$1]! }.prefix(6), id: \.self
        ) { app in
          HStack {
            Text(app)
            Spacer()
            Text("\(report.apps[app] ?? 0) min · \(report.returns[app] ?? 0) switches in")
          }
        }
        if let app = report.returns.max(by: { $0.value < $1.value }), app.value >= 3 {
          Text(
            "Frequent switches to \(app.key). Consider batching those visits in one focus block."
          ).foregroundStyle(ice)
        }
      } else {
        Text("No samples in working hours. Optional activity tracking is in Routine.")
      }
      Text(
        "Includes weekends. Meeting time overlaps observed app time. Tracking is "
          + (recorder.enabled ? "on." : "off.")
      ).foregroundStyle(steel)
      Button("Review Routine") { center.tab = .activity }
    }
  }
}

private struct TaskEditor: View {
  @State var item: LifeTask
  let commit: (LifeTask) -> Void
  let cancel: () -> Void
  var body: some View {
    Panel("Review  /  Save locally") {
      TextField("Title", text: $item.title)
      Picker("Type", selection: $item.kind) {
        ForEach(LifeTask.Kind.allCases, id: \.self) { Text($0.rawValue).tag($0) }
      }.pickerStyle(.segmented)
      HStack {
        DatePicker("Due", selection: $item.due)
        Stepper("\(item.minutes) min", value: $item.minutes, in: 5...480, step: 5)
        Button("Save on Mac") { commit(item) }.disabled(
          item.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || item.title.count > 180)
        Button("Cancel", action: cancel)
      }
      Text("Up to 180 characters. This creates a planning entry only.").foregroundStyle(steel)
    }
  }
}

private struct ReminderReview: View {
  @ObservedObject var care: CareMonitor
  let enabled: Bool
  let add: (String, Date?) -> Void
  @State private var items = [(String, Date?)]()
  @State private var status = ""
  @State private var revision = UUID()
  func clear() {
    items = []
    status = ""
    revision = UUID()
  }
  var body: some View {
    HStack {
      Button("Read due reminder titles") {
        clear()
        let key = revision
        guard enabled, EKEventStore.authorizationStatus(for: .reminder) == .fullAccess else {
          status = "Connect Reminders first."
          return
        }
        let store = EKEventStore()
        let tomorrow = Calendar.current.dateInterval(of: .day, for: .now)!.end
        let predicate = store.predicateForIncompleteReminders(
          withDueDateStarting: nil, ending: tomorrow.addingTimeInterval(-1), calendars: nil)
        store.fetchReminders(matching: predicate) { rows in
          let list = rows?.prefix(50).map { ($0.title ?? "Reminder", $0.dueDateComponents?.date) }
          DispatchQueue.main.async {
            _ = store
            guard key == revision, !CareMonitor.isHidden, DaySource.reminders.enabled else {
              return
            }
            items = list ?? []
            status = list == nil ? "Reminders unavailable." : "\(items.count) titles · up to 50"
          }
        }
      }.disabled(!enabled)
      Text(status)
      if !items.isEmpty { Button("Clear titles") { clear() } }
    }.onReceive(care.$covered) { if $0 { clear() } }.onDisappear { clear() }.onChange(of: enabled) {
      _, _ in clear()
    }
    ForEach(items.indices, id: \.self) { i in
      HStack {
        Text(items[i].0)
        Spacer()
        Button("Review as task") { add(items[i].0, items[i].1) }
      }
    }
  }
}

private struct MeetingReview: View {
  @ObservedObject var care: CareMonitor
  let propose: (String) -> Void
  @State private var text = ""
  @State private var result: LifePlanner.Minutes?
  func clear() {
    text = ""
    result = nil
  }
  var body: some View {
    Panel("Meeting notes  /  Session only") {
      Text(
        "Paste an authorized transcript, one statement per line. Local English cues extract up to six notes, twenty decisions and twenty actions from the first 40,000 characters. Verify each suggestion."
      ).foregroundStyle(steel)
      TextEditor(text: $text).frame(height: 130).onChange(of: text) { _, _ in result = nil }
      HStack {
        Button("Extract notes") { result = LifePlanner.notes(text) }.disabled(text.isEmpty)
        Button("Clear") { clear() }
      }
      if let result {
        Text("Notes · \(result.notes.count)").foregroundStyle(ice)
        ForEach(result.notes.indices, id: \.self) { Text(result.notes[$0]).textSelection(.enabled) }
        Text("Decisions · \(result.decisions.count)").foregroundStyle(mintLight)
        ForEach(result.decisions.indices, id: \.self) {
          Text(result.decisions[$0]).textSelection(.enabled)
        }
        Text("Actions · \(result.actions.count)").foregroundStyle(gold)
        ForEach(result.actions.indices, id: \.self) { i in
          HStack {
            Text(result.actions[i])
            Spacer()
            Button("Review as task") { propose(result.actions[i]) }
          }
        }
      }
    }.onReceive(care.$covered) { if $0 { clear() } }.onDisappear { clear() }
  }
}

private struct FocusDesk: View {
  let model: Dashboard
  @ObservedObject var center: PersonalCenter
  @State private var minutes = 45
  @State private var layout: VoicePlan?
  @State private var feedback = ""
  var body: some View {
    Panel("Deep work  /  Quiet session") {
      Text(
        "Pause Jobdeck speech and routine personal notices. Meeting and travel alerts stay on if enabled. macOS Focus stays unchanged."
      ).foregroundStyle(steel)
      if let until = center.focusUntil, until > Date() {
        Text(until, style: .timer).font(.largeTitle.monospacedDigit()).foregroundStyle(ice)
        Button("End session") { center.focusUntil = nil }
      } else {
        Stepper("\(minutes) minute block", value: $minutes, in: 10...180, step: 5)
        Button("Start quiet session") {
          model.reply.stop()
          center.focusUntil = Date().addingTimeInterval(Double(minutes) * 60)
        }
      }
      Button("Preview saved workspace") {
        layout = VoicePlan.review("restore workspace", model: model)
        feedback = ""
      }
      if let layout {
        Text(layout.summary)
        if case .layout = layout {
          Button("Restore listed windows") {
            self.layout = nil
            Task {
              feedback =
                (try? await layout.approve(model))
                ?? "Check workspace permissions and saved layout."
            }
          }
        }
      }
      Text(feedback)
    }
  }
}

struct PackingPane: View {
  let model: Dashboard
  let trip: LocalTravel
  let weather: String
  @State private var checked = Set<String>()
  @State private var status = ""
  var suggestions: [String] {
    var items = ["Keys", "ID", "Phone"]
    if trip.travel >= 60 { items += ["Water", "Charger"] }
    let forecast = weather.lowercased()
    if ["rain", "drizzle", "thunder"].contains(where: forecast.contains) {
      items.append("Umbrella")
    }
    if forecast.contains("snow") || forecast.contains("ice") { items.append("Warm layers") }
    return items
  }
  var body: some View {
    Text("Configured weather location · " + weather + " · Check destination conditions separately.")
      .foregroundStyle(steel)
    HStack {
      ForEach(suggestions, id: \.self) { item in
        Toggle(
          item,
          isOn: Binding(
            get: { checked.contains(item) },
            set: { if $0 { checked.insert(item) } else { checked.remove(item) } })
        ).toggleStyle(.checkbox)
      }
    }
    HStack {
      Button("Add departure reminder") {
        status = "Saving…"
        Task {
          status =
            (try? await VoicePlan.reminder("Time to leave", trip.leave).approve(model))
            ?? "Check Reminders access."
        }
      }.disabled(!status.isEmpty || trip.leave <= Date())
      Text(status.isEmpty ? "“Time to leave” · default Reminders list may sync." : status)
    }
  }
}
