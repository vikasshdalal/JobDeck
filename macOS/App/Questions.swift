import SwiftUI

extension Readout {
  var memorySummary: String {
    let total = Double(ProcessInfo.processInfo.physicalMemory) / 1_073_741_824
    var answer = "Your Mac has \(Int(total.rounded())) GB of memory."
    if let memory {
      let used = total * memory / 100
      answer += String(
        format: " You’re using about %.1f GB, or %d%%. That leaves roughly %.1f GB available.",
        used,
        Int(memory.rounded()), total - used)
    }
    return answer
  }
}

struct LiveAnswer {
  let text: String
  let intent: String
  // Only aggregate answers are eligible for read-aloud.
  let speech: String
  init(_ text: String, _ intent: String, speak: String? = nil) {
    self.text = text
    self.intent = intent
    self.speech = speak ?? text
  }
}

enum LocalDestination: Equatable {
  case panel(NexusPage)
  case overview
  case app(DaySource)
  static func resolve(_ text: String) -> Self? {
    let words = text.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).joined(
      separator: " ")
    for prefix in ["open ", "show ", "go to ", "show me ", "take me to "]
    where words.hasPrefix(prefix) {
      let name = String(words.dropFirst(prefix.count))
      if name == "overview" { return .overview }
      if let view = NexusPage.allCases.first(where: { $0.rawValue.lowercased() == name }) {
        return .panel(view)
      }
      if let app = DaySource.allCases.first(where: {
        $0.rawValue.lowercased() == name || "my " + $0.rawValue.lowercased() == name
      }) {
        return .app(app)
      }
    }
    return nil
  }
  @MainActor func visit(_ model: Dashboard) {
    switch self {
    case .panel(let page): model.open(page)
    case .overview: model.navigate(.overview)
    case .app(let app): app.launch()
    }
  }
}

