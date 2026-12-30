import SwiftUI

// Preferences refer only to Life task IDs. Replanning never edits a task or its due date.
struct PlanSettings: Codable {
  enum Strategy: String, Codable, CaseIterable {
    case priority = "Priority"
    case deadline = "Earliest due"
    case short = "Quick wins"
  }
  var assumptions: String {
    "\(strategy.rawValue) · \(split ? "split blocks" : "uninterrupted") · \(budget) min budget · \(buffer) min buffer · energy \(energy)/3 · Mac local time"
  }
  var strategy = Strategy.priority
  var budget = 120, buffer = 5, energy = 3
  var split = true
  var pins = Set<UUID>()
  var deferred = [UUID: Date]()
  var effort = [UUID: Int]()
  var votes = [String: Int]()
  mutating func prune(_ tasks: [LifeTask], now: Date) {
    let ids = Set(tasks.filter { $0.completed == nil }.map(\.id))
    pins.formIntersection(ids)
    deferred = deferred.filter { ids.contains($0.key) && $0.value > now }
    effort = effort.filter { ids.contains($0.key) }
  }
  mutating func vote(_ kind: LifeTask.Kind, _ change: Int) {
    votes[kind.rawValue] = min(5, max(-5, votes[kind.rawValue, default: 0] + change))
  }
}

struct TaskPlan {
  struct Item: Identifiable {
    let task: LifeTask, score: Int, reason: String, energy: Int
    var id: UUID { task.id }
    var blocks = [DateInterval]()
    var hold = ""
    var risk = false
  }
  let items: [Item]
  let known: Bool
  let booked: Int
  let left: Int
  var risks: Int { items.filter(\.risk).count }
  var brief: String {
    guard !items.isEmpty else { return "No open Life tasks. Add a task in Life to begin." }
    guard known else {
      return
        "Calendar availability is unknown. \(items.count) open tasks ranked without a schedule."
    }
    let placed = items.filter { !$0.blocks.isEmpty }
    let next = placed.flatMap(\.blocks).map(\.start).min()
    return
      "\(placed.count) of \(items.count) tasks planned for \(booked) minutes. \(risks) at risk. "
      + (next.map { "First block at \(LifePlanner.clock($0))." } ?? "No task fits this plan.")
  }
  init(tasks: [LifeTask], day: HorizonDay, settings s: PlanSettings, learn: Bool) {
    let now = day.now
    known = day.known
    var list = tasks.filter { $0.completed == nil }.map { t -> Item in
      let effort = s.effort[t.id] ?? (t.minutes <= 20 ? 1 : t.minutes <= 60 ? 2 : 3)
      let hours = t.due.timeIntervalSince(now) / 3600
      let urgency = hours <= 0 ? 70 : hours < 3 ? 60 : hours < 12 ? 45 : hours < 24 ? 30 : 10
      let fit = t.minutes <= 20 ? 15 : t.minutes <= 60 ? 8 : 0
      let bias = learn ? 3 * max(-5, min(5, s.votes[t.kind.rawValue, default: 0])) : 0
      let score = urgency + fit + bias
      var row = Item(
        task: t, score: score, reason: "Urgency \(urgency) · duration \(fit) · feedback \(bias)",
        energy: effort)
      if let until = s.deferred[t.id], until > now {
        row.hold = "Deferred until " + until.formatted(date: .abbreviated, time: .shortened)
      } else if effort > s.energy {
        row.hold = "Above energy limit"
      } else if !day.known {
        row.hold = "Calendar unknown"
      }
      return row
    }
    list.sort { a, b in
      let p = s.pins.contains(a.id)
      let q = s.pins.contains(b.id)
      if p != q { return p }
      switch s.strategy {
      case .priority: if a.score != b.score { return a.score > b.score }
      case .deadline: if a.task.due != b.task.due { return a.task.due < b.task.due }
      case .short: if a.task.minutes != b.task.minutes { return a.task.minutes < b.task.minutes }
      }
      return a.task.due == b.task.due ? a.id.uuidString < b.id.uuidString : a.task.due < b.task.due
    }
    let budget = min(720, max(0, s.budget))
    var remaining = budget
    var used = 0
    let rest = max(0, min(30, s.buffer))
    var slots = day.gaps
    for i in list.indices {
      let t = list[i].task
      if list[i].hold.isEmpty {
        var trial = slots
        var cost = 0
        var needs = max(1, t.minutes)
        var blocks = [DateInterval]()
        for k in trial.indices where needs > 0 {
          let gap = trial[k]
          while needs > 0 {
            let available = Int(trial[k].duration / 60)
            let n = s.split ? min(45, needs, available) : needs
            guard n <= available, n >= min(needs, 10), cost + n <= remaining else { break }
            let part = DateInterval(start: trial[k].start, duration: Double(n) * 60)
            blocks.append(part)
            needs -= n
            cost += n
            trial[k] = DateInterval(
              start: min(gap.end, part.end.addingTimeInterval(Double(rest) * 60)), end: gap.end)
          }
        }
        if needs == 0 {
          list[i].blocks = blocks
          used += cost
          remaining -= cost
          slots = trial
        } else {
          list[i].hold = t.minutes > remaining ? "Outside budget" : "No suitable gap"
        }
      }
      list[i].risk =
        t.due <= now
        || (list[i].blocks.last.map { $0.end > t.due }
          ?? (day.known && t.due < (day.plan?.range.end ?? now)))
    }
    booked = used
    left = remaining
    items = list
  }
}

