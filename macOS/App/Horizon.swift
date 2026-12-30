import Foundation

// One projection of the existing calendar and Life data. Simulations never write to either.
struct HorizonDay {
  let now: Date
  let window: DateInterval?
  let plan: DayPlan?
  let busy: [DateInterval]
  let gaps: [DateInterval]
  let deadlines: [LifeTask]
  let atRisk: Set<UUID>
  var known: Bool { plan != nil && window != nil }

  init(now: Date, plan source: DayPlan?, start: Int, end: Int, tasks: [LifeTask]) {
    self.now = now
    let window = LifePlanner.window(now, start, end)
    self.window = window
    let plan = source.flatMap { $0.range.start <= now && now < $0.range.end ? $0 : nil }
    self.plan = plan
    let busy = (plan?.meetings ?? []).filter(\.busy).map(\.slot)
      .filter { $0.duration > 0 }.sorted { $0.start < $1.start }
    self.busy = busy
    let slots = Self.open(now, window, plan == nil ? nil : busy)
    gaps = slots
    let tomorrow = Calendar.current.dateInterval(of: .day, for: now)?.end ?? now
    let pending = tasks.filter { $0.completed == nil && $0.due < tomorrow }
      .sorted { $0.due < $1.due }
    deadlines = pending
    var remaining = slots
    var risk = Set<UUID>()
    for task in pending where task.due > now && plan != nil && window != nil {
      let duration = Double(max(task.minutes, 1)) * 60
      guard
        let i = remaining.firstIndex(where: {
          $0.start.addingTimeInterval(duration) <= min(task.due, $0.end)
        })
      else {
        risk.insert(task.id)
        continue
      }
      let slot = remaining.remove(at: i)
      if slot.duration > duration {
        remaining.insert(
          DateInterval(start: slot.start.addingTimeInterval(duration), end: slot.end), at: i)
      }
    }
    atRisk = risk
  }
  static func open(_ now: Date, _ window: DateInterval?, _ busy: [DateInterval]?) -> [DateInterval]
  {
    guard let window, let busy, now < window.end else { return [] }
    return LifePlanner.free(
      DateInterval(start: max(window.start, now), end: window.end), busy: busy)
  }
  var free: Int? { known ? Self.minutes(gaps) : nil }
  static func minutes(_ slots: [DateInterval]) -> Int {
    Int(slots.reduce(0) { $0 + $1.duration } / 60)
  }
  var overdue: Int { deadlines.filter { $0.due <= now }.count }
  func matches(_ minutes: Int) -> [DateInterval] {
    gaps.filter { $0.duration >= Double(minutes) * 60 }
  }
  func fitsNow(_ seconds: TimeInterval) -> Bool {
    seconds > 0 && gaps.contains { $0.start == now && $0.duration >= seconds }
  }
  var meetings: [DateInterval] { busy.filter { $0.end > now } }
  struct Scenario {
    let extra: DateInterval
    let lost: Int
    let conflicts: Int
    let gaps: [DateInterval]
  }
  func simulate(_ event: DateInterval, extra: Int) -> Scenario? {
    guard known, meetings.contains(event), (1...180).contains(extra) else { return nil }
    let span = DateInterval(start: event.end, duration: Double(extra) * 60)
    let slots = Self.open(now, window, busy + [span])
    let overlaps = meetings.filter { $0.start < span.end && $0.end > span.start }.count
    return Scenario(
      extra: span, lost: Self.minutes(gaps) - Self.minutes(slots), conflicts: overlaps, gaps: slots)
  }
}

// Store only aggregate counters for an interruption. The optional note is never spoken or saved.
struct HorizonCounts {
  var unread: Int?, due: Int?, issues: Int?, meetings: Int?, left: Int?
  var deadlines: Int
  func changes(from old: Self) -> [String] {
    let pairs: [(String, Int?, Int?)] = [
      ("Unread mail", old.unread, unread), ("Reminders due", old.due, due),
      ("Job issues", old.issues, issues), ("Upcoming meetings", old.meetings, meetings),
      ("AI attempts left", old.left, left), ("Open deadlines", old.deadlines, deadlines),
    ]
    return pairs.compactMap { name, a, b in
      guard a != b else { return nil }
      return name + "  " + (a.map(String.init) ?? "—") + " → " + (b.map(String.init) ?? "—")
    }
  }
}
struct HorizonBookmark {
  let date: Date
  let remaining: TimeInterval
  let note: String
  let counts: HorizonCounts
  init(now: Date, until: Date?, note: String, counts: HorizonCounts) {
    date = now
    remaining = min(10800, max(0, until?.timeIntervalSince(now) ?? 0))
    self.note = String(note.trimmingCharacters(in: .whitespacesAndNewlines).prefix(180))
    self.counts = counts
  }
}

