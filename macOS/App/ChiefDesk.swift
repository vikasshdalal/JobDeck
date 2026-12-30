import SwiftUI

struct StaffRibbon: View {
  @ObservedObject var model: Dashboard
  @ObservedObject var center: ControlRoom
  @State private var tick = Date()
  @State private var alert: StaffSignal?
  func respond(_ rule: StaffRule, open: Bool) {
    guard center.learningHabits, !model.personal.focusing, center.staff.due(.now)?.id == rule.id,
      let page = NexusPage(rawValue: rule.page)
    else { return }
    center.revise { data in
      guard let i = data.rules.firstIndex(where: { $0.id == rule.id }) else { return }
      data.rules[i].handled = Date()
      if open { data.rules[i].accepts += 1 } else { data.rules[i].dismissals += 1 }
    }
    center.learnRoutine(open ? "accept" : "later")
    if open { model.open(page) }
  }
  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      if !model.care.covered && !model.personal.focusing {
        if let alert, model.panel != .chief {
          Button {
            model.open(.chief)
          } label: {
            Label(
              alert.role.rawValue.capitalized + "  /  " + alert.advice, systemImage: "hexagon.fill"
            )
            .foregroundStyle(alert.priority >= 90 ? danger : gold).lineLimit(2)
          }.buttonStyle(.plain)
        }
        if center.learningHabits, let rule = center.staff.due(tick),
          rule.page != model.panel.rawValue
        {
          HStack {
            Text("Approved reminder  /  \(rule.page)").foregroundStyle(ice)
            Button("Open") { respond(rule, open: true) }
            Button("Dismiss") { respond(rule, open: false) }
          }
        }
      }
    }.frame(maxWidth: .infinity, alignment: .leading)
      .task {
        while !Task.isCancelled {
          tick = Date()
          alert = model.care.covered ? nil : StaffBrief(model, now: .now).alerts.first
          do { try await Task.sleep(for: .seconds(30)) } catch { return }
        }
      }
  }
}
struct ChiefDesk: View {
  @ObservedObject var model: Dashboard
  @ObservedObject var center: ControlRoom
  @ObservedObject var day: DayCenter
  @ObservedObject var agent: LocalAgent
  @State private var tab = "Today"
  @State private var now = Date()
  var body: some View {
    Picker("Chief of Staff", selection: $tab) {
      ForEach(["Today", "Goals", "Simulate", "Memory", "Routines", "Advisors"], id: \.self) {
        Text($0)
      }
    }.pickerStyle(.segmented).labelsHidden()
    if !model.care.covered {
      VStack(alignment: .leading, spacing: 14) {
        switch tab {
        case "Goals": GoalDesk(model: model, center: center)
        case "Simulate": ScenarioDesk(model: model, center: center, now: now)
        case "Memory": KnowledgeDesk(center: center)
        case "Routines": RoutineDesk(center: center)
        case "Advisors":
          SpecialistDesk(model: model, center: center, brief: StaffBrief(model, now: Date()))
        default: daily(StaffBrief(model, now: Date()))
        }
      }.disabled(!center.issue.isEmpty)
        .task {
          while !Task.isCancelled {
            now = Date()
            do { try await Task.sleep(for: .seconds(20)) } catch { return }
          }
        }
    }
  }
  @ViewBuilder func daily(_ brief: StaffBrief) -> some View {
    let items = brief.plan.items
    let ids = Set(items.filter { !$0.blocks.isEmpty }.map(\.id))
    let saved = center.staff.today
    Panel("Today  /  " + now.formatted(date: .abbreviated, time: .shortened)) {
      HStack {
        Label("\(brief.alerts.count) to review", systemImage: "scope").foregroundStyle(gold)
        Spacer()
        if brief.plan.known {
          Text("\(brief.plan.booked) min planned").foregroundStyle(ice)
          Text("· \(brief.plan.risks) at risk")
        } else {
          Button("Check Calendar access") { model.open(.brief) }.foregroundStyle(ice)
        }
        Button("All advisors") { tab = "Advisors" }
      }.font(.headline)
      Text(brief.morning)
      HStack {
        Button("Speak plan") { model.reply.say(brief.morning) }
        if let saved {
          Text("Plan saved at " + LifePlanner.clock(saved.date)).foregroundStyle(mintLight)
          Button("Clear saved plan") { center.revise { $0.today = nil } }
        } else {
          Button(ids.isEmpty ? "Save scheduled tasks" : "Save plan · \(ids.count)") {
            center.revise { $0.today = DailyIntent(date: .now, planned: ids) }
          }.disabled(ids.isEmpty)
        }
        Button("Edit planner") { model.open(.planner) }
      }
      Text("Saving freezes the comparison list. The schedule below stays live.").font(.caption)
        .foregroundStyle(steel)
    }
    Panel("Daily commitments  /  Priority order") {
      if items.isEmpty {
        Button("Add a Life commitment") {
          model.personal.tab = .life
          model.open(.personal)
        }
      }
      ForEach(items) { item in
        HStack {
          VStack(alignment: .leading, spacing: 5) {
            Text(item.task.title).font(.headline).foregroundStyle(item.risk ? gold : ice)
            let times = item.blocks.map {
              LifePlanner.clock($0.start) + "–" + LifePlanner.clock($0.end)
            }
            Text(
              (times.isEmpty
                ? (item.hold.isEmpty ? "No slot" : item.hold) : times.joined(separator: ", "))
                + " · Due " + item.task.due.formatted())
            Text(item.reason).foregroundStyle(steel)
            ForEach(center.staff.goals.filter { $0.tasks.contains(item.id) }) { goal in
              Text(goal.title + " · " + goal.progress(center.state.deadlines ?? []).label)
                .foregroundStyle(mintLight)
            }
          }
          Spacer()
          Button("Done") {
            guard
              let i = center.state.deadlines?.firstIndex(where: {
                $0.id == item.id && $0.completed == nil
              })
            else { return }
            center.state.deadlines?[i].completed = Date()
            center.decision(.personal, .completed)
            center.note("Completed local commitment")
            now = Date()
          }
        }
        Divider()
      }
    }
    Panel("Evening review") {
      Text(brief.evening)
      HStack {
        Button("Speak review") { model.reply.say(brief.evening) }
        Button("Review goals") { tab = "Goals" }
        Button("Reopen tasks in Life") {
          model.personal.tab = .life
          model.open(.personal)
        }
      }
      Text(
        "Ask Briefing “morning plan”, “what needs attention”, “goal progress” or “evening review”."
      ).foregroundStyle(steel)
    }
  }
}
struct SpecialistDesk: View {
  let model: Dashboard
  @ObservedObject var center: ControlRoom
  let brief: StaffBrief
  @State private var key = ""
  @State private var confirmation: StaffPoll?
  var body: some View {
    Panel("Specialists  /  Local evidence") {
      Text(
        "Ask Briefing for “work advisor”, “home advisor”, “security advisor”, “communication advisor” or “planning advisor”."
      ).foregroundStyle(steel)
      ForEach(brief.signals) { row in
        HStack {
          Label(row.role.rawValue.capitalized, systemImage: row.role.destination.symbol).font(
            .headline
          ).foregroundStyle(ice)
          Spacer()
          Text(row.confidence).foregroundStyle(row.missing.isEmpty ? mintLight : gold)
          Button("Review") { model.open(row.role.destination) }
        }
        Text(row.advice)
        Text(row.explanation).foregroundStyle(steel)
        Divider()
      }
    }
    let poll = StaffPoll(brief.signals, cloud: center.staffCloud)
    Panel("Second opinion  /  " + poll.route.rawValue) {
      Text(
        "Rules handle single priorities, critical findings and incomplete alerts. Qwen can weigh competing alerts locally. With approval, the API can choose among three or more. Advice never runs an action."
      )
      if center.state.rules.contains(.offline) {
        Text("Offline policy active. API routing is disabled.").foregroundStyle(steel)
      } else {
        Toggle(
          "Offer one-time cloud advice for complex conflicts",
          isOn: Binding(
            get: { center.staffCloud },
            set: { value in
              center.stopConsult()
              key = ""
              center.revise { $0.permitCloud = value }
            }))
      }
      if poll.route != .rules {
        Text("Model input · " + poll.prompt).foregroundStyle(ice)
        if poll.route == .cloud {
          SecureField("One-time OpenAI API key", text: $key)
          Button("Review request…") { confirmation = poll }.disabled(
            key.isEmpty || center.consultTask != nil
          )
          .confirmationDialog(
            "Send only these roles and priorities to OpenAI? API charges may apply.",
            isPresented: Binding(
              get: { confirmation != nil }, set: { if !$0 { confirmation = nil } }),
            titleVisibility: .visible, presenting: confirmation
          ) { request in
            Button("Send once") {
              center.consult(request, key: key)
              key = ""
            }
          } message: { request in
            Text(request.prompt)
          }
        } else {
          Button("Ask local model") { center.consult(poll, key: "") }.disabled(
            center.consultTask != nil)
        }
        if center.consultTask != nil { Button("Cancel request") { center.stopConsult() } }
        if let result = center.consultResult, result.0 == poll {
          Text(result.1).foregroundStyle(mintLight)
        }
      }
      Button("Review fictional challenges in Shadow AI") { model.open(.lab) }
    }.onChange(of: poll) { _, _ in
      key = ""
      confirmation = nil
      center.stopConsult()
    }
    .onDisappear {
      key = ""
      confirmation = nil
      center.stopConsult()
    }
  }
}
