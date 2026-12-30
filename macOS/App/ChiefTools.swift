import SwiftUI

struct GoalDesk: View {
  let model: Dashboard
  @ObservedObject var center: ControlRoom
  @State private var draft = StaffGoal(title: "", period: .monthly, due: end(.monthly), tasks: [])
  static func end(_ p: StaffGoal.Period) -> Date {
    (Calendar.current.dateInterval(of: p == .annual ? .year : .month, for: Date())?.end ?? .now)
      .addingTimeInterval(-1)
  }
  func reset() {
    draft = StaffGoal(title: "", period: .monthly, due: Self.end(.monthly), tasks: [])
  }
  var body: some View {
    let tasks = center.state.deadlines ?? []
    let goals = center.staff.goals.sorted { $0.due < $1.due }
    Panel("Monthly and annual goals  /  \(goals.count)") {
      ForEach(goals) { goal in
        let progress = goal.progress(tasks)
        HStack {
          Label(goal.title, systemImage: progress.complete ? "checkmark.seal.fill" : "target").font(
            .headline)
          Spacer()
          Text(
            goal.period.rawValue.capitalized + " · "
              + goal.due.formatted(date: .abbreviated, time: .omitted)
          ).foregroundStyle(goal.due < Date() && !progress.complete ? gold : steel)
          Button("Edit") { draft = goal }
          Button("Remove") {
            center.revise { $0.goals.removeAll { $0.id == goal.id } }
            if draft.id == goal.id { reset() }
          }
        }
        ProgressView(value: Double(progress.done), total: Double(max(1, progress.total))).tint(
          mintLight)
        Text(progress.label + (progress.next.map { " · Next · " + $0.title } ?? ""))
        if let next = progress.next, next.due > goal.due {
          Text("Next milestone falls after this goal.").foregroundStyle(gold)
        }
      }
    }
    Panel("Link milestones  /  Life commitments") {
      TextField("Goal title", text: $draft.title)
      HStack {
        Picker(
          "Period",
          selection: Binding(
            get: { draft.period },
            set: {
              draft.period = $0
              draft.due = Self.end($0)
            })
        ) {
          ForEach(StaffGoal.Period.allCases, id: \.self) { Text($0.rawValue.capitalized) }
        }
        DatePicker("Target", selection: $draft.due, displayedComponents: .date)
      }
      ForEach(tasks) { row in
        Toggle(
          row.title + " · " + (row.completed == nil ? row.due.formatted() : "Done"),
          isOn: Binding(
            get: { draft.tasks.contains(row.id) },
            set: { on in
              if on { draft.tasks.insert(row.id) } else { draft.tasks.remove(row.id) }
            }))
      }
      let linked = draft.tasks.intersection(tasks.map(\.id))
      if linked != draft.tasks {
        Text("Saving will drop links to deleted tasks.").foregroundStyle(gold)
      }
      HStack {
        Button("Save goal") {
          var goal = draft
          goal.title = Thought.clean(draft.title)
          goal.tasks = linked
          center.revise {
            $0.goals.removeAll { $0.id == goal.id }
            $0.goals.append(goal)
          }
          reset()
        }.disabled(linked.isEmpty || !(1...120).contains(Thought.clean(draft.title).count))
        Button("Clear") { reset() }
        Button("Manage Life tasks") {
          model.personal.tab = .life
          model.open(.personal)
        }
      }
    }
  }
}
struct ScenarioDesk: View {
  let model: Dashboard
  @ObservedObject var center: ControlRoom
  let now: Date
  @State private var minutes = 60
  @State private var delay = 0
  @State private var storage = 10.0
  @State private var watts = 500.0
  var body: some View {
    let scenario = StaffScenario(minutes: minutes, delay: delay, storageGB: storage, watts: watts)
    let h = model.horizon(at: now)
    let plan = model.makePlan(h)
    Panel("Decision simulator  /  Private preview") {
      Text(
        "Test an extra busy block, an export and added household load together. Nothing is scheduled, written or switched."
      )
      Stepper(
        "Start in \(delay) minutes · "
          + LifePlanner.clock(now.addingTimeInterval(Double(delay * 60))), value: $delay,
        in: 0...720, step: 15)
      Stepper("Run for \(minutes) minutes", value: $minutes, in: 15...480, step: 15)
      if let (lost, after) = scenario.projection(
        h.day, tasks: center.state.deadlines ?? [], options: center.state.planner ?? PlanSettings(),
        learn: center.allowed(.adapt))
      {
        Text(
          "\(lost) free minutes lost · \(plan.booked) → \(after.booked) planned min · \(plan.risks) → \(after.risks) at risk"
        ).foregroundStyle(after.risks > plan.risks ? gold : ice)
        let shifted = after.items.filter { item in
          plan.items.first { $0.id == item.id }?.blocks != item.blocks
        }
        Text(
          shifted.isEmpty
            ? "No planned task moves."
            : "Changed tasks · " + shifted.map { $0.task.title }.joined(separator: ", "))
      } else {
        Text("Need fresh Calendar, valid work hours and a block ending today.").foregroundStyle(
          gold)
      }
    }
    Panel("Resource impact  /  Estimated") {
      Text("New files · \(Int(storage)) GB")
      Slider(value: $storage, in: 0...250, step: 1)
      if let left = scenario.remaining(model.pulse.reading.free) {
        Text(
          String(format: "%.1f GB after export · ", left)
            + (left < 0 ? "Does not fit" : left < 10 ? "Low headroom" : "Above 10 GB reserve")
        ).foregroundStyle(left < 10 ? gold : mintLight)
      } else {
        Text("Storage reading missing.")
      }
      Text(h.load.reason)
      Text("Additional power · \(Int(watts)) W")
      Slider(value: $watts, in: 0...5000, step: 25)
      let rate = model.dwelling.preferences.tariff
      Text(
        String(format: "%.3f kWh extra", scenario.energy)
          + (rate > 0
            ? String(format: " · %.2f at saved flat rate", scenario.energy * rate)
            : " · Set a Smart Home tariff to estimate cost."))
      Button("Open Smart Home") { model.open(.smartHome) }
    }
  }
}
struct RoutineDesk: View {
  @ObservedObject var center: ControlRoom
  var body: some View {
    let data = center.staff
    let recent = Habit.recent(data.history, now: Date())
    Panel("Routine learning  /  Last 28 days") {
      Toggle(
        "Learn routines on this Mac",
        isOn: Binding(
          get: { data.discover },
          set: { value in
            center.revise {
              $0.discover = value
              if !value {
                $0.history = []
                $0.rules = []
              }
            }
          }))
      Text(
        "Records page opens, focus starts and pauses, Life completions and reminder choices once per hour per category. Turning off deletes this history and reminders. No content or contact details."
      ).foregroundStyle(steel)
      if data.discover && !center.learningHabits {
        Text("Paused. Enable learning in Local AI and feedback learning in Policies.")
          .foregroundStyle(gold)
      }
      Text(Habit.summary(recent))
      Button("Erase history and reminders") {
        center.revise {
          $0.history = []
          $0.rules = []
        }
      }
    }
    Panel("Suggested automations  /  In-app reminders only") {
      Text(
        "After three distinct days at the same hour, approve a prompt to revisit a page. Prompts pause during focus or concealment. Dismissing more than accepting after three responses limits prompts to once a day."
      )
      ForEach(data.rules) { rule in
        HStack {
          Text(
            "\(rule.hour):00 · \(rule.page) · \(rule.accepts) accepted · \(rule.dismissals) dismissed"
          )
          Spacer()
          Button("Revoke") { center.revise { $0.rules.removeAll { $0.id == rule.id } } }
        }
      }
      let suggestions = Habit.patterns(recent).filter { p in !data.rules.contains { $0.id == p.id }
      }
      if suggestions.isEmpty { Text("No new repeated hour yet.").foregroundStyle(steel) }
      ForEach(suggestions) { p in
        HStack {
          Text("\(p.page.rawValue) · \(p.hour):00 · observed on \(p.days) days")
          Spacer()
          Button("Approve daily prompt") {
            center.revise { $0.rules.append(StaffRule(page: p.page.rawValue, hour: p.hour)) }
          }.disabled(!center.learningHabits)
        }
      }
    }
  }
}