struct HorizonQuota {
  let slot: Int
  let usage: DailyUsage
  let pace: String
  let hours: Double
  init?(row: AccountHealth?, checked: Date, now: Date, book: RecordBook) {
    guard let row, row.operational, let u = row.usage, u.limit > 0, u.used >= 0,
      (0...300).contains(now.timeIntervalSince(checked)), u.current(at: now),
      u.current(at: checked),
      let zone = TimeZone(identifier: u.zone)
    else { return nil }
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = zone
    guard let interval = cal.dateInterval(of: .day, for: now) else { return nil }
    hours = interval.end.timeIntervalSince(now) / 3600
    slot = row.slot
    usage = u
    pace = book.pace(slot: row.slot, usage: u, now: now)
  }
  func allowance(reserve: Int) -> String {
    let room = max(0, usage.remaining - max(0, reserve))
    if hours <= 1 { return "\(room) before reset" }
    return "\(Int(Double(room)/hours)) per hour"
  }
}

struct HorizonLoad {
  let title: String
  let reason: String
  let caution: Bool
  init(_ r: Readout, trace: [Readout]) {
    let samples = trace.suffix(10).compactMap(\.cpu)
    let sustained = samples.count >= 5 && samples.reduce(0, +) / Double(samples.count) >= 80
    if ["Serious", "Critical"].contains(r.thermal) {
      (title, reason, caution) = (
        "Let the Mac cool", "Thermal pressure is high. Defer long builds or exports.", true
      )
    } else if let free = r.free, free < 10e9 {
      (title, reason, caution) = (
        "Review storage first", "Less than 10 GB free. Check Deep Clean before a large export.",
        true
      )
    } else if sustained || (r.cpu ?? 0) >= 85 {
      (title, reason, caution) = (
        "Delay CPU-heavy work",
        sustained
          ? "Recent CPU samples average at least 80%. Let active work finish."
          : "CPU is at least 85%. Check again after this spike.", true
      )
    } else if (r.memory ?? 0) >= 90 {
      (title, reason, caution) = (
        "Check memory use",
        "At least 90% in use. Check large processes before opening another project.", true
      )
    } else if r.cpu == nil || r.memory == nil || r.free == nil || r.thermal == "Unknown" {
      (title, reason, caution) = (
        "Partial readings", "Waiting for CPU, memory, thermal and storage readings.", true
      )
    } else {
      (title, reason, caution) = (
        "Room for work", "Current readings show no high-load warning. Recheck during heavy work.",
        false
      )
    }
  }
}

struct HorizonReport {
  let day: HorizonDay
  let counts: HorizonCounts
  let load: HorizonLoad
  let quotas: [HorizonQuota]
  var recap: String {
    var lines = [String]()
    if let free = day.free {
      lines.append("\(free) free minutes left in working hours.")
      if let gap = day.matches(25).first {
        lines.append(
          gap.start == day.now
            ? "You have room for 25 minutes now."
            : "The next 25 minute opening starts at \(LifePlanner.clock(gap.start)).")
      }
    } else {
      lines.append("Calendar availability is unknown.")
    }
    if let n = counts.unread {
      lines.append(LaunchReading.count(n, "unread email.", "unread emails."))
    }
    if let n = counts.due {
      lines.append(LaunchReading.count(n, "reminder due.", "reminders due."))
    }
    lines.append(
      "\(day.overdue) overdue."
        + (day.known ? " \(day.atRisk.count) deadlines at risk in today's plan." : ""))
    if let n = counts.issues, n > 0 {
      lines.append(LaunchReading.count(n, "job needs review.", "jobs need review."))
    }
    for q in quotas {
      lines.append("WhatsApp account \(q.slot) has \(q.usage.remaining) AI attempts left.")
    }
    lines.append(load.title + ".")
    return lines.joined(separator: " ")
  }
}