@MainActor extension Dashboard {
  func makePlan(_ report: HorizonReport, strategy: PlanSettings.Strategy? = nil) -> TaskPlan {
    var options = controls.state.planner ?? PlanSettings()
    if let strategy { options.strategy = strategy }
    return TaskPlan(
      tasks: controls.state.deadlines ?? [], day: report.day, settings: options,
      learn: controls.allowed(.adapt))
  }
}

struct PlannerView: View {
  let model: Dashboard
  @ObservedObject var controls: ControlRoom
  @ObservedObject var day: DayCenter
  var settings: PlanSettings { controls.state.planner ?? PlanSettings() }
  func update(_ change: (inout PlanSettings) -> Void) {
    var s = settings
    change(&s)
    s.prune(controls.state.deadlines ?? [], now: day.now)
    controls.observe(.planner,.edited)
    controls.state.planner = s
    controls.note("Updated local task planning preferences")
  }
  func link<T>(_ path: WritableKeyPath<PlanSettings, T>) -> Binding<T> {
    Binding(get: { settings[keyPath: path] }, set: { v in update { $0[keyPath: path] = v } })
  }
  var body: some View {
    let report = model.horizon(at: day.now)
    let plan = model.makePlan(report)
    VStack(alignment: .leading, spacing: 14) {
      let handoff=model.pulse.phone.session
      if handoff.handoff, handoff.expiry>Date(), controls.allowed(.pocket),
        let row=plan.items.first(where:{$0.id==handoff.taskID}) {
        Panel("Pocket  /  Continue on Mac"){
          Text(row.task.title).font(.headline)
          Text(row.hold.isEmpty ? row.reason : row.hold)
          HStack {
            Button("Pin for next block"){update{$0.pins.insert(row.id)};handoff.clear()}
            Button("End handoff"){handoff.clear()}
          }
        }
      }
      Panel("Daily plan  /  Local estimates") {
        Text(plan.brief).font(.headline)
        Values(items: [
          ("Work budget", "\(settings.budget) min"), ("Planned", "\(plan.booked) min"),
          ("Unused", "\(plan.left) min"), ("At risk", "\(plan.risks)"),
        ])
        ProgressView(value: Double(plan.booked) / Double(max(1, settings.budget))).tint(mintLight)
        HStack {
          Stepper("Budget \(settings.budget) min", value: link(\.budget), in: 15...720, step: 15)
          Stepper("Buffer \(settings.buffer) min", value: link(\.buffer), in: 0...30, step: 5)
          Toggle("Split tasks", isOn: link(\.split))
        }
        Picker("Energy available", selection: link(\.energy)) {
          Text("Low").tag(1)
          Text("Moderate").tag(2)
          Text("High").tag(3)
        }.pickerStyle(.segmented)
        Text(
          "Budget covers work only. Splitting allows blocks up to 45 minutes. Buffers use free time after blocks. Pins rank first within the limits."
        ).foregroundStyle(steel)
        HStack {
          Button("Manage Life tasks") {
            model.personal.tab = .life
            model.open(.personal)
          }
          Button("Horizon") { model.open(.horizon) }
          Button("Briefing") { model.open(.brief) }
        }
      }
      Panel("Compare plans  /  Select to apply") {
        HStack {
          ForEach(PlanSettings.Strategy.allCases, id: \.self) { strategy in
            let other = model.makePlan(report, strategy: strategy)
            Button {
              update { $0.strategy = strategy }
            } label: {
              VStack(alignment: .leading, spacing: 6) {
                Text(strategy.rawValue).font(.headline)
                Text("\(other.booked) min · \(other.risks) at risk")
              }.frame(maxWidth: .infinity, alignment: .leading)
            }.buttonStyle(ControlStyle(tint: settings.strategy == strategy ? mintLight : steel))
          }
        }
        Text(
          "Priority adds urgency, short-task points and optional feedback. Risk includes overdue, late and unscheduled tasks due today."
        ).foregroundStyle(steel)
        if controls.allowed(.adapt) {
          Button("Reset learned task weights") { update { $0.votes = [:] } }
        } else {
          Text("Enable learning from feedback in Policies for task-type adjustments.")
            .foregroundStyle(steel)
        }
      }
      ForEach(plan.items) { row in task(row) }
    }.buttonStyle(ControlStyle(tint: ice))
  }
  func task(_ row: TaskPlan.Item) -> some View {
    let t = row.task
    let pinned = settings.pins.contains(t.id)
    let deferred = (settings.deferred[t.id] ?? .distantPast) > day.now
    return VStack(alignment: .leading, spacing: 10) {
      HStack {
        Text(t.title).font(.headline)
        Spacer()
        Text("\(t.minutes) min · \(t.due.formatted(date:.abbreviated,time:.shortened))")
          .foregroundStyle(steel)
        if row.risk { Text("At risk").foregroundStyle(gold) }
      }
      Text("Score \(row.score)   /   " + row.reason).foregroundStyle(ice)
      if !row.hold.isEmpty {
        Text(row.hold).foregroundStyle(gold)
      } else {
        Text(
          row.blocks.map { LifePlanner.clock($0.start) + "–" + LifePlanner.clock($0.end) }.joined(
            separator: "    ")
        ).monospacedDigit().foregroundStyle(mintLight)
      }
      HStack {
        Button(pinned ? "Unpin" : "Pin") {
          update { if pinned { $0.pins.remove(t.id) } else { $0.pins.insert(t.id) } }
        }
        Button(deferred ? "Restore" : "Defer to tomorrow") {
          update {
            $0.deferred[t.id] =
              deferred ? nil : Calendar.current.dateInterval(of: .day, for: day.now)?.end
          }
        }
        Picker(
          "Effort",
          selection: Binding(get: { row.energy }, set: { v in update { $0.effort[t.id] = v } })
        ) {
          Text("Low").tag(1)
          Text("Moderate").tag(2)
          Text("High").tag(3)
        }.fixedSize()
        Spacer()
        if controls.allowed(.adapt) {
          ForEach([1, -1], id: \.self) { delta in
            Button {
              update { $0.vote(t.kind, delta) }
            } label: {
              Image(systemName: delta > 0 ? "hand.thumbsup" : "hand.thumbsdown")
            }
            .help((delta > 0 ? "Raise " : "Lower ") + t.kind.rawValue + " priority")
          }
        }
      }
    }.padding(16).panel()
  }
}
