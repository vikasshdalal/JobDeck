import Foundation

enum FocusChange {
  case start(Int)
  case pause(Date)
  case resume(Date)
  var summary: String {
    switch self {
    case .start(let n):
      return "Start \(n) minutes of quiet focus? This pauses routine Jobdeck speech and alerts."
    case .pause: return "Pause focus and bookmark the remaining time with current counts?"
    case .resume: return "Resume the bookmarked time and clear the bookmark, including its note?"
    }
  }
  @MainActor func apply(_ m: Dashboard, now: Date = .now) throws -> String {
    guard !m.care.covered else { throw Engine.failure("Dashboard concealed.") }
    let h = m.horizon(at: now)
    switch self {
    case .start(let n):
      guard (10...180).contains(n), !m.personal.focusing, h.day.fitsNow(Double(n) * 60) else {
        throw Engine.failure("No verified opening. Review Horizon.")
      }
      m.reply.stop()
      m.personal.focusUntil = now.addingTimeInterval(Double(n) * 60)
      m.controls.learnRoutine("focus", now: now)
      return "Focus started for \(n) minutes."
    case .pause(let end):
      guard m.personal.focusUntil == end, end > now, m.bookmark == nil else {
        throw Engine.failure("Focus changed or a bookmark exists. Review Horizon.")
      }
      m.bookmark = HorizonBookmark(now: now, until: end, note: "", counts: h.counts)
      m.personal.focusUntil = nil
      m.controls.learnRoutine("pause", now: now)
      return "Focus paused. Say “return briefing” when ready."
    case .resume(let date):
      guard let mark = m.bookmark, mark.date == date, !m.personal.focusing,
        h.day.fitsNow(mark.remaining)
      else { throw Engine.failure("Bookmark or availability changed. Review Horizon.") }
      m.reply.stop()
      m.personal.focusUntil = now.addingTimeInterval(mark.remaining)
      m.bookmark = nil
      return "Focus resumed."
    }
  }
}

