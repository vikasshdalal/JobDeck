import EventKit
import SwiftUI

enum Personality: String, CaseIterable {
  case professional = "Professional"
  case friendly = "Friendly"
  case witty = "Witty"
  case executive = "Executive"
  func style(_ text: String) -> String {
    guard !text.isEmpty else { return "" }
    switch self {
    case .professional: return text
    case .friendly:
      if text.hasPrefix("I don’t") || text.hasPrefix("I need") {
        return "Let’s check that together. " + text
      }
      return "Here’s what I found. "
        + text.replacingOccurrences(of: "Your Mac has ", with: "You’ve got ")
    case .witty:
      if text.localizedCaseInsensitiveContains("memory") {
        return "A quick trip down memory lane. " + text
      }
      if text.localizedCaseInsensitiveContains("inbox") { return "The inbox has spoken. " + text }
      if text.localizedCaseInsensitiveContains("appointment") {
        return "Consulting the time machine. " + text
      }
      return "Fresh from the control room. " + text
    case .executive:
      return "Brief. "
        + text.replacingOccurrences(of: "Your Mac has ", with: "Installed capacity is ")
        .replacingOccurrences(of: "You’re using about ", with: "In use, approximately ")
        .replacingOccurrences(of: "You have ", with: "")
    }
  }
  var greeting: String {
    switch self {
    case .professional: return "Welcome back. Jobdeck is ready."
    case .friendly: return "Good to see you. How can I help?"
    case .witty: return "Engines warm. The silicon is standing by."
    case .executive: return "Jobdeck online."
    }
  }
}

struct Conversation {
  private(set) var topic = ""
  private var expires = Date.distantPast
  static func words(_ s: String) -> [String] {
    s.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
  }
  static func wake(_ s: String, phrase: String) -> String? {
    var prefix = words(phrase)
    if prefix == ["hey", "jobdeck"] && words(s).starts(with: ["hey", "job", "deck"]) {
      prefix = ["hey", "job", "deck"]
    }
    guard (2...5).contains(prefix.count), words(s).starts(with: prefix) else { return nil }
    let tokens = s.split(whereSeparator: { !$0.isLetter && !$0.isNumber })
    return tokens.count == prefix.count ? "" : String(s[tokens[prefix.count].startIndex...])
  }
  // The only retained context is a canonical read-only topic, never a transcript.
  mutating func resolve(_ question: String, now: Date = .now) -> String {
    if expires <= now { topic = "" }
    let parts = Self.words(question)
    let q = parts.joined(separator: " ")
    var result = question
    if !topic.isEmpty {
      if ["again", "repeat", "repeat that", "say that again", "and now", "what about now"].contains(
        q)
      {
        result = topic
      }
      if ["memory", "disk", "whatsapp quota"].contains(topic)
        && [
          "how much is left", "how much is free", "how much is available", "and free",
          "what s left", "how much is used",
        ].contains(q)
      {
        result = topic
      }
      if topic == "whatsapp quota", parts.count <= 6, let n = parts.last,
        ["one", "two", "1", "2"].contains(n), parts.contains("account")
      {
        result = "whatsapp quota account " + (["one", "1"].contains(n) ? "1" : "2")
      }
      if ["calendar", "my day"].contains(topic),
        [
          "and tomorrow", "what about tomorrow", "and yesterday", "and conflicts", "any gaps",
          "when am i free",
        ].contains(q)
      {
        result = "calendar " + q
      }
      if topic == "jobs",
        ["and running", "and paused", "which failed", "any failures", "and scheduled"].contains(q)
      {
        result = q + " jobs"
      }
    }
    let terms = Set(Self.words(result))
    let topics: [(String, [String])] = [
      ("whatsapp quota", ["whatsapp", "quota", "chats"]), ("memory", ["memory", "ram", "swap"]),
      ("disk", ["disk", "storage", "ssd"]), ("calendar", ["calendar", "meetings", "appointments"]),
      ("my day", ["day", "briefing"]), ("jobs", ["jobs", "running", "scheduled", "paused"]),
      ("unread mail", ["email", "mail", "inbox"]), ("reminders", ["reminders"]),
      ("cpu", ["cpu", "processor"]),
      ("network", ["network"]), ("sentinel", ["sentinel", "security"]),
    ]
    topic = topics.first { !terms.isDisjoint(with: $0.1) }?.0 ?? ""
    expires = now.addingTimeInterval(300)
    return result
  }
}

