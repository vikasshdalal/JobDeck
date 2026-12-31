import AVFoundation
import SwiftUI

// Short local power-up sound through normal media output, independent of alert volume.
enum LaunchCue {
  static func audio() -> Data {
    let count = 7200
    var data = Data()
    func word(_ x: Int, _ n: Int) {
      for shift in 0..<n { data.append(UInt8(truncatingIfNeeded: x >> (8 * shift))) }
    }
    data.append(contentsOf: "RIFF".utf8)
    word(36 + 2 * count, 4)
    data.append(contentsOf: "WAVEfmt ".utf8)
    word(16, 4)
    word(1, 2)
    word(1, 2)
    word(24000, 4)
    word(48000, 4)
    word(2, 2)
    word(16, 2)
    data.append(contentsOf: "data".utf8)
    word(2 * count, 4)
    for n in 0..<count {
      let t = Double(n) / 24000
      let envelope = min(1, t * 55) * exp(-11 * t) * min(1, (0.3 - t) * 60)
      word(Int(6800 * envelope * sin(2 * .pi * (420 * t + 790 * t * t))), 2)
    }
    return data
  }
  static let key = "studio.launchCue"
  static let result = "studio.lastLaunchAudio"
}

enum CalendarAudio: String, CaseIterable {
  case quiet = "Stay silent"
  case greeting = "Greeting only"
  case narrate = "Continue briefing"
  static let key = "studio.calendarAudio"
  static func policy(_ defaults: UserDefaults) -> Self {
    Self(rawValue: defaults.string(forKey: key) ?? "") ?? .quiet
  }
}

enum LaunchVoice: String, CaseIterable {
  case full = "Step by step"
  case summary = "Summary only"
  case visual = "Screen only"
  static let key = "studio.launchVoice"
}

enum LaunchSource: Int, CaseIterable, Identifiable {
  case system, calendar, mail, reminders, whatsapp, jobs, sentinel
  var id: Int { rawValue }
  var name: String {
    [
      "Mac resources", "Calendar", "Apple Mail", "Reminders", "WhatsApp", "Scheduled jobs",
      "Sentinel",
    ][rawValue]
  }
  var icon: String {
    [
      "cpu", "calendar", "envelope", "checklist", "bubble.left.and.bubble.right",
      "clock.arrow.circlepath", "shield.lefthalf.filled",
    ][rawValue]
  }
  var prompt: String {
    [
      "Calibrating Jobdeck", "Checking your calendar", "Checking Apple Mail", "Reviewing reminders",
      "Checking WhatsApp", "Checking scheduled jobs", "Reviewing Sentinel",
    ][rawValue]
  }
}

// Only the display-safe projection below can be used for automatic speech.
// No free-form provider errors, subject lines, job names or chat text.
struct LaunchReading: Equatable {
  enum State { case pending, ready, attention, off }
  let state: State
  let detail: String
  let spoken: String
  static let pending = Self(state: .pending, detail: "Updating…", spoken: "Still updating.")
  static let off = Self(state: .off, detail: "Not connected", spoken: "")
  static let unavailable = Self(
    state: .attention, detail: "Unavailable", spoken: "This reading is unavailable.")
  static func value(_ detail: String, _ spoken: String, attention: Bool = false) -> Self {
    Self(state: attention ? .attention : .ready, detail: detail, spoken: spoken)
  }
  static func count(_ n: Int, _ singular: String, _ plural: String) -> String {
    "\(n) " + (n == 1 ? singular : plural)
  }
  static func personal(
    _ source: DaySource, enabled: Bool, loading: Bool, note: String?, count n: Int?
  ) -> Self {
    guard enabled else { return .off }
    if loading { return .pending }
    if note == "Allow in Settings" {
      return .value("Access needed", "Access is unavailable.", attention: true)
    }
    if source == .inbox && note == "Open Apple Mail" {
      return .value("Mail is closed", "Mail is closed.", attention: true)
    }
    if note != nil { return .unavailable }
    guard let n else { return .pending }
    switch source {
    case .calendar:
      return .value(
        "\(n) upcoming",
        n == 0
          ? "No more appointments today." : count(n, "appointment", "appointments") + " left today."
      )
    case .inbox:
      return .value(
        "\(n) unread",
        n == 0 ? "Your inbox is caught up." : count(n, "unread email.", "unread emails."))
    case .reminders:
      return .value(
        "\(n) due", n == 0 ? "Nothing due." : count(n, "reminder", "reminders") + " due or overdue."
      )
    }
  }
  static func accounts(_ rows: [Int: AccountHealth], complete: Bool, partial: Bool = false) -> Self
  {
    guard complete else { return .pending }
    guard !rows.isEmpty else { return .unavailable }
    let linked = rows.values.filter { $0.connected && $0.verified }
    let available = linked.compactMap(\.today)
    let remaining = available.reduce(0) { $0 + $1.remaining }
    let issues =
      partial || linked.count != rows.count || available.count != linked.count
      || linked.contains { !$0.operational } || available.contains { $0.remaining == 0 }
    let detail =
      "\(linked.count)/\(rows.count) linked" + (available.isEmpty ? "" : " · \(remaining) left")
    var line =
      linked.isEmpty
      ? "No verified links." : count(linked.count, "account linked.", "accounts linked.")
    if !available.isEmpty {
      line += " \(count(remaining,"AI attempt","AI attempts")) left today"
      if available.count != linked.count { line += " on the reporting account" }
      line += "."
    }
    if partial {
      line += " Another account could not be checked."
    } else if issues && !linked.isEmpty {
      line += " Review automation and quota."
    }
    return .value(detail, line, attention: issues)
  }
}

