import Foundation

@MainActor extension Dashboard {
  func orbitSnapshot(privateMode: Bool, today: Bool, now: Date = Date()) -> OrbitData {
    let r = pulse.reading
    var data = OrbitData(
      reading: r, trace: pulse.trace, signals: OrbitSignal.device(r, pulse.trace))
    guard !privateMode else { return data }
    let fresh = (0..<120).contains(now.timeIntervalSince(communications.lastCheck))
    let accounts = fresh ? [1, 2].compactMap { communications.account[$0] } : []
    let usage = accounts.compactMap(\.today)
    let ready = !sentinel.state.paused && !sentinel.stale
    let priorities = sentinel.priorities
    let due = sentinel.pendingReviews
    let issues = active.filter(\.issue).count
    let latest =
      refreshed.map { (0..<120).contains(now.timeIntervalSince($0)) } == true && warning == nil
    let count = learner.report?.accounts.reduce(0) { $0 + $1.size }
    let ai =
      learner.issue != nil
      ? "Check worker"
      : !learner.learning
        ? "Paused"
        : learner.training
          ? "Updating" : count.map { $0.formatted() + " examples" } ?? "Waiting for data"
    let plan = day.plan.flatMap { $0.range.start <= now && now < $0.range.end ? $0 : nil }
    if today {
      data.scene = "TODAY"
      data.summary = [
        (
          "APPOINTMENTS",
          plan.map { "\($0.pending(now)) left / \($0.meetings.count) total" }
            ?? day.status(.calendar)
        ),
        ("NEXT START", plan?.nextLabel(now) ?? "—"),
        ("INBOX", day.unread.map { "\($0.formatted()) unread" } ?? day.status(.inbox)),
        ("REMINDERS", day.due.map { "\($0.formatted()) due" } ?? day.status(.reminders)),
      ]
    } else {
      data.scene = "OPERATIONS"
      data.summary = [
        (
          "AUTOMATION",
          latest ? "\(active.filter(\.running).count) / \(active.count) running" : "Awaiting data"
        ),
        (
          "WHATSAPP",
          usage.count == 2
            ? "\(accounts.filter(\.operational).count)/2 live · \(usage.reduce(0){$0+$1.remaining}.formatted()) left"
            : "Awaiting data"
        ),
        (
          "SENTINEL",
          ready
            ? "\(priorities) priority · \(due) due"
            : sentinel.state.paused ? "Paused" : "Awaiting scan"
        ),
        ("LOCAL AI", ai),
      ]
    }
    var extra = [OrbitSignal]()
    if today, let plan {
      let free = plan.availability(now)
      if let next = plan.next(now), next.timeIntervalSince(now) <= 900 {
        extra.append(
          .init(
            "soon", .review, .brief, "UP NEXT",
            "Appointment in \(Int(ceil(next.timeIntervalSince(now)/60))) min",
            "Starts at \(next.formatted(date:.omitted,time:.shortened))   ·   \(plan.pending(now)) still to start today"
          ))
      }
      if free.overlaps > 0 {
        extra.append(
          .init(
            "overlap", .review, .brief, "CALENDAR", "Overlapping appointments ahead",
            "\(free.overlaps) overlapping busy starts left today   ·   Check your calendar"))
      }
      if let gap = free.gap {
        let minutes = Int(gap.duration / 60)
        extra.append(
          .init(
            "focus", .info, .brief, "FOCUS", plan.window(now),
            "\(minutes) minutes between busy timed events   ·   All-day events excluded"))
      }
    }
    if today && plan == nil {
      extra.append(
        .init(
          "today", .info, .brief, "TODAY", "Calendar data unavailable",
          "Check the Calendar connection in Briefing for appointments and free time."))
    }
    if !ready {
      extra.append(
        .init(
          "stale", .review, .security, "SENTINEL",
          sentinel.state.paused ? "Monitoring paused" : "Assessment needs a refresh",
          "Open Sentinel to check the latest assessment."))
    } else if priorities > 0 || due > 0 {
      extra.append(
        .init(
          "sentinel", priorities > 0 ? .review : .info, .security, "SENTINEL",
          "\(priorities) priority \(priorities == 1 ? "finding":"findings")   ·   \(due) reviews due",
          "Open Sentinel to inspect the latest checks and recommended actions."))
    }
    for flag in pulse.book.anomalies(r) {
      extra.append(
        .init(
          "trend-" + String(flag.prefix(3)), .review, .health, "DEVIATION", flag,
          "Above the recent baseline by at least 15 points and three standard deviations."))
    }
    if fresh && accounts.count < 2 {
      extra.append(
        .init(
          "missing", .review, .wa, "WHATSAPP", "Incomplete bridge data",
          "One or more account summaries are unavailable. Check each account before relying on quota totals."
        ))
    }
    if latest && issues > 0 {
      let repeats = pulse.book.failureForecast.count
      extra.append(
        .init(
          "jobs", .review, .timeline, "AUTOMATION",
          "\(issues) \(issues==1 ? "job has a nonzero exit":"jobs have nonzero exits")",
          repeats > 0
            ? "\(repeats) recurring warning patterns in seven days   ·   Inspect the timeline before retrying."
            : "Inspect recent job transitions in the timeline before retrying."))
    }
    for account in accounts {
      let label = "WHATSAPP 0\(account.slot)"
      if !account.operational {
        extra.append(
          .init(
            "bridge\(account.slot)", .review, .wa, label, account.stateLabel,
            "Check the bridge and assistant status. Current pause settings are preserved."))
      } else if let u = account.today {
        extra.append(
          .init(
            "quota\(account.slot)", u.fraction < 0.15 ? .review : .info, .wa, label,
            "\(u.remaining.formatted()) attempts left   ·   \((u.incoming+u.outgoing).formatted()) messages today",
            pulse.book.pace(slot: account.slot, usage: u, now: now)))
      }
    }
    if let last = pulse.book.history.last, now.timeIntervalSince(last.date) < 900,
      !pulse.book.freePrediction.hasPrefix("Learning")
    {
      extra.append(
        .init(
          "forecast", .info, .storage, "DISK TREND", pulse.book.freePrediction,
          "Based on observed free space over the last week, assuming the same pace."))
    }
    if learner.learning, learner.issue == nil, let report = learner.report, report.actionTests > 0,
      let accuracy = report.actionTop
    {
      extra.append(
        .init(
          "learning", .info, .learning, "LOCAL AI",
          "\(Int(accuracy.rounded()))% next-action accuracy",
          "\(report.actionTests.formatted()) predictions checked   ·   Shadow mode only"))
    }
    data.signals = OrbitSignal.ordered(extra + data.signals)
    return data
  }
}