enum VoicePlan {
  indirect case sequence([VoicePlan])
  case focusChange(FocusChange)
  case preparation
  case documents([URL], String)
  case layout([WorkspaceApp])
  case routine(RoutineRule)
  @MainActor static func review(_ request: String, model: Dashboard, now: Date = .now,source:FlightSource = .owner) -> VoicePlan?
  {
    guard source.permits(request) else{return .invalid("Untrusted content cannot propose actions.")}
    let raw = request.trimmingCharacters(
      in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ".?!")))
    let normalized = raw.replacingOccurrences(
      of: #"(?i),?\s+(?:and\s+)?then\s+"#, with: "\n", options: .regularExpression
    )
    .replacingOccurrences(
      of: #"(?i)(?:,\s*(?:and\s+)?| and )(?=open |remind me |restore workspace|run routine )"#,
      with: "\n", options: .regularExpression)
    let parts = normalized.components(separatedBy: "\n")
    guard parts.count <= 5 else { return .invalid("Review up to five steps at a time.") }
    var steps = [VoicePlan]()
    for part in parts {
      let q = Conversation.words(part).joined(separator: " ")
      let plan: VoicePlan
      switch q {
      case "prepare my meeting", "prepare for my meeting", "meeting prep":
        plan = .preparation
      case "open relevant documents", "open the relevant documents", "open meeting documents":
        guard model.day.titles, let topic = model.personal.digest.nextTopic else {
          return .invalid(
            "Enable meeting titles and index the related documents in Intelligence first.")
        }
        let files = PersonalText.rank(topic, in: model.personal.sources).compactMap(\.source.file)
          .filter { ["txt", "pdf", "md"].contains($0.pathExtension.lowercased()) }
        guard !files.isEmpty else {
          return .invalid("No matching local documents in the current index.")
        }
        plan = .documents(Array(files.prefix(3)), topic)
      case "restore workspace", "restore my workspace", "arrange windows", "arrange my windows":
        guard model.controls.allowed(.workspace), !model.controls.state.spaces.isEmpty else {
          return .invalid("Allow Workspace and select apps in Mac Lab first.")
        }
        plan = .layout(model.controls.state.spaces)
      default:
        if q.hasPrefix("run routine ") {
          let key = String(q.dropFirst(12))
          let rules = model.care.journal.approvals
          let matches = rules.enumerated().filter {
            String($0.offset + 1) == key
              || Conversation.words($0.element.title).joined(separator: " ") == key
          }
          guard matches.count == 1, let row = matches.first, model.controls.allowed(.routines),
            model.care.level.rawValue >= 2
          else {
            return .invalid(
              "Choose one approved routine by number in Operations with Assist or higher.")
          }
          plan = .routine(row.element)
        } else {
          var command = part
          if q.hasPrefix("remind me in "),
            steps.contains(where: {
              if case .preparation = $0 { return true }
              return false
            })
          {
            let delay = String(q.dropFirst(13)).replacingOccurrences(
              of: "ten minutes", with: "10 minutes")
            command = "Remind me to review meeting notes in " + delay
          }
          guard let single = parse(command, jobs: model.active, now: now) else {
            return parts.count == 1
              ? nil
              : .invalid(
                "Unrecognized step. Nothing will run. Try separating supported commands with “then”."
              )
          }
          plan = single
        }
      }
      if !plan.allowed { return plan }
      if parts.count > 1 {
        switch plan {
        case .job, .schedule: return .invalid("Review job changes individually.")
        default: break
        }
        if steps.contains(where: { $0.summary == plan.summary }) {
          return .invalid("Repeated step. Review each action once.")
        }
      }
      steps.append(plan)
    }
    return steps.count == 1 ? steps.first : .sequence(steps)
  }
  case reminder(String, Date?)
  case schedule(String, Date?)
  case application(String, String)
  case job(Job, String)
  case invalid(String)
  var summary: String {
    switch self {
    case .sequence(let steps):
      return steps.enumerated().map { "\($0.offset+1) · \($0.element.summary)" }.joined(
        separator: "\n") + "\nStops on failure. Earlier steps stay applied."
    case .focusChange(let change): return change.summary
    case .preparation: return "Show meeting preparation"
    case .documents(let files, _):
      return "Open matching documents\n" + files.map(\.path).joined(separator: "\n")
    case .layout(let apps):
      return "Restore saved workspace · " + apps.map(\.name).joined(separator: ", ")
    case .routine(let rule):
      return "Run once · " + rule.title + "\n" + rule.steps.joined(separator: "\n")
    case .reminder(let name, let when):
      return "Add to the default Reminders list · " + name + " · "
        + (when?.formatted() ?? "No due date")
    case .schedule(let name, let when):
      return "Open the job editor · " + name
        + (when.map { " · Daily at " + $0.formatted(date: .omitted, time: .shortened) } ?? "")
        + " · Enter the command and review the schedule before saving."
    case .application(let name, _): return "Open " + name + "?"
    case .job(let j, let op):
      return
        (op == "run"
        ? "Run now · may enable the schedule"
        : op == "start" ? "Enable · may run immediately" : "Pause · may unload a running agent")
        + "\n" + j.name + " · " + j.schedule + "\n" + j.command
    case .invalid(let message): return message
    }
  }
  var allowed: Bool {
    if case .invalid = self { return false }
    return true
  }
  static func parse(_ request: String, jobs: [Job], now: Date = .now) -> VoicePlan? {
    let text = request.trimmingCharacters(
      in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ".?!")))
    let lower = text.lowercased()
    for (prefix, op) in [
      ("run job ", "run"), ("pause job ", "stop"), ("resume job ", "start"),
      ("enable job ", "start"),
    ] where lower.hasPrefix(prefix) {
      let name = String(lower.dropFirst(prefix.count))
      let matches = jobs.filter { !$0.archived && $0.name.lowercased() == name }
      guard matches.count == 1, let j = matches.first, j.managed, j.controllable,
        op != "run" || !j.running, op != "start" || !j.enabled, op != "stop" || j.enabled
      else { return .invalid("Choose one available managed job by its exact name.") }
      return .job(j, op)
    }
    for prefix in ["open ", "launch "] where lower.hasPrefix(prefix) {
      let name = String(lower.dropFirst(prefix.count))
      let apps = [
        "safari": "com.apple.Safari", "notes": "com.apple.Notes",
        "calculator": "com.apple.calculator", "finder": "com.apple.finder",
        "music": "com.apple.Music", "xcode": "com.apple.dt.Xcode",
        "messages": "com.apple.MobileSMS", "maps": "com.apple.Maps",
        "system settings": "com.apple.systempreferences", "terminal": "com.apple.Terminal",
      ]
      if let id = apps[name] { return .application(name.capitalized, id) }
    }
    for prefix in [
      "remind me to ", "create reminder ", "create a reminder ", "schedule a job ", "schedule job ",
      "create job ",
    ] where lower.hasPrefix(prefix) {
      let schedule = prefix.contains("job")
      var title = String(text.dropFirst(prefix.count))
      for filler in ["called ", "named ", "to "] where title.lowercased().hasPrefix(filler) {
        title = String(title.dropFirst(filler.count))
      }
      var date: Date?
      if let r = title.range(
        of: #"(?i) in [0-9]{1,4} (minute|hour|day)s?$"#, options: .regularExpression)
      {
        let pieces = title[r].lowercased().split(separator: " ")
        guard !schedule, let n = Int(pieces[1]), n > 0 else {
          return .invalid("Use a daily clock time for jobs or a positive interval for reminders.")
        }
        date = Calendar.current.date(
          byAdding: pieces[2].hasPrefix("hour")
            ? .hour : pieces[2].hasPrefix("day") ? .day : .minute, value: n, to: now)
        title.removeSubrange(r)
      } else if let r = title.range(
        of: #"(?i) (?:(?:daily|today|tomorrow) )?at \d{1,2}(?::\d{2})? ?(?:a\.?m|p\.?m)?$"#,
        options: .regularExpression)
      {
        let spec = title[r].lowercased().replacingOccurrences(of: ".", with: "")
        let numbers = spec.split(whereSeparator: { !$0.isNumber }).compactMap { Int($0) }
        let am = spec.hasSuffix("am")
        let pm = spec.hasSuffix("pm")
        let minute = numbers.count > 1 ? numbers[1] : 0
        guard let h = numbers.first, (am || pm ? 1...12 : 0...23).contains(h), minute < 60,
          schedule ? !spec.contains("today") && !spec.contains("tomorrow") : !spec.contains("daily")
        else {
          return .invalid(
            "Check the time. Jobs support daily times and reminders support today or tomorrow.")
        }
        let hour = (am || pm ? h % 12 : h) + (pm ? 12 : 0)
        let cal = Calendar.current
        guard
          let start = cal.date(byAdding: .day, value: spec.contains("tomorrow") ? 1 : 0, to: now),
          let target = cal.date(bySettingHour: hour, minute: minute, second: 0, of: start)
        else { return .invalid("Check the clock time.") }
        date = target
        if !schedule && target <= now {
          if spec.contains("today") { return .invalid("That time has already passed.") }
          date = cal.date(byAdding: .day, value: 1, to: target)
        }
        title.removeSubrange(r)
      } else if title.range(
        of: #"(?i)\b(at|in|daily|tomorrow|today|every)\b"#, options: .regularExpression) != nil
      {
        return .invalid(
          "Try “Remind me to stretch in 15 minutes” or “Schedule job Report daily at 9 AM”.")
      }
      guard !title.trimmingCharacters(in: .whitespaces).isEmpty else {
        return .invalid("Include a name.")
      }
      return schedule ? .schedule(title, date) : .reminder(title, date)
    }
    return nil
  }
  @MainActor func approve(_ model: Dashboard) async throws -> String {
    switch self {
    case .sequence(let steps):
      var done = [String]()
      for step in steps {
        do {
          guard !model.care.covered, !Task.isCancelled else {
            throw Engine.failure("Session ended.")
          }
          done.append(try await step.approve(model))
        } catch {
          throw Engine.failure(
            (done + ["Stopped at step \(done.count+1) · " + error.localizedDescription]).joined(
              separator: "\n"))
        }
      }
      return done.joined(separator: "\n")
    case .focusChange(let change): return try change.apply(model)
    case .preparation: return model.personal.digest.prep
    case .documents(let files, let topic):
      guard model.day.titles, model.personal.digest.nextTopic == topic,
        files.allSatisfy({ url in
          model.personal.sources.contains { $0.file == url } && url.isFileURL
            && url.resolvingSymlinksInPath().standardizedFileURL == url.standardizedFileURL
            && (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
        })
      else { throw Engine.failure("Documents or meeting changed. Ask again.") }
      for file in files {
        guard NSWorkspace.shared.open(file) else {
          throw Engine.failure("Some documents could not open. Check open windows.")
        }
      }
      return "Opened \(files.count) documents."
    case .layout(let apps):
      let current = model.controls.state.spaces
      guard current.count == apps.count,
        zip(current, apps).allSatisfy({ $0.id == $1.id && $0.rect == $1.rect }),
        await model.controls.restoreSpace(false)
      else { throw Engine.failure("Check workspace access and windows. Layout may be partial.") }
      return model.controls.status
    case .routine(let rule):
      guard model.controls.allowed(.routines), model.care.level.rawValue >= 2,
        !model.care.executing,
        model.care.journal.approvals.contains(where: {
          $0.id == rule.id && $0.steps == rule.steps && $0.title == rule.title
        })
      else { throw Engine.failure("Routine unavailable. Review Operations.") }
      let last = model.care.journal.lastRoutine
      await model.care.execute(rule, automatic: false)
      guard last != model.care.journal.lastRoutine else { throw Engine.failure("Routine stopped.") }
      return "Report prepared in Operations."
    case .invalid(let message): throw Engine.failure(message)
    case .application(_, let id):
      guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else {
        throw Engine.failure("App unavailable.")
      }
      let launched = try await NSWorkspace.shared.openApplication(at: url, configuration: .init())
      guard launched.bundleIdentifier == id, !launched.isTerminated else { throw Engine.failure("App launch could not be verified.") }
      return "Opened the app."
    case .schedule(let title, let date):
      guard model.editor == nil, model.selection == nil else {
        throw Engine.failure("Finish the open edit first.")
      }
      model.editor = Editor(draftName: title, draftTime: date)
      return "Review the job in the editor."
    case .job(let j, let op):
      guard let current = model.active.first(where: { $0.id == j.id }), current.managed,
        current.controllable, current.command == j.command, current.name == j.name,
        current.cwd == j.cwd, current.schedule == j.schedule, current.status == j.status
      else { throw Engine.failure("Job changed. Ask again.") }
      try await model.mutate(["operation": "action", "id": j.id, "action": op])
      guard model.warning == nil, let updated = model.active.first(where: { $0.id == j.id }) else {
        throw Engine.failure("Job request submitted. Could not verify its state. Check the job before retrying.")
      }
      let verified = op == "run" ? updated.running : op == "stop" ? !updated.enabled : op == "start" && updated.enabled
      return verified ? "Verified job state · " + updated.status :
        "Request submitted · current state " + updated.status + ". Check the run log before retrying."
    case .reminder(let title, let due):
      let store = EKEventStore()
      guard try await store.requestFullAccessToReminders(),
        let list = store.defaultCalendarForNewReminders()
      else { throw Engine.failure("Reminder was not created. Check Reminders access and the default list.") }
      let item = EKReminder(eventStore: store)
      item.calendar = list
      item.title = title
      if let due {
        guard due > Date() else { throw Engine.failure("The reminder time has passed.") }
        item.dueDateComponents = Calendar.current.dateComponents(
          [.year, .month, .day, .hour, .minute, .second], from: due)
        item.addAlarm(EKAlarm(absoluteDate: due))
      }
      try store.save(item, commit: true)
      guard let saved = store.calendarItem(withIdentifier:item.calendarItemIdentifier) as? EKReminder,
        saved.title == title, saved.calendar.calendarIdentifier == list.calendarIdentifier,
        saved.dueDateComponents == item.dueDateComponents else {
        throw Engine.failure("Reminder submitted but unverified. Check Reminders before retrying.")
      }
      model.day.refresh()
      return "Reminder saved and verified."
    }
  }
}

struct ActivityWave: View {
  @ObservedObject var voice: VoiceInput
  @ObservedObject var reply: VoiceReply
  @State var samples = [Double](repeating: 0, count: 52)
  @Environment(\.accessibilityReduceMotion) var reduced
  var body: some View {
    Canvas { ctx, size in
      for (index, sample) in samples.enumerated() {
        let height = 2 + min(1, sample) * 24
        ctx.fill(
          Path(
            roundedRect: CGRect(
              x: Double(index) * 3, y: (size.height - height) / 2, width: 2, height: height),
            cornerRadius: 1), with: .color(voice.recording ? mintLight : lilac))
      }
    }.frame(width: 156, height: 28).contentShape(Rectangle()).onTapGesture {
      if reply.talking { reply.stop() } else if voice.recording { voice.finish() }
    }.help("Click to finish recording or stop playback").accessibilityLabel("Voice activity")
      .task(id: voice.recording || reply.talking) {
        guard voice.recording || reply.talking else {
          if samples.contains(where: { $0 != 0 }) { samples = Array(repeating: 0, count: 52) }
          return
        }
        while !Task.isCancelled {
          let value = voice.recording ? sqrt(max(0, voice.level)) : reply.beat
          samples = Array(samples.dropFirst()) + [value]
          try? await Task.sleep(for: .milliseconds(reduced ? 350 : 75))
        }
      }
  }
}
