import Foundation

enum StaffRole: String, CaseIterable {
  case work, planning, home, communication, security
  var destination: NexusPage {
    switch self {
    case .work: return .operations
    case .planning: return .planner
    case .home: return .smartHome
    case .communication: return .wa
    case .security: return .shield
    }
  }
}
struct StaffSignal: Identifiable {
  var id: StaffRole { role }
  let role: StaffRole, priority: Int, advice: String, evidence: String, missing: String
  var confidence: String { missing.isEmpty ? "Current" : "Limited" }
  var explanation: String { missing.isEmpty ? evidence : evidence + " · Need " + missing }
}
struct StaffBrief {
  let signals: [StaffSignal], plan: TaskPlan, report: HorizonReport
  let evening: String, goals: String
  var alerts: [StaffSignal] { signals.filter { $0.priority >= 70 } }
  var morning: String {
    let lead =
      alerts.first.map { $0.role.rawValue.capitalized + ". " + $0.advice }
      ?? "No urgent signals in available readings."
    let gaps = signals.filter { !$0.missing.isEmpty }.count
    return lead + " " + plan.brief + " " + goals
      + (gaps > 0 ? " \(gaps) advisors have limited evidence." : "")
  }
  @MainActor init(_ m: Dashboard, now: Date) {
    let h = m.horizon(at: now)
    let p = m.makePlan(h)
    report = h
    plan = p
    let data = m.controls.staff
    let tasks = m.controls.state.deadlines ?? []
    let open = data.goals.filter { !$0.progress(tasks).complete }
    let soon = open.filter { $0.due <= now.addingTimeInterval(7 * 86400) }.count
    goals = "Open goals, \(open.count). Due within a week or overdue, \(soon)."
    let intent = data.today ?? DailyIntent(date: .distantPast, planned: [])
    evening =
      intent.review(tasks, now: now)
      + " Outstanding tasks due today or earlier, \(h.day.deadlines.count). " + goals
    let valid =
      m.warning == nil && m.refreshed.map { (0...120).contains(now.timeIntervalSince($0)) } == true
    let starts =
      valid
      ? m.active.compactMap { $0.upcoming(after: now) }.filter { $0 < now.addingTimeInterval(3600) }
      : []
    let conflicts = starts.filter { start in
      h.day.meetings.contains { $0.start <= start && start < $0.end }
    }.count
    let failures = valid ? m.active.filter(\.issue).count : 0
    var gaps = [String]()
    if !valid { gaps.append("recent job inventory") }
    if !h.day.known { gaps.append("Calendar") }
    if h.load.title == "Partial readings" { gaps.append("Mac readings") }
    let work = StaffSignal(
      role: .work,
      priority: failures > 0
        ? 86 : conflicts > 0 ? 82 : h.load.caution && h.load.title != "Partial readings" ? 72 : 30,
      advice: failures > 0
        ? "Review \(failures) job issues before the next run."
        : conflicts > 0
          ? "Check \(conflicts) job starts during busy time in the next hour." : h.load.reason,
      evidence: valid
        ? "\(starts.count) managed starts in the next hour · " + h.load.title : h.load.title,
      missing: gaps.joined(separator: ", "))
    let imminent = h.day.meetings.contains {
      $0.start > now && $0.start.timeIntervalSince(now) <= 900
    }
    let needsTime = h.day.deadlines.filter {
      $0.due > now && $0.due.timeIntervalSince(now) < Double($0.minutes) * 60
    }.count
    let urgent = h.day.overdue > 0 || p.risks > 0 || needsTime > 0
    let planning = StaffSignal(
      role: .planning, priority: urgent ? 85 : imminent ? 77 : soon > 0 ? 71 : 35,
      advice: urgent
        ? "Review deadlines. Overdue, \(h.day.overdue). "
          + (h.day.known
            ? "At risk, \(p.risks)." : "Short on time, \(needsTime). Calendar unavailable.")
        : imminent
          ? "A busy event starts within 15 minutes. Wrap up now."
          : soon > 0 ? "Review the next milestone for goals due soon." : p.brief,
      evidence: "\(p.items.count) open tasks · "
        + (h.day.free.map { "\($0) free minutes" } ?? "Unscheduled"),
      missing: h.day.known ? "" : "fresh Calendar and work hours")
    let house = m.dwelling
    let config = house.preferences
    let due = config.services.filter {
      ($0.done == nil || $0.interval > 0) && $0.due <= now.addingTimeInterval(86400)
    }.count
    let points = house.fresh(now) ? house.points : []
    let unknown = points.filter(\.unknown).count
    let issues = points.filter { !$0.unknown && $0.issue(now, minutes: config.longOn) != nil }.count
    let home = StaffSignal(
      role: .home, priority: issues > 0 ? 81 : due > 0 ? 73 : 20,
      advice: issues > 0
        ? "Inspect \(issues) home exceptions."
        : due > 0
          ? "Review \(due) maintenance items due by tomorrow."
          : "No upcoming maintenance in the saved list.",
      evidence: "\(points.count-unknown) known readings · \(due) service items due",
      missing: points.isEmpty
        ? "current home readings" : unknown > 0 ? "\(unknown) unavailable readings" : "")
    let hub = m.communications
    let accounts = hub.account.values.filter {
      (0...120).contains(now.timeIntervalSince(hub.lastCheck)) && hub.errors[$0.slot] == nil
    }
    let waits = accounts.compactMap(\.needsOwner)
    let count = waits.reduce(0, +)
    let low = h.quotas.filter { $0.usage.remaining <= 5 }.count
    let down = accounts.filter { !$0.operational }.count
    let chat = StaffSignal(
      role: .communication, priority: down > 0 || low > 0 ? 80 : count > 0 ? 75 : 25,
      advice: down > 0
        ? "Review \(down) unavailable WhatsApp accounts."
        : low > 0
          ? "Reserve reply capacity. Accounts with five or fewer attempts left, \(low)."
          : count > 0
            ? "Conversations needing your input, \(count)."
            : "No owner requests in available counts.",
      evidence: "\(waits.count)/2 queues · \(h.quotas.count)/2 current quotas",
      missing: waits.count == 2 && h.quotas.count == 2 ? "" : "both verified account summaries")
    let scan = Outlook.security(m.sentinel)
    let security = StaffSignal(
      role: .security, priority: scan.priority, advice: scan.detail, evidence: scan.evidence,
      missing: m.sentinel.stale || m.sentinel.state.paused ? "current Sentinel check" : "")
    signals = [work, planning, home, security, chat].sorted {
      $0.priority == $1.priority ? $0.role.rawValue < $1.role.rawValue : $0.priority > $1.priority
    }
  }
}
@MainActor extension Dashboard {
  func staffAnswer(_ raw: String) -> LiveAnswer? {
    let q = Conversation.words(raw).joined(separator: " ")
    let role = StaffRole.allCases.first { q == $0.rawValue + " advisor" }
    guard
      role != nil
        || ["morning plan", "evening review", "goal progress", "what needs attention"].contains(q)
    else { return nil }
    let brief = StaffBrief(self, now: .now)
    if let role, let row = brief.signals.first(where: { $0.role == role }) {
      return LiveAnswer(
        row.advice + " " + row.explanation, "advice",
        speak: (row.missing.isEmpty ? "" : "Limited evidence. Need " + row.missing + ". ")
          + row.advice)
    }
    return LiveAnswer(
      q == "evening review" ? brief.evening : q == "goal progress" ? brief.goals : brief.morning,
      "advice")
  }
}

