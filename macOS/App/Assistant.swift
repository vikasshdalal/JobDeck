import SwiftUI

func pct(_ n: Double?) -> String { n.map { "\(Int($0.rounded()))%" } ?? "—" }
func rate(_ n: Double?) -> String { n.map { capacity($0) + "/s" } ?? "—" }
extension DailyUsage {
  func forecast(_ now: Date = Date()) -> String {
    guard current(at: now), let tz = TimeZone(identifier: zone) else {
      return "Waiting for fresh data"
    }
    if remaining == 0 { return "No AI attempts left today" }
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = tz
    guard let day = cal.dateInterval(of: .day, for: now), now.timeIntervalSince(day.start) > 3600,
      used >= 3
    else { return "Learning today's pace" }
    let estimate = Double(used) * day.duration / now.timeIntervalSince(day.start)
    if estimate > Double(limit) {
      let cutoff = day.start.addingTimeInterval(day.duration * Double(limit) / estimate)
      let fmt = DateFormatter()
      fmt.timeZone = tz
      fmt.dateFormat = "HH:mm"
      return "At this pace, cap near " + fmt.string(from: cutoff) + " · " + city
    }
    return "At this pace, ~\(max(0,limit-Int(estimate.rounded()))) attempts left by midnight · "
      + city
  }
}