extension Dashboard {
  var spokenQuota: String {
    let accounts = (1...2).compactMap { slot -> String? in
      guard let usage = communications.account[slot]?.today else { return nil }
      if usage.remaining == 0 {
        return "Account \(slot) has used all \(usage.limit) AI attempts for today."
      }
      return "Account \(slot) has \(usage.remaining) of its \(usage.limit) AI attempts left today."
    }
    if accounts.isEmpty {
      return "I don’t have a current WhatsApp quota. Check your account connections in Jobdeck."
    }
    return accounts.joined(separator: " ")
  }
  func liveAnswer(_ text: String) -> LiveAnswer? {
    let q = text.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).joined(
      separator: " ")
    let padded = " " + q + " "
    func has(_ names: String...) -> Bool { names.contains { padded.contains(" " + $0 + " ") } }
    if has(
      "delete", "pause", "restart", "send", "resume", "stop", "disable", "enable", "cancel",
      "create", "book", "reschedule", "remove", "reply", "mark", "write", "compose", "turn off",
      "turn on", "shut down", "reboot", "run job", "run my jobs", "edit", "run a job")
    {
      return LiveAnswer(
        "Questions are read-only. Use the relevant controls to make a change.", "unsupported")
    }
    if ["next hour", "what should i focus on next", "what should i do next", "why this priority"]
      .contains(q)
    {
      return Outlook.briefing(self)
    }
    if ["home status","smart home","how is my home","how is my house","home security","how is the air at home","is the robot cleaning","home energy","are any windows open"].contains(q) {
      return dwelling.answer(q)
    }
    if let answer = personal.answer(q) { return answer }
    let r = pulse.reading
    if ["today", "what s on today", "what is on today", "what s left today"].contains(q)
      || has(
        "my day", "day ahead", "briefing", "daily summary", "today s summary", "my morning",
        "today s overview", "how does today look")
    {
      return LiveAnswer(
        [day.calendarAnswer, day.mailAnswer, day.reminderAnswer].joined(separator: "\n"), "day")
    }
    if has("what time is it", "current time", "what day is it", "today s date", "what is the date")
    {
      return LiveAnswer(Date().formatted(date: .complete, time: .shortened), "day")
    }
    if has("whatsapp", "whats app", "what s app", "quota", "bridge", "chats") {
      for slot in 1...2 where has("account \(slot)", slot == 1 ? "account one" : "account two") {
        let line = quotas[slot - 1]
        let speech = communications.account[slot]?.today.map {
          "Account \(slot) has \($0.remaining) of \($0.limit) AI attempts left today."
        }
        return LiveAnswer(line, "whatsapp", speak: speech ?? "No current quota.")
      }
      return LiveAnswer(quotas.joined(separator: "\n"), "whatsapp", speak: spokenQuota)
    }
    if has("outlook", "gmail") && !has("apple mail") {
      return LiveAnswer(
        "I can check the combined Apple Mail inbox. I can’t separate counts by account.", "mail")
    }
    if has("unread", "mail", "email", "emails", "inbox", "e mail", "e mails", "mails") {
      let other = has("meetings", "appointments", "calendar") ? day.calendarAnswer + "\n" : ""
      return LiveAnswer(other + day.mailAnswer, "mail")
    }
    if has("reminders", "reminder", "to dos") { return LiveAnswer(day.reminderAnswer, "reminders") }
    if !has("job", "jobs", "whatsapp")
      && has(
        "calendar", "calender", "appointments", "appointment", "schedule", "meeting", "meetings",
        "scheduled today", "agenda",
        "events today", "am i free", "free time", "next event", "focus time", "overlaps",
        "conflicts", "am i busy", "when am i available", "free window", "free slot", "my agenda",
        "what s next",
        "what is next")
    {
      if has("tomorrow", "yesterday", "week", "month") {
        return LiveAnswer(
          "I can check today’s calendar only. Open Calendar for other dates.", "calendar")
      }
      return LiveAnswer(
        has("free", "overlaps", "gaps", "focus", "conflicts", "busy", "available")
          ? day.freeAnswer : day.calendarAnswer, "calendar")
    }
    if has("memory", "ram", "r a m", "swap", "unified memory") {
      var answer = r.memorySummary
      if has("swap") {
        answer +=
          r.swap.map { " Your Mac is using \(capacity($0)) of swap." }
          ?? " I don’t have a swap reading yet."
      }
      if has("storage", "disk", "space") {
        answer +=
          r.free.map { " You have \(capacity($0)) free on disk." }
          ?? " I don’t have a disk reading yet."
      }
      if has("cpu", "processor") {
        answer += r.cpu == nil ? " I don’t have a CPU reading yet." : " CPU usage is \(pct(r.cpu))."
      }
      return LiveAnswer(answer, "performance")
    }
    if has("uptime", "how long has my mac", "since reboot", "since boot") {
      let formatter = DateComponentsFormatter()
      formatter.allowedUnits = [.day, .hour, .minute]
      formatter.unitsStyle = .full
      formatter.maximumUnitCount = 2
      let uptime = formatter.string(from: ProcessInfo.processInfo.systemUptime) ?? r.uptime
      return LiveAnswer("Your Mac has been running for \(uptime).", "performance")
    }
    if has("disk", "storage", "space", "drive", "ssd") {
      guard let free = r.free else {
        return LiveAnswer("I don’t have a disk reading yet.", "storage")
      }
      let amount =
        "You have \(capacity(free)) free" + (r.total.map { " out of \(capacity($0))" } ?? "")
        + " on disk."
      return LiveAnswer(amount + " " + pulse.book.freePrediction, "storage", speak: amount)
    }
    if has(
      "cpu", "processor", "cores", "heat", "temperature", "temp", "hot", "thermal", "battery",
      "mac health", "system status", "system stats", "how is my mac", "how s my mac")
    {
      let heat =
        r.temperature.map { " The hottest chip sensor reads \(Int($0.rounded())) degrees Celsius." }
        ?? ""
      var summary =
        r.cpu == nil
        ? "I don’t have a CPU reading yet."
        : "Your Mac is using \(pct(r.cpu)) of its CPU across \(ProcessInfo.processInfo.activeProcessorCount) active cores."
      if r.thermal != "Unknown" { summary += " Thermal pressure is \(r.thermal.lowercased())." }
      summary += heat
      if has("battery") {
        summary =
          r.battery == "No battery reported"
          ? "Your Mac isn’t reporting a battery."
          : "Your battery is at " + r.battery.replacingOccurrences(of: " · ", with: ", ") + "."
      }
      if has("health", "system", "my mac") { summary += " " + r.memorySummary }
      return LiveAnswer(summary, "performance")
    }
    if has("network", "internet", "upload", "download") {
      let speeds = [
        r.down.map { "downloading at " + rate($0) }, r.up.map { "uploading at " + rate($0) },
      ].compactMap { $0 }
      let voice =
        speeds.isEmpty
        ? "I don’t have a network reading yet."
        : "Your Mac is " + speeds.joined(separator: " and ") + "."
      return LiveAnswer(dashboardAnswer("network"), "network", speak: voice)
    }
    if has("sentinel", "security", "breach", "password", "privacy") {
      let answer = dashboardAnswer("security")
      let stale =
        sentinel.stale || sentinel.state.paused ? "The last assessment may be out of date. " : ""
      let priority = sentinel.priorities
      let due = sentinel.pendingReviews
      let summary =
        "Sentinel shows \(priority) priority \(priority == 1 ? "check" : "checks") and \(due) \(due == 1 ? "review" : "reviews") due."
      return LiveAnswer(answer, "security", speak: stale + summary)
    }
    if has(
      "failures", "failed", "errors", "issues", "exit", "fail", "error", "jobs", "job", "running",
      "paused", "stopped", "backup", "timeline", "recommend", "changed", "happened", "upcoming")
    {
      let answer = dashboardAnswer(q == "job" ? "jobs" : q)
      let failed = has("failures", "failed", "errors", "issues", "exit", "fail", "error")
      let jobs = has("jobs", "job", "running", "paused", "stopped")
      let topic =
        failed
        ? (answer.hasPrefix("Observed") ? "recent" : "failures")
        : has("backup")
          ? "backup"
          : has("timeline", "changed", "happened")
            ? "timeline" : has("upcoming", "next") ? "upcoming" : jobs ? "jobs" : "advice"
      var speech = "I’ve displayed the details in Briefing."
      if failed && (answer.hasPrefix("Observed") || answer.hasPrefix("Last nonzero exits")) {
        speech = String(answer.prefix(while: { !$0.isNewline }))
      } else if topic == "jobs", answer.first?.isNumber == true,
        let separator = answer.range(of: " jobs · ")
      {
        speech = String(answer[..<separator.lowerBound]) + " jobs."
        if answer == dashboardAnswer("jobs") {
          let running = active.filter(\.running).count
          let issues = active.filter(\.issue).count
          speech =
            "You have \(active.count) \(active.count == 1 ? "job" : "jobs") in total. \(running) \(running == 1 ? "is" : "are") running, and \(issues) last exited with an error."
        }
      } else if topic == "timeline" {
        let count = min(8, events.count)
        speech = "I found \(count) recent \(count == 1 ? "event" : "events") to show you."
      } else if topic == "advice" {
        speech =
          "I have \(advises.count) \(advises.count == 1 ? "item" : "items") in your briefing."
      } else if topic == "backup" {
        speech = "Your backup check is on screen."
      }
      return LiveAnswer(answer, topic, speak: speech)
    }
    return nil
  }
}