struct LaunchReport {
  var readings = [LaunchSource: LaunchReading]()
  var next: Date?
  var due: Int?
  var unread: Int?
  var meetings: Int?
  var jobIssues: Int?
  var priorities: Int?
  var pressure = false
  subscript(_ source: LaunchSource) -> LaunchReading { readings[source] ?? .pending }
  func narration(_ source: LaunchSource) -> String {
    let result = self[source]
    if result.state == .off {
      return source.name + (source == .sentinel ? " is paused." : " is not connected.")
    }
    return source.prompt + ". " + result.spoken
  }
  func summary(now: Date) -> String {
    var lines = [String]()
    if let next, next > now {
      lines.append(
        "Your next appointment is at " + next.formatted(date: .omitted, time: .shortened) + ".")
    } else if meetings == 0 {
      lines.append("No more appointments today.")
    }
    if let due, due > 0 {
      lines.append(LaunchReading.count(due, "reminder needs", "reminders need") + " attention.")
    }
    if let unread, unread > 0 {
      lines.append(LaunchReading.count(unread, "unread email.", "unread emails."))
    }
    if let priorities, priorities > 0 {
      lines.append(LaunchReading.count(priorities, "Sentinel priority.", "Sentinel priorities."))
    }
    if let jobIssues, jobIssues > 0 {
      lines.append(LaunchReading.count(jobIssues, "job needs", "jobs need") + " review.")
    }
    if pressure { lines.append("Check Mac resource pressure.") }
    let unresolved = LaunchSource.allCases.filter { self[$0].state == .pending }
    let warnings = LaunchSource.allCases.filter {
      self[$0].state == .attention && !($0 == .jobs && (jobIssues ?? 0) > 0)
        && !($0 == .sentinel && (priorities ?? 0) > 0) && !($0 == .system && pressure)
    }
    if !warnings.isEmpty {
      lines.append("Review " + warnings.map(\.name).formatted(.list(type: .and)) + ".")
    }
    if !unresolved.isEmpty {
      lines.append(
        LaunchReading.count(unresolved.count, "check is", "checks are") + " still updating.")
    }
    if lines.isEmpty { lines = ["No outstanding alerts in the available checks."] }
    return lines.joined(separator: " ") + " Opening your dashboard."
  }
  @MainActor static func current(_ model: Dashboard, since start: Date, now: Date = .now) -> Self {
    var report = Self()
    let day = model.day
    let r = model.pulse.reading
    if let cpu = r.cpu, let memory = r.memory {
      report.pressure = r.pressure
      report.readings[.system] = .value(
        "CPU \(Int(cpu))% · RAM \(Int(memory))%", "Memory is at \(Int(memory)) percent.",
        attention: r.pressure)
    }
    let sources: [(LaunchSource, DaySource, Int?)] = [
      (.calendar, .calendar, day.plan?.pending(now)), (.mail, .inbox, day.unread),
      (.reminders, .reminders, day.due),
    ]
    for (source, kind, n) in sources {
      let row = LaunchReading.personal(
        kind, enabled: kind.enabled, loading: day.loading.contains(kind), note: day.notes[kind],
        count: n)
      report.readings[source] = row
      if row.state == .ready {
        switch kind {
        case .calendar:
          report.meetings = n
          report.next = day.plan?.next(now)
        case .inbox: report.unread = n
        case .reminders: report.due = n
        }
      }
    }
    let hub = model.communications
    let resolved = (1...2).allSatisfy { hub.account[$0] != nil || hub.errors[$0] != nil }
    report.readings[.whatsapp] = .accounts(
      hub.account, complete: resolved || hub.lastCheck >= start,
      partial: hub.errors[1] != nil || hub.errors[2] != nil)
    if model.warning != nil {
      report.readings[.jobs] = .unavailable
    } else if model.refreshed != nil {
      let jobs = model.active
      let running = jobs.filter(\.running).count
      let issues = jobs.filter(\.issue).count
      report.jobIssues = issues
      report.readings[.jobs] = .value(
        "\(running) running · \(issues) issues",
        "\(running) running, " + LaunchReading.count(issues, "exit issue.", "exit issues."),
        attention: issues > 0)
    }
    let monitor = model.sentinel
    if monitor.state.paused {
      report.readings[.sentinel] = LaunchReading(state: .off, detail: "Paused", spoken: "")
    } else if monitor.lastFailure != nil {
      report.readings[.sentinel] = .unavailable
    } else if let stamp = monitor.state.last, stamp >= start, !monitor.stale {
      let n = monitor.priorities
      report.priorities = n
      report.readings[.sentinel] = .value(
        LaunchReading.count(n, "priority", "priorities"),
        n == 0
          ? "No priority findings."
          : LaunchReading.count(n, "priority finding.", "priority findings."), attention: n > 0)
    }
    return report
  }
}