enum DayCommand: Equatable {
  case plan
  case free(Int)
  case overrun(Int)
  case start(Int)
  case pause, resume, changes, risk, load, pace, invalid
  static let examples = [
    "My task plan", "Find 30 free minutes", "What if my meeting runs over by 15 minutes?",
    "Start focus for 25 minutes", "Please pause my focus", "Resume focus", "Return briefing",
    "Deadlines at risk", "Mac workload", "WhatsApp pace",
  ]
  static func parse(_ raw: String) -> Self? {
    var q = Conversation.words(raw).joined(separator: " ")
    if q.hasPrefix("please ") { q = String(q.dropFirst(7)) }
    switch q {
    case "my task plan", "task plan", "what s my task plan", "what is my task plan", "read my plan",
      "what is my plan", "what s my plan",
      "daily plan", "plan my day":
      return .plan
    case "free time", "next opening", "when am i free", "find free time": return .free(25)
    case "meeting overrun", "what if my meeting runs over": return .overrun(15)
    case "pause focus", "pause my focus", "pause focus session": return .pause
    case "resume focus", "resume my focus", "resume focus session": return .resume
    case "start focus", "start focus session": return .start(25)
    case "return briefing", "what changed while i was away", "what changed since my bookmark":
      return .changes
    case "deadlines at risk", "deadline risk", "which deadlines are at risk": return .risk
    case "mac workload", "mac load", "how busy is my mac", "can i start a build": return .load
    case "whatsapp pace", "whats app pace", "what s my whatsapp pace", "whatsapp quota forecast":
      return .pace
    default: break
    }
    let patterns: [(String, (Int) -> Self)] = [
      ("start focus for ", Self.start), ("start focus ", Self.start),
      ("meeting overrun ", Self.overrun), ("meeting over run ", Self.overrun),
      ("meeting over around ", Self.overrun), ("what if my meeting runs over by ", Self.overrun),
      ("find ", Self.free), ("when do i have ", Self.free),
    ]
    for (prefix, make) in patterns where q.hasPrefix(prefix) {
      let part = String(q.dropFirst(prefix.count))
      let free = make(1) == .free(1)
      if free && !part.hasSuffix(" free minutes") && !part.hasSuffix(" minutes free") { continue }
      let suffix = [" free minutes", " minutes free", " minutes", " minute"].first {
        part.hasSuffix($0)
      }
      guard let suffix else { return .invalid }
      let text = String(part.dropLast(suffix.count))
      let f = NumberFormatter()
      f.locale = Locale(identifier: "en_US")
      f.numberStyle = .spellOut
      let n =
        Int(text)
        ?? (1...180).first { n in
          guard let word = f.string(from: NSNumber(value: n)) else { return false }
          return Conversation.words(word).joined(separator: " ") == text
        }
      guard let n, (1...180).contains(n), make(n) != .start(n) || n >= 10 else { return .invalid }
      return make(n)
    }
    return nil
  }
  @MainActor func action(_ m: Dashboard) -> VoicePlan? {
    switch self {
    case .start(let n):
      guard !m.personal.focusing, m.horizon(at: .now).day.fitsNow(Double(n) * 60) else {
        return .invalid("No verified opening right now. Review Horizon.")
      }
      return .focusChange(.start(n))
    case .pause:
      guard let until = m.personal.focusUntil, until > Date(), m.bookmark == nil else {
        return .invalid("An active focus session and an empty bookmark are required.")
      }
      return .focusChange(.pause(until))
    case .resume:
      guard let mark = m.bookmark, !m.personal.focusing,
        m.horizon(at: .now).day.fitsNow(mark.remaining)
      else { return .invalid("No paused block fits now. Review Horizon.") }
      return .focusChange(.resume(mark.date))
    default: return nil
    }
  }
  @MainActor func answer(_ m: Dashboard) -> LiveAnswer {
    let report = m.horizon(at: .now)
    let day = report.day
    var line: String
    switch self {
    case .plan: line = m.makePlan(report).brief
    case .free(let n):
      if let slot = day.matches(n).first {
        line =
          "\(Int(slot.duration/60)) free minutes "
          + (slot.start == day.now ? "now." : "starting at \(LifePlanner.clock(slot.start)).")
      } else {
        line =
          day.known
          ? "No \(n) minute opening left in working hours." : "Calendar availability unknown."
      }
    case .overrun(let n):
      if let event = day.meetings.first, let sim = day.simulate(event, extra: n) {
        line =
          "Extending the meeting ending at \(LifePlanner.clock(event.end)) by \(n) minutes costs \(sim.lost) free minutes, with \(sim.conflicts) overlaps today."
      } else {
        line = day.known ? "No busy meetings remaining." : "Calendar availability unknown."
      }
    case .changes:
      if let b = m.bookmark {
        let diff = report.counts.changes(from: b.counts)
        line =
          diff.isEmpty
          ? "No changes in available counts."
          : diff.joined(separator: ". ").replacingOccurrences(of: "→", with: "to")
            .replacingOccurrences(of: "—", with: "unknown")
      } else {
        line = "No interruption bookmark. Create one in Horizon."
      }
    case .risk:
      line =
        "\(day.overdue) overdue. "
        + (day.known
          ? "\(day.atRisk.count) more may miss their deadline in Horizon."
          : "Calendar availability unknown.")
    case .load: line = report.load.title + ". " + report.load.reason
    case .pace:
      line = report.quotas.map {
        "Account \($0.slot) has \($0.usage.remaining) AI attempts left. \($0.pace)."
      }.joined(separator: " ")
      if line.isEmpty { line = "No fresh active WhatsApp quota. Refresh in Horizon." }
    default: line = "Try 10 to 180 minutes for focus or 1 to 180 for a time preview."
    }
    return LiveAnswer(line, "Local planning")
  }
}
