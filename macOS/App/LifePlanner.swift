import Foundation

struct LifeTask: Codable, Identifiable {
  enum Kind: String, Codable, CaseIterable {
    case task = "Task"
    case bill = "Bill"
    case subscription = "Subscription"
    case renewal = "Renewal"
    case warranty = "Warranty"
    case document = "Document expiry"
    case date = "Important date"
  }
  var id = UUID()
  var title: String
  var kind: Kind
  var due: Date
  var minutes: Int
  var completed: Date?
  var sourceToken: String? = nil
}

enum LifePlanner {
  static func clock(_ date: Date) -> String { date.formatted(date: .omitted, time: .shortened) }
  static func window(_ date: Date, _ start: Int, _ end: Int) -> DateInterval? {
    let cal = Calendar.current
    guard start >= 0, end <= 23, start < end,
      let a = cal.date(bySettingHour: start, minute: 0, second: 0, of: date),
      let b = cal.date(bySettingHour: end, minute: 0, second: 0, of: date), b > a
    else { return nil }
    return DateInterval(start: a, end: b)
  }
  static func free(_ window: DateInterval, busy: [DateInterval]) -> [DateInterval] {
    var start = window.start
    var result = [DateInterval]()
    for event in busy.sorted(by: { $0.start < $1.start })
    where event.end > start && event.start < window.end && event.duration > 0 {
      if event.start > start { result.append(DateInterval(start: start, end: event.start)) }
      start = max(start, event.end)
    }
    if start < window.end { result.append(DateInterval(start: start, end: window.end)) }
    return result
  }
  static func consume(_ slots: inout [DateInterval], duration: TimeInterval, after: Date)
    -> DateInterval?
  {
    guard duration > 0 else { return nil }
    for index in slots.indices {
      let gap = slots[index]
      let start = max(gap.start, after)
      let end = start.addingTimeInterval(duration)
      if end <= gap.end {
        let selected = DateInterval(start: start, end: end)
        slots.replaceSubrange(index...index, with: free(gap, busy: [selected]))
        return selected
      }
    }
    return nil
  }
  struct Proposal: Identifiable {
    let id = UUID()
    let title: String
    let slot: DateInterval?
    let warning: String
  }
  struct Schedule {
    var changes = [Proposal]()
    var tasks = [Proposal]()
    var available = 0
    var occupied = 0
    var booked = 0
  }
  static func schedule(now: Date, plans: [DayPlan], tasks: [LifeTask], start: Int, end: Int)
    -> Schedule
  {
    var result = Schedule()
    let cal = Calendar.current
    let meetings = plans.flatMap(\.meetings).filter { $0.busy }.sorted {
      $0.slot.start < $1.slot.start
    }
    guard let window = window(now, start, end) else { return result }
    let nextDay = cal.date(byAdding: .day, value: 1, to: now)!
    let busy = meetings.map(\.slot)
    var gaps = free(window, busy: busy)
    result.occupied = Int((window.duration - gaps.reduce(0) { $0 + $1.duration }) / 60)
    let first = Date(timeIntervalSince1970: ceil(now.timeIntervalSince1970 / 60) * 60)
    gaps = gaps.compactMap { gap in
      guard gap.end > first else { return nil }
      return DateInterval(start: max(gap.start, first), end: gap.end)
    }
    if plans.contains(where: { cal.isDate($0.range.start, inSameDayAs: nextDay) }),
      let tomorrow = Self.window(nextDay, start, end)
    {
      gaps += free(tomorrow, busy: busy)
    }
    var until = Date.distantPast
    for event in meetings where event.slot.end > now {
      if event.slot.start < until {
        let slot = consume(&gaps, duration: event.slot.duration, after: max(first, event.slot.end))
        result.changes.append(
          Proposal(
            title: (event.subject ?? "Busy meeting") + " · " + event.slot.start.formatted(),
            slot: slot, warning: slot == nil ? "No alternative in range" : "Suggested move"))
      }
      until = max(until, event.slot.end)
    }
    gaps.removeAll { $0.start >= window.end }
    result.available = Int(gaps.reduce(0) { $0 + $1.duration } / 60)
    for task in tasks.filter({ $0.completed == nil }).sorted(by: { $0.due < $1.due }) {
      let slot = consume(&gaps, duration: Double(task.minutes) * 60, after: first)
      if slot != nil { result.booked += task.minutes }
      result.tasks.append(
        Proposal(
          title: task.title, slot: slot,
          warning: slot.map { $0.end > task.due ? "Past deadline" : "" } ?? "No room today"))
    }
    return result
  }
  struct TimeReview {
    var minutes = 0, meeting = 0, switches = 0, capacity = 0
    var apps = [String: Int]()
    var returns = [String: Int]()
  }
  static func review(_ slices: [ActivitySlice], now: Date, start: Int, end: Int) -> TimeReview {
    var result = TimeReview()
    let ordered = slices.sorted { $0.start < $1.start }
    for offset in -6...0 {
      guard let day = Calendar.current.date(byAdding: .day, value: offset, to: now),
        let work = window(day, start, end)
      else { continue }
      let endTime = min(work.end, now)
      result.capacity += max(0, Int(endTime.timeIntervalSince(work.start) / 60))
      var last = work.start
      var app = ""
      for slice in ordered where slice.end > work.start && slice.start < endTime {
        let a = max(last, slice.start)
        let b = min(slice.end, endTime)
        let minutes = Int(b.timeIntervalSince(a) / 60)
        guard minutes > 0 else { continue }
        if app != "" && app != slice.app && a.timeIntervalSince(last) < 90 {
          result.switches += 1
          result.returns[slice.app, default: 0] += 1
        }
        result.minutes += minutes
        if slice.meeting { result.meeting += minutes }
        result.apps[slice.app, default: 0] += minutes
        last = b
        app = slice.app
      }
    }
    return result
  }
  struct Minutes {
    var notes = [String](), decisions = [String](), actions = [String]()
  }
  static func notes(_ text: String) -> Minutes {
    var output = Minutes()
    for raw in text.prefix(40000).split(whereSeparator: \.isNewline) {
      let line = String(raw.prefix(500)).trimmingCharacters(in: .whitespaces)
      guard !line.isEmpty else { continue }
      let decision =
        line.range(
          of: #"(?i)\b(decision|decided|approved|agreed|resolved|chose)\b"#,
          options: .regularExpression) != nil
      let action =
        line.range(
          of: #"(?i)\b(todo|to-do|action|assigned|will|follow up|needs to|due by)\b|['’]ll\b"#,
          options: .regularExpression) != nil
      if decision && output.decisions.count < 20 { output.decisions.append(line) }
      if action && output.actions.count < 20 { output.actions.append(line) }
      if !action && !decision && output.notes.count < 6 { output.notes.append(line) }
    }
    return output
  }
}

extension PersonalText {
  static func answer(_ query: String, hits: [Hit]) -> String? {
    let terms = words(query)
    guard !terms.isEmpty else { return nil }
    var best = 0
    var answer: String?
    for hit in hits {
      let parts = hit.excerpt.replacingOccurrences(of: ". ", with: ".\n").split(
        whereSeparator: \.isNewline)
      for part in parts {
        let sentence = String(part)
        let common = words(sentence).intersection(terms)
        if common.isEmpty { continue }
        let context = common.union(words(hit.source.name).intersection(terms))
        guard context.count >= min(2, terms.count) else { continue }
        let score = common.count * 4 + context.count
        if score > best {
          best = score
          answer = "From " + hit.source.name + "  ·  “" + sentence + "”"
        }
      }
    }
    return answer
  }
}