extension Dashboard {
  var events: [Moment] {
    (pulse.book.events
      + sentinel.state.events.map {
        Moment(
          id: $0.id, date: $0.date, group: "Sentinel", text: $0.title + " · " + $0.detail,
          warning: $0.important)
      }).sorted { $0.date > $1.date }
  }
  var advises: [String] {
    var rows = [String]()
    if let warning { rows.append(warning) }
    if sentinel.state.paused || sentinel.stale {
      rows.append("Refresh Sentinel before relying on the last assessment.")
    }
    rows += sentinel.state.current.filter { $0.status == "high" }.map {
      $0.title + " · " + $0.advice
    }
    if active.contains(where: { $0.issue }) {
      rows.append("Check the last nonzero exits in Jobs before retrying.")
    }
    if pulse.reading.pressure {
      rows.append("Review disk headroom and thermal pressure in Mac health.")
    }
    rows += pulse.book.anomalies(pulse.reading)
    rows += pulse.book.failureForecast
    for i in 1...2 {
      guard let a = communications.account[i] else {
        rows.append("Check WhatsApp \(i) · status unavailable.")
        continue
      }
      if !a.operational {
        rows.append("WhatsApp \(i) · " + a.stateLabel + ". Review bridge and pause state.")
      }
      if let usage = a.today, usage.fraction < 0.15 {
        rows.append("Account \(i) is near its daily AI cap. Review usage.")
      }
    }
    if sentinel.pendingReviews > 0 {
      rows.append("\(sentinel.pendingReviews) Sentinel reviews due. Start with flagged accounts.")
    }
    return rows.isEmpty ? ["No priority actions identified in the available data."] : rows
  }
  var quotas: [String] {
    (1...2).map { n in
      guard let a = communications.account[n], let u = a.today else {
        return "Account \(n) · no current quota"
      }
      return
        "Account \(n) · \(a.contacts) chats · \(u.incoming+u.outgoing) messages today · \(u.quotaLabel) AI attempts left. "
        + pulse.book.pace(slot: n, usage: u)
    }
  }
  func answer(_ raw: String) -> String {
    liveAnswer(raw)?.text ?? dashboardAnswer(raw)
  }
  func dashboardAnswer(_ raw: String) -> String {
    let q = raw.lowercased()
    func has(_ list: String...) -> Bool { list.contains { q.contains($0) } }
    if has(
      "pause ", "restart", "delete", "send ", "run ", "resume ", "stop ", "disable ", "enable ")
      && !has("paused", "running", "stopped")
    {
      return "Questions are read-only. Use the relevant controls to make a change."
    }
    if has("fail", "error", "exit", "issue") {
      if has("24", "today", "yesterday", "week", "hour", "day", "recent") {
        let now = Date()
        let today = Calendar.current.startOfDay(for: Date())
        let end = has("yesterday") ? today : now
        let number = q.split(whereSeparator: { !$0.isNumber }).first.flatMap { Int($0) }
        let unit = has("week") ? 604800 : has("hour") ? 3600 : 86400
        let span = Double(unit * min(720, max(1, number ?? 1)))
        let since =
          has("today")
          ? today
          : has("yesterday")
            ? Calendar.current.date(byAdding: .day, value: -1, to: today)!
            : end.addingTimeInterval(-span)
        let found = events.filter {
          $0.group == "Jobs" && $0.warning && $0.date >= since && $0.date < end
        }
        let baseline = pulse.book.events.last?.date
        let coverage =
          baseline.map { "Available history starts " + $0.formatted() + "." } ?? "No history yet."
        let last = active.filter(\.issue).count
        return "Observed nonzero exits · \(found.count) from " + since.formatted() + " to "
          + end.formatted() + ". " + coverage
          + " Monitoring is sampled. \(last) current exit issues may predate this period.\n"
          + found.prefix(12).map { $0.date.formatted() + " · " + $0.text }.joined(separator: "\n")
      }
      let names = active.filter(\.issue).map { $0.name + " · exit " + ($0.lastExit ?? "?") }
      return "Last nonzero exits · \(names.count)\n" + names.joined(separator: "\n")
    }
    if has("backup", "time machine", "mirror") {
      return sentinel.state.current.filter { ["backup", "mirror"].contains($0.id) }.map {
        $0.title + " · " + $0.evidence
      }.joined(separator: "\n")
    }
    if has("network", "internet", "download", "upload") {
      return "Down " + rate(pulse.reading.down) + " · up " + rate(pulse.reading.up)
        + " · endpoint check " + pulse.internet
    }
    if has("whatsapp", "quota", "message", "chat", "attempt", "bridge") {
      return quotas.joined(separator: "\n")
    }
    if has("sentinel", "security", "password", "breach", "privacy") {
      return (sentinel.stale || sentinel.state.paused ? "Stale assessment. " : "")
        + "Priority checks · \(sentinel.priorities) · \(sentinel.pendingReviews) reviews due.\n"
        + sentinel.state.current.filter { $0.priority < 2 }.map { $0.title + " · " + $0.label }
        .joined(separator: "\n")
    }
    if has("disk", "space", "storage") {
      return "Available · " + (pulse.reading.free.map(capacity) ?? "—") + " · "
        + pulse.book.freePrediction
    }
    if has("cpu", "memory", "battery", "thermal", "mac health") {
      let r = pulse.reading
      return "CPU " + pct(r.cpu) + " · RAM " + pct(r.memory) + " · thermal " + r.thermal + " · "
        + r.battery
    }
    if has("next", "upcoming") { return upcomingBrief }
    if has("recommend", "attention", "brief", "suggest") { return advises.joined(separator: "\n") }
    if has("timeline", "changed", "happened") {
      return events.prefix(8).map { $0.date.formatted() + " · " + $0.text }.joined(separator: "\n")
    }
    for phase in Phase.current where q.contains(phase.rawValue.lowercased()) {
      let names = active.filter { $0.phase == phase }.map(\.name)
      return "\(names.count) " + phase.rawValue.lowercased() + " jobs · "
        + names.joined(separator: ", ")
    }
    if has("jobs") {
      return
        "\(active.count) jobs · \(active.filter(\.running).count) running · \(active.filter(\.issue).count) with nonzero exits"
    }
    return
      "I can check memory, disk space, appointments, unread mail, jobs, WhatsApp and security. Try “My day” or “Open Mac health”."
  }
  var upcomingBrief: String {
    let now = Date()
    let upcoming = active.compactMap { j in j.upcoming(after: now).map { ($0, j.name) } }.sorted {
      $0.0 < $1.0
    }
    return upcoming.first.map { "Next calendar job · " + $0.1 + " · " + $0.0.formatted() }
      ?? "No upcoming daily or weekly jobs found."
  }
}