@MainActor final class LaunchSequence: ObservableObject {
  @Published private(set) var visible: Bool
  @Published var mode: LaunchVoice
  @Published var report = LaunchReport()
  @Published var stage: LaunchSource? = .system
  @Published var caption = "Reading local system metrics…"
  @Published var quietReason = ""
  private var started = false
  private var task: Task<Void, Never>?
  private weak var dashboard: Dashboard?
  private let owner = UUID()
  private let since = Date()
  private var cue: AVAudioPlayer?
  private var finishedSpeech = false
  private var interrupted = false
  private var useApple = false
  private func record(_ status: String) {
    settings.set(status, forKey: LaunchCue.result)
  }
  func background() {
    guard visible, mode != .visual else { return }
    cue?.stop()
    if dashboard?.reply.owner == owner {
      interrupted = true
      dashboard?.reply.stop()
    }
  }
  private func playCue(_ model: Dashboard) async {
    guard settings.object(forKey: LaunchCue.key) as? Bool ?? true,
      safe(model), mode != .visual, !Task.isCancelled
    else { return }
    cue = try? AVAudioPlayer(data: LaunchCue.audio())
    cue?.volume = Float(min(1, max(0, model.reply.profile.volume)))
    if cue?.play() == true { try? await Task.sleep(for: .milliseconds(310)) }
    cue?.stop()
    cue = nil
  }
  private var limit = ContinuousClock.now
  private let settings: UserDefaults
  init(settings: UserDefaults = .standard) {
    self.settings = settings
    visible = settings.object(forKey: "studio.boot") as? Bool ?? true
    mode = LaunchVoice(rawValue: settings.string(forKey: LaunchVoice.key) ?? "") ?? .visual
  }
  func start(_ model: Dashboard) {
    guard !started else { return }
    started = true
    dashboard = model
    model.personal.launching = visible
    task = Task { [weak self] in
      guard let self else { return }
      await self.present(model)
    }
  }
  func mute(_ reason: String = "Muted for this launch") {
    if mode != .visual { dashboard?.personal.holdMorningSpeech() }
    cue?.stop()
    record(reason)
    mode = .visual
    quietReason = reason
    if dashboard?.reply.owner == owner { dashboard?.reply.stop() }
  }
  func skip() {
    guard visible else { return }
    mute()
    task?.cancel()
    finish()
  }
  private func finish() {
    if dashboard?.reply.owner == owner { dashboard?.reply.stop() }
    dashboard?.personal.launching = false
    visible = false
    task = nil
  }
  private func safe(_ model: Dashboard) -> Bool {
    NSApp?.isActive == true && !model.care.covered && !model.reply.discreet
      && !model.pulse.voice.active
      && (!model.reply.talking || model.reply.owner == owner)
  }
  private func ready(_ model: Dashboard) async -> Bool {
    let waitUntil = min(limit, ContinuousClock.now.advanced(by: .seconds(9)))
    let waitForCalendar =
      DaySource.calendar.enabled && (settings.object(forKey: "voice.quiet") as? Bool ?? true)
    while !Task.isCancelled && mode != .visual && ContinuousClock.now < waitUntil {
      if NSApp?.isActive != true {
        quietReason = "Waiting for Jobdeck to return to the foreground"
      } else if waitForCalendar && model.day.plan == nil && model.day.notes[.calendar] == nil {
        quietReason = "Checking meeting status…"
      } else {
        break
      }
      try? await Task.sleep(for: .milliseconds(100))
    }
    guard mode != .visual, !Task.isCancelled else { return false }
    if NSApp?.isActive != true {
      mute("Background launch · replay in Studio")
    } else if waitForCalendar && model.day.plan == nil && CalendarAudio.policy(settings) == .quiet {
      mute("Meeting status unavailable")
    } else if model.reply.discreet {
      mute("Quiet during a meeting, call or focus session")
    } else if !safe(model) {
      mute("Privacy or microphone in use")
    } else {
      quietReason = ""
      return true
    }
    return false
  }
  private func speak(_ text: String, model: Dashboard) async {
    guard !text.isEmpty, mode != .visual, !Task.isCancelled else { return }
    let summary = stage == nil
    let cutoff = summary ? limit : limit.advanced(by: .seconds(-24))
    for attempt in 0...1 {
      guard ContinuousClock.now < cutoff, await ready(model), ContinuousClock.now < cutoff else {
        return
      }
      finishedSpeech = false
      interrupted = false
      let neural = !useApple && model.reply.usesNeural
      model.reply.say(text, owner: owner, preferSystem: useApple) { [weak self] in
        self?.finishedSpeech = true
      }
      let deadline = min(cutoff, ContinuousClock.now.advanced(by: .seconds(summary ? 23 : 16)))
      while model.reply.owner == owner && !Task.isCancelled && ContinuousClock.now < deadline {
        if NSApp?.isActive != true {
          background()
          break
        }
        if !safe(model) {
          mute("Privacy or quiet mode")
          return
        }
        try? await Task.sleep(for: .milliseconds(70))
      }
      guard !Task.isCancelled, mode != .visual else { return }
      if finishedSpeech {
        record(summary ? "Spoken briefing completed" : "Startup checks narrated")
        return
      }
      if model.reply.owner == owner { model.reply.stop() }
      if interrupted && attempt == 0 { continue }
      if neural && attempt == 0 && ContinuousClock.now < cutoff {
        useApple = true
        continue
      }
      if summary { record("Speech interrupted · replay in Studio") }
      return
    }
  }
  private func present(_ model: Dashboard) async {
    let greet = settings.bool(forKey: "studio.greet")
    let greeting =
      (Personality(rawValue: settings.string(forKey: "studio.personality") ?? "") ?? .professional)
      .greeting
    if !visible {
      if greet && quietReason.isEmpty {
        try? await Task.sleep(for: .seconds(2))
        if !Task.isCancelled, safe(model) { model.reply.say(greeting) }
      }
      task = nil
      return
    }
    defer { finish() }
    let start = ContinuousClock.now
    limit = start.advanced(by: .seconds(78))
    record(mode == .visual ? "Screen only" : "Preparing startup audio")
    let checksEnd = start.advanced(by: .seconds(10))
    // Let existing readers start. Never prompt for a permission or run an extra scan.
    try? await Task.sleep(for: .milliseconds(320))
    if mode != .visual {
      if await ready(model) {
        await playCue(model)
        if DaySource.calendar.enabled && model.day.plan == nil &&
          CalendarAudio.policy(settings) == .greeting {
          await speak(greeting, model: model)
          if !Task.isCancelled && mode != .visual {
            mute("Calendar unavailable · greeting only")
          }
        }
      }
      if mode == .full {
        await speak("Calibrating Jobdeck. Reading Mac resources.", model: model)
      }
    }
    for source in LaunchSource.allCases {
      guard !Task.isCancelled, ContinuousClock.now < limit else { return }
      stage = source
      report = .current(model, since: since)
      caption = report[source].state == .off ? report[source].detail : report[source].spoken
      let minimum = ContinuousClock.now.advanced(by: .milliseconds(340))
      let timeout = min(
        checksEnd, ContinuousClock.now.advanced(by: .seconds(source == .system ? 3.4 : 1.2)))
      while !Task.isCancelled
        && (ContinuousClock.now < minimum
          || (report[source].state == .pending && ContinuousClock.now < timeout))
      {
        try? await Task.sleep(for: .milliseconds(100))
        report = .current(model, since: since)
        caption = report[source].state == .off ? report[source].detail : report[source].spoken
      }
      if mode == .full && ContinuousClock.now < limit.advanced(by: .seconds(-24)) {
        let line = source == .system ? report[source].spoken : report.narration(source)
        await speak(line, model: model)
      }
    }
    while !Task.isCancelled && ContinuousClock.now < checksEnd
      && LaunchSource.allCases.contains(where: { report[$0].state == .pending })
    {
      try? await Task.sleep(for: .milliseconds(150))
      report = .current(model, since: since)
    }
    guard !Task.isCancelled, ContinuousClock.now < limit else { return }
    stage = nil
    report = .current(model, since: since)
    caption = report.summary(now: .now)
    if mode != .visual {
      await speak((greet ? greeting + " " : "") + caption, model: model)
      if finishedSpeech {
        model.personal.holdMorningSpeech()
        await playCue(model)
      }
    }
    if mode == .visual && !Task.isCancelled {
      try? await Task.sleep(for: .milliseconds(1400))
      if greet, quietReason.isEmpty, safe(model), !Task.isCancelled { model.reply.say(greeting) }
    }
  }
}
