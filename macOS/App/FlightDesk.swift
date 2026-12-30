import SwiftUI

@MainActor extension Dashboard {
  var flightNetwork: String {
    let path = flight.route
    if flight.pathOnline == false {
      return "Network path lost. Review meetings, backups and scheduled work."
    }
    if pulse.probe && pulse.online == false { return "Internet check failed on " + path }
    if let point = care.journal.points.last,
      FlightStatus.degraded(
        loss: point.loss, latency: point.latency, age: Date().timeIntervalSince(point.date))
    {
      return "Recent loss or delay on " + path + ". Verify connectivity before a call or backup."
    }
    return path + " · " + (pulse.probe ? pulse.internet : "Internet test off")
  }
  var nightSummary: String {
    let window = FlightStatus.night(at: .now)
    let recent = controls.flightSettings.nightReports.first { window.contains($0.date) }
    let problems = (pulse.book.events + care.journal.incidents).filter {
      window.contains($0.date) && $0.warning
    }
    let prefix = "Overnight warning records, \(problems.count). "
    guard let recent else {
      return prefix + "No completed overnight check recorded for this morning."
    }
    return prefix + (recent.incomplete ? "Some checks were unavailable. " : "Checks finished. ")
      + (recent.issues.map { "Job issues, \($0). " } ?? "Job status unknown. ")
      + (recent.pressure ? "Resource pressure reported." : "")
  }
  func flightEvidence(_ raw: String) -> String {
    let words = Set(Conversation.words(raw))
    if !words.isDisjoint(with: ["calendar", "meetings", "appointments", "agenda"]) {
      return "Calendar · " + day.status(.calendar)
    }
    if !words.isDisjoint(with: ["mail", "emails", "unread"]) {
      return "Mail · " + day.status(.inbox)
    }
    if !words.isDisjoint(with: ["quota", "whatsapp"]) {
      return "Verified account usage · " + String(horizon(at: .now).quotas.count) + " of 2 current"
    }
    if !words.isDisjoint(with: ["jobs", "running", "failures"]) {
      return "Job inventory · " + (refreshed?.formatted() ?? "unknown age")
    }
    if !words.isDisjoint(with: ["cpu", "ram", "memory", "disk"]) {
      return "Mac resource readings · " + LifePlanner.clock(.now)
    }
    return "Local response · verify details in Briefing"
  }
  func flightAnswer(_ raw: String) -> LiveAnswer? {
    let q = Conversation.words(raw).joined(separator: " ")
    switch q {
    case "my availability", "am i busy", "am i available":
      return LiveAnswer(
        flight.availability.rawValue + ". Held notices, \(flight.held.values.reduce(0,+)).",
        "advice")
    case "overnight report", "night report": return LiveAnswer(nightSummary, "advice")
    case "network readiness": return LiveAnswer(flightNetwork, "network")
    case "when should i depart":
      return LiveAnswer(
        personal.trip.map {
          "Planned departure at " + LifePlanner.clock($0.leave)
            + ". Check updated traffic before leaving."
        } ?? "Set a route in Intelligence first.", "travel")
    default: return nil
    }
  }
}
struct FlightDesk: View {
  @ObservedObject var model: Dashboard
  @ObservedObject var center: FlightCenter
  @ObservedObject var controls: ControlRoom
  @ObservedObject var home: HomeStation
  var body: some View {
    Picker("Flight Deck", selection: $center.tab) {
      ForEach(["Now", "Desk", "Atlas", "Signals", "Timeline", "Displays", "Safety"], id: \.self) {
        Text($0)
      }
    }.labelsHidden().pickerStyle(.segmented)
    if !model.care.covered {
      switch center.tab {
      case "Now": FlightNow(model: model, flight: center, personal: model.personal, home: home)
      case "Desk":
        FlightAdmin(
          model: model, controls: controls, personal: model.personal,
          session: model.pulse.phone.session)
      case "Atlas": FlightAtlas(model: model, flight: center, home: home)
      case "Signals":
        FlightSignals(model: model, flight: center, agent: model.learner, reply: model.reply)
      case "Timeline": FlightTimeline(model: model, flight: center)
      case "Displays":
        FlightDisplays(model: model, flight: center, desk: model.desk, reply: model.reply)
      default: FlightSafety(model: model, controls: controls, care: model.care, flight: center)
      }
    }
  }
}
struct FlightNow: View {
  let model: Dashboard
  @ObservedObject var flight: FlightCenter
  @ObservedObject var personal: PersonalCenter
  @ObservedObject var home: HomeStation
  var body: some View {
    let settings = model.controls.flightSettings
    Panel("Availability  /  " + flight.availability.rawValue) {
      Toggle(
        "Estimate calls from meeting apps and device use",
        isOn: Binding(
          get: { settings.meeting },
          set: { v in
            model.controls.configureFlight { $0.meeting = v }
            flight.tick()
          }))
      Text(
        "Uses running FaceTime, Teams, Zoom, Webex or Slack, another app using the default camera or mic, and either foreground or Calendar activity. No audio or video capture. Estimates can be wrong."
      ).foregroundStyle(steel)
      if settings.meeting {
        Text(
          "App \(flight.meetingApp ? "detected":"unconfirmed")  /  Device \(flight.media ? "in use":"unconfirmed")  /  Calendar \(flight.busy ? "busy":model.day.fresh(.calendar) ? "open":"unknown")"
        )
      }
      Toggle(
        "Hold routine notices during calls, meetings, focus, travel or away time",
        isOn: Binding(
          get: { settings.quiet }, set: { v in model.controls.configureFlight { $0.quiet = v } }))
      Text(
        "Departure, recovery, connectivity and sensor warnings bypass this filter. Held notices are counted here."
      ).foregroundStyle(steel)
      HStack {
        ForEach(flight.held.keys.sorted(), id: \.self) { k in
          Text(k + " · \(flight.held[k] ?? 0) held")
        }
        if !flight.held.isEmpty { Button("Clear counts") { flight.held = [:] } }
      }
      HStack {
        Button(home.away == nil ? "Mark away" : "Mark returned") {
          if home.away == nil { home.depart() } else { home.finishReturn() }
        }
        Button("Review WhatsApp away settings") {
          model.communications.open(.overview)
          model.area = .whatsapp
        }
      }
      let hub = model.communications
      ForEach(1...2, id: \.self) { n in
        let valid =
          (0...120).contains(Date().timeIntervalSince(hub.lastCheck)) && hub.errors[n] == nil
        Text(
          "WhatsApp \(n) · Away setting · "
            + (valid ? hub.account[n]?.away ?? "Unknown" : "Refresh required"))
      }
      Text(
        "Availability never changes reply rules. Select only a presence sensor everyone affected has agreed to share. This choice lasts for this connection."
      ).foregroundStyle(steel)
      let sensors =
        home.fresh(.now) ? home.points.filter { ["occupancy", "presence"].contains($0.kind) } : []
      Picker("Consented presence sensor", selection: $flight.presence) {
        Text("Off").tag("")
        if !flight.presence.isEmpty && !sensors.contains(where: { $0.id == flight.presence }) {
          Text("Unavailable").tag(flight.presence)
        }
        ForEach(sensors) { p in Text(p.label).tag(p.id) }
      }
      if !flight.presence.isEmpty {
        let value = sensors.first { $0.id == flight.presence }?.state
        Text(
          value == "on"
            ? (home.away == nil
              ? "Presence reported" : "Presence while marked away · check manually")
            : value == "off"
              ? "No presence detected. Occupancy unconfirmed." : "No fresh sensor reading."
        ).foregroundStyle(gold)
      }
    }
    Panel("Departure and connection readiness") {
      Text(
        "Ask Briefing “my availability”, “network readiness”, “when should I depart” or “overnight report”."
      ).foregroundStyle(steel)
      if let t = personal.trip {
        Text(
          "Leave by " + t.leave.formatted() + " · " + (t.viaMaps ? "Maps ETA" : "Offline estimate")
            + " at " + LifePlanner.clock(t.estimatedAt)
        ).font(.headline).foregroundStyle(ice)
        Text(
          "\(t.travel) min travel + \(t.buffer-t.weatherMinutes) preparation + \(t.weatherMinutes) weather margin · "
            + (t.fromCalendar ? "Calendar" : "Manual arrival"))
        if t.estimatedAt.timeIntervalSinceNow < -900
          || (t.fromCalendar && !model.day.fresh(.calendar))
        {
          Text("Review the appointment and request a fresh estimate.").foregroundStyle(gold)
        }
      }
      Text(model.flightNetwork)
      let next = Date().addingTimeInterval(3600)
      let jobs = model.active.compactMap { $0.upcoming(after: .now) }.filter { $0 < next }.count
      let backups = model.care.journal.approvals.filter { rule in
        guard rule.backup,
          let planned = Calendar.current.nextDate(
            after: Date(),
            matching: DateComponents(hour: rule.hour, minute: rule.minute, second: 0),
            matchingPolicy: .nextTime)
        else { return false }
        return planned <= next
          && (rule.weekday == nil
            || rule.weekday == Calendar.current.component(.weekday, from: planned))
      }.count
      Text(
        "Next hour · "
          + (model.warning == nil
            && (0...120).contains(Date().timeIntervalSince(model.refreshed ?? .distantPast))
            ? "\(jobs) managed starts" : "jobs unknown")
          + " · \(backups) configured backup checks · "
          + (model.day.fresh(.calendar)
            ? "\(model.day.plan?.meetings.filter{$0.slot.start<next && $0.slot.end>Date()}.count ?? 0) meetings"
            : "Calendar unknown"))
      HStack {
        Button("Plan a departure") {
          personal.tab = .day
          model.open(.personal)
        }
        Button("Network checks") { model.open(.network) }
      }
    }
    FlightNight(model: model, care: model.care, controls: model.controls)
  }
}
struct FlightNight: View {
  let model: Dashboard
  @ObservedObject var care: CareMonitor
  @ObservedObject var controls: ControlRoom
  @State private var confirm = false
  let rule = RoutineRule(hour: 2, minute: 0, backup: true, cleanup: true, health: true)
  var body: some View {
    Panel("Overnight operations  /  22–07") {
      Text(model.nightSummary)
      let window = FlightStatus.night(at: .now)
      let issues = (model.pulse.book.events + care.journal.incidents).filter {
        $0.warning && window.contains($0.date)
      }.sorted { $0.date > $1.date }
      Lines(
        issues.prefix(8).map { LifePlanner.clock($0.date) + " · " + $0.group + " · " + $0.text })
      Text(
        "Daily at 02:00 while the Mac is awake and Jobdeck is running. Reads backup status, cache inventory and system health. No deletions. Requires Automate or Adaptive and Operations permission."
      ).foregroundStyle(steel)
      if let id = controls.flightSettings.overnight,
        care.journal.approvals.contains(where: { $0.id == id })
      {
        Button("Revoke overnight checks") {
          care.journal.approvals.removeAll { $0.id == id }
          if care.save() { controls.configureFlight { $0.overnight = nil } }
        }
      } else {
        let blocked = care.journal.approvals.contains { FlightStatus.overlapping($0, rule) }
        if blocked { Text("Another check overlaps. Review Operations.").foregroundStyle(gold) }
        Button("Review nightly checks…") { confirm = true }
          .disabled(blocked || care.level.rawValue < 3 || !controls.allowed(.routines))
          .alert("Approve nightly checks?", isPresented: $confirm) {
            Button("Approve") {
              guard controls.allowed(.routines), care.level.rawValue >= 3, !CareMonitor.isHidden,
                !care.journal.approvals.contains(where: { FlightStatus.overlapping($0, rule) })
              else { return }
              var approved = rule
              approved.last = Date()
              care.journal.approvals.append(approved)
              if care.save() {
                controls.configureFlight { $0.overnight = approved.id }
              } else {
                care.journal.approvals.removeAll { $0.id == approved.id }
              }
            }
            Button("Cancel", role: .cancel) {}
          } message: {
            Text(care.simulate(rule))
          }
      }
      Button("Operations and latest report") { model.open(.operations) }
    }
  }
}
struct FlightAdmin: View {
  let model: Dashboard
  @ObservedObject var controls: ControlRoom
  @ObservedObject var personal: PersonalCenter
  @State private var lastHandled: UUID?
  @ObservedObject var session: PocketSession
  @State private var days = 30
  var tasks: [LifeTask] {
    (controls.state.deadlines ?? []).filter { $0.completed == nil }.sorted { $0.due < $1.due }
  }
  var body: some View {
    Panel("Administration  /  Renewals, bills and documents") {
      Stepper("Due within \(days) days or overdue", value: $days, in: 7...365, step: 1)
      let due = tasks.filter {
        $0.kind != .task && $0.due.timeIntervalSinceNow <= Double(days) * 86400
      }
      if due.isEmpty {
        Text("No matching deadlines. Add warranties and document expirations in Life.")
      }
      ForEach(due) { t in
        Text(t.kind.rawValue + " · " + t.title + " · " + t.due.formatted()).foregroundStyle(
          t.due < Date() ? gold : ice)
      }
      Button("Edit Life deadlines") {
        personal.tab = .life
        model.open(.personal)
      }
    }
    Panel("Correspondence  /  Review candidates") {
      Text(
        "Uses selected Mail, notes and documents in Sources plus fresh WhatsApp owner counts. Requests may already have been answered elsewhere. No automatic replies."
      ).foregroundStyle(steel)
      let items = personal.leads.filter {
        !personal.dismissed.contains($0.id) && !$0.tags.allSatisfy { $0 == "Deadline" }
      }
      if items.isEmpty { Text("No open candidates in the current selection.") }
      ForEach(items) { lead in
        HStack {
          Text(lead.source.kind.rawValue + " · " + lead.tags.joined(separator: " / "))
            .foregroundStyle(ice)
          if let replied = lead.source.replied {
            Text(replied ? "Mail replied" : "No Mail reply flag").font(.caption)
          }
          Spacer()
          Button("Handled") {
            personal.dismissed.insert(lead.id)
            lastHandled = lead.id
          }
        }
        Text(lead.sentence).textSelection(.enabled)
      }
      let hub = model.communications
      ForEach(1...2, id: \.self) { slot in
        let valid =
          (0...120).contains(Date().timeIntervalSince(hub.lastCheck)) && hub.errors[slot] == nil
        Text(
          "Account \(slot) awaiting you · "
            + (valid
              ? hub.account[slot]?.needsOwner.map(String.init) ?? "Unknown" : "Refresh required"))
      }
      HStack {
        if let id = lastHandled {
          Button("Undo handled") {
            personal.dismissed.remove(id)
            lastHandled = nil
          }
        }
        Button("Choose evidence") {
          personal.tab = .sources
          model.open(.personal)
        }
        Button("Review WhatsApp") { model.open(.wa) }
      }
    }
    Panel("Pocket  /  Five-minute continuation") {
      Text(
        "Enable handoff under iPhone. Share a task’s duration and deadline only. In Continue Briefing on Pocket ask “resume task”, then review here. Existing aggregate topics stay available. Sharing a new task replaces prior context."
      ).foregroundStyle(steel)
      if session.handoff && controls.allowed(.pocket) {
        ForEach(tasks) { t in
          HStack {
            Text(t.title)
            Spacer()
            if t.id == session.taskID && session.expiry > Date() {
              Button(session.returnRequested ? "Resume requested task" : "Open on Mac") {
                model.open(.planner)
              }
            } else {
              Button("Share \(t.minutes) min + deadline") { session.shareTask(t.id, model: model) }
            }
          }
        }
        Lines(session.turns)
        Button("Clear handoff") { session.clear() }
      }
      Button("Pocket settings") { model.open(.phone) }
    }
  }
}