struct Ask: View {
  let model: Dashboard
  @ObservedObject var voice: VoiceInput
  @ObservedObject var agent: LocalAgent
  @ObservedObject var reply: VoiceReply
  @AppStorage("studio.personality") private var personality = Personality.professional
  @AppStorage("studio.phrase") private var phrase = "Hello Orbit"
  @AppStorage("voice.continuous") private var continuous = false
  @AppStorage("voice.interrupt") private var interrupt = false
  @AppStorage("voice.adapt") private var adaptive = true
  @AppStorage("voice.locale") private var locale = "en-US"
  @State private var cursor = BriefingCursor()
  @State private var conversation = Conversation()
  @State private var plan: VoicePlan?
  @State private var saving = false
  @State private var message = ""
  @State private var armed = false
  @State private var listening: Task<Void, Never>?
  @State private var until = Date.distantPast
  private func disarm() {
    armed = false
    listening?.cancel()
    listening = nil
    until = .distantPast
    voice.stop()
  }
  private func listen() {
    cancel()
    input = ""
    armed = true
    listening = Task { @MainActor in
      while armed && !Task.isCancelled && NSApp.isActive {
        if model.care.covered {
          disarm()
          return
        }
        if !voice.active && !model.dwelling.busy && model.dwelling.proposal == nil && (!reply.talking || interrupt) && !agent.reasoning && plan == nil
          && !saving
        {
          let duringAnswer = reply.talking
          var redirected = false
          await voice.start(
            update: { partial in
              if duringAnswer, !redirected, Dialogue.interrupt(partial, phrase: phrase) != nil {
                redirected = true
                reply.stop()
              }
            },
            submit: { text in
              guard armed, !model.care.covered, NSApp.isActive else { return }
              let wake =
                duringAnswer
                ? Dialogue.interrupt(text, phrase: phrase) : Conversation.wake(text, phrase: phrase)
              guard let question = wake ?? (!duringAnswer && Date() < until ? text : nil) else {
                return
              }
              until = continuous ? Date().addingTimeInterval(25) : .distantPast
              if duringAnswer { reply.stop() }
              if question.isEmpty {
                until = Date().addingTimeInterval(12)
              } else {
                ask(question, spoken: true, explicitVoice: wake != nil)
              }
            })
          while voice.active && !Task.isCancelled {
            if model.care.covered || !NSApp.isActive {
              disarm()
              return
            }
            if duringAnswer && !redirected && !reply.talking {
              voice.stop("Microphone off")
              break
            }
            try? await Task.sleep(for: .milliseconds(120))
          }
          guard armed && !Task.isCancelled else { return }
          if !["Microphone off", "No sound detected", "No words recognized", "Using the last"]
            .contains(where: { voice.status.hasPrefix($0) })
          {
            armed = false
            return
          }
        }
        try? await Task.sleep(for: .milliseconds(400))
      }
    }
  }
  @AppStorage("briefing.speakAnswers") private var speak = true
  @State private var showingVoice = false
  @State private var input = ""
  @State private var task: Task<Void, Never>?
  @State private var aloud = ""
  @FocusState private var focus: Bool
  @Environment(\.accessibilityReduceMotion) private var reduced
  private func cancel() {
    task?.cancel()
    message = ""
    plan = nil
    reply.stop()
    aloud = ""
    agent.clearQuestion()
  }
  private func ask(_ value: String, spoken: Bool = false, preview: Bool = false, explicitVoice: Bool = false) {
    guard !model.care.covered else { return }
    cancel()
    input = value
    let raw = value.trimmingCharacters(in: .whitespacesAndNewlines)
    model.flight.closeOverlay()
    let origin:FlightSource=spoken ? .microphone:.owner
    guard origin.permits(raw) else{
      if !preview {message="Quoted or multi-line content is read-only. Enter your own command separately."}
      return
    }
    if ["forget that", "forget context", "clear context"].contains(raw.lowercased()) && !preview {
      cursor = BriefingCursor()
      model.dwelling.clearVoiceContext()
      conversation = Conversation()
      model.pulse.phone.session.clear()
      message = "Conversation context cleared."
      if spoken && speak { reply.say(message) }
      return
    }
    // Never send a requested contact name through classification or handoff.
    if var intent = RecapIntent.parse(raw) {
      guard !preview, NSApp.isActive else { return }
      if armed { disarm() }
      input = ""
      model.dwelling.clearVoiceContext()
      intent.speak = spoken && speak
      model.communications.open(.recap)
      model.communications.recapIntent = intent
      model.area = .whatsapp
      return
    }
    // Private memory lookups must bypass conversation handoff and action parsing.
    if Thought.lookup(raw) != nil {
      guard !preview else { return }
      task = Task { @MainActor in
        guard !Task.isCancelled else { return }
        await agent.classify(raw, model: model)
        aloud = agent.spokenResult
        if spoken && speak && NSApp.isActive { reply.say(aloud) }
      }
      return
    }
    if !preview, DayCommand.parse(raw) == nil, let request = HomeIntent.parse(raw) {
      let response = model.dwelling.prepare(request, directVoice: spoken && explicitVoice && voice.finalSpeech, spoken: spoken)
      if model.dwelling.proposal != nil && armed { disarm() }
      agent.preview(response)
      aloud = response.speech
      if spoken && speak && NSApp.isActive && !aloud.isEmpty { reply.say(aloud) }
      return
    }
    if !preview { model.dwelling.clearVoiceContext() }
    if let answer = model.flightAnswer(raw) ?? model.staffAnswer(raw) {
      guard !preview else { return }
      model.flight.record("Local advisory prepared")
      agent.preview(answer)
      aloud = answer.speech
      if spoken {model.flight.show(aloud,evidence:"Local advisors · review current coverage in Jobdeck")}
      if spoken && speak && NSApp.isActive { reply.say(aloud) }
      return
    }
    if let command=DayCommand.parse(raw) {
      guard !preview else {return}
      if let change=command.action(model) {
        if armed {disarm()}
        if spoken {model.flight.show(change.summary,evidence:"Focus preview · approve in Briefing")}
        plan=change
        if spoken && speak && NSApp.isActive {reply.say(change.allowed ? "Review the focus change on screen." : change.summary)}
      } else {
        let answer=command.answer(model)
        agent.preview(answer)
        aloud=answer.speech
        if spoken {model.flight.show(aloud,evidence:"Horizon · local plan and available readings")}
        if spoken && speak && NSApp.isActive {reply.say(aloud)}
      }
      return
    }
    if !preview, cursor.index != nil,
      ["pause", "pause briefing", "hold on"].contains(
        Conversation.words(raw).joined(separator: " "))
    {
      message = "Briefing paused. Ask a question or say “resume briefing”."
      return
    }
    let section = preview ? nil : cursor.step(raw)
    if section == "" {
      message = "Briefing ended."
      return
    }
    let local = Dialogue.topic(raw)
    let query = section ?? local ?? raw
    let question =
      preview
      ? query
      : (model.pulse.phone.session.question(query, model: model, fromPhone: false)
        ?? conversation.resolve(query))
    guard !question.isEmpty else { return }
    if !preview
      && ["hands free off", "stop listening", "disarm"].contains(
        Conversation.words(question).joined(separator: " "))
    {
      disarm()
      message = "Microphone off"
      return
    }
    if !preview && ["every ", "daily "].contains(where: { raw.lowercased().hasPrefix($0) }) {
      if armed { disarm() }
      model.care.prompt = raw
      model.open(.operations)
      return
    }
    if let destination = LocalDestination.resolve(question) {
      if !preview {
        if armed { disarm() }
        destination.visit(model)
      }
      return
    }
    if !preview, let review = VoicePlan.review(question, model: model,source:origin) {
      if armed { disarm() }
      if spoken {model.flight.show(review.summary,evidence:"Action preview · no change until approved in Briefing")}
      plan = review
      if spoken && speak {
        reply.say(review.allowed ? "Review the action on screen." : "Check the request on screen.")
      }
      return
    }
    task = Task { @MainActor in
      if let local, locale == "hi-IN" || raw.range(of: "[ऀ-ॿ]", options: .regularExpression) != nil,
        let answer = Dialogue.hindi(local, model: model)
      {
        guard !Task.isCancelled else { return }
        agent.preview(answer)
      } else if preview {
        do { try await Task.sleep(for: .milliseconds(650)) } catch { return }
        guard !Task.isCancelled, let answer = model.liveAnswer(question) else { return }
        agent.preview(answer)
      } else {
        guard !Task.isCancelled else { return }
        await agent.classify(question, model: model)
      }
      guard !Task.isCancelled, !agent.result.isEmpty else { return }
      let urgent =
        model.pulse.reading.pressure || model.sentinel.priorities > 0 || reply.inMeeting()
        || (model.day.plan?.next(.now)?.timeIntervalSinceNow ?? .infinity) < 600
      aloud = Dialogue.style(
        agent.spokenResult, preference: personality, concise: adaptive && urgent)
      if spoken && !preview {
        let source=model.flightEvidence(question)
        model.flight.show(aloud,evidence:source)
      }
      if armed && continuous { until = Date().addingTimeInterval(25) }
      if spoken && speak && NSApp.isActive {
        reply.say(aloud) {
          guard section != nil, let n = cursor.index, n + 1 < Dialogue.sections.count,
            NSApp.isActive, !model.care.covered, !reply.discreet,
            !Task.isCancelled
          else { return }
          ask("resume briefing", spoken: true)
        }
      }
    }
  }
  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack(spacing: 12) {
        Image(systemName: voice.active || reply.talking ? "waveform" : "waveform.and.mic")
          .font(.title2).foregroundStyle(ice)
          .symbolEffect(
            .variableColor.iterative, isActive: !reduced && (voice.recording || reply.talking)
          )
          .frame(width: 36, height: 36).background(ice.opacity(0.1), in: Circle())
          .overlay(Circle().stroke(ice.opacity(0.48)))
          .shadow(color: ice.opacity(0.36), radius: 6)
        TextField(
          "Ask about your Mac, today or WhatsApp…",
          text: Binding(get: { input }, set: { ask($0, preview: true) })
        )
        .textFieldStyle(.plain).font(.title3).focused($focus).disabled(
          voice.active || armed || saving
        )
        .onSubmit { ask(input) }
        if !input.isEmpty && !voice.active && !armed && !saving {
          Button {
            cancel()
            input = ""
            voice.stop()
            focus = true
          } label: {
            Image(systemName: "xmark.circle.fill").foregroundStyle(steel)
          }.buttonStyle(.plain).help("Clear question").accessibilityLabel("Clear question")
        }
        Button("Ask") { ask(input) }.buttonStyle(ControlStyle(tint: ice)).disabled(
          input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || voice.active
            || agent.reasoning || armed || saving)
        Button {
          if armed {
            disarm()
          } else if voice.active {
            voice.finish()
          } else {
            cancel()
            input = ""
            task = Task {
              guard !Task.isCancelled else { return }
              await voice.start(update: { input = $0 }, submit: { ask($0, spoken: true, explicitVoice: true) })
            }
          }
        } label: {
          Label(
            armed ? "Disarm" : voice.recording ? "Finish now" : voice.active ? "Cancel" : "Speak",
            systemImage: voice.recording && !armed ? "checkmark" : voice.active ? "stop.fill" : "mic.fill")
        }.buttonStyle(ControlStyle(tint: voice.active ? danger : ice)).disabled(saving)
      }
      HStack {
        if voice.recording || reply.talking {
          ActivityWave(voice: voice, reply: reply)
        }
        Text(
          armed
            ? (reply.talking
              ? (interrupt ? "Interrupt · " + phrase : "Speaking…")
              : until > Date() ? "Ask now…" : "Wake · " + phrase)
            : voice.active || (!voice.status.isEmpty && input.isEmpty)
              ? voice.status
              : agent.reasoning
                ? "Checking locally…"
                : reply.talking
                  ? "Speaking answer…"
                  : "On this Mac  /  Pause to submit by voice · Return to run a command"
        )
        .font(.callout).foregroundStyle(voice.active ? ice : steel)
        Spacer()
        Button {
          showingVoice = true
        } label: {
          Label("Voice", systemImage: "slider.horizontal.3").fixedSize()
        }.buttonStyle(ControlStyle(tint: ice)).disabled(armed || voice.active || agent.reasoning)
          .help("Configure and preview the assistant voice")
          .popover(isPresented: $showingVoice) { AssistantVoiceSettings(reply: reply) }
        Toggle("Speak answers", isOn: $speak).toggleStyle(.switch).controlSize(.small).onChange(
          of: speak
        ) { if !speak { reply.stop() } }
      }
      HStack {
        Button(armed ? "Disarm hands-free" : "Hands-free") {
          if armed { disarm() } else { listen() }
        }.disabled(
          saving
            || (!armed && (voice.active || !(2...5).contains(Conversation.words(phrase).count))))
        Text(armed ? "On-device microphone · leave Briefing to stop" : "Wake phrase · " + phrase)
          .lineLimit(1).foregroundStyle(steel)
        Spacer()
        Button("Forget context") {
          disarm()
          ask("forget context")
        }.disabled(saving)
      }.buttonStyle(ControlStyle(tint: ice))
      HStack {
        if let n = cursor.index {
          Text("\(n+1) / \(Dialogue.sections.count) · " + Dialogue.sections[n]).foregroundStyle(ice)
          Button("Replay") {
            if armed { disarm() }
            ask("repeat section", spoken: true)
          }
          Button("Resume") {
            if armed { disarm() }
            ask("resume briefing", spoken: true)
          }
          Button("End") {
            if armed { disarm() }
            ask("end briefing")
          }
        } else {
          Button("Start briefing") {
            if armed { disarm() }
            ask("start briefing", spoken: true)
          }
        }
        Spacer()
        if reply.discreet { Text("Whisper · meeting").foregroundStyle(gold) }
        Button("Conversation settings") {
          disarm()
          model.open(.studio)
        }
      }.buttonStyle(ControlStyle(tint: ice)).disabled(
        saving || plan != nil || (voice.active && !armed))
      PilotReview(station:model.dwelling, spoken:speak)
      DisclosureGroup("Home voice commands") {
        Text("Try “turn off the kitchen lights”, “dock the robot”, “show me the front door camera” or “run scene movie night”. Enable targets in Pilot first.").foregroundStyle(steel)
        Button("Open Smart Home") { disarm(); model.open(.smartHome) }
      }
      DisclosureGroup("Planning and focus commands") {
        Text(DayCommand.examples.joined(separator:"   ·   ")).textSelection(.enabled).foregroundStyle(steel)
      }
      if !message.isEmpty { Text(message).foregroundStyle(ice) }
      if let item = plan {
        Text(item.summary).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
        HStack {
          if item.allowed {
            Button("Approve") {
              guard !saving else { return }
              saving = true
              reply.stop()
              Task { @MainActor in
                do {
                  guard !model.care.covered else{throw Engine.failure("Concealed")}
                  model.controls.note("Briefing action · owner approved preview")
                  model.flight.record("Approved action started",group:"Operations")
                  message = try await item.approve(model)
                  model.controls.note("Briefing action completed")
                  model.flight.record("Approved action completed",group:"Operations")
                  model.controls.observe(.brief,.accepted)
                  if !model.care.covered && !reply.discreet { reply.say("Review the action result on screen.") }
                } catch {
                  model.controls.observe(.brief,.missed)
                  model.controls.note("Briefing action interrupted · inspect before retry")
                  model.flight.record("Action interrupted",group:"Operations",warning:true)
                  message = error.localizedDescription
                }
                saving = false
                plan = nil
                input = ""
              }
            }
          }
          Button("Cancel") {
            model.controls.observe(.brief,.dismissed)
            cancel()
            input = ""
          }
        }.buttonStyle(ControlStyle(tint: gold)).disabled(saving)
      } else if !agent.result.isEmpty {
        VStack(alignment: .leading, spacing: 10) {
          HStack {
            Image(systemName: "scope").foregroundStyle(mintLight)
            Text("LOCAL RESPONSE").micro().foregroundStyle(mintLight)
            Spacer()
            if agent.canRate && agent.learning {
              Button("Helpful") { agent.rate(true) }
              Button("Missed it") { agent.rate(false, center:model.controls) }
            }
            Button(reply.talking ? "Stop audio" : "Read aloud") {
              if reply.talking { reply.stop() } else { reply.say(aloud) }
            }.disabled(aloud.isEmpty || (armed && !reply.talking))
          }.buttonStyle(ControlStyle(tint: ice))
          Text(Dialogue.style(agent.result, preference: personality, concise: false)).textSelection(
            .enabled
          ).font(
            .system(size: 16, weight: .medium, design: .rounded)
          ).fixedSize(horizontal: false, vertical: true)
        }.padding(13).background(mintLight.opacity(0.055), in: RoundedRectangle(cornerRadius: 10))
          .overlay(alignment: .leading) {
            Capsule().fill(mintLight).frame(width: 3).padding(.vertical, 8).shadow(
              color: mintLight, radius: 6)
          }
      } else if !voice.active && !agent.reasoning && !armed {
        HStack {
          ForEach(
            ["My day", "Memory", "WhatsApp quota", "Free time", "Open Mac health"], id: \.self
          ) { q in
            Button(q) { ask(q) }.buttonStyle(ControlStyle(tint: ice))
          }
        }
      }
    }.padding(16).panel().onAppear { focus = true }.onDisappear {
      cancel()
      conversation = Conversation()
      model.dwelling.clearVoiceContext()
      disarm()
    }
    .onChange(of: reply.talking) {
      if !reply.talking && armed && continuous { until = Date().addingTimeInterval(25) }
    }
    .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { _ in
      if armed { disarm() }
    }
    .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification))
    { _ in
      reply.stop()
      model.dwelling.clearVoiceContext()
      if armed { disarm() }
      if voice.recording || voice.finishing || (voice.active && !input.isEmpty) {
        voice.stop("Microphone off · Jobdeck lost focus")
      }
    }
  }
}