// Only fixed role names and coarse priorities enter either model. Responses select an
// existing read-only card. Missing evidence and critical findings bypass inference.
struct StaffPoll: Equatable {
  enum Route: String {
    case rules = "Local rules"
    case local = "Local Qwen"
    case cloud = "OpenAI API"
  }
  let choices: [StaffRole], prompt: String, route: Route
  init(_ rows: [StaffSignal], cloud: Bool) {
    let urgent = rows.filter { $0.priority >= 70 }
    choices = urgent.map(\.role)
    prompt = urgent.map { $0.role.rawValue + ($0.priority >= 80 ? " high" : " moderate") }.joined(
      separator: ", ")
    if urgent.count < 2 || urgent.contains(where: { $0.priority >= 90 || !$0.missing.isEmpty }) {
      route = .rules
    } else {
      route = cloud && urgent.count >= 3 ? .cloud : .local
    }
  }
  static let instruction =
    "Return exactly one of the following role names: work, home, planning, security, communication. Choose a listed role with the highest urgency (high before moderate). Break ties by time sensitivity. Example: work high, home moderate -> work. Output the role alone."
  func select(_ value: String) -> StaffRole? {
    guard let role = StaffRole(rawValue: Thought.key(value)), choices.contains(role) else {
      return nil
    }
    if prompt.contains(" high") && !prompt.contains(role.rawValue + " high") { return nil }
    return role
  }
}
@MainActor extension ControlRoom {
  var staffCloud: Bool { issue.isEmpty && !state.rules.contains(.offline) && staff.permitCloud }
  func stopConsult() {
    consultTask?.cancel()
    consultTask = nil
    consultToken = UUID()
    consultResult = nil
  }
  func consult(_ request: StaffPoll, key: String) {
    guard let model, !model.care.covered, consultTask == nil, request.route != .rules,
      request == StaffPoll(StaffBrief(model, now: .now).signals, cloud: staffCloud),
      request.route != .cloud || (staffCloud && !key.isEmpty)
    else { return }
    stopConsult()
    let token = consultToken
    consultTask = Task {
      defer { if token == consultToken { consultTask = nil } }
      do {
        try Task.checkCancellation()
        let value: String
        if request.route == .cloud {
          guard staffCloud, request == StaffPoll(StaffBrief(model, now: .now).signals, cloud: true)
          else { return }
          note("Second opinion requested", "OpenAI API · roles and urgency only")
          let prompt =
            StaffPoll.instruction.replacingOccurrences(of: "Output the role alone.", with: "")
            + " Return a JSON object with one string in an answers array.\n"
            + request.prompt
          let result = try await SkillBatch.send(prompt, count: 1, key: key)
          value = result.0[0]
        } else {
          value = try await model.learner.staffChoice(request)
        }
        guard token == consultToken, !model.care.covered,
          request == StaffPoll(StaffBrief(model, now: .now).signals, cloud: staffCloud)
        else { return }
        guard let role = request.select(value) else { throw URLError(.cannotParseResponse) }
        consultResult = (request, "Second opinion · review " + role.rawValue + " first.")
      } catch {
        if token == consultToken {
          consultResult = (request, "No usable model response. Local ranking retained.")
        }
      }
    }
  }
}
